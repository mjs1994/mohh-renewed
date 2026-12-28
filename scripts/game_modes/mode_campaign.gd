extends "res://scripts/game_mode.gd"
# The original campaign missions, alone or with up to four players. The mission is the original's own event graph
# (tools/export_campaign.py): entities own groups and send messages to groups. The host runs it, but every player counts the
# same: anybody's step into an area, charge, capture or kill moves the one shared mission on. Every finished primary objective is
# a checkpoint: the fallen come back there, and when all are down the mission goes back to it (or to the beginning).
const Data = preload("res://scripts/campaign_data.gd")
const CapturePointScript = preload("res://scripts/objectives/capture_point.gd")
const HIDDEN = 0
const ACTIVE = 1
const DONE = 2
enum Charge {OFF, READY, ARMED, BLOWN}
const PLANT_SECONDS = 3.0
const FUSE_SECONDS = 5.0
const CHARGE_RADIUS = 3.0
const RESTART_SECONDS = 6.0
const MAX_PLAYERS = 4
const CORPSE_SECONDS = 7.0
# What the originals give the player for Green, Veteran and Hero: 500, 350 and 200 points of health in Heroes, 400, 300 and 200
# in Heroes 2, against guns that do the same harm at every difficulty. The bar here always has 100, so the harm is divided.
const HEALTH = {"h1": [1.0, 2.5, 1.75, 1.0], "h2": [1.0, 2.0, 1.5, 1.0]}
# Health comes back by itself in both games, only in the campaign: 5 points a second while one stands still and has not been hurt for a while.
const HEAL_AFTER = {"h1": 3.0, "h2": 5.8}
const HEAL_RATE = 10.0 # of 100 a second, at every difficulty; the originals' 2.5 at Hero down to 1 at Green felt too slow
const SQUAD_HARM = [0.5, 0.5, 0.8, 1.1] # what the squad takes of the enemy's fire
const AIM = [-0.65, -0.65, 0.0, 0.25]
const SQUAD_NEAR = 30.0 # the squad that stands this close to the start is there when the mission opens
const Things = preload("res://scripts/campaign_objects.gd")
const TOUGH = {"thin": 30.0, "wood": 80.0, "metal": 400.0} # what an object stands before it breaks
const LAST_CHANCE = 90.0 # seconds left at least on a deadly clock after going back to a checkpoint

var mission = {}
var listeners = {}
var objective_state = []
var objective_text = []
var counters = [] # [value, fired]
var timers = [] # seconds left, -1 = stopped
var trigger_on = []
var trigger_inside = []
var spawners = [] # [on, left, wait, seconds since reset]
var charges = [] # [state, progress, fuse]
var props = [] # 0 shown, 1 gone, 2 wrecked
var prop_nodes = []
var flags = []
var kills = 0
var shots = 0
var hits = 0
var people = {} # peer -> what that player did, for the awards
var elapsed_time = 0.0
var checkpoint = {}
var checkpoint_due = false
var restarts = 0
var result = {}
var notice = "" # why the mission is going back
var bots_ready = false
var bot_source = {} # bot id -> spawner
var bot_down = {} # bot id -> seconds since it fell
var bot_home = {}
var spawn_timer = 0.0
var hold_tick = 0.0
var hazard_tick = 0.0
var briefing_objectives = 0.0
var last_hit_frame = {}
var sync_count = 0
var announced = [] # what this machine has shown already
var recorded = false
var kill_cause = ""
# Heroes 2 only: the state of everything its missions have and those of Heroes 1 do not (all arrays by index)
var world = {}
var things = null
var h2 = false
var sending = 0
var used_before = {} # peer -> Use was down
var hurt = {} # peer -> [health seen, seconds since it fell, where, part of a point]
var beside = {} # bot id -> where it comes up instead of at its own place
var heal_tick = 0.0
var seen_blasts = []

func _init():
	mode_id = "campaign"
	mode_name = "Campaign"
	team_based = true
	round_based = false
	allow_respawn = false # until the next checkpoint
	respawn_delay = 999.0
	time_limit = 0.0
	score_limit = 2 # the difficulty: 1 Green, 2 Veteran, 3 Hero

func difficulty(): return int(clamp(score_limit, 1, 3))
func toughness(): return HEALTH["h2" if h2 else "h1"][difficulty()]
func soften(amount): return int(max(1, round(amount / toughness()))) if int(amount) < 1000 else int(amount)
func waiting_for_opposition(): return false
func authority(): return not multiplayer.has_network_peer() or multiplayer.is_network_server()

func initialize(parent_game):
	.initialize(parent_game)
	if state == MatchState.WARMUP: state_timer = 4.0

# --- setting up ---

func setup_objectives(map_id):
	cleanup_round_entities()
	mission = Data.mission(Data.mission_for_map(map_id))
	if mission.empty():
		push_error("[Campaign] No mission on map " + str(map_id))
		return
	mode_name = str(mission.title)
	listeners.clear()
	h2 = str(mission.game) == "h2"
	for kind in ["objectives", "counters", "timers", "triggers", "spawners", "charges", "ends", "props", "relays", "scripts", "objects", "beads", "blasts", "places"]:
		for i in range(mission[kind].size()):
			for group in mission[kind][i].own:
				if not listeners.has(int(group)): listeners[int(group)] = []
				listeners[int(group)].append([kind, i])
	for flag in mission.flags:
		var point = Spatial.new()
		point.set_script(CapturePointScript)
		point.point_id = char(65 + flags.size())
		point.capture_radius = float(flag.radius)
		point.capture_rate = 0.2 # five seconds to take the enemy's flag down, five to raise ours
		point.translation = _vector(flag.at)
		point.game = game
		game.add_child(point)
		point.set_ownership("Axis", 1.0)
		flags.append(point)
		objectives.append(point)
	for prop in mission.props:
		var node = Spatial.new()
		node.name = "CampaignProp_" + str(prop.name)
		var b = prop.basis
		node.transform = Transform(Basis(_vector(b[0]), _vector(b[1]), _vector(b[2])), _vector(prop.at))
		game.add_child(node)
		for id in [prop.model, prop.wreck]:
			var path = Data.FOLDER + "props/%s.glb" % id
			if str(id) == "" or not ResourceLoader.exists(path): continue
			var model = load(path).instance()
			model.name = "Wreck" if id == prop.wreck else "Whole"
			model.visible = id != prop.wreck
			node.add_child(model)
			preload("res://scripts/campaign_objects.gd").scenery_look(model, false)
		prop_nodes.append(node)
		objectives.append(node)
	for i in range(mission.charges.size()):
		var bomb = Spatial.new()
		var pack = load("res://assets/objectives/original_bomb/tnt.glb").instance()
		preload("res://scripts/model_tools.gd").prepare_materials(pack)
		pack.scale = Vector3.ONE * 1.8
		bomb.add_child(pack)
		bomb.name = "CampaignCharge_%d" % i
		bomb.translation = _vector(mission.charges[i].at)
		bomb.visible = false
		game.add_child(bomb)
		objectives.append(bomb)
	if h2:
		things = Things.new()
		things.setup(self)
	_reset_graph()
	announced = objective_state.duplicate()
	if is_instance_valid(game.pickup_manager):
		game.pickup_manager.mission_records = _pickup_records()
		game.pickup_manager.reload()
	print("[Campaign] %s (%s), %s" % [mission.title, mission.id, Data.DIFFICULTIES[difficulty()]])

func cleanup_round_entities():
	.cleanup_round_entities()
	flags.clear()
	prop_nodes.clear()
	things = null
	if is_instance_valid(game) and is_instance_valid(game.player) and game.player.mounted != null: game.player.leave_gun()
	if is_instance_valid(game) and is_instance_valid(game.pickup_manager): game.pickup_manager.mission_records = null

static func _vector(v): return Vector3(float(v[0]), float(v[1]), float(v[2]))

func _reset_graph():
	objective_state = []
	objective_text = []
	for item in mission.objectives:
		objective_state.append(ACTIVE if item.active else HIDDEN)
		objective_text.append(str(item.text))
	counters = []
	for item in mission.counters: counters.append([0, false])
	timers = []
	# No seconds means never by itself: every such timer would end the mission as it starts. Started by a message it fires at once.
	for item in mission.timers: timers.append(float(item.seconds) if item.auto and float(item.seconds) > 0.0 else -1.0)
	trigger_on = []
	trigger_inside = []
	for item in mission.triggers:
		trigger_on.append(bool(item.enabled))
		trigger_inside.append(false)
	spawners = []
	for item in mission.spawners: spawners.append([bool(item.active), int(item.total), float(item.first), 0.0])
	charges = []
	for item in mission.charges: charges.append([Charge.READY if item.enabled else Charge.OFF, 0.0, 0.0])
	props = []
	for item in mission.props: props.append(0)
	kills = 0
	shots = 0
	hits = 0
	people = {}
	elapsed_time = 0.0
	world = _first_world()
	_show_props()

# The mission's medkits and weapons in place of the multiplayer ones; the map's ammunition stays.
func _pickup_records():
	var records = []
	for record in game.pickup_manager.source_records(game.recovered_map.map_id):
		if not h2 and str(record.type) in ["ammo", "rocket"]: records.append(record)
	for i in range(mission.pickups.size()):
		var item = mission.pickups[i]
		var kind = {"health": "health", "grenade": "grenade", "ammo": "ammo", "rocket": "rocket"}.get(str(item.item), "")
		if kind != "":
			records.append({"id": "campaign_%d" % i, "source_id": "campaign_%d" % i, "position": item.at, "type": kind,
				"amount": 50 if kind == "health" else (1 if kind == "rocket" else int(item.amount)), "respawn": 60.0 if kind == "rocket" else 300.0, "enabled": true, "definition": str(item.item)})
	return records

# Weapons lying about in the original; anyone may take one, so they are ordinary dropped guns that stay.
func _lay_out_weapons():
	for item in mission.pickups:
		if str(item.item) in ["health", "grenade", "ammo", "rocket"]: continue
		var index = _weapon_index(str(item.item))
		if index < 0: continue
		var id = int(max(game.next_pickup_id, game.network_session.next_drop_id))
		game.network_session.next_drop_id = id + 1
		var place = _vector(item.at)
		var pickup = game.spawn_weapon_pickup(id, index, place)
		pickup.lifetime = 100000.0
		game.dropped_weapon_order.erase(id)
		if game.network_session.active: game.network_session.rpc("receive_weapon_drop", id, index, place, pickup.lifetime)

func _weapon_index(id):
	for i in range(game.weapons.size()):
		if str(game.weapons[i].id) == id: return i
	return -1

# --- the original's messages ---

func _send(pair, from = null):
	if pair.empty() or sending > 24: return # deeper than any mission goes
	sending += 1
	for message in pair[0]:
		for group in pair[1]:
			for target in listeners.get(int(group), []): _receive(str(message), target[0], target[1], from)
		if h2: _wake_scripts(str(message), pair[1])
		if message == "success" and from != null: _take_papers(from)
	sending -= 1

func _receive(message, kind, i, from = null):
	if h2 and _receive_h2(message, kind, i, from): return
	match kind:
		"objectives":
			if message == "add" and objective_state[i] == HIDDEN: objective_state[i] = ACTIVE
			elif message == "success" and objective_state[i] == ACTIVE:
				objective_state[i] = DONE
				if mission.objectives[i].primary: checkpoint_due = true
				_send(mission.objectives[i].send)
		"counters":
			if message in ["inc", "dec"]:
				counters[i][0] = max(0, counters[i][0] + (1 if message == "inc" else -1))
				if counters[i][0] >= int(mission.counters[i].goal) and not counters[i][1]:
					counters[i][1] = true
					_send(mission.counters[i].send)
		"timers":
			if message == "start" and timers[i] < 0.0: timers[i] = float(mission.timers[i].seconds)
			elif message in ["deactivate", "disable"]: timers[i] = -1.0
		"triggers":
			if message in ["enable", "activate"]: trigger_on[i] = true
			elif message in ["disable", "deactivate"]: trigger_on[i] = false
		"spawners":
			var spawner = spawners[i]
			if message in ["activate", "enable"]: spawner[0] = true
			elif message == "reset":
				# Sent every time somebody crosses the area: a squad is only filled up again after a while.
				if spawner[1] <= 0 and spawner[3] > 45.0:
					spawner[1] = int(mission.spawners[i].total)
					spawner[3] = 0.0
				spawner[0] = true
			elif message in ["deactivate", "disable"]: spawner[0] = false
			elif message == "kill":
				spawner[0] = false
				spawner[1] = 0
				for bot in game.bot_manager.active_bots:
					if bot_source.get(bot.bot_id, -1) == i and not bot.is_dead: _park(bot)
		"charges":
			if message in ["enable", "activate"] and charges[i][0] == Charge.OFF: charges[i][0] = Charge.READY
		"props":
			if message == "activate" and str(mission.props[i].wreck) != "": props[i] = 2
			elif message == "disable" and props[i] == 0: props[i] = 1
			_show_props()
		"ends":
			if message == "end": _finish(bool(mission.ends[i].win))

# Papers disappear when their objective is done, also where the original leaves that to the objective itself.
func _take_papers(trigger):
	for i in range(mission.props.size()):
		var prop = mission.props[i]
		if str(prop.wreck) == "" and props[i] == 0 and _vector(prop.at).distance_to(_vector(trigger.at)) < 3.0: props[i] = 1
	_show_props()

func _show_props():
	for i in range(prop_nodes.size()):
		if not is_instance_valid(prop_nodes[i]) or i >= props.size(): continue
		var whole = prop_nodes[i].get_node_or_null("Whole")
		var wreck = prop_nodes[i].get_node_or_null("Wreck")
		if whole: whole.visible = props[i] == 0
		if wreck: wreck.visible = props[i] == 2

# --- players ---

# [[peer id, body, position]] of everybody in the field, alive or not. Those still choosing their kit are not in it.
func _players():
	var found = []
	var net = game.network_session
	if not game.dedicated_server and is_instance_valid(game.player) and not game.player.deployment_pending:
		found.append([1, game.player, game.player.global_transform.origin])
	for peer in net.remote_players:
		if net.pending_deployments.has(int(peer)) or not net.scores.get(int(peer), {}).get("connected", true): continue
		var body = net.remote_players[peer]
		if is_instance_valid(body): found.append([int(peer), body, net.states.get(peer, {}).get("position", body.global_transform.origin)])
	return found

func _living(everybody):
	var found = []
	for entry in everybody:
		if int(entry[1].health) > 0: found.append(entry)
	return found

func _inside(trigger, at):
	var place = _vector(trigger.at)
	var away = at - place
	if trigger.has("size"):
		var local = Basis(Vector3.UP, deg2rad(float(trigger.yaw))).xform_inv(away)
		# Heroes 2 writes half the size, and a body counts, not its middle.
		if h2: return abs(local.x) <= float(trigger.size[0]) + 0.4 and abs(local.z) <= float(trigger.size[2]) + 0.4 and away.y > -max(2.5, float(trigger.size[1])) and away.y < max(3.0, float(trigger.size[1]))
		return abs(local.x) <= max(0.7, abs(float(trigger.size[0])) * 0.5) and abs(local.z) <= max(0.7, abs(float(trigger.size[2])) * 0.5) and away.y > -2.5 and away.y < max(3.0, float(trigger.size[1]))
	return Vector2(away.x, away.z).length() <= float(trigger.radius) + (0.4 if h2 else 0.0) and away.y >= float(trigger.bottom) - 1.0 and away.y <= float(trigger.top) + 1.5

func can_interact(actor, peer_id):
	if state != MatchState.ACTIVE or not is_instance_valid(actor) or actor.health <= 0: return false
	var at = actor.global_transform.origin
	return _charge_at(at) >= 0 or (h2 and (_switch_at(at) >= 0 or _station_at(at) >= 0 or peer_id in world.stations))

func _charge_at(at):
	for i in range(charges.size()):
		if charges[i][0] != Charge.READY: continue
		var away = at - _vector(mission.charges[i].at)
		if Vector2(away.x, away.z).length() <= CHARGE_RADIUS and abs(away.y) < 3.0: return i
	return -1

# --- the clock ---

func process_mode(delta):
	if mission.empty(): return
	match state:
		MatchState.WARMUP:
			# Nobody waits longer than a moment for the last one at the kit screen.
			if game.network_session.active and _players().empty(): return
			state_timer -= delta
			if state_timer <= 0.0: start_match()
		MatchState.ACTIVE: if not h2 or things != null: _run(delta) # without its objects the mission has been left
		MatchState.ROUND_END:
			state_timer -= delta
			if state_timer <= 0.0: _go_back()
		MatchState.MATCH_END: state_timer = max(0.0, state_timer - delta)

func start_match():
	if checkpoint.empty(): _begin()
	.start_match()

func _begin():
	_reset_graph()
	_lay_out_weapons()
	checkpoint = _snapshot(_vector(mission.start.at))

# The squad stands there when the mission opens, as in the original, and not only once somebody has walked on.
func _muster():
	_begin()
	if not bots_ready: _make_bots()
	_first_squad()

func _first_squad():
	var start = _vector(mission.start.at)
	var found = []
	for i in range(spawners.size()):
		var item = mission.spawners[i]
		var away = _vector(item.at).distance_to(start)
		if item.team != "Allies" or away > SQUAD_NEAR or not (spawners[i][0] or _switched_on_at(i, start)): continue
		spawners[i][0] = true
		found.append([away + (100.0 if float(item.first) > 3.0 else 0.0), i])
	found.sort_custom(self, "_nearer")
	for entry in found:
		for _n in range(int(mission.spawners[entry[1]].alive)):
			if spawners[entry[1]][1] <= 0: break
			var bot = _free_friend(entry[1])
			if bot == null: return
			_spawn(bot, entry[1])

# Areas that wake a squad when somebody stands in them, or when nobody does.
func _switched_on_at(i, start):
	for n in range(mission.triggers.size()):
		if not trigger_on[n] or h2: continue
		var trigger = mission.triggers[n]
		var pairs = [trigger.enter if _inside(trigger, start) else trigger.exit]
		if _vector(mission.spawners[i].at).distance_to(start) < 10.0: pairs = [trigger.enter, trigger.exit] # right beside the start
		for pair in pairs:
			if pair.empty() or not ("activate" in pair[0] or "reset" in pair[0]): continue
			for group in pair[1]: if group in mission.spawners[i].own: return true
	return false

func _free_friend(i):
	var best = null
	for bot in game.bot_manager.active_bots:
		if not is_instance_valid(bot) or not bot.is_dead or bot.team != "Allies" or bot_down.get(bot.bot_id, 0.0) < CORPSE_SECONDS: continue
		if best == null or str(bot.uniform.get("id")) == str(mission.spawners[i].uniform): best = bot
	return best

func _run(delta):
	if checkpoint.empty(): _begin()
	if not bots_ready: _make_bots()
	elapsed_time += delta
	var everybody = _players()
	if everybody.empty(): return
	var living = _living(everybody)
	for entry in everybody:
		_person(entry[0]).seconds += delta
		if int(entry[1].health) <= 0: _person(entry[0]).run = 0
	if living.empty():
		_lose("All players are down", false)
		return
	_run_timers(delta)
	_run_triggers(living, delta)
	_run_flags(living, delta)
	_run_charges(living, delta)
	_run_hazards(living, delta)
	if h2 and state == MatchState.ACTIVE: _run_h2(living, delta)
	_run_healing(living, delta)
	if briefing_objectives < 4.0:
		briefing_objectives += delta
		if briefing_objectives >= 4.0: _open_first_objective()
	for spawner in spawners: spawner[3] += delta
	spawn_timer -= delta
	if spawn_timer <= 0.0:
		spawn_timer = 0.25
		_run_spawners(living, 0.25)
	if checkpoint_due and state == MatchState.ACTIVE and not _doomed():
		checkpoint_due = false
		_reach_checkpoint(living)

func _run_timers(delta):
	time_remaining = 0.0
	time_limit = 0.0
	for i in range(timers.size()):
		if timers[i] < 0.0: continue
		timers[i] -= delta
		if mission.timers[i].auto or float(mission.timers[i].seconds) > 30.0:
			time_limit = float(mission.timers[i].seconds)
			time_remaining = max(0.0, timers[i])
		if timers[i] <= 0.0:
			timers[i] = -1.0
			_send(mission.timers[i].send)
			if state != MatchState.ACTIVE: return

func _run_triggers(living, delta):
	for i in range(mission.triggers.size()):
		if not trigger_on[i]:
			trigger_inside[i] = false
			continue
		var trigger = mission.triggers[i]
		if h2 and trigger.get("soldiers", false):
			if not _soldiers_there(i, living, delta): continue
			trigger_on[i] = false
			world.over[i] = true
			for pair in trigger.enter: _send(pair, trigger)
			continue
		var inside = false
		for entry in living:
			if _inside(trigger, entry[2]):
				inside = true
				break
		if inside == trigger_inside[i]: continue
		trigger_inside[i] = inside
		if h2:
			for pair in (trigger.enter if inside else [trigger.exit]): _send(pair, trigger)
			if trigger.once and (not inside or trigger.exit.empty()):
				trigger_on[i] = false
				world.over[i] = true
		else: _send(trigger.enter if inside else trigger.exit, trigger)
		if state != MatchState.ACTIVE: return

# Some missions add their first objective in an area near the start; whoever walks past it must still get one.
func _open_first_objective():
	for item in range(mission.objectives.size()):
		if objective_state[item] == ACTIVE and mission.objectives[item].primary: return
	for trigger in mission.triggers:
		for pair in (trigger.enter if h2 else [trigger.enter]):
			if pair.empty() or not "add" in pair[0]: continue
			for group in pair[1]:
				for target in listeners.get(int(group), []):
					if target[0] == "objectives" and not mission.objectives[target[1]].escape: _receive("add", target[0], target[1])
			if h2 and _primary_open(): return

func _run_flags(living, delta):
	if flags.empty(): return
	var bodies = []
	for entry in living: bodies.append([entry[2], "Allies"])
	for bot in game.bot_manager.active_bots:
		if is_instance_valid(bot) and not bot.is_dead: bodies.append([bot.global_transform.origin, bot.team])
	hold_tick += delta
	var ticks = 0
	while hold_tick >= 1.0:
		hold_tick -= 1.0
		ticks += 1
	for i in range(flags.size()):
		var flag = mission.flags[i]
		var point = flags[i]
		var held = not flag.tick.empty()
		# In the missions that ask for every point once, a taken point stays taken.
		if point.current_team == "Allies" and not held: continue
		var allies = 0
		var axis = 0
		for body in bodies:
			var away = body[0] - point.translation
			if Vector2(away.x, away.z).length() > point.capture_radius or abs(away.y) > 3.5: continue
			if body[1] == "Allies": allies += 1
			else: axis += 1
		var before = point.current_team
		point.update_capture(allies, axis, delta)
		if point.current_team != before and point.current_team != "Neutral": _send(flag.allies if point.current_team == "Allies" else flag.axis)
		if held and point.current_team == "Allies" and not point.contested:
			for _n in range(ticks): _send([["inc"], flag.tick])
		if state != MatchState.ACTIVE: return

func _holding_use(entry):
	if entry[0] == 1: return Input.is_action_pressed("use"+game.player.keys) and not game.player.menu_open and not game.player.typing_input_active()
	return game.network_session.peer_holding_use(entry[0])

func _run_charges(living, delta):
	for i in range(charges.size()):
		var charge = charges[i]
		if charge[0] == Charge.READY:
			var working = false
			for entry in living:
				if _charge_at(entry[2]) == i and _holding_use(entry): working = true
			charge[1] = charge[1] + delta if working else 0.0
			if charge[1] >= PLANT_SECONDS:
				charge[0] = Charge.ARMED
				charge[2] = FUSE_SECONDS
				if h2: _send(mission.charges[i].planted)
		elif charge[0] == Charge.ARMED:
			charge[2] -= delta
			if charge[2] <= 0.0:
				charge[0] = Charge.BLOWN
				for pair in mission.charges[i].blast: _send(pair)
		if state != MatchState.ACTIVE: return

func _run_hazards(living, delta):
	hazard_tick -= delta
	if hazard_tick > 0.0: return
	hazard_tick = 1.0
	for hazard in mission.hazards:
		for entry in living:
			if entry[2].distance_to(_vector(hazard.at)) > float(hazard.radius) + 0.8: continue
			var amount = soften(float(hazard.damage) * 0.5)
			if entry[1] == game.player: game.player.take_hit(amount, null, "hazard")
			else: entry[1].take_hit(amount)
			note_wound(entry[0])
			_after_hurt(entry)

# The host decides over everybody's health, its own player's included.
func _after_hurt(entry):
	var net = game.network_session
	if not net.active: return
	net.server_health[entry[0]] = int(entry[1].health)
	net.rpc("receive_player_health_sync", entry[0], int(entry[1].health), int(entry[1].health) <= 0)

# --- checkpoints ---

# The multiplayer routes leave out what lies outside the multiplayer ground, so each mission has its own (tools/generate_bot_routes.gd --campaign).
func _use_routes():
	var manager = game.bot_manager
	var routes = Data.routes(mission.id)
	if routes.empty() or manager.nav_routes_id == mission.id: return
	manager.use_routes(routes, mission.id)

func _snapshot(place):
	# Whoever is still standing goes away at a restart, so he counts as one who has yet to come: the fights that a door waits
	# for could not be finished without him.
	var left = spawners.duplicate(true)
	var friends = []
	for bot in game.bot_manager.active_bots:
		var i = bot_source.get(bot.bot_id, -1)
		if is_instance_valid(bot) and not bot.is_dead and i >= 0 and i < left.size():
			left[i][1] += 1
			if bot.team == "Allies": friends.append(i)
	return {"place": place, "friends": friends, "objectives": objective_state.duplicate(), "counters": counters.duplicate(true), "timers": timers.duplicate(), "triggers": trigger_on.duplicate(),
		"spawners": left, "charges": charges.duplicate(true), "props": props.duplicate(), "world": world.duplicate(true), "flags": _flag_owners(), "kills": kills, "shots": shots, "hits": hits, "people": people.duplicate(true)}

func _flag_owners():
	var owners = []
	for point in flags: owners.append(point.current_team if point.progress >= 1.0 else "Axis")
	return owners

func _reach_checkpoint(living):
	# where the work was done: the living player nearest to the objective just finished
	var place = living[0][2]
	var nearest = INF
	for i in range(objective_state.size()):
		if objective_state[i] != DONE or checkpoint.objectives[i] == DONE: continue
		for entry in living:
			var away = entry[2].distance_to(_vector(mission.objectives[i].at))
			if away < nearest:
				nearest = away
				place = entry[2]
	checkpoint = _snapshot(place)
	# Everybody who fell comes back at the side of the others.
	for entry in _players():
		if int(entry[1].health) <= 0: _revive(entry[0])
	print("[Campaign] Checkpoint at ", place)

func _revive(peer):
	if game.network_session.active: game.network_session.server_respawn_at[int(peer)] = 0.0
	else:
		var spot = get_spawn_point("Allies", peer)
		game.player.apply_server_spawn(spot[0], spot[1])

func _lose(reason, from_the_start):
	if state != MatchState.ACTIVE: return
	state = MatchState.ROUND_END
	state_timer = RESTART_SECONDS
	if from_the_start: checkpoint = {}
	var start = checkpoint.empty() or checkpoint.objectives == _first_states()
	notice = "Restarting the mission" if start else "Returning to the last checkpoint"
	end_reason = reason

func _first_states():
	var first = []
	for item in mission.objectives: first.append(ACTIVE if item.active else HIDDEN)
	return first

func _go_back():
	restarts += 1
	for bot in game.bot_manager.active_bots:
		if is_instance_valid(bot): _park(bot)
	for grenade in game.active_grenades.keys(): game.remove_grenade(grenade)
	# What fell in the lost try is not there; what the mission itself lays out is again.
	for id in game.weapon_pickups.keys():
		game.remove_weapon_pickup(id)
		if game.network_session.active: game.network_session.rpc("remove_weapon_pickup", id)
	game.network_session.pending_weapon_drops.clear()
	_lay_out_weapons()
	if checkpoint.empty():
		_reset_graph()
		for point in flags: point.set_ownership("Axis", 1.0)
		checkpoint = _snapshot(_vector(mission.start.at))
		briefing_objectives = 0.0
	else:
		objective_state = checkpoint.objectives.duplicate()
		counters = checkpoint.counters.duplicate(true)
		timers = checkpoint.timers.duplicate()
		trigger_on = checkpoint.triggers.duplicate()
		spawners = checkpoint.spawners.duplicate(true)
		charges = checkpoint.charges.duplicate(true)
		props = checkpoint.props.duplicate()
		world = checkpoint.world.duplicate(true)
		for i in range(world.get("stations", []).size()): world.stations[i] = 0
		for i in range(timers.size()):
			if h2 and timers[i] > 0.0 and float(mission.timers[i].seconds) > LAST_CHANCE: timers[i] = max(timers[i], LAST_CHANCE)
		kills = checkpoint.kills
		shots = checkpoint.shots
		hits = checkpoint.hits
		people = checkpoint.people.duplicate(true)
		for i in range(flags.size()): flags[i].set_ownership(checkpoint.flags[i], 1.0)
		if checkpoint.objectives == _first_states(): briefing_objectives = 0.0
	for i in range(trigger_inside.size()): trigger_inside[i] = false
	checkpoint_due = false
	_show_props()
	if is_instance_valid(game.pickup_manager): game.pickup_manager.reload()
	notice = ""
	state = MatchState.ACTIVE
	respawn_all_players()
	_squad_back()
	emit_signal("match_state_changed", state)

# Those of the squad who were up at the checkpoint come back with the players.
func _squad_back():
	if checkpoint.objectives == _first_states() and checkpoint.get("friends", []).empty():
		_first_squad()
		return
	var slot = 1 + game.network_session.remote_players.size()
	for i in checkpoint.friends:
		var bot = _free_friend(i)
		if bot == null or spawners[i][1] <= 0: continue
		beside[bot.bot_id] = _spot(checkpoint.place, slot)
		_spawn(bot, i)
		beside.erase(bot.bot_id)
		slot += 1

# Only people: the enemy comes from the mission's own spawn points.
func respawn_all_players(_staged = false):
	if not bots_ready and not mission.empty() and authority(): _make_bots()
	var net = game.network_session
	if net.active:
		if not net.dedicated: _place(1)
		for peer in net.remote_players.keys(): _place(int(peer))
	else: _revive(1)
	if checkpoint.empty() and not mission.empty() and authority(): _muster()

func _place(peer):
	var net = game.network_session
	var spot = get_spawn_point("Allies", peer)
	if peer == 1: game.player.apply_server_spawn(spot[0], spot[1])
	else: net.remote_players[peer].respawn_at(spot[0], spot[1])
	net.reset_player_life(peer, spot[0], spot[1])
	net.rpc("receive_respawn", peer, spot[0], spot[1])
	net.rpc("receive_player_health_sync", peer, 100, false)

# At the last checkpoint, or beside a comrade who is still up; at the original's own starting place in the beginning.
func get_spawn_point(_team, peer_id = 0):
	if mission.empty(): return .get_spawn_point(_team, peer_id)
	var place = checkpoint.place if checkpoint.has("place") else _vector(mission.start.at)
	var started = checkpoint.has("place") and checkpoint.objectives != _first_states()
	if started and state == MatchState.ACTIVE:
		# whoever is up and nearest to it
		var nearest = INF
		for entry in _living(_players()):
			var away = entry[2].distance_to(checkpoint.place)
			if entry[0] != int(peer_id) and away < nearest:
				nearest = away
				place = entry[2]
	return [_free_spot(place, int(peer_id)), _yaw_to_goal(place) if started else deg2rad(float(mission.start.yaw))]

# Players stand next to each other, never in each other: the nearest walkable places round the point, one for each.
func _free_spot(place, peer):
	var order = [1]
	for id in game.network_session.remote_players: order.append(int(id))
	order.sort()
	return _spot(place, int(max(0, order.find(peer))))

func _spot(place, slot):
	var manager = game.bot_manager
	var first = manager.standing_at(place + Vector3(0, 0.3, 0))
	if slot == 0 and first.distance_to(place) < 2.5: return first
	var taken = []
	# round the point itself, where one can walk straight across: behind the wall of a small room there are walk points too
	for ring in [1.1, 2.0, 3.0]:
		for turn in range(8):
			var point = manager.standing_at(first + Vector3(ring, 0.3, 0).rotated(Vector3.UP, turn * PI / 4.0))
			if abs(point.y - first.y) > 1.0 or not manager._standable(point) or not manager.can_traverse(first, point): continue
			var apart = true
			for other in taken: apart = apart and other.distance_to(point) > 0.9
			if not apart: continue
			taken.append(point)
			if taken.size() >= max(1, slot): return point
	if manager.nav_graph_ready:
		for entry in manager._nearest_nav_points(place, 24):
			var point = manager.nav_points[entry[1]]
			if abs(point.y - place.y) > 2.2 or not manager._standable(point): continue
			var apart = first.distance_to(point) > 0.9
			for other in taken: apart = apart and other.distance_to(point) > 0.9
			if not apart: continue
			taken.append(point)
			if taken.size() >= max(1, slot): return point
	return first + Vector3(0.9 * (slot % 2 * 2 - 1), 0, 0.9 * (slot / 2)) if slot > 0 else first

func _yaw_to_goal(place):
	var ahead = goals()
	if ahead.empty(): return deg2rad(float(mission.start.yaw))
	var away = ahead[0][0] - place
	return atan2(-away.x, -away.z)

# --- soldiers ---

# The bodies are made once, while the mission starts, and used again and again: loading a soldier in a fight costs a long frame.
func _make_bots():
	bots_ready = true
	_use_routes()
	if not bot_source.empty() and not game.bot_manager.active_bots.empty():
		# The former host left: its soldiers are here already and go on where they were.
		for bot in game.bot_manager.active_bots: bot_down[bot.bot_id] = 1000.0 if bot.is_dead else 0.0
		return
	bot_source.clear()
	bot_down.clear()
	bot_home.clear()
	var manager = game.bot_manager
	manager.clear_bots()
	if has_node("/root/AssetLibrary"): get_node("/root/AssetLibrary").prewarm_character_clips()
	var humans = 1 + game.network_session.remote_players.size()
	var limit = int(min(preload("res://scripts/performance_options.gd").max_bots(), 14))
	var wanted = {"Allies": {}, "Axis": {}}
	var most = {"Allies": 0, "Axis": 0}
	for item in mission.spawners:
		var kit = str(item.uniform) + "|" + str(item.weapon)
		wanted[item.team][kit] = wanted[item.team].get(kit, 0) + 1
		most[item.team] += int(item.alive)
	var friends = int(min(most.Allies, max(0, (4 if limit > 8 else 3) - humans)))
	var enemies = int(min(most.Axis, limit - friends))
	var number = 0
	for team in ["Axis", "Allies"]:
		var room = enemies if team == "Axis" else friends
		var kits = wanted[team].keys()
		var made = {}
		for kit in kits: made[kit] = 0
		for _n in range(room):
			# the kit that is furthest behind its share of the mission's squads
			var best = ""
			var score = -1.0
			for kit in kits:
				var need = float(wanted[team][kit]) / float(made[kit] + 1)
				if need > score:
					score = need
					best = kit
			if best == "": break
			made[best] += 1
			_make_bot(manager, number, team, best.split("|"))
			number += 1
	manager.bot_count = number
	var guns = manager.prepare_dropped_guns(false)
	if guns is GDScriptFunctionState: yield(guns, "completed")

func _make_bot(manager, number, team, kit):
	var library = get_node_or_null("/root/AssetLibrary")
	var uniform = library.uniforms[0]
	for entry in library.uniforms:
		if str(entry.get("id")) == kit[0]: uniform = entry
	var index = int(max(0, _weapon_index(kit[1])))
	var bot = KinematicBody.new()
	bot.set_script(manager.BotAgentScript)
	bot.configure(game, 1000 + number, manager.available_name(team), team, uniform, game.weapons[index], index)
	if is_instance_valid(game.audio_manager): game.audio_manager.prewarm_combat_audio([kit[1]])
	game.hold_weapon_scene(game.weapons[index].get("path", ""))
	bot.translation = _vector(mission.start.at) - Vector3(0, 40, 0)
	game.add_child(bot)
	manager.active_bots.append(bot)
	game.network_session.scores[bot.bot_id] = {"name": bot.bot_name, "team": team, "kills": 0, "deaths": 0, "score": 0, "ping": 0, "is_bot": true}
	_park(bot)

# Out of the mission until a spawn point asks for a body.
func _park(bot):
	bot.is_dead = true
	bot.health = 0
	bot.state = bot.BotState.DEAD
	bot.current_target = null
	bot.velocity = Vector3.ZERO
	bot.collision_layer = 0
	bot.collision_mask = 0
	if is_instance_valid(bot.collider): bot.collider.set_deferred("disabled", true)
	if is_instance_valid(bot.actor): bot.actor.visible = false
	bot.global_transform.origin = _vector(mission.start.at) - Vector3(0, 40, 0)
	bot.previous_position = bot.global_transform.origin
	bot.current_position = bot.global_transform.origin
	bot_source.erase(bot.bot_id)
	bot_down[bot.bot_id] = 1000.0

func _distance_to_living(at, living):
	var nearest = INF
	for entry in living: nearest = min(nearest, at.distance_to(entry[2]))
	return nearest

func _run_spawners(living, delta):
	var free = {"Allies": [], "Axis": []}
	var up = {}
	for bot in game.bot_manager.active_bots:
		if not is_instance_valid(bot): continue
		if bot.is_dead:
			bot_down[bot.bot_id] = bot_down.get(bot.bot_id, 0.0) + delta
			if bot_down[bot.bot_id] >= CORPSE_SECONDS: free[bot.team].append(bot)
		else:
			var source = bot_source.get(bot.bot_id, -1)
			up[source] = up.get(source, 0) + 1
	var waiting = []
	for i in range(spawners.size()):
		var spawner = spawners[i]
		var item = mission.spawners[i]
		if not spawner[0] or spawner[1] <= 0 or up.get(i, 0) >= int(item.alive): continue
		spawner[2] -= delta
		if spawner[2] > 0.0: continue
		var distance = _distance_to_living(_vector(item.at), living)
		if distance < 4.0: continue # never on top of a player
		waiting.append([distance, i])
	waiting.sort_custom(self, "_nearer")
	for entry in waiting:
		var item = mission.spawners[entry[1]]
		var pool = free[item.team]
		if pool.empty():
			var idle = _idle_bot(item.team, living, entry[0])
			if idle == null: continue
			spawners[bot_source[idle.bot_id]][1] += 1
			_park(idle)
			pool.append(idle)
		var chosen = pool[0]
		for bot in pool:
			if str(bot.uniform.get("id")) == str(item.uniform):
				chosen = bot
				if str(bot.weapon_id) == str(item.weapon): break
		pool.erase(chosen)
		_spawn(chosen, entry[1])
		return # one a tick, so no frame has to do more than one

func _nearer(a, b): return a[0] < b[0]

# All bodies in use: one that is far from everybody goes to where the players are.
func _idle_bot(team, living, nearer_than):
	var best = null
	if h2 and team == "Allies":
		# The squad a new part of the story needs comes before one whose part is over.
		var most = 0.0
		for bot in game.bot_manager.active_bots:
			if not is_instance_valid(bot) or bot.is_dead or bot.team != team or not bot_source.has(bot.bot_id): continue
			var here = bot.global_transform.origin
			var worth = _distance_to_living(here, living) + (0.0 if spawners[bot_source[bot.bot_id]][0] else 100.0)
			if worth <= max(most, 25.0) or _seen(here, living): continue
			most = worth
			best = bot
		return best
	var furthest = max(45.0, nearer_than + 25.0)
	for bot in game.bot_manager.active_bots:
		if not is_instance_valid(bot) or bot.is_dead or bot.team != team or is_instance_valid(bot.current_target) or not bot_source.has(bot.bot_id): continue
		var distance = _distance_to_living(bot.global_transform.origin, living)
		if distance > furthest:
			furthest = distance
			best = bot
	return best

func _spawn(bot, i):
	var item = mission.spawners[i]
	var spawner = spawners[i]
	spawner[1] -= 1
	if h2 and not world.born[i]:
		world.born[i] = true
		world.birth[i] = elapsed_time
		_send(item.birth)
	spawner[2] = rand_range(float(item.again[0]), float(item.again[1])) + 0.5
	bot_source[bot.bot_id] = i
	bot_down[bot.bot_id] = 0.0
	bot_home[bot.bot_id] = _home(i)
	if str(bot.weapon_id) != str(item.weapon):
		var index = _weapon_index(str(item.weapon))
		if index >= 0:
			bot.weapon = game.weapons[index]
			bot.weapon_index = index
			bot._init_weapon_stats()
	bot.respawn()
	bot.invulnerable_timer = 0.0
	if bot.team == "Axis":
		bot.weapon_damage = max(1, int(round(float(game.player.get_weapon_stat(bot.weapon_id, "damage", 25)))))
		bot.aim_accuracy = AIM[difficulty()]

# Asked by bot_manager.gd when a body comes up.
func bot_spawn(bot):
	var i = bot_source.get(bot.bot_id, -1)
	if i < 0: return null
	if beside.has(bot.bot_id): return [beside[bot.bot_id], checkpoint_yaw(), true]
	var item = mission.spawners[i]
	return [_ground(_vector(item.at)), deg2rad(float(item.yaw)), true]

func checkpoint_yaw(): return _yaw_to_goal(checkpoint.place)

func _ground(at):
	# Only ground that a walk point can be reached from: inside a wall there may be floor too.
	var manager = game.bot_manager
	var place = manager.standing_at(at + Vector3(0, 0.4, 0))
	var near = manager._nearest_nav_points(at, 8)
	if manager._standable(place):
		if h2: return place # all of them have floor; some posts are cut off from the paths on purpose
		for entry in near:
			if manager.can_traverse(place, manager.nav_points[entry[1]]): return place
	for entry in near:
		var point = manager.nav_points[entry[1]]
		if abs(point.y - at.y) < 2.5: return point
	return place if near.empty() else manager.nav_points[near[0][1]]

# Where the squad belongs: its own places in the original.
func _home(i):
	var item = mission.spawners[i]
	var choices = []
	for place in mission.places:
		if h2:
			if str(place.squad) == str(item.party): choices.append(_vector(place.at))
			continue
		for group in place.own:
			if group in item.own:
				choices.append(_vector(place.at))
				break
	return _vector(item.at) if choices.empty() else choices[randi() % choices.size()]

func bot_goal(bot):
	var manager = game.bot_manager
	var nearest = null
	var distance = INF
	for entry in _living(_players()):
		var away = bot.global_transform.origin.distance_to(entry[2])
		if away < distance:
			distance = away
			nearest = entry[2]
	if bot.team == "Allies":
		# The squad stays with the players.
		return null if nearest == null else manager.point_in_zone(nearest, 7.0)
	for i in range(flags.size()):
		if flags[i].current_team == "Allies" and not mission.flags[i].tick.empty() and randf() < 0.7: return manager.point_in_zone(flags[i].translation, flags[i].capture_radius)
	if nearest != null and distance < 45.0 and randf() < 0.35: return manager.point_in_zone(nearest, 10.0)
	return manager.point_in_zone(bot_home.get(bot.bot_id, bot.global_transform.origin), 5.0)

# --- what the players did ---

func _person(peer):
	if not people.has(int(peer)):
		people[int(peer)] = {"kills": 0, "headshots": 0, "shots": 0, "hits": 0, "wounds": 0, "streak": 0, "run": 0, "seconds": 0.0, "pistol": 0, "smg": 0, "lmg": 0, "rifle": 0, "sniper": 0, "shotgun": 0, "rocket": 0, "grenade": 0, "melee": 0, "mounted": 0, "deaths": 0}
	return people[int(peer)]

static func weapon_class(id):
	id = str(id).to_lower()
	if id.begins_with("pistol"): return "pistol"
	if id.begins_with("smg"): return "smg"
	if id.begins_with("mmg"): return "mounted"
	if id.begins_with("mg_"): return "lmg"
	if "scoped" in id: return "sniper"
	if "shotgun" in id: return "shotgun"
	if id.begins_with("rifle"): return "rifle"
	if id.begins_with("misc"): return "rocket"
	return "grenade" if id.begins_with("grenade") else ""

func _held(peer):
	var index = game.player.current_weapon if int(peer) == 1 else int(game.network_session.states.get(int(peer), {}).get("weapon", 0))
	return str(game.weapons[index].id) if index >= 0 and index < game.weapons.size() else ""

func note_shot(peer):
	if state != MatchState.ACTIVE: return
	shots += 1
	_person(peer).shots += 1

# A shot is one hit, however many pellets land; grenades and rifle butts are no shots.
func note_hit(peer):
	if state != MatchState.ACTIVE or kill_cause != "" or last_hit_frame.get(int(peer), -1) == Engine.get_idle_frames(): return
	last_hit_frame[int(peer)] = Engine.get_idle_frames()
	hits += 1
	_person(peer).hits += 1

func note_headshot(peer):
	if state == MatchState.ACTIVE: _person(peer).headshots += 1

func on_player_killed(killer_id, victim_id, _headshot):
	if state != MatchState.ACTIVE: return
	var source = bot_source.get(int(victim_id), -1)
	if int(victim_id) < 1000:
		_person(victim_id).run = 0
		_person(victim_id).deaths += 1
		return
	bot_down[int(victim_id)] = 0.0
	if source < 0: return
	if str(mission.spawners[source].team) == "Axis" and int(killer_id) > 0 and int(killer_id) < 1000:
		kills += 1
		var person = _person(killer_id)
		person.kills += 1
		person.run += 1
		person.streak = max(person.streak, person.run)
		var kind = kill_cause if kill_cause != "" else weapon_class(_held(killer_id))
		if person.has(kind): person[kind] += 1
	_send(mission.spawners[source].death)

func note_wound(peer):
	if state == MatchState.ACTIVE: _person(peer).wounds += 1

func accuracy(): return int(round(100.0 * hits / shots)) if shots > 0 else 0

# --- the end ---

func _finish(won):
	if state != MatchState.ACTIVE: return
	if not won:
		_lose("Out of time", true)
		return
	for i in range(mission.objectives.size()):
		if h2 and mission.objectives[i].primary and mission.objectives[i].carried: objective_state[i] = DONE
	var found = 0
	var total = 0
	for i in range(mission.objectives.size()):
		if mission.objectives[i].primary: continue
		total += 1
		if objective_state[i] == DONE: found += 1
	result = {"won": true, "game": mission.game, "mission": mission.id, "kind": mission.kind, "difficulty": difficulty(), "secondary": found, "secondary_total": total, "secondary_ok": found == total,
		"accuracy": accuracy(), "accuracy_goal": int(mission.accuracy), "accuracy_ok": accuracy() >= int(mission.accuracy), "kills": kills, "kills_goal": int(mission.kills), "kills_ok": kills >= int(mission.kills), "people": people.duplicate(true), "seconds": int(elapsed_time)}
	if game.network_session.active and authority(): game.network_session.films.mission_over(result)
	end_match("Allies")
	_record()

func _record():
	if recorded or result.empty(): return
	recorded = true
	if game.dedicated_server: return
	var me = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	var progress = preload("res://scripts/campaign_progress.gd").new(game.saved("campaign.json"))
	result["new_awards"] = progress.record(result, result.people.get(me, {}))

func result_lines():
	if result.empty(): return []
	var lines = ["%s: %s Medal" % [Data.DIFFICULTIES[int(result.difficulty)], Data.MEDALS[Data.medal(result)]],
		"Secondary Objectives %d/%d    Accuracy %d%% (%d%%)    Kills %d (%d)" % [result.secondary, result.secondary_total, result.accuracy, result.accuracy_goal, result.kills, result.kills_goal]]
	if not result.get("new_awards", []).empty(): lines.append("New: " + PoolStringArray(result.new_awards).join(", "))
	return lines

func check_win_conditions(): pass
func on_time_expired(): pass

# --- for the display ---

# [[place, primary]] of what is still to be done, for the compass. Capture points show themselves.
func goals():
	var found = []
	if mission.empty(): return found
	if h2: return _goals_h2()
	for i in range(mission.objectives.size()):
		if i >= objective_state.size() or objective_state[i] != ACTIVE: continue
		var item = mission.objectives[i]
		var place = _vector(item.at)
		if item.primary and not flags.empty() and not item.escape: continue
		found.append([place, bool(item.primary)])
	found.sort_custom(self, "_primary_first")
	return found

func _primary_first(a, b): return a[1] and not b[1]

# The counter somebody is holding points for: [now, goal], or nothing.
func hold_progress():
	for flag in mission.get("flags", []):
		for group in flag.tick:
			for target in listeners.get(int(group), []):
				if target[0] == "counters": return [int(min(counters[target[1]][0], mission.counters[target[1]].goal)), int(mission.counters[target[1]].goal)]
	return []

func charge_near(at):
	var i = _charge_at(at)
	return null if i < 0 else [i, clamp(charges[i][1] / PLANT_SECONDS, 0.0, 1.0)]

# --- everybody's copy ---

func get_network_sync_state():
	var data = .get_network_sync_state()
	sync_count += 1
	var shared = {"o": PoolByteArray(objective_state), "p": PoolByteArray(props), "h": charges.duplicate(true), "k": [kills, shots, hits], "n": notice, "c": counters.duplicate(true), "s": _flag_owners()}
	if h2: shared["w"] = [PoolByteArray(world.objects), PoolByteArray(world.beads), PoolByteArray(world.blasts), PoolByteArray(world.switches), world.stations.duplicate()]
	# Everything a new host would need, once a second.
	if sync_count % 10 == 1:
		shared["deep"] = {"timers": timers.duplicate(), "triggers": trigger_on.duplicate(), "spawners": spawners.duplicate(true), "checkpoint": checkpoint.duplicate(true), "people": people.duplicate(true), "time": elapsed_time, "bots": bot_source.duplicate(), "world": world.duplicate(true)}
	if state == MatchState.MATCH_END: shared["result"] = result
	data.mode_state = shared
	data.limits = {"score_limit": score_limit, "time_limit": int(time_limit), "round_limit": 1}
	data.objectives = []
	for point in flags: data.objectives.append(preload("res://scripts/objectives/network_state.gd").capture(game, point))
	return data

func apply_network_sync_state(data):
	.apply_network_sync_state(data)
	var shared = data.get("mode_state", {}) if data is Dictionary else {}
	if not shared is Dictionary or not shared.has("o") or shared.o.size() != objective_state.size(): return
	time_limit = float(data.get("limits", {}).get("time_limit", 0))
	time_remaining = float(data.get("time_remaining", 0.0))
	objective_state = Array(shared.o)
	props = Array(shared.p)
	charges = shared.h
	counters = shared.c
	kills = int(shared.k[0])
	shots = int(shared.k[1])
	hits = int(shared.k[2])
	notice = str(shared.n)
	if shared.has("deep"):
		timers = shared.deep.timers
		trigger_on = shared.deep.triggers
		spawners = shared.deep.spawners
		checkpoint = shared.deep.checkpoint
		people = shared.deep.people
		if not bots_ready: bot_source = shared.deep.bots
		elapsed_time = float(shared.deep.time)
		if h2: world = shared.deep.world
	if h2 and shared.has("w"):
		world.objects = Array(shared.w[0])
		world.beads = Array(shared.w[1])
		world.blasts = Array(shared.w[2])
		world.switches = Array(shared.w[3])
		world.stations = shared.w[4]
	_show_props()
	if state == MatchState.MATCH_END and shared.has("result"):
		if result.empty(): result = shared.result
		_record()

# Charges, sounds and messages follow the shared state, on the host as on every other machine.
var seen_charges = []
func _process(delta):
	if mission.empty() or not is_instance_valid(game): return
	if h2: _show_h2(delta)
	for i in range(charges.size()):
		if i >= seen_charges.size(): seen_charges.append(charges[i][0])
		var now = int(charges[i][0])
		var bomb = game.get_node_or_null("CampaignCharge_%d" % i)
		if bomb: bomb.visible = now == Charge.ARMED
		if now == Charge.BLOWN and seen_charges[i] == Charge.ARMED:
			var effects = game.get_node_or_null("TracerManager")
			if is_instance_valid(effects): effects.add_explosion(_vector(mission.charges[i].at))
			if is_instance_valid(game.audio_manager): game.audio_manager.play_explosion(_vector(mission.charges[i].at))
		seen_charges[i] = now
	if state != MatchState.ACTIVE or not is_instance_valid(game.hud):
		shown_active = false
		return
	if not shown_active: # what is to be done, at every start and return
		shown_active = true
		notices.clear()
		announced.clear()
		for side in objective_state: announced.append(DONE if side == DONE else HIDDEN)
		quiet_until = OS.get_ticks_msec() + 6000
		tally = {}
		hinted.clear()
		counted.clear()
		for counter in counters: counted.append(int(counter[0]))
	_count()
	if h2: _hint()
	# What a mission begins with is on the list; only what comes up later is a piece of news.
	for i in range(objective_state.size()):
		if i >= announced.size(): announced.append(HIDDEN)
		if objective_state[i] == announced[i]: continue
		var kind = "Primary" if mission.objectives[i].primary else "Secondary"
		if objective_state[i] == DONE:
			_note("Objective Complete", i, 0)
			game.voices.to_players("RALY")
		elif objective_state[i] == ACTIVE and announced[i] == HIDDEN and OS.get_ticks_msec() > quiet_until: _note(("Escape" if mission.objectives[i].escape else kind) + " Objective Added", i, 1 if mission.objectives[i].primary else 2)
		announced[i] = objective_state[i]

# The original names these only when they are done: script -> objective, shown from the script's start.
const EARLY = {"h2_1_102": {1: 8}}
# What a marker wants where the objective's own words leave it open: marker -> words.
const HINTS = {"h2_1_102": {8: "Destroy the marked fuel tank with the Panzerschreck"}}
var hinted = {}
func _hint():
	var words = HINTS.get(str(mission.id), {})
	for i in words:
		var on = i < world.beads.size() and world.beads[i] == 1
		if on and not hinted.get(i, false): notices.append({"heading": "Primary Objective", "words": words[i], "primary": true, "since": -1, "at": OS.get_ticks_msec(), "rank": 1, "done": false})
		hinted[i] = on

var quiet_until = 0
var counted = []
var tally = {} # for campaign_hud.gd: how far something counted has come, for a few seconds after each step

func _count():
	for i in range(counters.size()):
		if i >= counted.size(): counted.append(0)
		var now = int(counters[i][0])
		if now == counted[i]: continue
		var up = now > counted[i]
		counted[i] = now
		var goal = int(mission.counters[i].goal)
		if up and goal > 1 and goal <= 60 and now <= goal and _counts_for_objective(i): tally = {"now": now, "goal": goal, "since": OS.get_ticks_msec()}

func _counts_for_objective(i):
	var send = mission.counters[i].send
	if send.empty() or not "success" in send[0]: return false
	for group in send[1]:
		for target in listeners.get(int(group), []):
			if target[0] == "objectives" and objective_state[target[1]] != HIDDEN and not mission.objectives[target[1]].escape: return true
	return false

var sounded_at = -10000
var notices = [] # for campaign_hud.gd: messages still to be shown, one after the other

# What is done comes before what is new, and primary objectives before secondary ones. A new one that has only just come up steps back.
func _note(heading, i, rank):
	var at = notices.size()
	while at > 0 and notices[at - 1].rank > rank and (notices[at - 1].since < 0 or OS.get_ticks_msec() - notices[at - 1].since < 1000): at -= 1
	if at < notices.size(): notices[at].since = -1
	notices.insert(at, {"heading": heading, "words": objective_text[i], "primary": bool(mission.objectives[i].primary), "since": -1, "at": OS.get_ticks_msec(), "rank": rank, "done": rank == 0})

var shown_active = false

# --- Heroes 2: doors, safes, guns, timed scripts ---

func _first_world():
	var made = {"over": [], "ends": [], "scripts": [], "objects": [], "hits": [], "beads": [], "stations": [], "switches": [], "checkpoints": [], "blasts": [], "arrived": [], "born": [], "birth": [], "stopped": []}
	if not h2: return {}
	for _n in mission.triggers: made.over.append(false)
	for item in mission.ends: made.ends.append(bool(item.on))
	for _n in mission.scripts: made.scripts.append([-1, 0.0, -1]) # step, seconds left, trigger that started it
	for _n in mission.objects:
		made.objects.append(Things.WHOLE)
		made.hits.append(0.0)
	for item in mission.beads: made.beads.append(1 if item.on else 0)
	for _n in mission.stations: made.stations.append(0)
	for _n in mission.switches: made.switches.append(0)
	for _n in mission.checkpoints: made.checkpoints.append(false)
	for _n in mission.blasts: made.blasts.append(0)
	# A squad only goes to a place once a message opened it; the first ones are open from the start.
	made["opened"] = []
	for item in mission.places:
		made.arrived.append(false)
		made.opened.append(0.0 if item.own.empty() else -1.0)
	for _n in mission.spawners:
		made.born.append(false)
		made.birth.append(0.0)
	for _n in mission.counters: made.stopped.append(false)
	return made

# True: dealt with here. What it leaves alone means the same as in Heroes 1.
func _receive_h2(message, kind, i, from):
	match kind:
		"objectives":
			if message in ["add", "activate"]:
				if objective_state[i] == HIDDEN:
					objective_state[i] = ACTIVE
					_send(mission.objectives[i].shown)
			elif message == "success" and objective_state[i] != DONE:
				objective_state[i] = DONE
				if mission.objectives[i].primary: checkpoint_due = true
				_send(mission.objectives[i].send)
			return true
		"counters":
			if message in ["deactivate", "disable", "kill", "retire"]: world.stopped[i] = true
			elif message in ["activate", "enable"]: world.stopped[i] = false
			elif not world.stopped[i]: return false
			return true
		"timers":
			if message == "activate" and timers[i] < 0.0: timers[i] = float(mission.timers[i].seconds)
			elif message == "stop": timers[i] = -1.0
			else: return false
			return true
		"triggers": return world.over[i] and message in ["activate", "enable"]
		"spawners":
			if not message in ["kill", "retire"]: return false
			# Out of the mission; those in somebody's sight fight on to the end.
			spawners[i][0] = false
			if message == "kill": spawners[i][1] = 0
			var living = _living(_players())
			for bot in game.bot_manager.active_bots:
				if bot_source.get(bot.bot_id, -1) == i and not bot.is_dead and _distance_to_living(bot.global_transform.origin, living) > 30.0: _park(bot)
			return true
		"charges":
			if message in ["deactivate", "disable", "kill"] and charges[i][0] == Charge.READY: charges[i][0] = Charge.OFF
			else: return false
			return true
		"relays":
			if message in mission.relays[i].when: _send(mission.relays[i].send)
			return true
		"scripts":
			if message in mission.scripts[i].start: _start_script(i, from)
			return true
		"objects":
			var item = mission.objects[i]
			if message == "activate":
				if item.kind == "door": _open_door(i)
				else: _break_object(i)
			elif message == "disable" and item.kind == "object" and world.objects[i] == Things.WHOLE: world.objects[i] = Things.GONE
			return true
		"ends":
			if message in ["activate", "enable"]: world.ends[i] = true
			else: return false
			return true
		"beads":
			if message in ["activate", "enable", "show"]: world.beads[i] = 1
			elif message in ["deactivate", "disable", "kill", "hide"]: world.beads[i] = 0
			return true
		"places":
			if message in ["activate", "enable"] and world.opened[i] < 0.0: world.opened[i] = elapsed_time
			return true
		"blasts":
			if message == "activate": world.blasts[i] = (int(world.blasts[i]) + 1) % 250
			return true
	return false

func _start_script(i, from):
	var script = world.scripts[i]
	if script[0] >= 0: return # it runs, or it has run
	var part = EARLY.get(str(mission.id), {}).get(i, -1)
	if part >= 0 and objective_state[part] == HIDDEN: objective_state[part] = ACTIVE
	world.scripts[i] = [0, 0.0, mission.triggers.find(from) if from != null else -1]

func _wake_scripts(message, groups):
	for i in range(mission.scripts.size()):
		var step = world.scripts[i][0]
		if step < 0 or step >= mission.scripts[i].steps.size(): continue
		var item = mission.scripts[i].steps[step]
		if item.do != "until" or str(item.message) != message: continue
		for group in groups:
			if group in item.own:
				world.scripts[i][0] = step + 1
				break

func _run_scripts(living, delta):
	for i in range(mission.scripts.size()):
		var item = mission.scripts[i]
		var script = world.scripts[i]
		if script[0] < 0:
			if not item.near: continue
			var close = false
			for entry in living: close = close or _inside(item, entry[2])
			if not close: continue
			script[0] = 0
		var guard = 0
		while script[0] < item.steps.size() and guard < 64:
			guard += 1
			var step = item.steps[script[0]]
			if step.do == "until": break
			if step.do == "wait":
				script[1] += delta if guard == 1 else 0.0
				if script[1] < float(step.seconds): break
				script[1] = 0.0
			script[0] += 1
			if step.do == "send": _send(step.send)
			elif step.do == "end":
				_finish(true)
				return
			elif step.do == "kill": _kill_players(script[2], living)
			if state != MatchState.ACTIVE: return
		if not item.once and script[0] >= item.steps.size(): world.scripts[i] = [-1, 0.0, -1]

# The original kills whoever is still there; without a place, everybody.
func _kill_players(trigger, living):
	for entry in living:
		if trigger >= 0 and not _inside(mission.triggers[trigger], entry[2]): continue
		if entry[1] == game.player:
			game.player.invulnerable_timer = 0.0
			game.player.take_hit(9999, null, "hazard")
		else: entry[1].take_hit(9999)
		_after_hurt(entry)

# No checkpoint while something is about to kill the players: they would come back to it for ever.
func _doomed():
	if not h2: return false
	for charge in charges: if charge[0] == Charge.ARMED: return true
	for i in range(mission.scripts.size()):
		if world.scripts[i][0] < 0: continue
		for n in range(world.scripts[i][0], mission.scripts[i].steps.size()):
			if mission.scripts[i].steps[n].do == "kill": return true
	return false

func _primary_open():
	for i in range(objective_state.size()): if objective_state[i] == ACTIVE and mission.objectives[i].primary: return true
	return false

func _run_h2(living, delta):
	_run_scripts(living, delta)
	if state != MatchState.ACTIVE: return
	for i in range(mission.checkpoints.size()):
		if world.checkpoints[i]: continue
		for entry in living:
			if _inside(mission.checkpoints[i], entry[2]):
				world.checkpoints[i] = true
				checkpoint_due = true
				break
	_run_use(living)
	_run_arrivals(living)
	_run_safes(living)
	_run_squad(living, delta)
	for i in range(mission.ends.size()):
		if state != MatchState.ACTIVE or not world.ends[i]: continue
		for entry in living:
			if _inside(mission.ends[i], entry[2]) and _may_leave():
				_finish(true)
				break

# What this level can finish has to be finished before it is left.
func _may_leave():
	for i in range(mission.objectives.size()):
		if mission.objectives[i].primary and not mission.objectives[i].carried and objective_state[i] != DONE and not _done_by_leaving(i): return false
	return true

func _done_by_leaving(i): return str(mission.objectives[i].text).begins_with("Escape")

func _run_safes(living):
	for i in range(mission.objects.size()):
		if mission.objects[i].kind != "safe" or world.objects[i] != Things.BROKEN: continue
		for entry in living:
			if entry[2].distance_to(_vector(mission.objects[i].at)) < 2.2:
				world.objects[i] = Things.EMPTY
				_send(mission.objects[i].send)
				break

func _run_arrivals(living):
	for i in range(mission.places.size()):
		var place = mission.places[i]
		if place.arrive.empty() or world.arrived[i] or world.opened[i] < 0.0: continue
		var at = _vector(place.at)
		var there = false
		var friends = false
		for n in range(mission.spawners.size()):
			if str(mission.spawners[n].party) != str(place.squad) or not world.born[n]: continue
			friends = friends or mission.spawners[n].team == "Allies"
			# Doors open when a squad gets there: it is there after the time the way takes, whatever holds it up.
			if elapsed_time - max(float(world.birth[n]), world.opened[i]) > 3.0 + _vector(mission.spawners[n].at).distance_to(at) / 2.5: there = true
			for bot in game.bot_manager.active_bots:
				if not bot.is_dead and bot_source.get(bot.bot_id, -1) == n and bot.global_transform.origin.distance_to(at) < 4.0: there = true
		# The squad keeps to the players here, so where a player stands it has arrived.
		if friends: for entry in living: there = there or entry[2].distance_to(at) < 5.0
		if not there: continue
		world.arrived[i] = true
		for pair in place.arrive: _send(pair)

func _run_healing(living, delta):
	heal_tick += delta
	if heal_tick < 0.25: return
	for entry in living:
		var peer = entry[0]
		var now = int(entry[1].health)
		if not hurt.has(peer) or now < hurt[peer][0]: hurt[peer] = [now, 0.0, entry[2], 0.0]
		var still = hurt[peer][2].distance_to(entry[2]) < 0.05
		hurt[peer] = [now, hurt[peer][1] + heal_tick, entry[2], hurt[peer][3]]
		if now >= 100 or now <= 0 or not still or hurt[peer][1] < HEAL_AFTER["h2" if h2 else "h1"]: continue
		hurt[peer][3] += HEAL_RATE * heal_tick
		if hurt[peer][3] < 1.0: continue
		var whole = int(hurt[peer][3])
		hurt[peer][3] -= whole
		entry[1].health = int(min(100, now + whole))
		hurt[peer][0] = int(entry[1].health)
		_after_hurt(entry)
	heal_tick = 0.0

# Players jump down and climb over what the squad cannot: whoever is left behind catches up out of sight.
var squad_tick = 0.0
func _run_squad(living, delta):
	squad_tick += delta
	if squad_tick < 2.0 or living.empty(): return
	squad_tick = 0.0
	var manager = game.bot_manager
	for bot in manager.active_bots:
		if bot.is_dead or bot.team != "Allies" or not bot_source.has(bot.bot_id): continue
		var here = bot.global_transform.origin
		var nearest = null
		for entry in living: if nearest == null or entry[2].distance_to(here) < nearest[2].distance_to(here): nearest = entry
		if nearest[2].distance_to(here) < 28.0 or _seen(here, living): continue
		for entry in manager._nearest_nav_points(nearest[2], 24):
			var point = manager.nav_points[entry[1]]
			if entry[0] < 16.0 or entry[0] > 400.0 or abs(point.y - nearest[2].y) > 3.0 or manager.nav_astar.get_point_connections(entry[1]).empty() or _seen(point, living): continue
			bot.global_transform.origin = point
			bot.velocity = Vector3.ZERO
			bot.previous_position = bot.translation
			bot.current_position = bot.translation
			bot.last_pos = point
			bot.idle_move_skips = 99
			bot_home[bot.bot_id] = point
			bot._pick_next_patrol_goal()
			return # one at a time

func _seen(at, living):
	var space = game.get_world().direct_space_state
	for entry in living:
		var facing = -entry[1].global_transform.basis.z
		var away = at - entry[2]
		if away.length() < 3.0: return true
		if away.normalized().dot(facing) > 0.45 and space.intersect_ray(entry[2] + Vector3(0, 0.6, 0), at + Vector3(0, 0.5, 0), [], 1).empty(): return true
	return false

# Soldiers open these doors as they come through or as the squad walks up. Should nobody come, standing at one does it too.
var door_wait = {}
func _soldiers_there(i, living, delta):
	var trigger = mission.triggers[i]
	for bot in game.bot_manager.active_bots:
		if not bot.is_dead and bot_source.has(bot.bot_id) and _inside(trigger, bot.global_transform.origin): return true
	var close = false
	for entry in living:
		close = close or _inside(trigger, entry[2])
		for n in _doors_of(trigger): close = close or entry[2].distance_to(things.centre(n)) < 3.2
	door_wait[i] = door_wait.get(i, 0.0) + delta if close else 0.0
	return door_wait[i] > 5.0

func _doors_of(trigger):
	var found = []
	for n in range(mission.objects.size()):
		if mission.objects[n].kind != "door": continue
		for pair in trigger.enter:
			for group in pair[1]: if group in mission.objects[n].own and not n in found: found.append(n)
	return found

# --- objects ---

func object_broken(i): return i < world.get("objects", []).size() and world.objects[i] in [Things.BROKEN, Things.EMPTY]

func hit_object(i, damage, shooter, blast = false):
	if not authority() or state != MatchState.ACTIVE or world.objects[i] != Things.WHOLE: return false
	if is_instance_valid(shooter) and "bot_id" in shooter and str(shooter.team) == "Axis": return false
	var limit = float(TOUGH.get(str(mission.objects[i].tough), 0.0))
	if limit <= 0.0: return false
	# Metal is for explosives.
	if str(mission.objects[i].tough) == "metal":
		if not blast: return false
		damage = limit
	world.hits[i] += damage
	if world.hits[i] >= limit: _break_object(i)
	return true

func blast_objects(origin, raw_damage, radius):
	var found = []
	if not h2 or things == null: return found
	for i in range(mission.objects.size()):
		if str(mission.objects[i].tough) == "" or world.objects[i] != Things.WHOLE or things.nodes[i].body == null: continue
		if things.distance(i, origin) > radius * 0.7: continue
		things.nodes[i].body.blasted = Engine.get_idle_frames()
		found.append({"target": things.nodes[i].body, "position": things.centre(i), "damage": raw_damage})
	return found

func _break_object(i):
	if world.objects[i] != Things.WHOLE: return
	world.objects[i] = Things.BROKEN
	_send(mission.objects[i].send)

func _open_door(i):
	if world.objects[i] != Things.WHOLE: return
	var nearest = INF
	var from = _vector(mission.start.at)
	for entry in _living(_players()):
		var away = entry[2].distance_to(_vector(mission.objects[i].at))
		if away < nearest:
			nearest = away
			from = entry[2]
	world.objects[i] = things.side(i, from) if things != null else Things.OPEN

# --- guns and switches: a press of Use ---

func _switch_at(at):
	for i in range(mission.switches.size()):
		if not world.switches[i] and _inside(mission.switches[i], at): return i
	return -1

func _station_at(at):
	for i in range(mission.stations.size()):
		if int(world.stations[i]) != 0: continue
		var away = at - _vector(mission.stations[i].at)
		if Vector2(away.x, away.z).length() <= float(mission.stations[i].radius) and abs(away.y) < 2.5: return i
	return -1

# What a press of Use does here, for the display.
func use_offer(at):
	if not h2: return ""
	if game.player.mounted != null: return "Leave the Gun"
	if _switch_at(at) >= 0: return "Open the Blast Door"
	var gun = _station_at(at)
	if gun < 0: return ""
	return {"mmg_mg42_gun_geo": "Man the Machine Gun", "mortar_geo": "Man the Mortar"}.get(str(mission.stations[gun].weapon), "Man the Gun")

func mans(peer, weapon):
	for i in range(world.get("stations", []).size()):
		if int(world.stations[i]) == int(peer) and str(mission.stations[i].weapon) == str(weapon): return true
	return false

func _run_use(living):
	var here = {}
	for entry in living:
		here[entry[0]] = true
		# What was last heard counts, however long ago: a gap in the packets is no release, and the next one no second press.
		var down = _holding_use(entry) if entry[0] == 1 else bool(game.network_session.states.get(entry[0], {}).get("use", false))
		var pressed = down and not used_before.get(entry[0], false)
		used_before[entry[0]] = down
		if not pressed: continue
		var mine = world.stations.find(entry[0])
		if mine >= 0:
			_leave_station(mine)
			continue
		if _charge_at(entry[2]) >= 0: continue
		var lever = _switch_at(entry[2])
		if lever >= 0:
			world.switches[lever] = 1
			_send(mission.switches[lever].send)
			continue
		var gun = _station_at(entry[2])
		if gun < 0: continue
		world.stations[gun] = entry[0]
		var net = game.network_session
		if net.active and net.states.has(entry[0]): net.states[entry[0]].position = _stand(gun)
		_send(mission.stations[gun].use)
		_send(mission.stations[gun].near)
	for i in range(world.stations.size()):
		if int(world.stations[i]) != 0 and not here.has(int(world.stations[i])): _leave_station(i)

func _leave_station(i):
	world.stations[i] = 0
	_send(mission.stations[i].leave)

func _stand(i): return _vector(mission.stations[i].at) + Vector3(0, 0.85, 0)

# What is still to be done: the original's own markers, and where a charge or the way out waits.
func _goals_h2():
	var found = []
	for i in range(mission.beads.size()):
		if i < world.beads.size() and int(world.beads[i]) == 1: found.append([_vector(mission.beads[i].at), true])
	if found.empty():
		for i in range(charges.size()): if charges[i][0] == Charge.READY: found.append([_vector(mission.charges[i].at), true])
	if found.empty():
		for i in range(mission.ends.size()): if world.ends[i]: found.append([_vector(mission.ends[i].at), true])
	return found

# Everybody's picture of it, from the shared state.
func _show_h2(delta):
	if things == null: return
	things.show(world.objects)
	things.animate(delta)
	var me = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	var mine = -1
	for i in range(mission.stations.size()):
		var user = int(world.stations[i]) if i < world.stations.size() else 0
		var eye = null
		if user == me and not game.dedicated_server:
			mine = i
			eye = game.player.camera.global_transform
		elif user != 0 and game.network_session.remote_players.has(user):
			var held = game.network_session.states.get(user, {})
			var body = game.network_session.remote_players[user]
			if is_instance_valid(body): eye = Transform(Basis(Vector3.UP, float(held.get("yaw", 0.0))) * Basis(Vector3.RIGHT, float(held.get("pitch", 0.0))), body.global_transform.origin + Vector3(0, Things.EYE, 0))
		things.aim(i, eye)
	if not game.dedicated_server:
		if mine >= 0 and game.player.mounted == null and game.player.health > 0:
			var item = mission.stations[mine]
			game.player.mount_gun(_stand(mine), deg2rad(float(item.yaw)), deg2rad(max(45.0, float(item.swing))), _weapon_index(str(item.weapon)))
		elif (mine < 0 or game.player.health <= 0) and game.player.mounted != null: game.player.leave_gun()
	for i in range(world.blasts.size()):
		if i >= seen_blasts.size(): seen_blasts.append(int(world.blasts[i]))
		if seen_blasts[i] == int(world.blasts[i]): continue
		seen_blasts[i] = int(world.blasts[i])
		_boom(_vector(mission.blasts[i].at))
	for i in range(world.objects.size()):
		if i >= seen_objects.size(): seen_objects.append(int(world.objects[i]))
		var now = int(world.objects[i])
		if seen_objects[i] == Things.WHOLE and now == Things.BROKEN and str(mission.objects[i].tough) == "metal": _boom(things.centre(i))
		seen_objects[i] = now

var seen_objects = []
func _boom(at):
	var effects = game.get_node_or_null("TracerManager")
	if is_instance_valid(effects): effects.add_explosion(at)
	if is_instance_valid(game.audio_manager): game.audio_manager.play_explosion(at)
