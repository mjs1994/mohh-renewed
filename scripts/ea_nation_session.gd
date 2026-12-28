extends "res://scripts/network_session.gd"
# Plays on the original PSP game's servers. While `online` is false this is the normal LAN/Steam session.
# During an online game the rest of the project sees an ordinary client: the calls it makes to a host are turned into PSP messages,
# and the PSP server's messages into the calls a host would have made.
const Codec = preload("res://scripts/ea_nation/codec.gd")
const Tables = preload("res://scripts/ea_nation/tables.gd")
const Lobby = preload("res://scripts/ea_nation/lobby.gd")
const Link = preload("res://scripts/ea_nation/link.gd")
const Crypt = preload("res://scripts/ea_nation/crypt.gd")
const Objectives = preload("res://scripts/ea_nation/objectives.gd")
const DEFAULT_HOST = "eahub.eu"
const DEFAULT_PORT = 11190
const FEET = 0.8        # this project's players are positioned this far above their feet
const FIRST_PEER = 2    # PSP slot 0 becomes peer 2, because peer 1 always means "the host"
const DROP_IDS = 5000
const GRENADE_IDS = 9000
const PLAYER_GRENADES = 0x94
const TEAMS = {1: "Allies", 2: "Axis", 3: "DM"}
const ROCKET_SPEED = 60.0   # metres per second; the original is at least about this fast
const TICKS = 60.0          # the server counts planting, defusing and fuses in these per second
const BOMB_TICKS = 600.0    # planting takes this long on the server
const BOMB_FUSE = 60.0
const ADJECTIVES = {1: "Allied", 2: "Axis"}

signal online_status(text, is_error)
signal online_games(games)

var lobby
var link
var lookup
var online = false        # in, or loading into, a game on a PSP server
var online_game = {}      # the entry chosen from the list
var online_map = 0
var online_ready = false  # the player has finished choosing uniform and weapon
var in_match = false      # the server has let us in
var introduced = false
var psp_players = {}      # slot -> what the server last said about that player
var own_team = 3
var one_team_only = false    # the round has not begun: the server waits for somebody on the other team
var maximum_health = 200.0
var own_health = 200.0
var health_marks = {}     # slot -> [life, damage so far, healing so far]
var queued_shots = []
var pending_flags = {}
var was_firing = false
var was_rising = false
var sent_weapon = -1
var respawn_at = 0
var round_ends = 0
var next_map = 0           # announced when a round ends; loaded once the results have been shown
var ground_items = {}     # server item number -> {"position", "type"}
var next_grenade = 0
var next_look = 0
var rockets = {}           # projectile number -> {"position", "at"}; those of others only hold their place until they hit
var bomb_counters = [0, 0]  # how often each bomb site has changed; a request must name the latest
var bomb_fuses = [0.0, 0.0] # ticks since the charge on each site was armed
var bomb_work = {}          # the planting or defusing we are doing: {"site", "asked", "from"}
var bomb_model = null
var last_clock_answer = 0.0
var status_line = ""

# --- signing in -------------------------------------------------------------------------------------------------------------------

func saved_login():
	var config = ConfigFile.new()
	config.load(game.saved("ea_nation.cfg"))
	return {"host": str(config.get_value("server", "host", DEFAULT_HOST)), "port": int(config.get_value("server", "port", DEFAULT_PORT)), "account": str(config.get_value("server", "account", ""))}

# The password is kept only when the player asks for it, in a file of its own and out of plain sight. The key is in the game, so
# whoever has both the file and the game can read it.
const KEPT = "ea_nation_password.dat"
func _keep_key():
	var config = ConfigFile.new()
	config.load(game.saved("ea_nation.cfg"))
	return "mohh psp servers " + str(config.get_value("server", "device", ""))

func saved_password(account):
	var file = File.new()
	if not file.file_exists(game.saved(KEPT)) or file.open_encrypted_with_pass(game.saved(KEPT), File.READ, _keep_key()) != OK: return ""
	var kept = JSON.parse(file.get_as_text())
	file.close()
	return str(kept.result.get("password", "")) if kept.error == OK and kept.result is Dictionary and str(kept.result.get("account", "")) == str(account) else ""

func has_saved_password(): return File.new().file_exists(game.saved(KEPT))

func keep_password(account, password):
	var file = File.new()
	if file.open_encrypted_with_pass(game.saved(KEPT), File.WRITE, _keep_key()) != OK: return false
	file.store_string(JSON.print({"account": account, "password": password}))
	file.close()
	return true

func forget_password():
	if has_saved_password(): Directory.new().remove(game.saved(KEPT))

func sign_in(host, port, account, password):
	sign_out()
	if lookup == null: lookup = Crypt.table()
	# The address, account name and a made-up device number are always remembered.
	var config = ConfigFile.new()
	config.load(game.saved("ea_nation.cfg"))
	var device = str(config.get_value("server", "device", ""))
	if device == "":
		randomize()
		device = "$02"
		for _i in range(5): device += "%02x" % (randi() & 255)
	config.set_value("server", "host", host)
	config.set_value("server", "port", int(port))
	config.set_value("server", "account", account)
	config.set_value("server", "device", device)
	config.save(game.saved("ea_nation.cfg"))
	lobby = Lobby.new(lookup)
	lobby.device = device
	lobby.connect("signed_in", self, "_on_signed_in")
	lobby.connect("games_received", self, "_on_games")
	lobby.connect("joined", self, "_on_joined")
	lobby.connect("failed", self, "_on_lobby_failed")
	_say("Signing in...")
	lobby.connect_to(host.strip_edges(), int(port), account.strip_edges(), password)

func signed_in(): return lobby != null and lobby.state == Lobby.READY
func signing_in(): return lobby != null and lobby.state != Lobby.READY
func sign_in_step():
	if lobby == null: return ""
	match lobby.state:
		Lobby.RESOLVING, Lobby.CONNECTING: return "Connecting to the server"
		Lobby.SECURING, Lobby.DIRECTORY, Lobby.KEY: return "Securing the connection"
	return "Checking your account"
# From the choice in the list until the map loads.
func joining(): return online and not active

func sign_out():
	if online: leave_session()
	if lobby != null: lobby.close()
	lobby = null

func _say(text, is_error = false):
	status_line = text
	emit_signal("online_status", text, is_error)

func _on_signed_in(persona): _say("Signed in as " + persona)
func _on_games(games): emit_signal("online_games", games)
func _on_lobby_failed(reason, fatal):
	if fatal: lobby = null
	# A game that is already running does not need the lobby.
	if online and link != null:
		game.hud.add_feed_message("Lobby: " + reason)
		return
	if online: leave_session()
	_say(reason, true)

func playable(entry): return Tables.mode_id(entry.map) != "" and Tables.project_map(entry.map) in game.available_maps

func join_game(entry, password = ""):
	if not signed_in(): return false
	if not playable(entry):
		_say("%s is not available in this version." % Tables.map_name(entry.map), true)
		return false
	leave_session()
	online = true
	online_game = entry.duplicate(true)
	online_map = int(entry.map)
	_say("Joining " + entry.name + "...")
	lobby.join(entry.identity, password)
	return true

func _on_joined(session):
	if not online: return
	var count = int(session.get("COUNT", 0))
	var mine = -1
	for i in range(1, count):
		if str(session.get("OPPO%d" % i, "")).trim_prefix("\"").trim_suffix("\"") == lobby.persona: mine = i
	if mine < 0:
		_abandon("The server did not confirm this player.")
		return
	var numbers = []
	for key in ["ADDR0", "LADDR0", "ADDR%d" % mine, "LADDR%d" % mine]:
		var value = 0
		for part in str(session.get(key, "0.0.0.0")).split("."): value = value << 8 | int(part)
		numbers.append("$%08x" % value)
	var token = Crypt.connect_token("#%s%s-%s%s" % numbers)
	# Behind the same router the public address usually cannot be reached, so use the server's local one.
	var target = str(session.ADDR0)
	if target == str(session["ADDR%d" % mine]) and str(session.LADDR0) != "": target = str(session.LADDR0)
	link = Link.new(lookup)
	link.connect("received", self, "_on_message")
	link.connect("updated", self, "_on_packet")
	link.connect("closed", self, "_on_link_closed")
	_use_map(online_map)
	link.open(target, int(online_game.port), token)

func _on_link_closed(reason): _abandon(reason)

func _abandon(reason):
	var was_playing = active
	leave_session()
	if was_playing:
		game.return_to_main_menu()
		game.main_menu.close_menu()
		game.lobby_menu.open_menu()
		game.lobby_menu.psp_menu.open_menu()
	_say(reason, true)

# --- session life -----------------------------------------------------------------------------------------------------------------

func leave_session():
	if online:
		online = false
		if link != null:
			link.disconnect("closed", self, "_on_link_closed")
			link.close()
		link = null
		if signed_in(): lobby.leave_game()
	_reset_online()
	.leave_session()

func _reset_online():
	online_ready = false
	in_match = false
	introduced = false
	psp_players.clear()
	health_marks.clear()
	ground_items.clear()
	queued_shots.clear()
	pending_flags.clear()
	bomb_work = {}
	rockets.clear()
	_show_bomb(null)
	sent_weapon = -1
	respawn_at = 0
	round_ends = 0
	next_map = 0
	last_clock_answer = 0.0
	own_health = maximum_health
	own_team = 3
	one_team_only = false

func _use_map(number):
	online_map = int(number)
	var bounds = Tables.bounds(online_map)
	if bounds != null: link.bounds = bounds

static func to_psp(point): return [point.x, -point.z, point.y - FEET]
static func eye_to_psp(point): return [point.x, -point.z, point.y]
static func from_psp(point): return Vector3(point[0], point[2], -point[1])
static func peer_of(slot): return int(slot) + FIRST_PEER

func _claim_slot(slot):
	link.slot = slot
	# An inert peer: it carries no traffic, it only makes the engine report "connected as a client".
	var peer = ClassDB.instance("NetworkedMultiplayerCustom")
	if peer == null:
		_abandon("This engine build cannot join PSP servers.")
		return
	peer.set_connection_status(NetworkedMultiplayerPeer.CONNECTION_CONNECTING)
	peer.initialize(peer_of(slot))
	peer.set_connection_status(NetworkedMultiplayerPeer.CONNECTION_CONNECTED)
	multiplayer.set_network_peer(peer)
	peer.emit_signal("peer_connected", 1) # so messages other scripts address to "the host" are dropped quietly
	transport_kind = "psp"
	active = true
	scores.clear()
	_score_row(slot, lobby.persona if lobby != null else get_callsign(), 3)
	_say("Loading " + Tables.map_name(online_map))
	link.reliable(Codec.SHARED, 0, Codec.writer().flag(false).bits(1, 32))
	_load_match()

func _load_match():
	var generation = session_generation
	online_ready = false
	in_match = false
	introduced = false
	match_running = false
	# The server's pickups are where the original map has them, not where this project may have moved them.
	var place = Tables.project_map(online_map)
	game.pickup_manager.pending_state = {"map": place, "records": game.pickup_manager.source_records(place)}
	var loading = rpc_launch_match(Tables.project_map(online_map), Tables.mode_id(online_map), 0, false, int(online_game.get("friendly_fire", 0)) != 0)
	if loading is GDScriptFunctionState: yield(loading, "completed")
	if generation != session_generation or not online or link == null: return
	match_running = true
	_place_objectives()
	if game.player.automated: finish_local_deployment()

func finish_local_deployment():
	if not online:
		.finish_local_deployment()
		return
	if online_ready: return
	online_ready = true
	game.player.collision_layer = 1 | 4
	if link != null: link.phase(9)

func resume_after_results():
	if not online: return false
	if next_map == 0: return true
	var number = next_map
	next_map = 0
	if not playable({"map": number}):
		_abandon("The server moved to %s, which this version does not have." % Tables.map_name(number))
		return true
	online_game.map = number
	for slot in psp_players.keys():
		remove_remote_player(peer_of(slot))
		psp_players[slot].alive = false
		for key in ["position", "shown"]: psp_players[slot].erase(key)
	health_marks.clear()
	_say("Loading " + Tables.map_name(number))
	_load_match()
	return true

func has_match_opposition(): return true if online else .has_match_opposition()

func ammunition_for(peer, weapon):
	if not online: return .ammunition_for(peer, weapon)
	if not game.player.ammunition.has(weapon): game.player.ammunition[weapon] = {"loaded": 0, "reserve": 0}
	return game.player.ammunition[weapon]

func get_local_team():
	return TEAMS.get(own_team, "DM") if online else .get_local_team()

func request_team_change(team):
	if not online: .request_team_change(team)
	else: game.hud.add_feed_message("Teams are chosen when joining a PSP server.")

func _profile_body_process(delta):
	if lobby != null: lobby.poll(delta)
	if link == null or not online:
		._profile_body_process(delta)
		return
	link.poll()
	if link == null: return
	if in_match and respawn_at > 0 and OS.get_ticks_msec() >= respawn_at:
		respawn_at = 0
		link.phase(3)
	var mode = game.game_mode_manager.current_mode
	if in_match and is_instance_valid(mode): _wait_for_opposition(mode)
	if in_match and round_ends > 0 and is_instance_valid(mode) and mode.state == mode.MatchState.ACTIVE:
		mode.time_remaining = max(0.0, (round_ends - OS.get_ticks_msec()) / 1000.0)
	_look_for_items()
	_work_on_bomb()
	_fly_rockets()
	if link.ready_to_send(queued_shots.size() > 2): _send_update()

# Nothing counts until both teams have had a player; the server then puts everyone back at a spawn point.
# It does not wait again when a team empties later in the round.
func _wait_for_opposition(mode):
	if own_team == 3 or not mode.state in [mode.MatchState.WARMUP, mode.MatchState.ACTIVE]: return
	var present = {}
	for peer in scores:
		if scores[peer].get("connected", true): present[scores[peer].team] = true
	if present.has("Allies") and present.has("Axis"): one_team_only = false
	var waiting = one_team_only
	if waiting == mode.waiting_for_players and waiting == (mode.state == mode.MatchState.WARMUP): return
	if mode.waiting_for_players and not waiting: game.hud.add_feed_message("Game has started!")
	mode.waiting_for_players = waiting
	mode.state = mode.MatchState.WARMUP if waiting else mode.MatchState.ACTIVE

# --- to the server ----------------------------------------------------------------------------------------------------------------

func _alive(): return in_match and is_instance_valid(game.player) and not game.player.is_dead and game.player.health > 0 and respawn_at == 0

func _send_update():
	var messages = []
	if _alive() and not loading_match and link.slot >= 0:
		var player = game.player
		if player.current_weapon != sent_weapon:
			sent_weapon = player.current_weapon
			var index = Tables.weapon_index(str(game.weapons[sent_weapon].id))
			if index >= 0: link.reliable(link.slot, 19, Codec.writer().bits(1, 2).bits(index, 5))
		var shots = []
		while shots.size() < 2 and not queued_shots.empty(): shots.append(queued_shots.pop_front())
		var rising = player.velocity.y > 2.0
		var extra = pending_flags
		pending_flags = {}
		extra["ceased"] = was_firing and shots.empty()
		extra["crouched"] = player.crouched
		extra["aiming"] = player.aim_held or abs(player.lean_amount) > 0.2 # a PSP can only lean while aiming
		extra["lean"] = player.lean_amount
		extra["jumped"] = rising and not was_rising
		was_rising = rising
		was_firing = not shots.empty()
		messages.append([link.slot, 19, Codec.own_state(to_psp(player.global_transform.origin), wrapf(player.rotation.y, -PI, PI), -player.pitch, shots, extra, link.bounds)])
	link.send(messages)

func request_fire(start, direction, weapon_index):
	if not online:
		.request_fire(start, direction, weapon_index)
		return
	if not _alive(): return
	if str(game.weapons[weapon_index].id).begins_with("misc_"):
		_launch_rocket(start, direction, int(weapon_index))
		return
	var flat = Vector2(direction.x, direction.z).length()
	queued_shots.append([-atan2(direction.y, flat), atan2(direction.x, -direction.z), eye_to_psp(start)])
	_show_shot(link.slot, start, direction, int(weapon_index), false)

func _next_projectile():
	next_grenade += 1
	return PLAYER_GRENADES + (next_grenade - 1) % 8

func _send_projectile(number, weapon_index, start, direction, strength):
	var flat = Vector2(direction.x, direction.z).length()
	var w = Codec.writer().id([link.slot, number]).bits(Tables.PROJECTILES.get(str(game.weapons[weapon_index].id), Tables.FRAG_PROJECTILE), 32).bits(9, 32).position(eye_to_psp(start), link.bounds)
	w.quantized(-atan2(direction.y, flat), 8, -PI / 2, PI / 2).quantized(atan2(direction.x, -direction.z), 9, -PI, PI).quantized(strength, 16, 0.0, 10.0).id([link.slot, 19])
	link.reliable(Codec.SHARED, 10, w)

# A rocket is a projectile like a grenade: its owner says when it leaves and where it hits.
func _launch_rocket(start, direction, weapon_index):
	var number = _next_projectile()
	_send_projectile(number, weapon_index, start, direction, 1.0)
	var finish = start + direction * 200.0
	var hit = game.get_world().direct_space_state.intersect_ray(start, finish, [game.player], 6)
	if not hit.empty(): finish = hit.position + hit.normal * 0.08
	rockets[_grenade_id(link.slot, number)] = {"position": finish, "at": OS.get_ticks_msec() + int(start.distance_to(finish) / ROCKET_SPEED * 1000)}
	_show_rocket(link.slot, start, finish, weapon_index)

func _show_rocket(slot, start, finish, weapon_index):
	var own = slot == link.slot
	var shooter = game.player.weapon_model if own else (remote_players[peer_of(slot)].actor if remote_players.has(peer_of(slot)) else null)
	var muzzle = shooter.get_muzzle_position() if is_instance_valid(shooter) else Vector3.ZERO
	receive_shot_effect(peer_of(slot), muzzle if muzzle != Vector3.ZERO else start, finish, Vector3.UP, false, not own, "none", str(game.weapons[weapon_index].id))

func _fly_rockets():
	for id in rockets.keys():
		if rockets[id].at == 0 or OS.get_ticks_msec() < rockets[id].at: continue
		var place = rockets[id].position
		if in_match: link.reliable(link.slot, PLAYER_GRENADES + (id - GRENADE_IDS) % 256, Codec.writer().bits(0, 2).position(eye_to_psp(place), link.bounds))
		_rocket_hit(id, place)

func _rocket_hit(id, place):
	rockets.erase(id)
	if is_instance_valid(game.audio_manager): game.audio_manager.play_explosion(place)
	var effects = game.get_node_or_null("TracerManager")
	if is_instance_valid(effects): effects.add_explosion(place, true)

func request_melee():
	if online: pending_flags["melee"] = true
	else: .request_melee()

func request_reload(weapon_index, phase = "start"):
	if not online: .request_reload(weapon_index, phase)
	elif phase == "start": pending_flags["reload"] = true

func request_remote_action(action, value = false):
	if not online: .request_remote_action(action, value)

func request_chat(message, team_only = false):
	if not online:
		.request_chat(message, team_only)
		return
	var clean = str(message).strip_edges().substr(0, 80)
	if clean == "" or not in_match: return
	link.reliable(Codec.SHARED, 0x93, Codec.writer().id([link.slot, 19]).flag(true).flag(team_only and own_team != 3).text(clean))

func request_quick_communication(index):
	if not online: .request_quick_communication(index)
	elif index >= 0 and index < preload("res://scripts/quick_communication.gd").command_list().size():
		var number = Tables.CALLS.find(index)
		if number < 0: request_chat(preload("res://scripts/quick_communication.gd").command_list()[index], true)
		elif in_match: link.reliable(Codec.SHARED, 0x93, Codec.writer().id([link.slot, 19]).flag(false).ranged(number + (Tables.CALLS.size() if own_team == 2 else 0), 0, 14))

func request_throw_grenade(start, direction, weapon_index, throw_speed = 15.75, remaining_fuse = 4.5):
	if not online:
		.request_throw_grenade(start, direction, weapon_index, throw_speed, remaining_fuse)
		return
	if not _alive(): return
	var number = _next_projectile()
	var GrenadeThrow = preload("res://scripts/grenade_throw.gd")
	var strength = clamp((float(throw_speed) - GrenadeThrow.UNDER_SPEED) / (GrenadeThrow.FULL_SPEED - GrenadeThrow.UNDER_SPEED), 0.0, 1.0)
	_send_projectile(number, int(weapon_index), start, GrenadeThrow.raised(direction), strength)
	var cooked = float(throw_speed) <= 0.0 and float(remaining_fuse) <= 0.0
	var velocity = Vector3.ZERO if cooked else GrenadeThrow.velocity(direction, float(throw_speed))
	var thrown = game.spawn_grenade(_grenade_id(link.slot, number), peer_of(link.slot), weapon_index, start, velocity)
	thrown.fuse = 0.0 if cooked else float(remaining_fuse)

static func _grenade_id(slot, number): return GRENADE_IDS + int(slot) * 256 + int(number) - PLAYER_GRENADES

# The thrower's game decides where a grenade goes off; the server then works out who was hurt.
func grenade_expired(grenade):
	if not online:
		.grenade_expired(grenade)
		return
	var number = int(grenade.grenade_id) - GRENADE_IDS
	var own = link != null and number >= 0 and number / 256 == link.slot
	var origin = grenade.global_transform.origin
	if own and in_match: link.reliable(link.slot, PLAYER_GRENADES + number % 256, Codec.writer().bits(0, 2).position(eye_to_psp(origin), link.bounds))
	if own: receive_grenade_detonated(grenade.grenade_id, origin)
	else: grenade.fuse = 2.0 # its owner's message removes it; this is only for a message that never comes
	if not own and grenade.get_meta("late", false): game.remove_grenade(grenade.grenade_id)
	elif not own:
		grenade.set_meta("late", true)
		grenade.detonated = false

func request_weapon_pickup(drop_id):
	if not online: .request_weapon_pickup(drop_id)
	elif _alive(): _ask_for(int(drop_id) - DROP_IDS)

# --- from the server --------------------------------------------------------------------------------------------------------------

func _on_message(owner, number, d):
	match number:
		0:
			if d.has("slot") and link.slot < 0: _claim_slot(d.slot)
		8: _player_listed(d)
		9: _item_appeared(d)
		10: _grenade_thrown(d)
		11: _phase_changed(d)
		12: _round_over(d)
		13:
			if d.has("answer") and d.answer[0] != last_clock_answer: # each answer is sent more than once
				last_clock_answer = d.answer[0]
				link.clock_offset -= d.answer[1]
		14: _game_state(d)
		15:
			if d.has("notice"): game.hud.add_feed_message(d.notice)
		16: _player_details(owner, d)
		17: _life_changed(owner, d)
		18: _health_changed(owner, d)
		19:
			if owner != link.slot: _player_moved(owner, d)
		0x93: _chat_received(d)
		_:
			if number == 0x20: _flag_event(d)
			elif number == 0x2e: _team_scored(d)
			elif number >= 0x21 and number < 0x2b: _bomb_event(number - 0x21, d)
			elif number >= 0x2b and number < 0x2e: _zone_changed(Objectives.place(online_map, number - 0x2b), d)
			elif number >= 0x2f and number < 0x93: _item_changed(number, d.pickup)
			elif number >= PLAYER_GRENADES and number < 0xf4 and owner != link.slot and d.kind == 0:
				if rockets.has(_grenade_id(owner, number)): _rocket_hit(_grenade_id(owner, number), from_psp(d.position))
				else: receive_grenade_detonated(_grenade_id(owner, number), from_psp(d.position))

func _phase_changed(d):
	var phase = d.get("phase", 1)
	if phase == 1: # the server is changing map; the map message that follows says which
		in_match = false
	elif phase == 10 and not introduced:
		introduced = true
		_introduce()
	elif phase == 5: link.phase(3)
	elif phase == 12: link.phase(4)
	elif phase == 7:
		link.reliable(Codec.SHARED, 0, Codec.writer().flag(false).bits(3, 32))
		in_match = true
		sent_weapon = -1
		_say("Playing on " + str(online_game.get("name", "")))

func _introduce():
	var me = link.slot
	var chosen = str(game.player.uniforms[game.player.uniform_index].id)
	# Who is on which team is only sent after a team has been named, so the uniform decides.
	own_team = 3 if Tables.mode_digit(online_map) == 8 else Tables.uniform_team(chosen)
	var side = TEAMS[own_team] if own_team != 3 else ""
	var uniform = Tables.uniform_number(chosen, online_map, side)
	_score_row(me, "", own_team)
	if own_team != 3: game.hud.add_feed_message("You joined the %s" % side)
	var w = Codec.writer().flag(true).id([me, 19]).bits(own_team, 2).bits(uniform, 32).id([me, 16]).id([me, 17]).flag(false).id([me, 18]).text(lobby.persona if lobby != null else get_callsign())
	link.reliable(Codec.SHARED, 8, w)
	link.phase(2)

func _score_row(slot, name = "", team = 0):
	var id = peer_of(slot)
	var added = not scores.has(id)
	ensure_score(id)
	if added: scores[id].name = "Player %d" % (int(slot) + 1)
	if name != "": scores[id].name = name
	if team: scores[id].team = TEAMS.get(team, "DM")
	return scores[id]

func _player(slot):
	if not psp_players.has(slot): psp_players[slot] = {"team": 3, "uniform": 0, "weapon": 0, "yaw": 0.0, "pitch": 0.0, "crouched": false, "aiming": false, "lean": 0.0, "alive": false, "speed": 0.0}
	return psp_players[slot]

func _player_listed(d):
	var slot = d.id[0]
	if not d.present:
		if scores.has(peer_of(slot)):
			if slot != link.slot and in_match: game.hud.add_feed_message(scores[peer_of(slot)].name + " left the game")
			scores.erase(peer_of(slot))
		psp_players.erase(slot)
		health_marks.erase(slot)
		states.erase(peer_of(slot))
		remove_remote_player(peer_of(slot))
		broadcast_scores()
		return
	if slot == link.slot: own_team = d.team
	var row = _player(slot)
	row.team = d.team
	row.uniform = _uniform_index(d.uniform)
	var known = scores.has(peer_of(slot))
	_score_row(slot, d.name, d.team)
	if not known and slot != link.slot and in_match: game.hud.add_feed_message(d.name + " joined the game")
	broadcast_scores()

func _player_details(slot, d):
	var row = _player(slot)
	if d.has("team"): row.team = d.team
	if d.has("team") and slot == link.slot: own_team = d.team
	if d.has("uniform"): row.uniform = _uniform_index(d.uniform)
	_score_row(slot, d.get("name", ""), d.get("team", 0))
	broadcast_scores()

func _uniform_index(number):
	var name = Tables.uniform_name(number)
	for i in range(game.player.uniforms.size()):
		if str(game.player.uniforms[i].id) == name: return i
	return 0

func _weapon_index(number):
	var id = Tables.weapon_id(number)
	for i in range(game.weapons.size()):
		if str(game.weapons[i].id) == id: return i
	return 0

func _life_changed(slot, d):
	if d.has("reset"): return
	_player(slot).dead = not d.alive
	if d.alive:
		var m = d.matrix
		var point = from_psp([m[12], m[13], m[14]]) + Vector3(0, FEET, 0)
		var yaw = atan2(m[1], m[0])
		health_marks.erase(slot)
		if slot == link.slot:
			own_health = maximum_health
			respawn_at = 0
			sent_weapon = -1
			queued_shots.clear()
			game.player.apply_server_spawn(point, yaw)
			# The project picks its own spawn point while respawning; the server's one counts.
			game.player.receive_position_reconciliation(point)
			game.player.rotation = Vector3(0, yaw, 0)
			game.player.invulnerable_timer = 0.0
			if not in_match: link.phase(11)
			return
		var row = _player(slot)
		# What was still on its way tells where the player had been lying.
		if row.has("fell"): row.fell_until = OS.get_ticks_msec() + 2000 if row.fell.distance_to(point) > 6.0 else 0
		row.alive = true
		row.position = point
		row.erase("shown")
		row.yaw = yaw
		row.pitch = 0.0
		row.speed = 0.0
		if next_map == 0 and remote_players.has(peer_of(slot)): remote_players[peer_of(slot)].respawn_at(point, yaw)
		_show_player(slot, true)
		return
	# Without a killer nobody died in battle: the server is restarting everyone or the player is leaving.
	var fought = d.has("killer")
	var killer = d.killer[0] if fought else slot
	var suicide = killer == slot
	if fought:
		if psp_players.has(killer) or killer == link.slot: _tally(killer, 0 if suicide else 1, 0, -1 if suicide else 1)
		_tally(slot, 0, 1, 0)
		var victim_name = _score_row(slot).name
		receive_kill_feed(victim_name if suicide else _score_row(killer).name, victim_name, false, not suicide and _is_teamkill(peer_of(killer), peer_of(slot)))
	if killer == link.slot and not suicide: game.hud.show_hitmarker(true)
	if slot == link.slot:
		game.player.apply_authoritative_health(0, true)
		var wait = float(d.get("respawn", 10.0))
		game.player.death_timer = wait
		game.player.respawn_delay = wait
		game.player.spectate_timer = wait
		respawn_at = OS.get_ticks_msec() + int(wait * 1000)
		if peer_of(killer) in remote_players: game.player.spectate_peer_id = peer_of(killer)
	else:
		_player(slot).alive = false
		if _player(slot).has("position"): _player(slot).fell = _player(slot).position
		if remote_players.has(peer_of(slot)):
			var remote = remote_players[peer_of(slot)]
			if remote.health > 0: remote.take_hit(remote.health)
	broadcast_scores()

func _tally(slot, kills, deaths, points):
	var row = _score_row(slot)
	row.kills += kills
	row.deaths += deaths
	row.score += points # killing yourself costs a point but is not a negative kill

# Damage and healing are running totals for this life, so a lost packet never loses a wound.
func _health_changed(slot, d):
	if d.has("maximum"):
		if slot == link.slot:
			maximum_health = d.maximum
			own_health = min(own_health, maximum_health)
		return
	var marks = health_marks.get(slot)
	if marks == null or marks[0] != d.life:
		marks = [d.life, 0, 0]
		health_marks[slot] = marks
	var healed = 0
	if d.has("healed"):
		healed = (d.healed - marks[2]) & 0x7ff
		if healed > 0x400: healed = 0
		else: marks[2] = d.healed
	var hurt = 0
	if d.has("damage"):
		hurt = (d.damage - marks[1]) & 0x7ff
		if hurt > 0x400: hurt = 0
		else: marks[1] = d.damage
	var attacker = d.by[0] if d.has("by") else slot
	if hurt > 0:
		var place = game.player.global_transform.origin
		if slot != link.slot and remote_players.has(peer_of(slot)): place = remote_players[peer_of(slot)].global_transform.origin
		var from = remote_players[peer_of(attacker)].global_transform.origin if remote_players.has(peer_of(attacker)) else place
		apply_combat_feedback(peer_of(attacker), peer_of(slot), hurt, false, false, from, place + Vector3(0, 0.3, 0), false)
	if slot != link.slot or game.player.is_dead: return
	own_health = clamp(own_health + healed - hurt, 0.0, maximum_health)
	if hurt > 0: game.hud.feedback.show_damage_flash()
	# Death has its own message; until it comes the player keeps at least one point.
	game.player.apply_authoritative_health(int(max(1, ceil(own_health / maximum_health * game.player.max_health))), false)

func _player_moved(slot, d):
	var row = _player(slot)
	if d.kind == 1:
		row.weapon = _weapon_index(d.weapon)
		return
	if d.kind != 3: return
	# The server goes on repeating where a dead player lies, first in the very packet that tells of the death. Only the message of a
	# new life brings somebody back; a player never heard of before may be alive already.
	if row.get("dead", false): return
	if d.has("position"):
		var place = from_psp(d.position) + Vector3(0, FEET, 0)
		if OS.get_ticks_msec() < row.get("fell_until", 0) and place.distance_to(row.fell) < 3.0: return
		row.position = place
		if not row.alive:
			row.alive = true
			_show_player(slot, true)
	elif d.has("moved") and row.has("position"): row.position += from_psp(d.moved)
	if d.has("yaw"):
		row.yaw = d.yaw
		row.pitch = -d.pitch
	elif d.has("turned"):
		row.yaw = wrapf(row.yaw + d.turned, -PI, PI)
		row.pitch -= d.tilted
	if d.has("stance"): row.crouched = d.stance == 1
	if d.has("aiming"):
		row.aiming = d.aiming
		row.lean = d.get("lean", row.lean) if d.aiming else 0.0 # only mentioned when it changes
	if not row.has("position") or not row.alive: return
	var id = peer_of(slot)
	for shot in d.get("shots", []):
		var flat = cos(shot[0])
		_show_shot(slot, from_psp(shot[2]), Vector3(sin(shot[1]) * flat, -sin(shot[0]), -cos(shot[1]) * flat), row.weapon, true)
	if d.has("shots"): apply_remote_action(id, "fire", false)
	if d.has("reload"): apply_remote_action(id, "reload", false)
	if d.has("melee"): apply_remote_action(id, "melee", false)

func _on_packet():
	if loading_match: return
	for slot in psp_players:
		if slot != link.slot and psp_players[slot].alive: _show_player(slot, false)

func _show_player(slot, immediate):
	var row = psp_players[slot]
	if loading_match or next_map != 0 or not row.has("position"): return # after a round the places are those of the next map
	var id = peer_of(slot)
	var now = OS.get_ticks_msec()
	if row.has("shown") and now > row.shown_at:
		var way = Vector2(row.position.x - row.shown.x, row.position.z - row.shown.z).length()
		row.speed = lerp(row.speed, min(way / ((now - row.shown_at) / 1000.0), 9.0), 0.5)
		if way > 4.0 + 9.0 * (now - row.shown_at) / 1000.0: immediate = true # put somewhere else, not walked there
	row.shown = row.position
	row.shown_at = now
	var state = {"position": row.position, "yaw": row.yaw, "pitch": clamp(row.pitch, -1.25, 1.25), "lean": row.lean, "moving": row.speed > 0.5, "sprinting": row.speed > 4.6, "aiming": row.aiming, "crouched": row.crouched,
		"weapon": row.weapon, "uniform": row.uniform, "team": TEAMS.get(row.team, "DM")}
	states[id] = state
	if not remote_players.has(id): spawn_remote(id, state)
	else: remote_players[id].apply_state(state, immediate)

# Tracers, impacts and gunfire are drawn locally; only the server decides whether anybody was hit.
func _show_shot(slot, start, direction, weapon_index, audible):
	if weapon_index < 0 or weapon_index >= game.weapons.size(): return
	var id = str(game.weapons[weapon_index].id)
	if id.begins_with("grenade"): return
	var own = slot == link.slot
	var shooter = game.player if own else remote_players.get(peer_of(slot))
	if not is_instance_valid(shooter): return
	var muzzle = Vector3.ZERO
	if own and is_instance_valid(game.player.weapon_model): muzzle = game.player.weapon_model.get_muzzle_position()
	elif not own and is_instance_valid(shooter.actor): muzzle = shooter.actor.get_muzzle_position()
	if muzzle == Vector3.ZERO: muzzle = start
	var pellets = int(game.player.get_weapon_stat(id, "pellets", 1))
	var spread = float(game.player.get_weapon_stat(id, "spread_hip", 0.05)) if pellets > 1 else 0.0
	var space = game.get_world().direct_space_state
	for ray in preload("res://scripts/weapon_ballistics.gd").pellet_directions(direction, pellets, spread, randi()):
		var finish = start + ray * (45.0 if pellets > 1 else 200.0)
		var hit = space.intersect_ray(start, finish, [shooter], 6)
		var character = not hit.empty() and hit.collider.has_method("take_hit")
		receive_shot_effect(peer_of(slot), muzzle, hit.position if hit else finish, hit.normal if hit else Vector3.UP, not hit.empty() and not character, audible, preload("res://scripts/impact_surface.gd").from_hit(hit) if hit else "none", id)
		audible = false

func _chat_received(d):
	var slot = d.id[0]
	var mate = slot == link.slot or (own_team != 3 and _score_row(slot).team == TEAMS[own_team])
	if d.has("say"): receive_chat(str(_score_row(slot).name) + ": " + d.say)
	elif mate and d.voice < Tables.CALLS.size() * 2:
		receive_chat(str(_score_row(slot).name) + ": " + preload("res://scripts/quick_communication.gd").command_list()[Tables.CALLS[d.voice % Tables.CALLS.size()]])

func _grenade_thrown(d):
	var slot = d.owner[0]
	if slot == link.slot or loading_match: return
	var flat = cos(d.pitch)
	var direction = Vector3(sin(d.yaw) * flat, -sin(d.pitch), -cos(d.yaw) * flat)
	var GrenadeThrow = preload("res://scripts/grenade_throw.gd")
	var id = Tables.projectile_weapon(d.weapon)
	var index = _weapon_index(Tables.weapon_index(id))
	if id.begins_with("misc_"):
		var start = from_psp(d.position)
		var hit = game.get_world().direct_space_state.intersect_ray(start, start + direction * 200.0, [remote_players.get(peer_of(slot))] if remote_players.has(peer_of(slot)) else [], 6)
		rockets[_grenade_id(d.id[0], d.id[1])] = {"position": start, "at": 0}
		_show_rocket(slot, start, start + direction * 200.0 if hit.empty() else hit.position, index)
		return
	receive_grenade(_grenade_id(d.id[0], d.id[1]), peer_of(slot), index, from_psp(d.position), GrenadeThrow.leave(direction, GrenadeThrow.speed(d.speed)), 4.5)

func _game_state(d):
	if d.has("map") and d.map != online_map: _change_map(d.map)
	if d.kind != 0: return
	round_ends = OS.get_ticks_msec() + d.limits[2] * 1000 if d.limits[2] > 0 else 0
	for entry in d.players:
		var row = _score_row(entry[0])
		row.kills = entry[2]
		row.deaths = entry[3]
		row.score = entry[2]
		if entry[0] != link.slot and entry[1] != null: _player(entry[0]).weapon = _weapon_index(entry[1])
	for entry in d.pickups:
		if not ground_items.has(entry[2][1]): ground_items[entry[2][1]] = {"position": from_psp(entry[1]), "type": 0}
		if not entry[0]: _item_changed(entry[2][1], 0)
	var mode = game.game_mode_manager.current_mode
	if is_instance_valid(mode): mode.apply_network_sync_state({"state": mode.MatchState.ACTIVE, "time_remaining": max(0, d.limits[2])})
	one_team_only = d.get("waiting", false)
	_show_objectives(d)
	broadcast_scores()

func _change_map(number):
	if not playable({"map": number}):
		_abandon("The server moved to %s, which this version does not have." % Tables.map_name(number))
		return
	online_game.map = number
	_use_map(number)
	_load_match()

func _round_over(d):
	in_match = false
	round_ends = 0
	respawn_at = 0
	for slot in psp_players: for key in ["dead", "fell", "fell_until"]: psp_players[slot].erase(key)
	queued_shots.clear()
	ground_items.clear()
	bomb_work = {}
	rockets.clear()
	_show_bomb(null)
	next_map = d.next_map if d.next_map > 0 else online_map
	var mode = game.game_mode_manager.current_mode
	if is_instance_valid(mode):
		mode.winner = {1: "Allies", 2: "Axis"}.get(d.winner, "Draw")
		if not mode.team_based and d.has("id") and scores.has(peer_of(d.id[0])): mode.winner = scores[peer_of(d.id[0])].name
		mode.state = mode.MatchState.MATCH_END
	# From here on the server talks about the next map, so positions are fractions of that one.
	_use_map(next_map)
	broadcast_scores()
	if is_instance_valid(mode) and is_instance_valid(game.game_mode_manager.results): game.game_mode_manager.results.start(mode)

# --- things lying on the map ------------------------------------------------------------------------------------------------------
# The player asks for an item by sending its number with a 1; a 2 comes back if it is theirs. A 0 means it is gone for everyone.
# The server does not check distances, so asking only when really standing at the item is up to us.

func _item_appeared(d):
	var number = d.id[1]
	var position = from_psp(d.position)
	if Tables.FLAG_ITEMS.has(d.type):
		_flag_lies(Tables.FLAG_ITEMS[d.type], number, position)
		return
	if d.type == Tables.BOMB_ITEM:
		_bomb_lies(number, position)
		return
	ground_items[number] = {"position": position, "type": d.type}
	if Tables.DROPS.has(d.type) and not loading_match: receive_weapon_drop(DROP_IDS + number, _weapon_index(Tables.DROPS[d.type]), position + Vector3(0, 0.1, 0))

func _item_changed(number, value):
	if not ground_items.has(number): return
	var item = ground_items[number]
	if game.weapon_pickups.has(DROP_IDS + number):
		if value == 2: game.grant_weapon_pickup(game.weapon_pickups[DROP_IDS + number].weapon_index, DROP_IDS + number)
		else: game.remove_weapon_pickup(DROP_IDS + number)
		ground_items.erase(number)
		return
	if item.has("flag"): return
	if item.has("bomb"):
		ground_items.erase(number)
		_show_bomb(null)
		return
	var id = _map_pickup(item)
	if id == null: return
	var manager = game.pickup_manager
	var pickup = manager.items[id]
	manager.apply_cooldowns({id: 0.0 if value == 1 else float(pickup.record.respawn)})
	if value != 2: return
	# The server reports healing by itself, so only the message is needed for that.
	var grant = {"label": "Health", "message": "You picked up a health pack"} if pickup.record.type == "health" else manager.grant_effect(game.player, pickup.record, peer_of(link.slot))
	if not grant.empty(): manager.receive_grant(peer_of(link.slot), grant)

func _map_pickup(item):
	var manager = game.pickup_manager
	if item.has("pickup") and manager.items.has(item.pickup): return item.pickup
	for id in manager.items:
		if manager.items[id].translation.distance_squared_to(item.position) < 1.0:
			item.pickup = id
			return id
	return null

func _look_for_items():
	var now = OS.get_ticks_msec()
	if not _alive() or loading_match or now < next_look: return
	next_look = now + 150
	var feet = game.player.global_transform.origin - Vector3(0, FEET, 0)
	for number in ground_items:
		var item = ground_items[number]
		if now < item.get("again", 0): continue
		var apart = item.position - feet
		if abs(apart.y) > 2.0 or Vector2(apart.x, apart.z).length() > 1.4 or not _wanted(number, item): continue
		item.again = now + 1000
		_ask_for(number)

func _ask_for(number): link.reliable(0, number, Codec.writer().bits(1, 2))

func _wanted(number, item):
	if item.has("flag"):
		var mine = item.flag == get_local_team()
		if mine: return not item.home or _carries_flag()
		return item.lying and not _carries_flag()
	if item.has("bomb"): return get_local_team() == "Allies"
	var held = str(game.weapons[game.player.current_weapon].id)
	var ammo = game.player.ammunition.get(held, {"loaded": 0, "reserve": 0})
	var room = int(ammo.reserve) < int(game.player.get_weapon_stat(held, "reserve_ammo", 120))
	if game.weapon_pickups.has(DROP_IDS + number):
		return room and game.weapon_pickups[DROP_IDS + number].weapon_index == game.player.current_weapon # another gun is taken with the use button
	var id = _map_pickup(item)
	if id == null or game.pickup_manager.items[id].cooldown > 0.0: return false
	match game.pickup_manager.items[id].record.type:
		"health": return own_health < maximum_health
		"rocket": return room and held.begins_with("misc_")
		"ammo": return room and not held.begins_with("grenade")
		"grenade":
			var thrown = "grenade_stick_geo" if get_local_team() == "Axis" else "grenade_frag_gun_geo"
			return int(game.player.ammunition.get(thrown, {"loaded": 0}).loaded) < game.player.magazine_capacity(thrown)
	return false

# --- objectives -------------------------------------------------------------------------------------------------------------------

func _place_objectives():
	var mode = game.game_mode_manager.current_mode
	if is_instance_valid(mode): mode.set_meta("psp_goal", 0) # our own modes' limits do not count here
	var places = Objectives.PLACES.get(online_map, [])
	if not is_instance_valid(mode) or places.size() != mode.objectives.size(): return
	for i in range(places.size()):
		if not "flag_node" in mode.objectives[i]: mode.objectives[i].translation = Vector3(places[i][0], places[i][1], places[i][2])

func _flag_base(team):
	var mode = game.game_mode_manager.current_mode
	if not is_instance_valid(mode) or mode.mode_id != "infiltration" or loading_match: return null
	return mode.allies_flag_base if team == "Allies" else mode.axis_flag_base

func _flag_item(team):
	for number in ground_items:
		if ground_items[number].get("flag", "") == team: return ground_items[number]
	return null

func _carries_flag():
	var flag = _flag_base("Axis" if get_local_team() == "Allies" else "Allies")
	return flag != null and flag.state == flag.FlagState.CARRIED and flag.carrier == game.player

func _flag_lies(team, number, position):
	for old in ground_items.keys():
		if ground_items[old].get("flag", "") == team: ground_items.erase(old)
	var places = Objectives.PLACES.get(online_map, [])
	var home = places.size() == 2 and position.distance_to(_vector(places[0 if team == "Allies" else 1])) < 2.0
	ground_items[number] = {"position": position, "type": 0, "flag": team, "home": home, "lying": true}
	var flag = _flag_base(team)
	if flag == null: return
	var was = flag.state
	flag.carrier = null
	flag.state = flag.FlagState.HOME if home else flag.FlagState.DROPPED
	if home:
		flag.flag_node.translation = flag.flag_home_offset
		flag.flag_node.rotation = Vector3(0, flag.flag_home_yaw, 0)
	else: flag.flag_node.global_transform.origin = position + Vector3(0, 0.05, 0)
	if home and was == flag.FlagState.DROPPED: game.hud.add_feed_message("The %s flag was returned" % ADJECTIVES[TEAMS.values().find(team) + 1])
	elif not home and was == flag.FlagState.CARRIED: game.hud.add_feed_message("The %s flag was dropped" % ADJECTIVES[TEAMS.values().find(team) + 1])

func _flag_carried(team, slot):
	var item = _flag_item(team)
	if item != null: item.lying = false
	var flag = _flag_base(team)
	if flag == null: return
	flag.carrier = game.player if slot == link.slot else remote_players.get(peer_of(slot))
	flag.state = flag.FlagState.CARRIED

func _flag_event(d):
	if d.kind == 1:
		# Touching your own flag is reported the same way; the server puts it back at once.
		if _score_row(d.id[0]).team == TEAMS[d.team]: return
		_flag_carried(TEAMS[d.team], d.id[0])
		game.hud.add_feed_message("%s took the %s flag" % [_score_row(d.id[0]).name, ADJECTIVES[d.team]])
	elif d.kind == 0:
		var mode = game.game_mode_manager.current_mode
		if is_instance_valid(mode) and mode.team_scores.has(TEAMS[d.team]): mode.team_scores[TEAMS[d.team]] += 1
		game.hud.add_feed_message("%s scored for the %s" % [_score_row(d.id[0]).name, TEAMS[d.team]])

# The bomb of demolition: whoever carries it holds the use button at a site to plant it, the Axis do the same to defuse it.
# The server times both, so all we send is the start and, if the button is let go, the end.

func _demolition():
	var mode = game.game_mode_manager.current_mode
	if loading_match or not is_instance_valid(mode) or mode.mode_id != "demolition" or not is_instance_valid(mode.site_b): return null
	return mode

func _bomb_lies(number, position):
	for old in ground_items.keys():
		if ground_items[old].has("bomb"): ground_items.erase(old)
	ground_items[number] = {"position": position, "type": Tables.BOMB_ITEM, "bomb": true}
	_bomb_carried(-1)
	_show_bomb(position)

func _show_bomb(position):
	if is_instance_valid(bomb_model): bomb_model.queue_free()
	bomb_model = null
	if position == null or _demolition() == null: return
	bomb_model = load("res://assets/objectives/original_bomb/tnt.glb").instance()
	preload("res://scripts/model_tools.gd").prepare_materials(bomb_model)
	bomb_model.scale = Vector3.ONE * 1.8
	game.add_child(bomb_model)
	bomb_model.global_transform.origin = position + Vector3(0, 0.1, 0)

func _bomb_carried(slot):
	var mode = _demolition()
	if mode == null: return
	mode.bomb_carrier_id = peer_of(slot) if slot >= 0 else 0
	mode.update_bomb_carrier(false)

func _bomb_event(index, d):
	var mode = _demolition()
	if mode == null: return
	if d.kind < 3: # these come from either site and are about the bomb itself
		_bomb_carried(-1 if d.kind == 1 else d.id[0])
		if d.kind == 2:
			_show_bomb(null)
			game.hud.add_feed_message("You have the bomb" if d.id[0] == link.slot else "%s has the bomb" % _score_row(d.id[0]).name)
		return
	if index > 1: return
	index = Objectives.place(online_map, index)
	var site = [mode.site_a, mode.site_b][index]
	if d.kind == 4:
		bomb_fuses[index] = d.value
		site.fuse_time_left = max(0.0, site.fuse_duration - d.value / TICKS)
		return
	bomb_counters[index] = d.state[0]
	if d.times[1] != null: bomb_fuses[index] = d.times[1]
	var who = d.id[0] if d.has("id") else -1
	_set_site(mode, index, d.state[1], who)
	var name = _score_row(who).name if who >= 0 else ""
	if d.state[1] == site.SiteState.ARMED and d.state[2] == 2:
		_bomb_carried(-1)
		bomb_fuses[index] = 0.0
		site.fuse_time_left = site.fuse_duration
		if is_instance_valid(game.audio_manager): game.audio_manager.play_ui("confirm")
		game.hud.add_feed_message("%s armed the bomb at site %s" % [name, site.site_id])
	elif d.state[1] == site.SiteState.DETONATED:
		if is_instance_valid(game.audio_manager): game.audio_manager.play_explosion(site.global_transform.origin)
		var effects = game.get_node_or_null("TracerManager")
		if is_instance_valid(effects): effects.add_explosion(site.global_transform.origin, true)
		game.hud.add_feed_message("Site %s was destroyed" % site.site_id)
	elif d.state[1] == site.SiteState.DEFUSED: game.hud.add_feed_message("The bomb at site %s was defused" % site.site_id)

func _set_site(mode, index, state, who):
	var site = [mode.site_a, mode.site_b][index]
	site.state = state
	site.plant_duration = BOMB_TICKS / TICKS
	site.defuse_duration = BOMB_TICKS / TICKS
	site.fuse_duration = BOMB_FUSE
	site.fuse_time_left = max(0.0, BOMB_FUSE - bomb_fuses[index] / TICKS)
	site.interaction_progress = 0.0
	var busy = state in [site.SiteState.PLANTING, site.SiteState.DEFUSING]
	site.active_actor = null if not busy or who < 0 else (game.player if who == link.slot else remote_players.get(peer_of(who)))
	site.bomb_mesh.visible = state in [site.SiteState.ARMED, site.SiteState.DEFUSING, site.SiteState.DEFUSED]
	site.beacon_light.visible = site.bomb_mesh.visible
	site.beacon_light.light_color = site.COLOR_DEFUSED if state == site.SiteState.DEFUSED else site.COLOR_ARMED
	if state in [site.SiteState.ARMED, site.SiteState.DEFUSING]: mode.bomb_planted_site = site.site_id
	if not bomb_work.empty() and bomb_work.site == index and (not busy or who != link.slot): bomb_work = {}

func _ask_site(index, state, progress, fuse):
	var w = Codec.writer().ranged(3, 0, 4).bits(bomb_counters[index], 3).ranged(state, 0, 5).ranged(1, 0, 2)
	for ticks in [progress, fuse]:
		w.flag(ticks != null)
		if ticks != null: w.real(ticks)
	link.reliable(Codec.SHARED, 0x21 + Objectives.number(online_map, index), w.flag(true).id([link.slot, 19]))

func _work_on_bomb():
	var mode = _demolition()
	if mode == null or not in_match: return
	var player = game.player
	var allied = get_local_team() == "Allies"
	var held = _alive() and Input.is_action_pressed("use"+game.player.keys) and not player.menu_open and not player.typing_input_active()
	var sites = [mode.site_a, mode.site_b]
	if not bomb_work.empty():
		var site = sites[bomb_work.site]
		var now = OS.get_ticks_msec()
		if held and _at_site(site):
			if site.active_actor == player: site.interaction_progress = min((now - bomb_work.asked) / 1000.0, site.plant_duration)
			elif now - bomb_work.asked > 2000: bomb_work = {} # the server did not agree
			return
		if site.active_actor == player: _ask_site(bomb_work.site, bomb_work.from, null, bomb_fuses[bomb_work.site] if not allied else null)
		bomb_work = {}
		return
	if not held or (allied and mode.bomb_carrier_id != peer_of(link.slot)): return
	for index in range(2):
		var site = sites[index]
		if not _at_site(site) or site.state != (site.SiteState.IDLE if allied else site.SiteState.ARMED): continue
		_ask_site(index, site.SiteState.PLANTING if allied else site.SiteState.DEFUSING, 0.0 if allied else BOMB_TICKS, null)
		bomb_work = {"site": index, "asked": OS.get_ticks_msec(), "from": site.state}
		return

func _at_site(site):
	var apart = game.player.global_transform.origin - site.global_transform.origin
	return Vector2(apart.x, apart.z).length() <= site.arm_radius and abs(apart.y) < 2.5

func _show_demolition(bomb):
	var mode = _demolition()
	if mode == null: return
	bomb_fuses = [0.0, 0.0]
	bomb_work = {}
	mode.bomb_planted_site = null
	var states = [0, 0]
	var who = bomb.id[0] if bomb.has("id") else -1
	match bomb.state:
		0: _bomb_lies(bomb.id[1], from_psp(bomb.position))
		1, 2: states[bomb.state - 1] = 2
		3: _bomb_carried(who)
		4, 5: states[bomb.state - 4] = 1
		6, 7: states[bomb.state - 6] = 3
	for number in range(2):
		var index = Objectives.place(online_map, number)
		bomb_counters[index] = bomb.planted[number]
		if bomb.has("time") and states[number] in [2, 3]: bomb_fuses[index] = bomb.time
		_set_site(mode, index, states[number], who)
	if bomb.state in [4, 5]: _bomb_carried(who)

static func _vector(place): return Vector3(place[0], place[1], place[2])

func _zone(index):
	var mode = game.game_mode_manager.current_mode
	if loading_match or not is_instance_valid(mode) or index >= mode.objectives.size() or not "point_id" in mode.objectives[index]: return null
	return mode.objectives[index]

func _zone_changed(index, d):
	var zone = _zone(index)
	if zone == null: return
	if d.kind == 0:
		zone.current_team = {1: "Allies", 2: "Axis"}.get(d.team, "Neutral")
		if d.team in [1, 2]: game.hud.add_feed_message("The %s hold %s" % [zone.current_team, "the line" if zone.point_id == "Line" else "point " + zone.point_id])
	elif d.kind == 2: zone.progress = abs(d.progress)
	elif d.kind == 3: zone.contested = d.flag
	zone._update_colors()

func _team_scored(d):
	var mode = game.game_mode_manager.current_mode
	if loading_match or not d.has("score") or not is_instance_valid(mode): return
	_set_team_score(mode, "Allies" if d.allied else "Axis", d.score)

func _set_team_score(mode, team, score):
	mode.team_scores[team] = score
	if "hold_times" in mode: mode.hold_times[team] = float(score)

func _show_objectives(d):
	var mode = game.game_mode_manager.current_mode
	if not is_instance_valid(mode): return
	if d.has("points"):
		for i in range(d.points.size()):
			var zone = _zone(Objectives.place(online_map, i))
			if zone == null: continue
			zone.current_team = {1: "Allies", 2: "Axis"}.get(d.points[i][1], "Neutral")
			zone.progress = abs(d.points[i][0] - 127) / 127.0
			zone._update_colors()
	if d.has("bomb"): _show_demolition(d.bomb)
	if d.has("scores"):
		var first = d.scores.size() - 2 # hold the line and battlelines send the target before the two teams
		if first == 1: mode.set_meta("psp_goal", int(d.scores[0]))
		_set_team_score(mode, "Allies", d.scores[first])
		_set_team_score(mode, "Axis", d.scores[first + 1])
	if d.has("flags"):
		for i in range(2):
			var team = ["Allies", "Axis"][i]
			var places = Objectives.PLACES.get(online_map, [])
			if d.flags[i].has("id") and places.size() == 2: _flag_lies(team, d.flags[i].id[1], from_psp(d.flags[i].position) if d.flags[i].has("position") else _vector(places[i]))
			elif d.flags[i].has("carrier"): _flag_carried(team, d.flags[i].carrier)
		mode.team_scores = {"Allies": d.tickets[0], "Axis": d.tickets[1]}
