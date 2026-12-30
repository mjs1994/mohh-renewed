extends Node

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const RemotePlayerScript = preload("res://scripts/network_remote_player.gd")
const PORT = 24567
const MAX_CLIENTS = 32
const UPDATE_INTERVAL = 0.05

var game
var dedicated=false
var transport_kind = "enet"

var max_players=32
var match_id=""
var participants={}
var scoring_started=false
var remote_players = {}
var remote_bots = {}
var launch_serial = 0 # one match start at a time: a later one makes an earlier one stop after its load
var states = {}
var last_state_time = {}
var last_shot_time = {}
var shot_deadlines = {}
var last_melee_time = {}
var server_ammo = {}
var server_inventory = {}
var server_ammo_weapon = {}
var server_reload_until = {}
var server_shell_reload = {}
var server_shell_clock = 0.0
var scores = {}
var server_respawn_at = {}
var server_health = {}
var presence_announced = {}
var next_drop_id = 1
var update_timer = 0.0
var active = false
var status = "Offline"
var host_port = PORT
var bot_fill_target = 0
var match_running = false
var rules_config = {}
var lobby_chat_history = []
var lobby_chat_cooldowns = {}
var session_generation = 0
var retired_bots = {}
var match_epoch = 0
var loading_match = false
var ready_peers = {}
var pending_ready = {}
var pending_deployments = {}
var snapshot_sequence = 0
var received_snapshot_sequence = -1
var received_bot_sequence = -1
var pending_bot_snapshot={}
var history = preload("res://scripts/network_history.gd").new()
var bot_history = preload("res://scripts/network_history.gd").new() # by bot_id: a guest sees bots as late as players
var peer_rtt = {}
var latency_probes = {}
var probe_timer = 0.0
var probe_nonce = 0
var late_join_peers = {}
var transfer
var films # the campaign films of a co-op room
var pending_weapon_drops = {}
var pending_drop_sequence = 0
var client_state_sequence = 0
var accepted_state_sequence = {}
var reconnect = preload("res://scripts/network_reconnect.gd").new()

func retire_bot(bot):
	for grenade in game.active_grenades.values():
		if is_instance_valid(grenade) and grenade.bot_owned and grenade.source_bot == bot:
			retired_bots[bot.bot_id] = bot
			bot.set_physics_process(false)
			bot.set_process(false)
			bot.visible = false
			bot.collision_layer = 0
			bot.collision_mask = 0
			return true
	return false

func cleanup_retired_bots():
	for id in retired_bots.keys():
		var in_flight = false
		for grenade in game.active_grenades.values():
			if is_instance_valid(grenade) and grenade.bot_owned and grenade.source_bot == retired_bots[id]:
				in_flight = true
				break
		if not in_flight:
			retired_bots[id].queue_free()
			retired_bots.erase(id)
			scores.erase(id)

signal connected_to_host()
signal connection_failed(reason)
signal server_disconnected()
signal peer_list_changed()
signal lobby_info_updated(match_name, map_id, mode_id)
signal match_launched(map_id, mode_id)
signal discovered_servers_updated()

const DISCOVERY_PORT = 24568
var internet # games over the internet (online.gd)
var prefer_online = false # a game created here is listed there
var discovery_beacon_peer = null
var discovery_listener_peer = null
var server_ping = preload("res://scripts/server_ping.gd").new()
var discovered_servers = {}
var beacon_timer = 0.0

func _create_network_peer():
	if ClassDB.class_exists("NetworkedMultiplayerENet"):
		return ClassDB.instance("NetworkedMultiplayerENet")
	return null

func _ready():
	dedicated=game.dedicated_server
	reconnect.path = game.saved("reconnect.cfg")
	pause_mode = Node.PAUSE_MODE_PROCESS
	transfer = preload("res://scripts/network_transfer.gd").new()
	transfer.net = self
	add_child(transfer)
	internet = preload("res://scripts/online.gd").new()
	internet.net = self
	add_child(internet)
	prefer_online = internet.configured()
	films = preload("res://scripts/shared_film.gd").new()
	films.name = "SharedFilm"
	films.net = self
	add_child(films)
	var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	if not dedicated: ensure_score(local_id)

func start_host(port = PORT):
	if preload("res://scripts/console_policy.gd").client_only() and game.seat < 0:
		status="Consoles join PC/LAN hosts; creating a game is unavailable."
		refresh_status()
		return false
	leave_session()
	var peer = _create_network_peer()
	if not peer:
		status = "Network not supported on this platform"
		refresh_status()
		return false
	var err = peer.create_server(int(port), max_players - (0 if dedicated else 1))
	if err != OK:
		status = "Host failed (%d)" % err
		return false
	multiplayer.set_network_peer(peer)
	transport_kind = "enet"
	host_port = int(port)
	if internet.configured() and (prefer_online or dedicated): internet.open(dedicated)
	active = true
	status = "Hosting port %d" % int(port)
	multiplayer.connect("network_peer_connected", self, "_on_peer_connected")
	multiplayer.connect("network_peer_disconnected", self, "_on_peer_disconnected")
	var id = multiplayer.get_network_unique_id()
	if not dedicated: states[id] = local_state()
	if is_instance_valid(game.hud):
		game.hud.update_scoreboard(scores, id)
	if not dedicated: ensure_score(id)
	reconcile_mode_teams(configured_mode_id())
	last_state_time[id] = OS.get_ticks_msec() / 1000.0
	refresh_status()
	return true

var joined_at = [] # address and port, for the other seats of a split screen
func join_host(address, port = PORT):
	joined_at = [address, port]
	leave_session()
	var visiting = str(address).begins_with("net:")
	if visiting:
		port = internet.enter(str(address).substr(4))
		address = "127.0.0.1"
	var peer = _create_network_peer()
	if not peer:
		status = "LAN/IP requires ENet support in this engine runtime."
		refresh_status()
		return false
	var err = peer.create_client(address.strip_edges(), int(port))
	if err != OK:
		status = "Join failed (%d)" % err
		refresh_status()
		return false
	multiplayer.set_network_peer(peer)
	transport_kind = "enet"
	active = true
	status = "Connecting over the internet..." if visiting else "Connecting to %s:%d" % [address, int(port)]
	multiplayer.connect("connected_to_server", self, "_on_connected")
	multiplayer.connect("connection_failed", self, "_on_connection_failed")
	multiplayer.connect("server_disconnected", self, "_on_server_disconnected")
	refresh_status()
	return true

func leave_session():
	server_ping.close()
	internet.close_host()
	internet.leave_visit()
	reconnect.reset()
	if is_instance_valid(game) and is_instance_valid(game.options_menu):
		game.options_menu.deployment=false
		game.options_menu.visible=false
		game.player.deployment_pending=false
	client_state_sequence = 0
	accepted_state_sequence.clear()
	pending_weapon_drops.clear()
	if is_instance_valid(transfer): transfer.reset()
	if is_instance_valid(films): films.clear()
	# Detach the dead transport before cleanup callbacks refresh scoreboards.
	active = false
	for item in [["network_peer_connected", "_on_peer_connected"], ["network_peer_disconnected", "_on_peer_disconnected"], ["connected_to_server", "_on_connected"], ["connection_failed", "_on_connection_failed"], ["server_disconnected", "_on_server_disconnected"]]:
		if multiplayer.is_connected(item[0], self, item[1]): multiplayer.disconnect(item[0], self, item[1])
	multiplayer.set_network_peer(null)
	transport_kind = "enet"
	match_epoch = 0
	history.clear()
	bot_history.clear()
	peer_rtt.clear()
	pings = {}
	latency_probes.clear()
	probe_timer = 0.0
	# The match being loaded is gone: its screen must not stay over the menu.
	if loading_match and is_instance_valid(game) and is_instance_valid(game.loading_screen):
		game.loading_screen.hide_loading()
		game.load_serial += 1
	loading_match = false
	ready_peers.clear()
	late_join_peers.clear()
	pending_ready.clear()
	pending_deployments.clear()
	snapshot_sequence = 0
	received_snapshot_sequence = -1
	received_bot_sequence = -1
	pending_bot_snapshot.clear()
	for bot in retired_bots.values():
		if is_instance_valid(bot):
			bot.queue_free()
	retired_bots.clear()
	session_generation += 1
	lobby_chat_history.clear()
	lobby_chat_cooldowns.clear()
	if is_instance_valid(game.lobby_menu): game.lobby_menu.chat_messages.clear()
	if is_instance_valid(game):
		for id in game.weapon_pickups.keys():
			game.remove_weapon_pickup(id)
		for id in game.active_grenades.keys():
			game.remove_grenade(id)
	match_running = false
	bot_fill_target = 0
	for bot in remote_bots.values():
		if is_instance_valid(bot):
			bot.queue_free()
	remote_bots.clear()
	if is_instance_valid(game) and is_instance_valid(game.bot_manager):
		game.bot_manager.clear_bots()
	for id in remote_players.keys():
		remove_remote_player(int(id))
	if discovery_beacon_peer:
		discovery_beacon_peer.close()
		discovery_beacon_peer = null
	remote_players.clear()
	states.clear()
	peer_formats.clear()
	host_reads_packed = false
	last_state_time.clear()
	last_shot_time.clear()
	shot_deadlines.clear()
	last_melee_time.clear()
	server_ammo.clear()
	server_inventory.clear()
	server_ammo_weapon.clear()
	server_reload_until.clear()
	server_shell_reload.clear()
	scores.clear()
	var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	if not dedicated: ensure_score(local_id)
	server_respawn_at.clear()
	server_health.clear()
	presence_announced.clear()
	last_communication.clear()
	status = "Offline"
	if is_instance_valid(game) and is_instance_valid(game.practice_bot):
		var show_bot = game.map_active and game.recovered_map.map_id == "2_285"
		game.practice_bot.visible = show_bot
		game.practice_bot.collision_layer = (1 | 4) if show_bot else 0
	refresh_status()

func local_state():
	if not is_instance_valid(game.player):
		return {}
	var id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 0
	return {"pack":pack_signature(),"can_host":not preload("res://scripts/console_policy.gd").client_only() and game.seat<0 and internet.outer==null,"position": game.player.global_transform.origin, "yaw": game.player.rotation.y, "pitch": game.player.pitch, "moving": game.player.velocity.length() > 0.5, "sprinting": game.player.is_sprinting, "aiming": game.player.aim_held, "crouched": game.player.crouched, "lean": game.player.lean_amount, "weapon": game.player.current_weapon, "uniform": game.player.uniform_index, "team": str(scores.get(id, {}).get("team", "DM")), "use": Input.is_action_pressed("use"+game.player.keys) and not game.player.menu_open and not game.player.typing_input_active() and game.player.health > 0}

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.network.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if is_instance_valid(transfer) and transfer.busy(): return
	server_shell_clock += delta
	poll_discovery()
	if discovery_listener_peer != null and server_ping.look(discovered_servers.values(), delta): emit_signal("discovered_servers_updated")
	if not active or not multiplayer.has_network_peer():
		return
	if multiplayer.is_network_server():
		server_ping.answer()
		probe_timer += delta
		if probe_timer >= 1.0:
			probe_timer = 0.0
			probe_nonce += 1
			_send_pings()
			for peer in multiplayer.get_network_connected_peers():
				latency_probes[int(peer)] = {"nonce":probe_nonce,"time":OS.get_ticks_msec()/1000.0}
				rpc_unreliable_id(peer,"receive_latency_probe",probe_nonce)
		beacon_timer += delta
		if beacon_timer >= 1.0:
			beacon_timer = 0.0
			_send_discovery_beacon()
		server_process_respawns()
		server_process_environment()
		var id = multiplayer.get_network_unique_id()
		if not dedicated: states[id] = local_state()
		update_timer += delta
		if update_timer >= UPDATE_INTERVAL:
			update_timer = 0.0
			var history_now = OS.get_ticks_msec()/1000.0
			for peer in states:
				if int(server_health.get(peer,100)) > 0: history.record(int(peer),states[peer],history_now)
			for bot in game.bot_manager.active_bots:
				if is_instance_valid(bot) and not bot.is_dead: bot_history.record(bot.bot_id,{"position":bot.global_transform.origin,"crouched":bot.actor.crouched},history_now)
			if multiplayer.get_network_connected_peers().size() > 0:
				snapshot_sequence += 1
				_send_snapshots()
	else:
		update_timer += delta
		if update_timer >= UPDATE_INTERVAL:
			update_timer = 0.0
			# 2 = NetworkedMultiplayerPeer.CONNECTION_CONNECTED
			if multiplayer.get_network_peer().get_connection_status() == 2:
				if not loading_match:
					client_state_sequence += 1
					var own = pack_players({1: local_state()}) if host_reads_packed else null
					if own != null: rpc_unreliable_id(1, "submit_packed_state", own[1][0], own[2][0], own[3][0], client_state_sequence, match_epoch)
					else: rpc_unreliable_id(1, "submit_state", local_state(),client_state_sequence,match_epoch)

func _on_peer_connected(id):
	if transfer.busy(): return
	if not multiplayer.is_network_server(): return
	if configured_mode_id()=="campaign" and multiplayer.get_network_connected_peers().size()>game.lobby_menu.CAMPAIGN_PLAYERS-(0 if dedicated else 1):
		var wire=multiplayer.network_peer
		if wire.has_method("disconnect_peer"): wire.disconnect_peer(id)
		return
	if match_running and not loading_match:
		late_join_peers[id] = true
		pending_deployments[int(id)]=true
	if is_instance_valid(game) and is_instance_valid(game.lobby_menu):
		var room = game.lobby_menu
		rpc_id(id, "receive_lobby_info", room.room_match_name, room.room_map_id, room.room_mode_id, room.host_fill_target, game.hardcore, game.normal_friendly_fire, room.host_rules)
		if match_running:
			rpc_id(id, "rpc_launch_match", room.room_map_id, room.room_mode_id, bot_fill_target, game.hardcore, game.normal_friendly_fire, match_epoch, rules_config, match_id)
	if not match_running:
		game.pickup_manager.sync_peer(id)
		rpc_id(id,"receive_lobby_chat_history",lobby_chat_history)
	var roster = states.duplicate(true)
	rpc_id(id, "receive_roster", roster)
	spawn_remote(id, {})
	states[id] = {}
	reconnect.prepare(self, id)
	ensure_score(id)
	rpc_id(id, "receive_reconnect_challenge", reconnect.challenge())
	reconcile_mode_teams(configured_mode_id())
	server_health[id] = 100
	
	# Assign authentic spawn point to joining peer
	var team = str(scores.get(id, {}).get("team", "DM"))
	var spawn_info = [game.player.spawn_position, game.player.spawn_yaw]
	if is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.current_mode):
		spawn_info = game.game_mode_manager.current_mode.get_spawn_point(team, id)
	elif is_instance_valid(game.recovered_map):
		if game.recovered_map.has_method("get_safe_spawn_point"):
			spawn_info = game.recovered_map.get_safe_spawn_point(team)
		else:
			var auth = game.recovered_map.get_authentic_spawns(team)
			if auth.size() > 0:
				spawn_info = auth[posmod(int(id), auth.size())]
	if not match_running: rpc_id(id, "receive_spawn_assignment", spawn_info[0], spawn_info[1])
	
	rpc("receive_scoreboard", scores)
	last_state_time[id] = OS.get_ticks_msec() / 1000.0
	var self_id = multiplayer.get_network_unique_id()
	if not dedicated and not roster.has(self_id):
		states[self_id] = local_state()
		roster[self_id] = states[self_id]
		rpc_id(id, "receive_roster", roster)
	broadcast_scores()
	emit_signal("peer_list_changed")
	reconcile_bot_fill()

func _on_peer_disconnected(id):
	reconnect.issued.erase(int(id))
	if transfer.busy():
		if int(id) == transfer.target_id: transfer.transport_lost()
		return
	accepted_state_sequence.erase(int(id))
	history.clear_peer(id)
	peer_rtt.erase(id)
	latency_probes.erase(id)
	ready_peers.erase(id)
	late_join_peers.erase(id)
	pending_ready.erase(id)
	if multiplayer.is_network_server():
		server_relay_presence(id, false)
	remove_remote_player(id)
	peer_formats.erase(id)
	states.erase(id)
	last_state_time.erase(id)
	last_shot_time.erase(id)
	shot_deadlines.erase(id)
	last_melee_time.erase(id)
	server_respawn_at.erase(id)
	server_ammo.erase(id)
	server_inventory.erase(id)
	server_ammo_weapon.erase(id)
	server_reload_until.erase(id)
	server_shell_reload.erase(id)
	if scores.has(id):
		scores[id].connected = false
	if multiplayer.is_network_server():
		rpc("remove_remote", id)
		broadcast_scores()
	refresh_status()
	emit_signal("peer_list_changed")
	reconcile_bot_fill()

func _on_connected():
	if transfer.busy():
		transfer.connected()
		return
	status = "Connected to host"
	rpc_id(1, "submit_player_name", get_callsign())
	rpc_id(1, "submit_update_format", pack_signature())
	if game.personal_stats!=null: rpc_id(1,"submit_profile_id",game.personal_stats.data.profile_id)
	refresh_status()
	emit_signal("connected_to_host")

func _on_connection_failed():
	if transfer.busy():
		transfer.transport_lost()
		return
	status = "Connection failed"
	emit_signal("connection_failed", "Connection failed")
	call_deferred("_finish_connection_failure",session_generation)

func _finish_connection_failure(generation):
	if generation == session_generation: leave_session()

func _on_server_disconnected():
	if transfer.busy():
		transfer.transport_lost()
		return
	active = false
	status = "Host disconnected"
	emit_signal("server_disconnected")
	call_deferred("_finish_host_loss",session_generation)

func _finish_host_loss(generation):
	if generation != session_generation: return
	leave_session()
	game.hud.close_chat()
	game.game_mode_manager.communication.close_wheel(false)
	game.game_mode_manager.results.reset()
	game.pause_menu.close_menu()
	game.options_menu.close_menu()
	game.main_menu.close_menu()
	game.set_map_active(false)
	game.lobby_menu.open_menu()
	game.lobby_menu._on_net_server_disc()
	status = "Host disconnected"
	refresh_status()

func _on_peer_connected_status():
	refresh_status()

func refresh_status():
	if is_instance_valid(game) and is_instance_valid(game.pause_menu):
		game.pause_menu.refresh()
	if is_instance_valid(game) and is_instance_valid(game.hud) and active:
		game.hud.update_scoreboard(scores, multiplayer.get_network_unique_id())

func ensure_score(id):
	var key = int(id)
	if dedicated and key==1: return
	if not scores.has(key):
		var default_name = "Practice Dummy" if key == 0 else (get_callsign() if key == 1 else "Player %d" % key)
		scores[key] = {
			"name": default_name,
			"score": 0,
			"kills": 0,
			"deaths": 0,
			"damage": 0,
			"headshots": 0,
			"team": "DM",
			"connected": true,
			"participant_id":"%d-%d-%d" % [OS.get_unix_time(),OS.get_ticks_usec(),key]
		}
	# Scoring (including an in-flight grenade after a disconnect) must never
	# change connection status. Only joining/proving identity does that.

func get_local_team():
	var id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	return str(scores.get(id, {}).get("team", "DM"))

func cycle_local_team(direction):
	if not active:
		return
	var teams = allowed_teams()
	if teams.size()<=1: return
	var next = posmod(teams.find(get_local_team()) + int(direction), teams.size())
	request_team_change(teams[next])

func request_team_change(team):
	if not active or not team in allowed_teams():
		return
	if multiplayer.is_network_server():
		server_set_team(multiplayer.get_network_unique_id(), team)
	else:
		rpc_id(1, "submit_team_change", str(team))

remote func submit_team_change(team):
	if multiplayer.is_network_server() and team in allowed_teams():
		server_set_team(multiplayer.get_rpc_sender_id(), team)

# Friends may share a side: a player takes a bot's place there, never a player's. A side holds half the match.
func side_has_room(peer_id, team):
	var humans = 0
	var there = 0
	for id in scores:
		var row = scores[id]
		if int(id) <= 0 or row.get("is_bot", false) or not row.get("connected", true): continue
		humans += 1
		if int(id) != int(peer_id) and str(row.get("team", "DM")) == team: there += 1
	var size = max(bot_fill_target, humans) if bot_fill_target > 0 else max_players
	return team == "DM" or there < int(ceil(size / 2.0))

func server_set_team(peer_id, team):
	if int(peer_id)<=0 or not team in allowed_teams(): return
	ensure_score(peer_id)
	if not side_has_room(peer_id, team): return
	_assign_team(peer_id,team)
	if int(peer_id) == (multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1):
		game.player.spectate_peer_id = 0
	broadcast_scores()
	reconcile_bot_fill()

func reconcile_bot_fill():
	if not active or not match_running or not multiplayer.is_network_server() or bot_fill_target <= 0:
		return
	var humans = [] if dedicated else [1]
	for peer in multiplayer.get_network_connected_peers():
		humans.append(int(peer))
	var teams = []
	var counts = {"Allies": 0, "Axis": 0}
	for peer in humans:
		ensure_score(peer)
		var team = str(scores[peer].team)
		if counts.has(team):
			counts[team] += 1
	for peer in humans:
		var team = str(scores[peer].team)
		if game.game_mode_manager.current_mode.team_based and not counts.has(team):
			team = "Allies" if counts.Allies <= counts.Axis else "Axis"
			scores[peer].team = team
			counts[team] += 1
			if states.has(peer):
				states[peer].team = team
		teams.append(team)
	# A console that takes over a bigger match keeps only as many bots as it may run.
	var fill = int(min(bot_fill_target, humans.size() + preload("res://scripts/performance_options.gd").max_bots()))
	game.bot_manager.reconcile_fill(fill, teams, game.game_mode_manager.current_mode.team_based)

func broadcast_scores():
	var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.update_scoreboard(scores, local_id)
	if active and multiplayer.is_network_server() and multiplayer.get_network_connected_peers().size() > 0:
		rpc("receive_scoreboard", scores)

func notify_death(peer_id):
	history.clear_peer(int(peer_id))
	if not multiplayer.is_network_server():
		return
	var delay = 12.0
	if is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.current_mode):
		if not game.game_mode_manager.current_mode.allow_respawn:
			return
		delay = game.game_mode_manager.current_mode.respawn_delay
	server_respawn_at[int(peer_id)] = OS.get_ticks_msec() / 1000.0 + delay

func reset_player_life(peer_id,position,yaw):
	var id = int(peer_id)
	server_health[id] = 100
	history.clear_peer(id)
	for ledger in [server_ammo,server_ammo_weapon,server_inventory,server_shell_reload,server_reload_until,server_respawn_at,last_shot_time,shot_deadlines]: ledger.erase(id)
	last_state_time[id] = OS.get_ticks_msec()/1000.0
	var state = states.get(id,{}).duplicate(true)
	state.position = position
	state.yaw = yaw
	state.pitch = 0.0
	state.moving = false
	state.sprinting = false
	state.aiming = false
	state.crouched = false
	state.lean = 0.0
	state.use = false
	states[id] = state

func server_process_respawns():
	var now = OS.get_ticks_msec() / 1000.0
	for peer_id in server_respawn_at.keys():
		if now < float(server_respawn_at[peer_id]):
			continue
		server_respawn_at.erase(peer_id)
		
		var team = str(scores.get(peer_id, {}).get("team", "DM"))
		var spawn_info = [game.player.spawn_position, game.player.spawn_yaw]
		if is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.current_mode):
			spawn_info = game.game_mode_manager.current_mode.get_spawn_point(team, peer_id)
		elif is_instance_valid(game.recovered_map):
			if game.recovered_map.has_method("get_safe_spawn_point"):
				spawn_info = game.recovered_map.get_safe_spawn_point(team)
			else:
				var auth = game.recovered_map.get_authentic_spawns(team)
				if auth.size() > 0:
					spawn_info = auth[posmod(int(peer_id), auth.size())]
				
		var position = spawn_info[0]
		var yaw = spawn_info[1]
		reset_player_life(peer_id,position,yaw)
		
		if int(peer_id) != multiplayer.get_network_unique_id() and remote_players.has(int(peer_id)):
			var remote = remote_players[int(peer_id)]
			remote.respawn_at(position, yaw)
			states[int(peer_id)] = {"position": position, "yaw": yaw, "pitch": 0.0, "moving": false, "sprinting": false, "aiming": false, "crouched": false, "lean": 0.0, "weapon": int(states.get(int(peer_id), {}).get("weapon", 0)), "uniform": int(states.get(int(peer_id), {}).get("uniform", 0)), "team": team}
		elif int(peer_id) == multiplayer.get_network_unique_id():
			game.player.apply_server_spawn(position, yaw)
			states[int(peer_id)] = local_state()
		else:
			continue
			
		rpc("receive_respawn", int(peer_id), position, yaw)
		rpc("receive_player_health_sync", int(peer_id), 100, false)

func server_process_environment():
	if not is_instance_valid(game) or not game.map_active or loading_match:
		return
	if not dedicated and active and multiplayer.has_network_peer() and multiplayer.is_network_server():
		var host_id = multiplayer.get_network_unique_id()
		if game.recovered_map.is_fatal_position(game.player.global_transform.origin):
			if game.player.health > 0:
				game.player.invulnerable_timer = 0.0
				game.player.take_hit(9999, null, "hazard")
			if int(server_health.get(host_id, 100)) > 0:
				server_health[host_id] = 0
				broadcast_suicide(host_id)
				if multiplayer.get_network_connected_peers().size() > 0:
					rpc("receive_player_health_sync", host_id, 0, true)
	for peer_id in remote_players.keys():
		if match_running and not ready_peers.has(int(peer_id)): continue
		var target = remote_players[peer_id]
		if not is_instance_valid(target):
			continue
		var position = states.get(peer_id, {}).get("position", target.global_transform.origin)
		if target.health <= 0 or not game.recovered_map.is_fatal_position(position):
			continue
		if target==game.player and game.game_mode_manager.current_mode_id=="tdm": game.player.applying_server_health=true
		target.take_hit(9999)
		if target==game.player and game.game_mode_manager.current_mode_id=="tdm": game.player.applying_server_health=false
		server_health[peer_id] = 0
		broadcast_suicide(int(peer_id))
		if active and multiplayer.has_network_peer() and multiplayer.get_network_connected_peers().size() > 0:
			rpc("receive_player_health_sync", int(peer_id), 0, true)
		if is_instance_valid(game.game_mode_manager):
			game.game_mode_manager.on_player_killed(0, int(peer_id), false)
		notify_death(int(peer_id))
		broadcast_scores()

puppet func receive_spawn_assignment(position, yaw):
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.apply_server_spawn(position, yaw)

puppet func receive_respawn(peer_id, position, yaw):
	if int(peer_id) == multiplayer.get_network_unique_id():
		game.player.apply_server_spawn(position, yaw)
	elif remote_players.has(int(peer_id)):
		remote_players[int(peer_id)].respawn_at(position, yaw)

puppet func receive_player_health_sync(peer_id, hp, is_dead):
	if int(peer_id) == multiplayer.get_network_unique_id():
		if is_instance_valid(game) and is_instance_valid(game.player):
			game.player.apply_authoritative_health(hp, is_dead)
	elif remote_players.has(int(peer_id)):
		var remote = remote_players[int(peer_id)]
		if is_dead and remote.health > 0:
			remote.take_hit(remote.health)
		remote.health = int(hp)

func request_remote_action(action, value = false):
	if not active:
		return
	if multiplayer.is_network_server():
		server_relay_action(multiplayer.get_network_unique_id(), str(action), value)
	else:
		rpc_id(1, "submit_remote_action", str(action), value)

func request_melee():
	if not active: return
	if multiplayer.is_network_server():
		states[multiplayer.get_network_unique_id()]=local_state()
		server_process_melee(multiplayer.get_network_unique_id())
	else:
		rpc_id(1,"submit_melee")

remote func submit_melee():
	if multiplayer.is_network_server(): server_process_melee(multiplayer.get_rpc_sender_id())

func server_process_melee(id):
	if transfer.busy() or pending_deployments.has(id): return false
	if match_running and not ready_peers.has(id): return false
	var state=states.get(id,{})
	if state.empty() or int(server_health.get(id,state.get("health",0)))<=0: return false
	var now=OS.get_ticks_msec()/1000.0
	if now-float(last_melee_time.get(id,-10.0))<0.65 or now<float(server_reload_until.get(id,0.0)): return false
	last_melee_time[id]=now
	server_relay_action(id,"melee",false)
	var shooter=game.player if id==multiplayer.get_network_unique_id() else remote_players.get(id)
	if not is_instance_valid(shooter): return false
	var view=Transform(Basis(Vector3.UP,float(state.get("yaw",0)))*Basis(Vector3.RIGHT,float(state.get("pitch",0))),state.position+Vector3(0,.62,0))
	var hit=game.melee_hit(view,shooter)
	if hit.empty(): return false
	var before=hit.collider.health
	game.set_kill_cause("melee")
	_server_apply_weapon_hit(id,state,view.origin,{},shooter,hit,1.8,-view.basis.z,true,game.melee_damage(shooter))
	game.set_kill_cause("")
	if hit.collider.health>=before: return false
	rpc("receive_melee_impact",id,hit.position)
	receive_melee_impact(id,hit.position)
	return true

remote func submit_remote_action(action, value):
	var id = multiplayer.get_rpc_sender_id()
	if str(action) in ["fire", "reload", "melee", "aim", "fidget"]:
		server_relay_action(id, str(action), value)

func server_relay_action(peer_id, action, value):
	if action in ["fire", "reload", "melee", "aim", "fidget"]:
		rpc("receive_remote_action", int(peer_id), action, value)
		if int(peer_id) != multiplayer.get_network_unique_id():
			apply_remote_action(int(peer_id), action, value)

puppet func receive_remote_action(peer_id, action, value):
	if int(peer_id) == multiplayer.get_network_unique_id():
		return
	apply_remote_action(int(peer_id), str(action), value)

func apply_remote_action(peer_id, action, value):
	if remote_bots.has(int(peer_id)):
		var bot = remote_bots[int(peer_id)]
		if action == "fire":
			bot.actor.play_state("fire")
		elif action == "reload":
			bot.actor.play_state("reload")
			game.audio_manager.play_reload(str(bot.actor.weapon.get("id", "")), false, bot.global_transform.origin, "start")
		return
	if not remote_players.has(int(peer_id)):
		return
	var actor = remote_players[int(peer_id)].actor
	if action == "aim":
		actor.aiming = bool(value)
		actor.play_state("idle")
	elif action == "fire":
		actor.play_state("fire")
	elif action == "reload":
		actor.play_state("reload")
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			var weapon_id = str(actor.weapon.get("id", ""))
			game.audio_manager.play_reload(weapon_id, false, remote_players[int(peer_id)].global_transform.origin, "start")
	elif action == "melee":
		actor.play_state("melee")
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.play_melee(remote_players[int(peer_id)].global_transform.origin)
	elif action == "fidget":
		actor.play_state("idle")

func spawn_remote(id, state):
	if remote_players.has(id):
		remote_players[id].apply_state(state, true)
		return
	var uniform_index = int(state.get("uniform", 0))
	var weapon_index = int(state.get("weapon", 0))
	var remote = KinematicBody.new()
	remote.set_script(RemotePlayerScript)
	remote.game = game
	remote_players[id] = remote
	call_deferred("emit_signal", "peer_list_changed") # the room lists them
	game.add_child(remote)
	remote.configure(id, game.player.uniforms[clamp(uniform_index, 0, game.player.uniforms.size()-1)], game.weapons[clamp(weapon_index, 0, game.weapons.size()-1)], state)

func remove_remote_player(id):
	if remote_players.has(id):
		remote_players[id].queue_free()
		remote_players.erase(id)

func receive_server_score_update(value):
	if not value is Dictionary:
		return
	scores = value.duplicate(true)
	if is_instance_valid(game.hud):
		game.hud.update_scoreboard(scores, multiplayer.get_network_unique_id())

remote func submit_state(state,sequence = -1,epoch = -1):
	if not multiplayer.is_network_server() or transfer.busy():
		return
	var id = multiplayer.get_rpc_sender_id()
	if match_running and not ready_peers.has(id): return
	if not valid_player_state(state):
		return
	if epoch >= 0 and int(epoch) != match_epoch: return
	if sequence >= 0:
		if int(sequence) <= int(accepted_state_sequence.get(id,-1)): return
		accepted_state_sequence[id] = int(sequence)
	var now = OS.get_ticks_msec() / 1000.0
	var previous = states.get(id, {})
	var position = state.position
	if previous.has("position"):
		var elapsed = max(0.01, now - float(last_state_time.get(id, now)))
		var max_dist = 7.5 * elapsed + 0.6
		if previous.position.distance_to(position) > max_dist:
			# Speed/teleport bound exceeded: reconcile client to last authoritative position
			rpc_id(id, "receive_position_reconciliation", previous.position)
			last_state_time[id] = now
			return
	state.position = Vector3(position.x, clamp(position.y, -30.0, 100.0), position.z)
	state.yaw = float(state.get("yaw", 0.0))
	state.pitch = clamp(float(state.get("pitch", 0.0)), -1.25, 1.25)
	state.lean = clamp(float(state.get("lean",0.0)),-1.0,1.0)
	state.use = state.get("use",false) == true
	state.weapon = clamp(int(state.get("weapon", 0)), 0, game.weapons.size()-1)
	state.uniform = clamp(int(state.get("uniform", 0)), 0, game.player.uniforms.size()-1)
	state.team = str(scores.get(id, {}).get("team", "DM"))
	states[id] = state
	last_state_time[id] = now
	if not remote_players.has(id):
		spawn_remote(id, state)
	else:
		remote_players[id].apply_state(state,true)

static func finite_number(value):
	return (typeof(value) == TYPE_REAL or typeof(value) == TYPE_INT) and not is_nan(float(value)) and not is_inf(float(value))

static func valid_vector(value):
	return typeof(value) == TYPE_VECTOR3 and finite_number(value.x) and finite_number(value.y) and finite_number(value.z)

static func valid_player_state(state):
	if not state is Dictionary or not valid_vector(state.get("position")): return false
	for field in ["yaw","pitch","lean"]:
		if not finite_number(state.get(field,0.0)): return false
	for field in ["weapon","uniform"]:
		if not finite_number(state.get(field,0)): return false
	if state.has("use") and typeof(state.use) != TYPE_BOOL: return false
	return true

func peer_holding_use(peer_id):
	if not active or not multiplayer.is_network_server() or loading_match: return false
	if match_running and not ready_peers.has(int(peer_id)): return false
	if int(server_health.get(int(peer_id),0)) <= 0: return false
	# Lost input packets must never keep an unattended hold interaction alive.
	if OS.get_ticks_msec()/1000.0-float(last_state_time.get(int(peer_id),0.0)) > 0.25: return false
	return bool(states.get(int(peer_id),{}).get("use",false))

# Round trip to the host in milliseconds, per player, for everybody's scoreboard; empty where all play on this one machine.
var pings = {}
func _send_pings():
	var now = {}
	var here = get_tree().get_nodes_in_group("split_screen")
	var others = multiplayer.get_network_connected_peers()
	if not others.empty() and (here.empty() or others.size() >= here[0].seats.size()):
		if not dedicated: now[1] = 0
		for peer in others: if peer_rtt.has(peer): now[int(peer)] = int(round(peer_rtt[peer] * 1000.0))
	pings = now
	if not others.empty(): rpc_unreliable("receive_pings", now)

puppet func receive_pings(value):
	if value is Dictionary: pings = value

puppet func receive_latency_probe(nonce):
	if active: rpc_unreliable_id(1,"submit_latency_echo",int(nonce))

remote func submit_latency_echo(nonce):
	if not multiplayer.is_network_server(): return
	var peer = multiplayer.get_rpc_sender_id()
	var probe = latency_probes.get(peer,{})
	if probe.empty() or int(probe.nonce) != int(nonce): return
	latency_probes.erase(peer)
	var measured = clamp(OS.get_ticks_msec()/1000.0-float(probe.time),0.0,2.0)
	peer_rtt[peer] = lerp(float(peer_rtt.get(peer,measured)),measured,0.25)

puppet func receive_position_reconciliation(position):
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.receive_position_reconciliation(position)

remote func receive_roster(roster):
	if multiplayer.is_network_server() or multiplayer.get_rpc_sender_id() != 1 or not roster is Dictionary:
		return
	for key in roster.keys():
		var id = int(key)
		if id != multiplayer.get_network_unique_id():
			spawn_remote(id, roster[key])

# Soldier updates arrive 20 times a second for up to 32 soldiers. As dictionaries every field name travels with every soldier, and
# unpacking them was one of the largest costs of a Vita client. The packed form is a few number arrays; it is only sent to players
# whose game announced the same signature, so older builds keep getting dictionaries.
const PACK_VERSION = 1
const PACK_TEAMS = ["DM", "Allies", "Axis"]
const PACK_PHASES = ["", "windup", "throw", "recover"]
var _pack_clips = []
var _pack_clip_index = {}
var _pack_signature = 0
# New soldiers per update on a console: each one is a model to build, and a full squad at once is a long freeze.
var replica_spawn_limit = 1 if OS.get_name() in ["Vita", "PSVita", "Switch"] or OS.get_environment("MOHH_FORCE_VITA_MODELS") == "1" else 64
var held_bots = {}
var peer_formats = {}
var host_reads_packed = false # a host that sends packed updates also reads them

func pack_signature():
	if _pack_signature == 0:
		_pack_clips = get_node("/root/AssetLibrary").character_index.keys()
		_pack_clips.sort()
		_pack_clips.push_front("")
		for i in range(_pack_clips.size()): _pack_clip_index[_pack_clips[i]] = i
		_pack_signature = PACK_VERSION * 10000 + _pack_clips.size()
	return _pack_signature

# Sent on connecting, so the first updates are packed too; the player's own state repeats it, which survives a change of host.
remote func submit_update_format(signature):
	if multiplayer.is_network_server(): peer_formats[multiplayer.get_rpc_sender_id()] = int(signature)

func _peer_reads_packed(peer):
	return int(peer_formats.get(peer, 0)) == pack_signature() or int(states.get(peer, {}).get("pack", 0)) == pack_signature()

func _send_snapshots():
	var bots = game.bot_manager.get_network_snapshot() if is_instance_valid(game.bot_manager) else null
	var packed = []
	var plain = []
	for peer in multiplayer.get_network_connected_peers():
		if _peer_reads_packed(peer): packed.append(peer)
		else: plain.append(peer)
	if not packed.empty():
		var people = pack_players(states)
		var squad = pack_bots(bots) if bots != null else []
		if people == null or squad == null: plain += packed
		else:
			for peer in packed:
				rpc_unreliable_id(peer, "receive_packed_players", people[0], people[1], people[2], people[3], snapshot_sequence, match_epoch)
				if bots != null: rpc_unreliable_id(peer, "receive_packed_bots", squad[0], squad[1], squad[2], squad[3], snapshot_sequence, match_epoch)
	if plain.empty(): return
	var chunks = bot_snapshot_chunks(bots) if bots != null else []
	for peer in plain:
		rpc_unreliable_id(peer, "receive_snapshot", states, snapshot_sequence, match_epoch)
		if chunks.size() == 1: rpc_unreliable_id(peer, "receive_bot_snapshot", bots, snapshot_sequence, match_epoch)
		else:
			for index in range(chunks.size()): rpc_unreliable_id(peer, "receive_bot_snapshot_part", chunks[index], snapshot_sequence, match_epoch, index, chunks.size())

# Both return null when something does not fit, and the dictionaries are sent instead.
func pack_players(source):
	var ids = PoolIntArray()
	var positions = PoolVector3Array()
	var angles = PoolVector3Array()
	var bits = PoolIntArray()
	for id in source:
		var state = source[id]
		if not state.has("position"): continue
		var team = PACK_TEAMS.find(str(state.get("team", "DM")))
		var gun = int(state.get("weapon", 0))
		var look = int(state.get("uniform", 0))
		if team < 0 or gun < 0 or gun > 63 or look < 0 or look > 63: return null
		ids.append(int(id))
		positions.append(state.position)
		angles.append(Vector3(float(state.get("yaw", 0.0)), float(state.get("pitch", 0.0)), float(state.get("lean", 0.0))))
		bits.append(gun | (look << 6) | (team << 12) | (int(bool(state.get("moving", false))) << 14) | (int(bool(state.get("sprinting", false))) << 15)
			| (int(bool(state.get("aiming", false))) << 16) | (int(bool(state.get("crouched", false))) << 17) | (int(bool(state.get("use", false))) << 18) | (int(bool(state.get("can_host", true))) << 19))
	return [ids, positions, angles, bits]

func pack_bots(source):
	pack_signature()
	var ids = PoolIntArray()
	var positions = PoolVector3Array()
	var yaws = PoolRealArray()
	var bits = PoolIntArray()
	for id in source:
		var state = source[id]
		var team = PACK_TEAMS.find(str(state.team))
		var phase = PACK_PHASES.find(str(state.get("grenade_phase", "")))
		var clip = int(_pack_clip_index.get(str(state.get("run_clip", "")), -1))
		var gun = int(state.weapon)
		var held = int(state.get("visual_weapon", gun))
		var look = int(state.uniform)
		if id < 0 or id > 65535 or team < 0 or phase < 0 or clip < 0 or clip > 1023 or gun < 0 or gun > 63 or held < 0 or held > 63 or look < 0 or look > 63: return null
		ids.append(int(id) | (clip << 16) | (phase << 26))
		positions.append(state.position)
		yaws.append(float(state.yaw))
		bits.append(gun | (held << 6) | (look << 12) | (team << 18) | (int(clamp(int(state.health), 0, 255)) << 20)
			| (int(bool(state.moving)) << 28) | (int(bool(state.aiming)) << 29) | (int(bool(state.crouched)) << 30))
	return [ids, positions, yaws, bits]

func unpack_bots(ids, positions, yaws, bits):
	pack_signature()
	var snapshot = {}
	for i in range(ids.size()):
		var word = ids[i]
		var flags = bits[i]
		snapshot[word & 0xffff] = {"position": positions[i], "yaw": yaws[i], "weapon": flags & 63, "visual_weapon": (flags >> 6) & 63,
			"grenade_phase": PACK_PHASES[(word >> 26) & 3], "uniform": (flags >> 12) & 63, "team": PACK_TEAMS[min(2, (flags >> 18) & 3)],
			"moving": (flags & 0x10000000) != 0, "aiming": (flags & 0x20000000) != 0, "crouched": (flags & 0x40000000) != 0,
			"health": (flags >> 20) & 255, "run_clip": _pack_clips[min(_pack_clips.size() - 1, (word >> 16) & 1023)]}
	return snapshot

static func _unpack_player(state, position, turn, flags):
	state.position = position
	state.yaw = turn.x
	state.pitch = turn.y
	state.lean = turn.z
	state.weapon = flags & 63
	state.uniform = (flags >> 6) & 63
	state.team = PACK_TEAMS[min(2, (flags >> 12) & 3)]
	state.moving = (flags & 0x4000) != 0
	state.sprinting = (flags & 0x8000) != 0
	state.aiming = (flags & 0x10000) != 0
	state.crouched = (flags & 0x20000) != 0
	state.use = (flags & 0x40000) != 0
	state.can_host = (flags & 0x80000) != 0

# Same checks as the dictionary form: it becomes one here and goes through submit_state.
remote func submit_packed_state(position, turn, flags, sequence, epoch):
	if not multiplayer.is_network_server() or typeof(position) != TYPE_VECTOR3 or typeof(turn) != TYPE_VECTOR3 or typeof(flags) != TYPE_INT or typeof(sequence) != TYPE_INT or typeof(epoch) != TYPE_INT: return
	var state = {"pack": pack_signature()}
	_unpack_player(state, position, turn, flags)
	submit_state(state, sequence, epoch)

puppet func receive_packed_players(ids, positions, angles, bits, sequence, epoch):
	if not ids is PoolIntArray or not positions is PoolVector3Array or not angles is PoolVector3Array or not bits is PoolIntArray: return
	var count = ids.size()
	if positions.size() != count or angles.size() != count or bits.size() != count: return
	if loading_match or epoch != match_epoch or sequence <= received_snapshot_sequence: return
	received_snapshot_sequence = sequence
	host_reads_packed = true
	var own_id = multiplayer.get_network_unique_id()
	for i in range(count):
		var id = ids[i]
		if id == own_id: continue
		var turn = angles[i]
		if not states.has(id): states[id] = {}
		var state = states[id]
		_unpack_player(state, positions[i], turn, bits[i])
		var remote = remote_players.get(id)
		if remote == null: spawn_remote(id, state)
		else: remote.apply_values(state.position, turn.x, turn.y, turn.z, state.moving, state.sprinting, state.aiming, state.crouched, state.uniform, state.weapon, state.team, "", "", false)

puppet func receive_packed_bots(ids, positions, yaws, bits, sequence, epoch):
	if not ids is PoolIntArray or not positions is PoolVector3Array or not yaws is PoolRealArray or not bits is PoolIntArray: return
	var count = ids.size()
	if positions.size() != count or yaws.size() != count or bits.size() != count: return
	if multiplayer.is_network_server() or epoch != match_epoch: return
	if loading_match:
		held_bots = {"epoch": epoch, "packed": [ids, positions, yaws, bits]}
		return
	if sequence <= received_bot_sequence: return
	pack_signature()
	received_bot_sequence = sequence
	var known = 0
	var newcomers = false
	for i in range(count):
		var word = ids[i]
		var bot = remote_bots.get(word & 0xffff)
		if bot == null:
			newcomers = true
			continue
		known += 1
		var flags = bits[i]
		var hp = (flags >> 20) & 255
		if hp != bot.health: _set_replica_health(bot, hp, positions[i], yaws[i])
		bot.apply_values(positions[i], yaws[i], 0.0, 0.0, (flags & 0x10000000) != 0, false, (flags & 0x20000000) != 0, (flags & 0x40000000) != 0,
			(flags >> 12) & 63, (flags >> 6) & 63, PACK_TEAMS[min(2, (flags >> 18) & 3)], _pack_clips[min(_pack_clips.size() - 1, (word >> 16) & 1023)], PACK_PHASES[(word >> 26) & 3], false)
	if newcomers or known != remote_bots.size(): _change_bot_roster(unpack_bots(ids, positions, yaws, bits))

# Each update is a complete roster, so dropped packets cannot strand actors.
func _change_bot_roster(snapshot):
	for id in remote_bots.keys():
		if not snapshot.has(id):
			remote_bots[id].queue_free()
			remote_bots.erase(id)
	var room = replica_spawn_limit
	for id in snapshot:
		if remote_bots.has(id): continue
		if room <= 0: return
		room -= 1
		_spawn_bot_replica(id, snapshot[id])

func _spawn_bot_replica(id, state):
	var bot = KinematicBody.new()
	bot.set_script(RemotePlayerScript)
	bot.game = game
	bot.bot_replica = true
	game.add_child(bot)
	bot.configure(int(id), game.player.uniforms[int(state.uniform)], game.weapons[int(state.weapon)], state)
	remote_bots[id] = bot
	var hp = int(state.health)
	if hp != bot.health: _set_replica_health(bot, hp, state.position, state.yaw)

func _set_replica_health(bot, hp, position, yaw):
	if hp > 0 and bot.health <= 0: bot.respawn_at(position, yaw)
	elif hp <= 0 and bot.health > 0: bot.take_hit(bot.health)
	bot.health = hp

# A client never runs the bot setup that loads these behind the loading screen. It used to read the animation files, gun sounds and
# soldier models one by one in the middle of the fight instead.
func prepare_client_match():
	get_node("/root/AssetLibrary").prewarm_character_clips()
	yield(get_tree(), "idle_frame")
	var manager = game.bot_manager
	manager._hold_player_weapon_scenes()
	var snapshot = {}
	if active and int(held_bots.get("epoch", -1)) == match_epoch:
		var raw = held_bots.get("packed")
		snapshot = held_bots.bots if raw == null else unpack_bots(raw[0], raw[1], raw[2], raw[3])
	held_bots = {}
	var guns = manager._player_loadout_ids()
	if snapshot.empty():
		for table in [manager.ALLIES_LOADOUTS, manager.AXIS_LOADOUTS]:
			for spec in table: guns.append(str(spec.weapon))
	else:
		for state in snapshot.values(): guns.append(str(game.weapons[int(state.weapon)].id))
	for state in states.values(): guns.append(str(game.weapons[int(clamp(int(state.get("weapon", 0)), 0, game.weapons.size() - 1))].id))
	game.audio_manager.prewarm_combat_audio(guns)
	yield(get_tree(), "idle_frame")
	var dropped = manager.prepare_dropped_guns(true)
	if dropped is GDScriptFunctionState: yield(dropped, "completed")
	for id in snapshot:
		if not active or not is_instance_valid(game): return
		if remote_bots.has(id): continue
		_spawn_bot_replica(id, snapshot[id])
		yield(get_tree(), "idle_frame")

puppet func receive_snapshot(snapshot, sequence = -1, epoch = -1):
	if not snapshot is Dictionary:
		return
	if loading_match or (epoch >= 0 and epoch != match_epoch): return
	if sequence >= 0:
		if sequence <= received_snapshot_sequence: return
		received_snapshot_sequence = sequence
	for key in snapshot.keys():
		var id = int(key)
		if id == multiplayer.get_network_unique_id():
			continue
		states[id] = snapshot[key]
		if not remote_players.has(id):
			spawn_remote(id, snapshot[key])
		else:
			remote_players[id].apply_state(snapshot[key])

puppet func remove_remote(id):
	remove_remote_player(int(id))

static func bot_snapshot_chunks(snapshot):
	# Reserve room for RPC headers and keep large snapshots below ENet MTU.
	var chunks=[]
	var chunk={}
	for id in snapshot:
		chunk[id]=snapshot[id]
		if var2bytes(chunk).size()>900 and chunk.size()>1:
			chunk.erase(id)
			chunks.append(chunk)
			chunk={id:snapshot[id]}
	if not chunk.empty() or chunks.empty(): chunks.append(chunk)
	return chunks

puppet func receive_bot_snapshot_part(snapshot,sequence,epoch,index,total):
	if multiplayer.is_network_server() or epoch!=match_epoch or not snapshot is Dictionary: return
	if total<1 or total>32 or index<0 or index>=total or sequence<=received_bot_sequence: return
	if not pending_bot_snapshot.empty() and epoch==int(pending_bot_snapshot.epoch) and sequence<int(pending_bot_snapshot.sequence): return
	if pending_bot_snapshot.empty() or sequence>int(pending_bot_snapshot.sequence) or epoch!=int(pending_bot_snapshot.epoch):
		pending_bot_snapshot={"sequence":sequence,"epoch":epoch,"total":total,"parts":{}}
	if total!=int(pending_bot_snapshot.total): return
	pending_bot_snapshot.parts[index]=snapshot
	if pending_bot_snapshot.parts.size()==total:
		var complete={}
		for part in pending_bot_snapshot.parts.values():
			for id in part: complete[id]=part[id]
		pending_bot_snapshot.clear()
		receive_bot_snapshot(complete,sequence,epoch)

puppet func receive_bot_snapshot(snapshot,sequence = -1,epoch = -1):
	if not snapshot is Dictionary or multiplayer.is_network_server():
		return
	if epoch >= 0 and epoch != match_epoch: return
	if loading_match:
		held_bots = {"epoch": match_epoch, "bots": snapshot}
		return
	if sequence >= 0:
		if sequence <= received_bot_sequence: return
		received_bot_sequence = sequence
	_change_bot_roster(snapshot)
	for id in snapshot.keys():
		if not remote_bots.has(id): continue
		var state = snapshot[id]
		var bot = remote_bots[id]
		var hp = int(state.health)
		if hp != bot.health: _set_replica_health(bot, hp, state.position, state.yaw)
		bot.apply_state(state)

func server_bot_hit(bot, target, damage, hit_position):
	var pending_id=1 if target==game.player else (target.get_network_peer_id() if target.has_method("get_network_peer_id") else -1)
	if pending_deployments.has(pending_id): return false
	if not active or not multiplayer.is_network_server():
		return false
	var victim = 1 if target == game.player else (target.get_network_peer_id() if target.has_method("get_network_peer_id") else 0)
	if victim == 0 or target.health <= 0:
		return false
	var mode = game.game_mode_manager.current_mode
	if is_instance_valid(mode) and mode.team_based and not game.friendly_fire:
		if str(scores.get(victim, {}).get("team", "DM")) == bot.team:
			return false
	damage = game.weapon_hit_damage(str(game.weapons[bot.weapon_index].id),bot.actor.get_muzzle_position().distance_to(hit_position),damage,preload("res://scripts/hit_region.gd").damage_scale(target, hit_position))
	var old_hp = target.health
	if not target.take_hit(damage, bot):
		return false
	var lethal = target.health <= 0
	server_health[victim] = target.health
	if game.game_mode_manager.current_mode_id == "campaign" and target != game.player: game.game_mode_manager.current_mode.note_wound(victim)
	if lethal and target != game.player:
		game.voices.fell(target, bot)
		ensure_score(victim)
		if game.game_mode_manager.current_mode_id in ["dm","tdm"]:
			game.game_mode_manager.on_player_killed(bot.bot_id, victim, false)
		else:
			scores[bot.bot_id].kills = int(scores[bot.bot_id].get("kills", 0)) + 1
			scores[victim].deaths = int(scores[victim].get("deaths", 0)) + 1
			scores[bot.bot_id].score = int(scores[bot.bot_id].get("score", 0)) + 100
		notify_death(victim)
		spawn_weapon_drop(victim, int(states.get(victim, {}).get("weapon", 0)), target.global_transform.origin)
		rpc("receive_kill_feed", bot.bot_name, str(scores[victim].name), false, _is_teamkill(bot.bot_id,victim))
	rpc("receive_player_health_sync", victim, target.health, lethal)
	rpc("receive_combat_feedback", bot.bot_id, victim, old_hp - target.health, lethal, false, bot.global_transform.origin, hit_position, true)
	broadcast_scores()
	return true

func server_bot_shot(bot, start, finish, normal = Vector3.UP, surface = "none"):
	if not active or not multiplayer.is_network_server():
		return
	rpc("receive_bot_shot", bot.bot_id, bot.weapon_index, start, finish, normal, surface)

puppet func receive_bot_shot(id, weapon_index, start, finish, normal = Vector3.UP, surface = "none"):
	if remote_bots.has(int(id)):
		if is_instance_valid(game.hud): game.hud.marks.note_firing(remote_bots[int(id)])
		remote_bots[int(id)].actor.play_state("fire")
	var tracer = game.get_node_or_null("TracerManager")
	if is_instance_valid(tracer):
		var effect_weapon = game.weapons[weapon_index].id if weapon_index >= 0 and weapon_index < game.weapons.size() else ""
		tracer.add_tracer(start, finish, effect_weapon)
		if preload("res://scripts/weapon_ballistics.gd").explosive(effect_weapon) and surface != "none":
			tracer.add_explosion(finish + normal*0.08,true)
		elif surface == "flesh":
			tracer.add_flesh_impact(finish, normal)
		elif surface != "none":
			tracer.add_impact(finish, normal, surface, finish - start)
			game.audio_manager.play_bullet_impact(surface, finish)
	if weapon_index >= 0 and weapon_index < game.weapons.size():
		game.audio_manager.play_weapon_fire(game.weapons[weapon_index].id, start, false, false, false, "bot_%s" % id)

func request_fire(start, direction, weapon_index):
	if not active:
		return
	var packet = {"start": start, "direction": direction.normalized(), "weapon": int(weapon_index)}
	if multiplayer.is_network_server():
		server_process_fire(multiplayer.get_network_unique_id(), packet)
	else:
		rpc_id(1, "submit_fire", packet)

remote func submit_fire(packet):
	if not multiplayer.is_network_server() or not packet is Dictionary:
		return
	server_process_fire(multiplayer.get_rpc_sender_id(), packet)

func server_process_fire(id, packet):
	if transfer.busy(): return
	if loading_match or (match_running and id != 1 and not ready_peers.has(id)): return
	if int(server_health.get(id,100)) <= 0: return
	var now = OS.get_ticks_msec() / 1000.0
	var state = states.get(id, {})
	if id == multiplayer.get_network_unique_id():
		state = local_state()
		states[id] = state
	if state.empty():
		return
	var weapon_index = int(packet.get("weapon", -1))
	if weapon_index < 0 or weapon_index >= game.weapons.size():
		return
	if weapon_index != int(state.get("weapon", 0)):
		state.weapon = weapon_index
		states[id] = state
	var weapon_id = game.weapons[weapon_index].id
	var standing = preload("res://scripts/weapon_ballistics.gd").standing(weapon_id)
	if standing and (game.game_mode_manager.current_mode_id != "campaign" or not game.game_mode_manager.current_mode.mans(id, weapon_id)): return
	var balance = game.player.weapon_balance.get(weapon_id, {})
	var cooldown = 1.0 / max(0.1, float(balance.get("fire_rate", 4.0)))
	# A 15 Hz client quantises shots by up to 66.7 ms. Preserve cadence using
	# a bounded schedule rather than rejecting each legitimate shorter gap.
	# The deadline advances by a full cooldown, so this grants no sustained
	# faster fire rate even when several RPCs arrive in the same frame.
	var schedule=shot_deadlines.get(id,{})
	var due=float(schedule.get("due",now)) if schedule.get("weapon","")==weapon_id else now
	var grace=1.0/15.0
	if now+grace+0.00001<due:
		return
	shot_deadlines[id]={"weapon":weapon_id,"due":max(due,now-grace)+cooldown}
	last_shot_time[id] = now
	var origin = state.position + Vector3(0, 0.62, 0)
	var start = packet.get("start", origin)
	if not valid_vector(start) or not valid_vector(packet.get("direction")) or packet.direction.length_squared() < 0.0001: return
	if origin.distance_to(start) > 1.5:
		start = origin
	var direction = packet.get("direction", Vector3.FORWARD).normalized()
	var expected = Basis(Vector3.UP, float(state.get("yaw", 0.0))).xform(Vector3(0, sin(float(state.get("pitch", 0.0))), -cos(float(state.get("pitch", 0.0))))).normalized()
	if expected.dot(direction) < 0.65:
		return
	var ammo = ammunition_for(id, weapon_id)
	if ammo.empty():
		var capacity = int(balance.get("magazine_size", game.player.magazine_capacity(weapon_id)))
		ammo = {"loaded": capacity, "reserve": int(balance.get("reserve_ammo", capacity * 4))}
	if standing: ammo.loaded = 999
	if int(ammo.loaded) <= 0:
		server_ammo[id] = ammo
		return
	if not standing and now < float(server_reload_until.get(id, 0.0)):
		return
	server_shell_reload.erase(id)
	ammo.loaded -= 1
	server_ammo[id] = ammo
	server_relay_action(id, "fire", false)
	if game.game_mode_manager.current_mode_id == "campaign": game.game_mode_manager.current_mode.note_shot(id)
	var shooter = game.player if id == multiplayer.get_network_unique_id() else remote_players.get(id)
	if is_instance_valid(game.hud): game.hud.marks.note_firing(shooter)
	var excluded = [shooter] if shooter else []
	var count = int(balance.get("pellets", 1))
	var spread = float(balance.get("spread_ads" if state.get("aiming", false) else "spread_hip", 0.085)) if count > 1 else 0.0
	var rays = preload("res://scripts/weapon_ballistics.gd").pellet_directions(direction, count, spread, randi())
	for index in range(rays.size()):
		_server_resolve_pellet(id, state, start, rays[index], balance, shooter, excluded, index == 0)

func _server_resolve_pellet(id, state, start, direction, balance, shooter, excluded, first_pellet):
	var distance = preload("res://scripts/weapon_ballistics.gd").reach(game.weapons[int(state.weapon)].id)
	var launcher = preload("res://scripts/weapon_ballistics.gd").explosive(game.weapons[int(state.weapon)].id)
	var cast = game.get_world().direct_space_state.intersect_ray(start,start+direction*distance,excluded,6) if launcher else server_compensated_cast(id,start,direction,distance,excluded)
	var impact_position = cast.position if cast else start + direction * distance
	var impact_normal = cast.normal if cast else Vector3.UP
	var impact_surface = preload("res://scripts/impact_surface.gd").from_hit(cast)
	var muzzle = start
	if shooter == game.player and is_instance_valid(game.player.weapon_model):
		muzzle = game.player.weapon_model.get_muzzle_position()
	elif shooter and is_instance_valid(shooter.actor):
		muzzle = shooter.actor.get_muzzle_position()
	if muzzle == Vector3.ZERO:
		muzzle = start
	var tracer_manager = game.get_node_or_null("TracerManager")
	var effect_weapon = game.weapons[int(state.weapon)].id
	if is_instance_valid(tracer_manager):
		tracer_manager.add_tracer(muzzle, impact_position, effect_weapon)
		if cast and launcher:
			tracer_manager.add_explosion(impact_position + impact_normal*0.08,true)
	if cast and not cast.collider.has_method("take_hit"):
		if is_instance_valid(tracer_manager) and not launcher:
			tracer_manager.add_impact(impact_position, impact_normal, impact_surface, direction)
		if is_instance_valid(game.audio_manager):
			game.audio_manager.play_bullet_impact(impact_surface, impact_position)
	rpc("receive_shot_effect", id, muzzle, impact_position, impact_normal, not cast.empty() and not cast.collider.has_method("take_hit"), first_pellet, impact_surface, effect_weapon)

	if launcher and cast:
		for blast in game.rocket_blast_targets(impact_position + impact_normal * 0.08, float(balance.get("damage", 200)), cast.collider, float(balance.get("blast", game.ROCKET_BLAST_RADIUS))):
			var blast_balance = balance.duplicate()
			blast_balance.damage = blast.damage
			_server_apply_weapon_hit(id, state, start, blast_balance, shooter, {"collider":blast.target,"position":blast.position,"headshot":false}, distance, direction, true)
	else:
		_server_apply_weapon_hit(id, state, start, balance, shooter, cast, distance, direction)

func _server_apply_weapon_hit(id, state, start, balance, shooter, cast, distance, direction, explosive = false, raw_damage_override = -1.0):
	if cast and cast.collider and cast.collider.has_method("take_hit"):
		var pending_id=1 if cast.collider==game.player else (cast.collider.get_network_peer_id() if cast.collider.has_method("get_network_peer_id") else -1)
		if pending_deployments.has(pending_id): return
		var mode = game.game_mode_manager.current_mode
		var target_team = str(cast.collider.team) if "team" in cast.collider else str(scores.get(1,{}).get("team","DM"))
		if cast.collider.has_method("get_network_peer_id"): target_team = str(scores.get(cast.collider.get_network_peer_id(),{}).get("team",target_team))
		var shooter_team = str(scores.get(id,{}).get("team","DM"))
		if cast.collider != shooter and mode.team_based and not game.friendly_fire and shooter_team in ["Allies","Axis"] and target_team == shooter_team: return
		var region = 1.0 if explosive or not cast.collider is KinematicBody else float(cast.get("damage_scale", preload("res://scripts/hit_region.gd").damage_scale(cast.collider, cast.position)))
		var damage = game.scale_combat_damage(raw_damage_override) if raw_damage_override>=0 else game.weapon_hit_damage(str(game.weapons[int(state.weapon)].id),start.distance_to(cast.position),float(balance.get("damage",34)),region)
		if "bot_id" in cast.collider:
			var bot = cast.collider
			var bot_headshot = not explosive and bool(cast.get("headshot",preload("res://scripts/hit_region.gd").is_headshot(bot, cast.position)))
			var old_hp = bot.health
			if bot.take_hit(damage, shooter):
				var applied = old_hp - bot.health
				var lethal = bot.health <= 0
				if game.game_mode_manager.current_mode_id == "campaign":
					game.game_mode_manager.current_mode.note_hit(id)
					if lethal and bot_headshot: game.game_mode_manager.current_mode.note_headshot(id)
				rpc("receive_combat_feedback", id, bot.bot_id, applied, lethal, bot_headshot, state.position, cast.position)
				apply_combat_feedback(id, bot.bot_id, applied, lethal, bot_headshot, state.position, cast.position, false)
			return
		var target_id = 0
		if cast.collider == game.player:
			target_id = multiplayer.get_network_unique_id()
		elif cast.collider.has_method("get_network_peer_id"):
			target_id = cast.collider.get_network_peer_id()
		var old_health = int(cast.collider.get("health")) if target_id != 0 else 0
		var headshot = not explosive and target_id != 0 and bool(cast.get("headshot",preload("res://scripts/hit_region.gd").is_headshot(cast.collider, cast.position)))
		if cast.collider==game.player: game.player.applying_server_health=true
		var accepted_hit=cast.collider.take_hit(damage)
		if cast.collider==game.player: game.player.applying_server_health=false
		if accepted_hit:
			var actual_damage = min(damage, old_health) if target_id != 0 else 0
			var lethal = false
			if target_id != 0:
				ensure_score(id)
				scores[id].damage = int(scores[id].get("damage",0)) + actual_damage
				lethal = int(cast.collider.get("health")) <= 0
				server_health[target_id] = int(cast.collider.get("health"))
				rpc("receive_player_health_sync", target_id, server_health[target_id], lethal)
				if lethal:
					if not game.game_mode_manager.current_mode_id in ["tdm", "dm"]:
						scores[id].kills = int(scores[id].kills) + 1
						scores[id].score = int(scores[id].get("score", 0)) + 100
						scores[target_id].deaths = int(scores[target_id].deaths) + 1
					notify_death(target_id)
					if is_instance_valid(game.game_mode_manager):
						game.game_mode_manager.on_player_killed(id, target_id, headshot)
					if cast.collider != game.player:
						spawn_weapon_drop(target_id, int(states.get(target_id, {}).get("weapon", 0)), cast.collider.global_transform.origin)
				broadcast_scores()
			var attacker_position = state.position + Vector3(0, 0.6, 0)
			if headshot and scores.has(id):
				scores[id].headshots = int(scores[id].get("headshots", 0)) + 1
				if lethal and game.game_mode_manager.current_mode_id != "tdm":
					scores[id].score = int(scores[id].get("score", 0)) + 50
				broadcast_scores()
			if lethal:
				var killer_name = str(scores.get(id, {}).get("name", "PLAYER"))
				var victim_name = str(scores.get(target_id, {}).get("name", "PLAYER"))
				var teamkill = _is_teamkill(id,target_id)
				rpc("receive_kill_feed", killer_name, victim_name, headshot, teamkill)
				game.hud.add_kill_feed(killer_name, victim_name, headshot, teamkill)
			rpc("receive_combat_feedback", id, target_id, actual_damage, lethal, headshot, attacker_position, cast.position)
			apply_combat_feedback(id, target_id, actual_damage, lethal, headshot, attacker_position, cast.position, false)
		else:
			rpc("receive_combat_feedback", id, 0, 0, false, false, state.position, cast.position)
			apply_combat_feedback(id, 0, 0, false, false, state.position, cast.position, false)
	else:
		rpc("receive_combat_feedback", id, 0, 0, false, false, state.position, cast.position if cast else start + direction * distance)
		apply_combat_feedback(id, 0, 0, false, false, state.position, cast.position if cast else start + direction * distance, false)

puppet func receive_shot_effect(_shooter_id, start, finish, normal, surface_hit, play_fire_audio = true, surface = "concrete", effect_weapon = ""):
	if is_instance_valid(game.hud) and remote_players.has(int(_shooter_id)): game.hud.marks.note_firing(remote_players[int(_shooter_id)])
	var tracer_manager = game.get_node_or_null("TracerManager")
	if is_instance_valid(tracer_manager):
		tracer_manager.add_tracer(start, finish, effect_weapon)
		if preload("res://scripts/weapon_ballistics.gd").explosive(effect_weapon) and surface != "none":
			tracer_manager.add_explosion(finish + normal*0.08,true)
		elif surface_hit:
			tracer_manager.add_impact(finish, normal, surface, finish - start)
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		if play_fire_audio and int(_shooter_id) != multiplayer.get_network_unique_id():
			var weapon_idx = int(states.get(int(_shooter_id), {}).get("weapon", 0))
			var weapon_id = game.weapons[weapon_idx].id if weapon_idx >= 0 and weapon_idx < game.weapons.size() else "smg_thompson_gun_geo"
			var automatic = bool(game.player.weapon_balance.get(weapon_id, {}).get("automatic", false))
			var aimed = bool(states.get(int(_shooter_id), {}).get("aiming", false))
			game.audio_manager.play_weapon_fire(weapon_id, start, false, aimed, automatic, str(_shooter_id))
		if surface_hit:
			game.audio_manager.play_bullet_impact(surface, finish)

func request_reload(weapon_index, phase = "start"):
	if not active:
		return
	if multiplayer.is_network_server():
		server_process_reload(multiplayer.get_network_unique_id(), weapon_index, phase)
	else:
		rpc_id(1, "submit_reload", int(weapon_index), phase)

remote func submit_reload(weapon_index, phase = "start"):
	if multiplayer.is_network_server():
		server_process_reload(multiplayer.get_rpc_sender_id(), weapon_index, phase)

static func _clip_length(clips, action, otherwise):
	for name in [action + "_mp", action]:
		if clips.has(name): return clips[name].length
	return otherwise

func server_process_reload(id, weapon_index, phase = "start"):
	if transfer.busy(): return
	var state = states.get(id, {})
	if state.empty() or int(state.get("weapon", -1)) != int(weapon_index) or int(weapon_index) < 0 or int(weapon_index) >= game.weapons.size():
		return
	var weapon_id = game.weapons[int(weapon_index)].id
	var balance = game.player.weapon_balance.get(weapon_id, {})
	var capacity = int(balance.get("magazine_size", game.player.magazine_capacity(weapon_id)))
	var ammo = ammunition_for(id, weapon_id)
	# A Garand is only reloaded when it is empty; a shot this side turned down may have left a round or two here.
	if weapon_id == "rifle_m1_gun_geo" and int(ammo.loaded)>2: return
	var now = OS.get_ticks_msec() / 1000.0
	if weapon_id == "rifle_shotgun_gun_geo":
		if phase == "cancel":
			server_shell_reload.erase(id)
			server_reload_until[id] = 0.0
			return
		# From the animation file itself. This side need not carry the gun: asking its own hands for it took the server down.
		var clips = get_node("/root/AssetLibrary").animations(game.weapons[int(weapon_index)].arms_animations)
		var start_time = _clip_length(clips, "reload_start", 0.5)
		var loop_time = _clip_length(clips, "reload_loop", 0.5)
		if phase == "start" and int(ammo.loaded) < capacity and int(ammo.reserve) > 0:
			if not server_shell_reload.has(id):
				server_shell_reload[id] = {"next": server_shell_clock + start_time + loop_time, "loop": loop_time}
				server_ammo[id] = ammo
				server_relay_action(id, "reload", false)
		elif phase == "insert" and server_shell_reload.has(id):
			var transaction = server_shell_reload[id]
			if server_shell_clock + 0.12 >= transaction.next and int(ammo.loaded) < capacity and int(ammo.reserve) > 0:
				ammo.loaded += 1
				ammo.reserve -= 1
				server_ammo[id] = ammo
				transaction.next = server_shell_clock + transaction.loop
				if int(ammo.loaded) >= capacity or int(ammo.reserve) <= 0:
					server_shell_reload.erase(id)
		return
	if phase == "finish": server_reload_until.erase(id) # his gun is ready, so it is here
	if now < float(server_reload_until.get(id, 0.0)) or (int(ammo.loaded) >= capacity) or int(ammo.reserve) <= 0:
		return
	var transfer = min(capacity - int(ammo.loaded), int(ammo.reserve))
	if transfer > 0:
		ammo.loaded += transfer
		ammo.reserve -= transfer
		server_ammo[id] = ammo
		if phase != "finish": server_reload_until[id] = now + 1.5
		server_relay_action(id, "reload", false)

puppet func receive_scoreboard(value):
	var before = get_local_team()
	receive_server_score_update(value)
	# A late joiner learns their side only after spawning.
	if not before in ["Allies", "Axis"] and get_local_team() != before: game.player.enforce_faction()

puppet func receive_combat_feedback(shooter, victim, damage, lethal, headshot, attacker_position, hit_position, health_synced = true):
	apply_combat_feedback(int(shooter), int(victim), int(damage), bool(lethal), bool(headshot), attacker_position, hit_position, not bool(health_synced))

func apply_combat_feedback(shooter, victim, damage, lethal, headshot, attacker_position, hit_position, _apply_health):
	if not is_instance_valid(game) or not is_instance_valid(game.hud):
		return
	var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	# Health belongs exclusively to receive_player_health_sync. Feedback is
	# cosmetic: applying its delta again races authoritative health/death.
	if damage > 0 and shooter == local_id and victim != local_id:
		if headshot and lethal: game.hud.show_headshot()
		game.hud.show_hitmarker(lethal)
	if damage > 0 and is_instance_valid(game.audio_manager):
		game.audio_manager.play_bullet_impact("flesh", hit_position)
		var tracer_manager = game.get_node_or_null("TracerManager")
		if is_instance_valid(tracer_manager):
			tracer_manager.add_flesh_impact(hit_position)
	if victim == local_id and damage > 0:
		game.hud.show_damage_direction(attacker_position)
	if shooter == local_id and damage > 0:
		game.hud.set_location("KILL CONFIRMED" if lethal else "HIT CONFIRMED")
	if lethal and victim == local_id:
		game.hud.set_location("KILLED IN ACTION")

func _is_teamkill(killer_id,victim_id):
	if killer_id==victim_id or not is_instance_valid(game.game_mode_manager.current_mode) or not game.game_mode_manager.current_mode.team_based: return false
	var faction = str(scores.get(killer_id,{}).get("team","DM"))
	return faction in ["Allies","Axis"] and faction==str(scores.get(victim_id,{}).get("team","DM"))

puppet func receive_kill_feed(killer, victim, headshot, teamkill = false):
	game.hud.add_kill_feed(killer, victim, bool(headshot), bool(teamkill))

func broadcast_suicide(peer_id):
	var victim = str(scores.get(peer_id, {}).get("name", "Player %d" % peer_id))
	game.hud.add_kill_feed(victim, victim, false)
	if active and multiplayer.has_network_peer() and multiplayer.is_network_server():
		rpc("receive_kill_feed", victim, victim, false)

func request_chat(message, team_only = false):
	if not active:
		game.hud.add_chat_message("You: " + message)
	elif multiplayer.is_network_server():
		server_relay_chat(multiplayer.get_network_unique_id(), message, team_only)
	else:
		rpc_id(1, "submit_chat", message, team_only)

remote func submit_chat(message, team_only = false):
	var id = multiplayer.get_rpc_sender_id()
	server_relay_chat(id, message, team_only)

func server_relay_chat(id, message, team_only = false):
	if not multiplayer.is_network_server() or not scores.has(id): return
	var clean = str(message).strip_edges().substr(0, 80)
	if clean.empty():
		return
	var player_name = str(scores.get(id, {}).get("name", "PLAYER %d" % int(id)))
	var line = player_name + ": " + clean
	if team_only and game.game_mode_manager.current_mode.team_based:
		var team = str(scores[id].get("team","DM"))
		for peer in scores.keys():
			if str(scores[peer].get("team","DM")) != team: continue
			if int(peer) == multiplayer.get_network_unique_id(): game.hud.add_chat_message(line)
			elif int(peer) in multiplayer.get_network_connected_peers(): rpc_id(int(peer),"receive_chat",line)
	else:
		rpc("receive_chat", line)
		game.hud.add_chat_message(line)

func server_relay_presence(id, joined):
	if joined and presence_announced.has(int(id)):
		return
	if joined:
		presence_announced[int(id)] = true
	else:
		presence_announced.erase(int(id))
	var player_name = str(scores.get(id, {}).get("name", "Player %d" % int(id)))
	var line = player_name + (" joined the game" if joined else " left the game")
	rpc("receive_feed_message", line)
	game.hud.add_feed_message(line)

puppet func receive_feed_message(message):
	game.hud.add_feed_message(str(message))

puppet func receive_chat(message):
	game.hud.add_chat_message(str(message))

func spawn_weapon_drop(peer_id, weapon_index, position, delay = 3.0):
	if not active or not multiplayer.is_network_server():
		return
	if weapon_index >= 0 and weapon_index < game.weapons.size() and preload("res://scripts/weapon_ballistics.gd").standing(game.weapons[weapon_index].id): return
	var generation = session_generation
	pending_drop_sequence += 1
	var pending_id = pending_drop_sequence
	pending_weapon_drops[pending_id] = {"peer":int(peer_id),"weapon":int(weapon_index),"position":position,"at":OS.get_ticks_msec()/1000.0+max(0.0,float(delay))}
	if delay > 0.0:
		yield(get_tree().create_timer(delay), "timeout")
	while is_instance_valid(transfer) and transfer.busy() and generation == session_generation:
		yield(get_tree(),"idle_frame")
	pending_weapon_drops.erase(pending_id)
	if not active or generation != session_generation or not multiplayer.is_network_server():
		return
	var id = max(next_drop_id, game.next_pickup_id)
	next_drop_id = id + 1
	game.spawn_weapon_pickup(id, weapon_index, position)
	rpc("receive_weapon_drop", id, weapon_index, position)

puppet func receive_weapon_drop(drop_id, weapon_index, position, remaining_lifetime = 60.0):
	if loading_match: return
	var pickup = game.spawn_weapon_pickup(drop_id, weapon_index, position)
	pickup.lifetime = clamp(float(remaining_lifetime), 0.0, 100000.0) # campaign weapons lie there for good

func request_weapon_pickup(drop_id):
	if multiplayer.is_network_server():
		server_process_weapon_pickup(multiplayer.get_network_unique_id(), drop_id)
	else:
		rpc_id(1, "submit_weapon_pickup", int(drop_id))

func request_throw_grenade(start, direction, weapon_index, throw_speed = 15.75, remaining_fuse = 4.5):
	if not active:
		return
	if multiplayer.is_network_server():
		server_throw_grenade(multiplayer.get_network_unique_id(), start, direction, weapon_index, throw_speed, remaining_fuse)
	else:
		rpc_id(1, "submit_throw_grenade", start, direction.normalized(), int(weapon_index), float(throw_speed), float(remaining_fuse))

remote func submit_throw_grenade(start, direction, weapon_index, throw_speed, remaining_fuse):
	server_throw_grenade(multiplayer.get_rpc_sender_id(), start, direction, int(weapon_index), throw_speed, remaining_fuse)

func server_throw_grenade(peer_id, start, direction, weapon_index, throw_speed = 15.75, remaining_fuse = 4.5):
	if not finite_number(throw_speed) or not finite_number(remaining_fuse): return
	if transfer.busy(): return
	var state = states.get(peer_id, {})
	if peer_id == multiplayer.get_network_unique_id() and is_instance_valid(game.player):
		state = local_state()
		states[peer_id] = state
	if state.empty() or int(state.get("weapon", -1)) != int(weapon_index) or weapon_index < 0 or weapon_index >= game.weapons.size():
		return
	var id = game.weapons[weapon_index].id
	if not id.begins_with("grenade"):
		return
	var now = OS.get_ticks_msec() / 1000.0
	if now - float(last_shot_time.get(peer_id, 0.0)) < 1.0:
		return
	var expected = Basis(Vector3.UP, float(state.get("yaw", 0.0))).xform(Vector3(0, sin(float(state.get("pitch", 0.0))), -cos(float(state.get("pitch", 0.0))))).normalized()
	if expected.dot(direction.normalized()) < 0.65:
		return
	var ammo = ammunition_for(peer_id, id)
	if int(ammo.loaded) <= 0 or now < float(server_reload_until.get(peer_id, 0.0)):
		return
	ammo.loaded -= 1
	server_ammo[peer_id] = ammo
	last_shot_time[peer_id] = now
	var position = state.position + Vector3(0, 0.62, 0)
	if position.distance_to(start) > 1.5:
		start = position
	var cooked = float(throw_speed) <= 0.0 and float(remaining_fuse) <= 0.0
	var speed = 0.0 if cooked else clamp(float(throw_speed), 6.0, 15.75)
	var fuse = 0.0 if cooked else clamp(float(remaining_fuse), 0.01, 4.5)
	var velocity = Vector3.ZERO if cooked else preload("res://scripts/grenade_throw.gd").velocity(direction,speed)
	var grenade_id = game.next_grenade_id
	var thrown = game.spawn_grenade(grenade_id, peer_id, weapon_index, start, velocity)
	thrown.fuse = fuse
	thrown.cooked_in_hand = cooked
	rpc("receive_grenade", grenade_id, peer_id, weapon_index, start, velocity, fuse)
	if cooked:
		thrown.detonated = true
		detonate_grenade(thrown)

func server_spawn_bot_grenade(bot, weapon_index, position, velocity):
	if not active or not match_running or not multiplayer.is_network_server():
		return null
	if not bot in game.bot_manager.active_bots or bot.is_dead:
		return null
	if weapon_index < 0 or weapon_index >= game.weapons.size() or not str(game.weapons[weapon_index].id).begins_with("grenade"):
		return null
	var thrown = game.spawn_grenade(game.next_grenade_id, bot.bot_id, weapon_index, position, velocity)
	thrown.bot_owned = true
	thrown.source_bot = bot
	rpc("receive_grenade", thrown.grenade_id, bot.bot_id, weapon_index, position, velocity, thrown.fuse, true)
	return thrown

puppet func receive_grenade(grenade_id, owner_id, weapon_index, position, velocity, fuse, bot_owned = false):
	if loading_match: return
	var thrown = game.spawn_grenade(grenade_id, owner_id, weapon_index, position, velocity)
	thrown.fuse = float(fuse)
	thrown.bot_owned = bool(bot_owned)

func detonate_grenade(grenade):
	if not multiplayer.is_network_server() or not is_instance_valid(grenade): return
	var origin=grenade.global_transform.origin
	var attacker=int(grenade.owner_peer_id)
	var shooter=grenade.source_bot if grenade.bot_owned else (game.player if attacker==multiplayer.get_network_unique_id() else remote_players.get(attacker))
	ensure_score(attacker)
	var state=states.get(attacker,{"position":origin,"weapon":0})
	var throw = preload("res://scripts/grenade_throw.gd")
	game.set_kill_cause("grenade")
	var power = throw.blast(game.weapons[grenade.weapon_index].get("id", ""), grenade.bot_owned and game.game_mode_manager.current_mode_id == "campaign")
	for blast in game.rocket_blast_targets(origin, power[0], shooter if grenade.cooked_in_hand else null, power[1]):
		_server_apply_weapon_hit(attacker,state,origin,{},shooter,{"collider":blast.target,"position":blast.position,"headshot":false},5.5,Vector3.FORWARD,true,blast.damage)
	game.set_kill_cause("")
	broadcast_scores()
	if is_instance_valid(game.audio_manager): game.audio_manager.play_explosion(origin)
	rpc("receive_grenade_detonated",grenade.grenade_id,origin)
	var effects=game.get_node_or_null("TracerManager")
	if is_instance_valid(effects): effects.add_explosion(origin)
	game.remove_grenade(grenade.grenade_id)
	cleanup_retired_bots()

# A client's copy of a grenade ran out of time; the host's detonation message does the rest.
func grenade_expired(grenade):
	game.remove_grenade(grenade.grenade_id)

# True when the session itself starts the next round after the results screen.
func resume_after_results(): return false

func detonate_bot_grenade(grenade):
	detonate_grenade(grenade)

puppet func receive_grenade_detonated(grenade_id, origin = null):
	if is_instance_valid(game):
		if origin == null and game.active_grenades.has(int(grenade_id)):
			var g = game.active_grenades[int(grenade_id)]
			if is_instance_valid(g):
				origin = g.global_transform.origin
		if origin is Vector3:
			if is_instance_valid(game.audio_manager): game.audio_manager.play_explosion(origin)
			var effects = game.get_node_or_null("TracerManager")
			if is_instance_valid(effects): effects.add_explosion(origin)
		game.remove_grenade(int(grenade_id))

remote func submit_weapon_pickup(drop_id):
	server_process_weapon_pickup(multiplayer.get_rpc_sender_id(), int(drop_id))

func server_process_weapon_pickup(peer_id, drop_id):
	if transfer.busy(): return
	if not game.weapon_pickups.has(int(drop_id)):
		return
	var pickup = game.weapon_pickups[int(drop_id)]
	var state = states.get(peer_id, {})
	if state.empty() or state.position.distance_to(pickup.global_transform.origin) > 2.6:
		return
	# A gun picked up is a full one, also the same gun again: without this its shots stopped counting here.
	server_refill(peer_id, str(game.weapons[pickup.weapon_index].id))
	if peer_id == multiplayer.get_network_unique_id():
		game.grant_weapon_pickup(pickup.weapon_index, int(drop_id))
	else:
		rpc_id(peer_id, "receive_weapon_pickup", pickup.weapon_index, int(drop_id))
		game.remove_weapon_pickup(int(drop_id))
	rpc("remove_weapon_pickup", int(drop_id))

puppet func receive_weapon_pickup(weapon_index, drop_id):
	game.grant_weapon_pickup(int(weapon_index), int(drop_id))

puppet func remove_weapon_pickup(drop_id):
	game.remove_weapon_pickup(int(drop_id))

remotesync func rpc_launch_match(map_id, mode_id, fill_target = 0, hardcore = false, normal_ff = false, epoch = -1, custom_rules = {}, identity = ""):
	if multiplayer.get_rpc_sender_id() != 0 and multiplayer.get_rpc_sender_id() != 1:
		return
	game.options_menu.deployment=false
	game.player.deployment_pending=false
	var generation = session_generation
	launch_serial += 1
	var launch = launch_serial
	rules_config=preload("res://scripts/match_rules.gd").sanitize(mode_id,custom_rules)
	if multiplayer.is_network_server():
		match_epoch = int(epoch) if int(epoch) >= 0 else match_epoch+1
		accepted_state_sequence.clear()
		match_running = true
		participants.clear()
		scoring_started=false
		match_id=str(identity) if identity!="" else preload("res://scripts/personal_stats.gd").new_id()
		for entry in scores.values():
			for field in ["score","kills","deaths","damage","headshots"]: entry[field]=0
		bot_fill_target = clamp(int(fill_target),0,32) if mode_id != "campaign" else 0
		history.clear()
		bot_history.clear()
		ready_peers.clear()
		pending_deployments.clear()
		for peer in states:
			if int(peer)!=1 or (not dedicated and not game.player.automated): pending_deployments[int(peer)]=true
		late_join_peers.clear()
		pending_ready.clear()
	else:
		match_id=str(identity)
		match_epoch = int(epoch) if int(epoch) >= 0 else match_epoch+1
	loading_match = true
	client_state_sequence = 0
	received_bot_sequence = -1
	pending_bot_snapshot.clear()
	held_bots = {}
	for id in game.weapon_pickups.keys(): game.remove_weapon_pickup(id)
	for id in game.active_grenades.keys(): game.remove_grenade(id)
	received_snapshot_sequence = -1
	if multiplayer.is_network_server() and is_instance_valid(game) and is_instance_valid(game.bot_manager):
		game.bot_manager.clear_bots()
	if is_instance_valid(game.game_mode_manager.results):
		game.game_mode_manager.results.reset()
	game.skirmish_active = false
	game.set_match_rules(hardcore, normal_ff)
	emit_signal("match_launched", map_id, mode_id)
	if is_instance_valid(game):
		if game.has_method("load_map_by_id"):
			var loading = game.load_map_by_id(map_id,dedicated)
			if loading is GDScriptFunctionState: yield(loading,"completed")
		if launch != launch_serial: return # the host moved on while this map was loading
		if generation != session_generation or not active:
			if not active and (game.lobby_menu.visible or game.main_menu.visible): game.set_map_active(false)
			return
		if is_instance_valid(game.game_mode_manager):
			game.game_mode_manager.set_mode(mode_id)
			preload("res://scripts/match_rules.gd").apply(game.game_mode_manager.current_mode,rules_config)
		if is_instance_valid(game.lobby_menu):
			game.lobby_menu.close_menu()
		if is_instance_valid(game.main_menu):
			game.main_menu.close_menu()
		if is_instance_valid(game.options_menu):
			game.options_menu.close_menu()
		if is_instance_valid(game.player):
			game.player.menu_open = false
		preload("res://scripts/mouse_helper.gd").capture_mouse()
		
		if multiplayer.has_network_peer() and multiplayer.is_network_server():
			bot_fill_target = clamp(int(fill_target), 0, 32) if mode_id != "campaign" else 0
			match_running = true
			reconcile_bot_fill()
			if is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.current_mode):
				game.game_mode_manager.current_mode.respawn_all_players()
		if dedicated and is_instance_valid(game.server_controller): game.server_controller.disable_frontend()
		loading_match = false
		if multiplayer.is_network_server():
			for peer in pending_ready.keys(): _server_finish_peer_ready(int(peer))
		if not dedicated and not game.player.automated:
			if mode_id == "campaign": game.options_menu.deploy_with(preload("res://scripts/campaign_data.gd").kit(game, preload("res://scripts/campaign_data.gd").mission_for_map(map_id)))
			else: game.options_menu.open_deployment()
		elif not multiplayer.is_network_server():
			rpc_id(1,"submit_match_ready",match_epoch,local_state())

func finish_local_deployment():
	if not active: return
	if multiplayer.is_network_server():
		if not match_running: return
		var id=multiplayer.get_network_unique_id()
		pending_deployments.erase(id)
		states[id]=local_state()
		reset_player_life(id,game.player.global_transform.origin,game.player.rotation.y)
	else:
		rpc_id(1,"submit_match_ready",match_epoch,local_state())

func server_compensated_cast(shooter_id,start,direction,distance,excluded):
	var now = OS.get_ticks_msec()/1000.0
	var delay = min(history.MAX_REWIND,float(peer_rtt.get(shooter_id,0.0))*0.5+0.1) if shooter_id != 1 else 0.0
	var candidates = []
	var ignored = excluded.duplicate()
	for peer in states:
		if int(peer) == int(shooter_id) or int(server_health.get(peer,100)) <= 0: continue
		var body = game.player if int(peer) == 1 else remote_players.get(int(peer))
		if not is_instance_valid(body) or body.health <= 0: continue
		var pose = history.pose(int(peer),now-delay)
		if pose.empty(): continue
		ignored.append(body)
		var hit = history.capsule_hit(start,direction,distance,pose)
		if not hit.empty():
			hit.collider = body
			candidates.append(hit)
	# A guest aimed at the bot as it was shown, a moment ago; the host's own player sees them where they are.
	if shooter_id != 1:
		for body in game.bot_manager.active_bots:
			if not is_instance_valid(body) or body.is_dead or body.health <= 0: continue
			var pose = bot_history.pose(body.bot_id,now-delay)
			if pose.empty(): continue
			ignored.append(body)
			var hit = history.capsule_hit(start,direction,distance,pose)
			if not hit.empty():
				hit.collider = body
				candidates.append(hit)
	# Keep current scenery as an occluder; never move live physics bodies.
	var cast = game.get_world().direct_space_state.intersect_ray(start,start+direction*distance,ignored,6)
	var nearest = start.distance_to(cast.position) if cast else distance
	for hit in candidates:
		if float(hit.distance) < nearest:
			nearest = float(hit.distance)
			cast = hit
	return cast

remote func submit_match_ready(epoch,state = {}):
	if not active or not multiplayer.is_network_server() or int(epoch) != match_epoch: return
	if not state is Dictionary or (not state.empty() and not valid_player_state(state)): return
	var id = multiplayer.get_rpc_sender_id()
	if not states.has(id) or ready_peers.has(id): return
	pending_ready[id] = state.duplicate(true)
	if not loading_match: _server_finish_peer_ready(id)

func _server_finish_peer_ready(id):
	if not states.has(id) or ready_peers.has(id): return
	var equipment = pending_ready.get(id,{})
	accepted_state_sequence.erase(int(id))
	pending_ready.erase(id)
	ready_peers[id] = true
	pending_deployments.erase(int(id))
	if game.game_mode_manager.current_mode.state==game.game_mode_manager.current_mode.MatchState.ACTIVE and game.game_mode_manager.current_mode.allow_respawn: participants[id]=true
	var team = str(scores.get(id,{}).get("team","DM"))
	var mode = game.game_mode_manager.current_mode
	if mode.team_based and not team in ["Allies","Axis"]:
		var counts = {"Allies":0,"Axis":0}
		for row in scores.values():
			if row.get("connected",true) and counts.has(str(row.team)): counts[str(row.team)] += 1
		team = "Allies" if int(counts.Allies) <= int(counts.Axis) else "Axis"
		scores[id].team = team
	var spawn = game.game_mode_manager.current_mode.get_spawn_point(team,id)
	states[id] = {"position":spawn[0],"yaw":spawn[1],"team":team,"weapon":int(clamp(int(equipment.get("weapon",0)),0,game.weapons.size()-1)),"uniform":int(clamp(int(equipment.get("uniform",0)),0,game.player.uniforms.size()-1))}
	if remote_players.has(id): remote_players[id].respawn_at(spawn[0],spawn[1])
	server_health[id] = 100
	if late_join_peers.has(id) and not mode.allow_respawn and mode.state == mode.MatchState.ACTIVE:
		server_health[id] = 0
		if remote_players.has(id): remote_players[id].take_hit(100)
	rpc_id(id,"receive_spawn_assignment",spawn[0],spawn[1])
	rpc_id(id,"receive_roster",states)
	rpc_id(id,"receive_scoreboard",scores)
	for peer in server_health: rpc_id(id,"receive_player_health_sync",int(peer),int(server_health[peer]),int(server_health[peer]) <= 0)
	game.pickup_manager.sync_peer(id)
	for drop in game.weapon_pickups.values():
		if is_instance_valid(drop): rpc_id(id,"receive_weapon_drop",drop.drop_id,drop.weapon_index,drop.translation,drop.lifetime)
	for grenade in game.active_grenades.values():
		if is_instance_valid(grenade) and not grenade.detonated:
			rpc_id(id,"receive_grenade",grenade.grenade_id,grenade.owner_peer_id,grenade.weapon_index,grenade.translation,grenade.linear_velocity,grenade.fuse,grenade.bot_owned)
	game.game_mode_manager.sync_sequence += 1
	game.game_mode_manager.rpc_id(id,"receive_game_mode_sync",mode.get_network_sync_state(),game.game_mode_manager.sync_sequence,match_epoch)
	broadcast_scores()

remotesync func receive_lobby_info(match_name, map_id, mode_id, fill_target = 0, hardcore = false, normal_ff = false, custom_rules = {}):
	if multiplayer.get_rpc_sender_id() != 0 and multiplayer.get_rpc_sender_id() != 1:
		return
	game.set_match_rules(hardcore, normal_ff)
	emit_signal("lobby_info_updated", match_name, map_id, mode_id)
	if is_instance_valid(game) and is_instance_valid(game.lobby_menu):
		game.lobby_menu.host_fill_target = int(fill_target)
		game.lobby_menu.host_rules=preload("res://scripts/match_rules.gd").sanitize(mode_id,custom_rules)
		game.lobby_menu.rules_mode_id=mode_id
		game.lobby_menu.set_remote_lobby_info(match_name, map_id, mode_id)


# Callsign profile management
func get_callsign() -> String:
	var config = ConfigFile.new()
	if config.load(game.saved("settings.cfg")) == OK:
		return str(config.get_value("profile", "callsign", "Soldier"))
	return "Soldier"

func set_callsign(new_name: String):
	var clean = new_name.strip_edges().substr(0, 16)
	if clean.empty():
		clean = "Soldier"
	var config = ConfigFile.new()
	config.load(game.saved("settings.cfg"))
	config.set_value("profile", "callsign", clean)
	config.save(game.saved("settings.cfg"))
	var id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 0
	if scores.has(id):
		scores[id].name = clean
	if active:
		if multiplayer.is_network_server():
			if scores.has(id): scores[id].name = free_name(id, clean)
			broadcast_scores()
		else:
			rpc_id(1, "submit_player_name", clean)

# Everybody starts as "Soldier": the second one of a name gets a number, so scores and messages tell them apart.
func free_name(id, wanted):
	var taken = []
	for other in scores: if int(other) != int(id) and scores[other].get("connected", true): taken.append(str(scores[other].get("name", "")).to_lower())
	var result = wanted
	var number = 2
	while result.to_lower() in taken:
		var tail = " %d" % number
		result = wanted.substr(0, 16 - tail.length()) + tail
		number += 1
	return result

remote func submit_player_name(peer_name: String):
	var sender = multiplayer.get_rpc_sender_id()
	if scores.has(sender):
		var clean = str(peer_name).strip_edges().substr(0, 16)
		scores[sender].name = free_name(sender, clean) if not clean.empty() else "Player %d" % sender
		server_relay_presence(sender, true)
		broadcast_scores()
		emit_signal("peer_list_changed")

# LAN UDP Discovery Beacons and Probing
func start_discovery_listener():
	stop_discovery_listener()
	discovery_listener_peer = PacketPeerUDP.new()
	var err = discovery_listener_peer.listen(DISCOVERY_PORT)
	if err != OK:
		discovery_listener_peer = null
	internet.browse(true)
	send_discovery_ping()

func stop_discovery_listener():
	internet.browse(false)
	if discovery_listener_peer:
		discovery_listener_peer.close()
		discovery_listener_peer = null
	discovered_servers.clear()

func send_discovery_ping():
	var probe = PacketPeerUDP.new()
	probe.set_broadcast_enabled(true)
	probe.set_dest_address("255.255.255.255", DISCOVERY_PORT)
	probe.put_packet(JSON.print({"tag": "MOHH_PING"}).to_utf8())

# What the lists of games say about this one.
func game_info():
	var count = (0 if dedicated else 1) + (multiplayer.get_network_connected_peers().size() if multiplayer.has_network_peer() else 0)
	var match_name = "Holland Bridge LAN"
	var map_id = "2_285"
	var mode_id = "dm"
	if is_instance_valid(game) and is_instance_valid(game.lobby_menu):
		match_name = game.lobby_menu.room_match_name
		map_id = game.lobby_menu.room_map_id
		mode_id = game.lobby_menu.room_mode_id
	return {
		"tag": "MOHH_LAN",
		"version": str(ProjectSettings.get_setting("application/config/version")),
		"name": match_name,
		"map": map_id,
		"mode": mode_id,
		"port": host_port,
		"players": count,
		"max": int(min(max_players,game.lobby_menu.CAMPAIGN_PLAYERS)) if mode_id=="campaign" else max_players
	}

func _send_discovery_beacon():
	if not discovery_beacon_peer:
		discovery_beacon_peer = PacketPeerUDP.new()
		discovery_beacon_peer.set_broadcast_enabled(true)
	var info = game_info()
	info["echo"] = server_ping.port()
	var msg = JSON.print(info)
	discovery_beacon_peer.set_dest_address("255.255.255.255", DISCOVERY_PORT)
	discovery_beacon_peer.put_packet(msg.to_utf8())

func poll_discovery():
	if discovered_servers.empty() and not discovery_listener_peer: return
	var changed = false
	var packet_budget = 16
	var poll_start = OS.get_ticks_usec()
	while packet_budget > 0 and OS.get_ticks_usec() - poll_start < 1500 and discovery_listener_peer and discovery_listener_peer.get_available_packet_count() > 0:
		packet_budget -= 1
		var pkt = discovery_listener_peer.get_packet()
		var ip = discovery_listener_peer.get_packet_ip()
		if pkt.size() > 4096: continue
		var text = pkt.get_string_from_utf8()
		var parse = JSON.parse(text)
		if parse.error == OK and typeof(parse.result) == TYPE_DICTIONARY:
			var data = parse.result
			if data.get("tag") == "MOHH_LAN":
				var srv_port = int(data.get("port", PORT))
				var key = "%s:%d" % [ip, srv_port]
				data["ip"] = ip
				data["last_seen"] = OS.get_ticks_msec() / 1000.0
				if not discovered_servers.has(key) and discovered_servers.size() >= 128: continue
				discovered_servers[key] = data
				changed = true
			elif data.get("tag") == "MOHH_PING" and active and multiplayer.has_network_peer() and multiplayer.is_network_server():
				_send_discovery_beacon()
	var now = OS.get_ticks_msec() / 1000.0
	var to_erase = []
	for k in discovered_servers.keys():
		if now - float(discovered_servers[k].get("last_seen", now)) > 4.0:
			to_erase.append(k)
	for k in to_erase:
		discovered_servers.erase(k)
		changed = true
	if changed:
		emit_signal("discovered_servers_updated")

func _full(weapon): return {"loaded": game.player.magazine_capacity(weapon), "reserve": int(game.player.get_weapon_stat(weapon, "reserve_ammo", 0 if weapon.begins_with("grenade") else 120))}

func server_refill(peer, weapon):
	if not server_inventory.has(peer): server_inventory[peer] = {}
	server_inventory[peer][weapon] = _full(weapon)
	if str(server_ammo_weapon.get(peer, weapon)) == weapon: server_ammo[peer] = server_inventory[peer][weapon]
	server_reload_until.erase(peer)
	server_shell_reload.erase(peer)

func ammunition_for(peer, weapon):
	if not server_inventory.has(peer):
		server_inventory[peer] = {}
	var previous = str(server_ammo_weapon.get(peer, weapon))
	if server_ammo.has(peer):
		server_inventory[peer][previous] = server_ammo[peer]
	if not server_inventory[peer].has(weapon):
		server_inventory[peer][weapon] = _full(weapon)
	var ammo = server_inventory[peer][weapon]
	server_ammo[peer] = ammo
	server_ammo_weapon[peer] = weapon
	return ammo

var last_communication = {}
func request_quick_communication(index):
	if index < 0 or index >= preload("res://scripts/quick_communication.gd").command_list().size(): return
	if not active:
		game.hud.add_chat_message("You: " + preload("res://scripts/quick_communication.gd").command_list()[index])
		game.voices.command(index, game.player.get_team(), game.player.global_transform.origin)
	elif multiplayer.is_network_server():
		server_quick_communication(multiplayer.get_network_unique_id(), index)
	else:
		rpc_id(1, "submit_quick_communication", index)

remote func submit_quick_communication(index):
	server_quick_communication(multiplayer.get_rpc_sender_id(), int(index))

func server_quick_communication(id, index):
	var commands = preload("res://scripts/quick_communication.gd").command_list()
	if not multiplayer.is_network_server() or index < 0 or index >= commands.size() or not scores.has(id): return
	var now = OS.get_ticks_msec()/1000.0
	if now-float(last_communication.get(id,-10)) < 2.0: return
	last_communication[id] = now
	var line = str(scores[id].name)+": "+commands[index]
	var team = str(scores[id].get("team","DM"))
	var team_based = game.game_mode_manager.current_mode.team_based
	var local_id = multiplayer.get_network_unique_id()
	for peer in scores.keys():
		if int(peer) <= 0 or bool(scores[peer].get("is_bot",false)) or not bool(scores[peer].get("connected",true)): continue
		if team_based and str(scores[peer].get("team","DM")) != team: continue
		var place = states.get(id, {}).get("position", game.player.global_transform.origin if id == local_id else null)
		if int(peer) == local_id:
			game.hud.add_chat_message(line)
			if place != null: game.voices.command(index, team, place)
		elif int(peer) in multiplayer.get_network_connected_peers():
			rpc_id(int(peer), "receive_chat", line)
			if place != null: rpc_id(int(peer), "receive_command", index, team, place)

puppet func receive_command(index, team, position):
	if position is Vector3: game.voices.command(int(index), str(team), position)

puppet func receive_shout(cue, pick, position):
	if position is Vector3: game.voices.play(str(cue), int(pick), position)

func configured_mode_id():
	if is_instance_valid(game.lobby_menu) and game.lobby_menu.visible and not match_running:
		return str(game.lobby_menu.room_mode_id)
	return str(game.game_mode_manager.current_mode_id)

func allowed_teams(mode_id=""):
	if mode_id=="": mode_id=configured_mode_id()
	if mode_id=="campaign": return ["Allies"] # everybody plays the mission together
	return ["Allies","Axis"] if game.game_mode_manager.is_team_mode(mode_id) else ["DM"]

func _assign_team(id,team):
	scores[id].team=team
	if states.has(id): states[id].team=team
	if remote_players.has(id) and is_instance_valid(remote_players[id]): remote_players[id].team=team

func reconcile_mode_teams(mode_id):
	if multiplayer.has_network_peer() and not multiplayer.is_network_server(): return
	var valid=allowed_teams(mode_id)
	var counts={"Allies":0,"Axis":0}
	for id in scores:
		if scores[id].get("is_bot",false) or not scores[id].get("connected",true): continue
		var team=str(scores[id].get("team","DM"))
		if counts.has(team): counts[team]+=1
	for id in scores:
		if int(id)<=0 or scores[id].get("is_bot",false) or not scores[id].get("connected",true): continue
		var team=str(scores[id].get("team","DM"))
		if not team in valid:
			team=str(valid[0]) if valid.size()==1 else ("Allies" if counts.Allies<=counts.Axis else "Axis")
			if counts.has(team): counts[team]+=1
		_assign_team(id,team)
	broadcast_scores()

func has_match_opposition():
	var teams={"Allies":0,"Axis":0}
	var count=0
	for id in scores:
		if scores[id].get("is_bot",false) or not scores[id].get("connected",true): continue
		if int(id)!=1 and (not int(id) in multiplayer.get_network_connected_peers() or not ready_peers.has(int(id))): continue
		count+=1
		var team=str(scores[id].get("team","DM"))
		if teams.has(team): teams[team]+=1
	for bot in game.bot_manager.active_bots:
		if not is_instance_valid(bot): continue
		count+=1
		if teams.has(bot.team): teams[bot.team]+=1
	return teams.Allies>0 and teams.Axis>0 if game.game_mode_manager.current_mode.team_based else count>=2

func request_lobby_chat(message):
	if not active or match_running: return
	if multiplayer.is_network_server(): server_lobby_chat(1,message)
	else: rpc_id(1,"submit_lobby_chat",str(message))

remote func submit_lobby_chat(message):
	if not multiplayer.is_network_server(): return
	server_lobby_chat(multiplayer.get_rpc_sender_id(),message)

func server_lobby_chat(id,message):
	if not active or not multiplayer.is_network_server() or match_running: return
	if not scores.has(id) or scores[id].get("is_bot",false) or not scores[id].get("connected",true): return
	if int(id)!=1 and not int(id) in multiplayer.get_network_connected_peers(): return
	var now=OS.get_ticks_msec()
	if now-int(lobby_chat_cooldowns.get(id,-1000))<500: return
	var clean=str(message).replace("\n"," ").replace("\r"," ").replace("\t"," ").strip_edges().substr(0,80)
	if clean.empty(): return
	lobby_chat_cooldowns[id]=now
	var entry={"name":str(scores[id].get("name","Soldier")).substr(0,16),"team":str(scores[id].get("team","DM")),"text":clean}
	lobby_chat_history.append(entry)
	while lobby_chat_history.size()>20: lobby_chat_history.pop_front()
	game.lobby_menu.add_chat_entry(entry)
	rpc("receive_lobby_chat",entry)

puppet func receive_lobby_chat(entry):
	if not entry is Dictionary: return
	lobby_chat_history.append(entry.duplicate(true))
	while lobby_chat_history.size()>20: lobby_chat_history.pop_front()
	game.lobby_menu.add_chat_entry(entry)

puppet func receive_lobby_chat_history(entries):
	if not entries is Array: return
	lobby_chat_history=entries.duplicate(true)
	game.lobby_menu.chat_messages.clear()
	for i in range(max(0,entries.size()-20),entries.size()):
		var entry=entries[i]
		if entry is Dictionary: game.lobby_menu.add_chat_entry(entry)

remote func submit_profile_id(value):
	if not multiplayer.is_network_server(): return
	var sender=multiplayer.get_rpc_sender_id()
	var clean=str(value).to_lower()
	if clean.length()!=32 or not scores.has(sender): return
	for character in clean:
		if not character in "0123456789abcdef": return
	scores[sender].profile_id=clean

func begin_match_participants():
	if scoring_started: return
	scoring_started=true
	participants.clear()
	for id in ready_peers: participants[int(id)]=true
	if not dedicated: participants[1]=true
	for row in scores.values():
		for key in ["score","kills","deaths","damage","headshots"]: row[key]=0
	broadcast_scores()

func publish_match_results(mode):
	if not active or not multiplayer.is_network_server(): return
	var metadata={"winner":mode.winner,"team_based":mode.team_based,"mode_id":mode.mode_id}
	for id in participants:
		if not scores.has(id): continue
		if int(id)==1 and not dedicated:
			if game.personal_stats!=null: game.personal_stats.record(match_id,metadata,scores[id])
		elif int(id) in multiplayer.get_network_connected_peers():
			rpc_id(int(id),"receive_personal_result",match_id,metadata,scores[id])

puppet func receive_personal_result(identity,metadata,row):
	if not metadata is Dictionary or not row is Dictionary or str(identity)=="": return
	if game.personal_stats!=null: game.personal_stats.record(str(identity),metadata,row)

puppet func receive_reconnect_challenge(identity):
	if multiplayer.is_network_server() or str(identity).length() != 64: return
	rpc_id(1, "submit_reconnect_proof", str(identity), reconnect.load_proof(identity))

remote func submit_reconnect_proof(identity, proof):
	if not multiplayer.is_network_server() or str(identity) != reconnect.session_id: return
	var sender = multiplayer.get_rpc_sender_id()
	var token = reconnect.accept(self, sender, str(proof))
	if token.empty(): return
	rpc_id(sender, "receive_reconnect_proof", reconnect.session_id, token)
	broadcast_scores()

puppet func receive_reconnect_proof(identity, proof):
	if multiplayer.is_network_server(): return
	reconnect.save_proof(identity, proof)

func actor_display_name(actor):
	if not is_instance_valid(actor): return "World"
	if actor == game.player: return str(scores.get(multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1, {}).get("name", get_callsign()))
	var identity = int(actor.get_network_peer_id()) if actor.has_method("get_network_peer_id") else (int(actor.bot_id) if "bot_id" in actor else 0)
	if scores.has(identity): return str(scores[identity].get("name", "Soldier"))
	if "bot_name" in actor: return str(actor.bot_name)
	return "Soldier"

puppet func receive_melee_impact(shooter,position):
	if is_instance_valid(game.audio_manager):
		game.audio_manager.play_melee_impact(position,int(shooter)==multiplayer.get_network_unique_id())
