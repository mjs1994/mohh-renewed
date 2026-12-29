extends Node
const LoadSlice = preload("res://scripts/load_slice.gd")

const BotAgentScript = preload("res://scripts/bot_agent.gd")

var game = null
var active_bots = []
var bot_count = 0
var nav_astar = AStar.new()
var nav_points = []
var nav_graph_ready = false
var _nav_component_of = PoolIntArray()
var _nav_components = []
var nav_point_ids = []
var allow_navigation_cache = true
var navigation_cache_hit = false

const HOLLAND_BLACKLIST_POINTS = [
	Vector3(-40.977, 4.611, 74.788), # #2
	Vector3(-40.140, 5.053, 54.842), # #3
	Vector3(-45.297, 2.201, 29.547), # #12
	Vector3(-46.469, 4.110, 59.136), # #42
	Vector3(46.666, 3.208, -44.982), # #43
	Vector3(4.271, 5.110, 67.598),   # #45
	Vector3(-16.912, 3.901, 12.882), # #51
	Vector3(-3.051, -0.882, 12.633), # #52 (Player21 cove trap)
	Vector3(27.920, -1.059, -39.599), # #58
	Vector3(-41.660, 4.110, -75.878), # NW isolated corner
	Vector3(-14.250, 4.207, -80.305), # Tactical_OBJ_22 (upper balcony above #23)
	Vector3(-10.413, 4.136, -84.239)  # Player06 (upper room spawn above #23)
]

const ALLIES_NAMES = [
	"Pvt. Miller", "Sgt. Baker", "Cpl. Barnes", "Pvt. Ramirez", "Lt. Powell", 
	"Pvt. Jenkins", "Sgt. Sullivan", "Cpl. Walker", "Pvt. Davis", "Gnr. Murphy",
	"Pvt. Cooper", "Lt. Winters", "Sgt. Jackson", "Cpl. Mitchell", "Pvt. Harrison",
	"Pvt. Carter"
]

const AXIS_NAMES = [
	"Gnr. Schmidt", "Lt. Weber", "Pvt. Müller", "Sgt. Becker", "Cpl. Richter", 
	"Pvt. Hoffman", "Gnr. Wagner", "Sgt. Fischer", "Cpl. Meyer", "Pvt. Schulz", 
	"Lt. Bauer", "Pvt. Klein", "Gnr. Wolf", "Sgt. Schroeder", "Cpl. Neumann", 
	"Pvt. Schwarz"
]

const ALLIES_LOADOUTS = [
	{"uniform": "MAranger", "weapon": "smg_thompson_gun_geo"},
	{"uniform": "MAjoeGriffen", "weapon": "rifle_m1_gun_geo"},
	{"uniform": "MAredBallExpress", "weapon": "rifle_shotgun_gun_geo"},
	{"uniform": "MAgunnyPearlHarbor", "weapon": "mg_bar_gun_geo"},
	{"uniform": "MAranger", "weapon": "rifle_enfieldScoped_gun_geo"},
	{"uniform": "MAjoeGriffen", "weapon": "PISTOL_45auto_gun_geo"},
	{"uniform": "MAredBallExpress", "weapon": "misc_M1bazooka_gun_geo"},
	{"uniform": "MAgunnyPearlHarbor", "weapon": "smg_thompson_gun_geo"},
	{"uniform": "MAranger", "weapon": "rifle_m1_gun_geo"},
	{"uniform": "MAjoeGriffen", "weapon": "rifle_shotgun_gun_geo"},
	{"uniform": "MAredBallExpress", "weapon": "mg_bar_gun_geo"},
	{"uniform": "MAgunnyPearlHarbor", "weapon": "rifle_enfieldScoped_gun_geo"},
	{"uniform": "MAranger", "weapon": "smg_thompson_gun_geo"},
	{"uniform": "MAjoeGriffen", "weapon": "rifle_m1_gun_geo"},
	{"uniform": "MAredBallExpress", "weapon": "rifle_shotgun_gun_geo"},
	{"uniform": "MAgunnyPearlHarbor", "weapon": "mg_bar_gun_geo"}
]

const AXIS_LOADOUTS = [
	{"uniform": "MGgermanInfantry", "weapon": "smg_mp40_gun_geo"},
	{"uniform": "MGssElite", "weapon": "rifle_karabiner_gun_geo"},
	{"uniform": "MGinfantryWinter", "weapon": "mg_stg_gun_geo"},
	{"uniform": "MGdesertInfantry", "weapon": "rifle_gewehrScoped_gun_geo"},
	{"uniform": "MGgermanInfantry", "weapon": "pistol_p08_gun_geo"},
	{"uniform": "MGssElite", "weapon": "misc_panzerschrek_gun_geo"},
	{"uniform": "MGinfantryWinter", "weapon": "rifle_shotgun_gun_geo"},
	{"uniform": "MGdesertInfantry", "weapon": "smg_mp40_gun_geo"},
	{"uniform": "MGgermanInfantry", "weapon": "rifle_karabiner_gun_geo"},
	{"uniform": "MGssElite", "weapon": "mg_stg_gun_geo"},
	{"uniform": "MGinfantryWinter", "weapon": "rifle_gewehrScoped_gun_geo"},
	{"uniform": "MGdesertInfantry", "weapon": "smg_mp40_gun_geo"},
	{"uniform": "MGgermanInfantry", "weapon": "rifle_karabiner_gun_geo"},
	{"uniform": "MGssElite", "weapon": "mg_stg_gun_geo"},
	{"uniform": "MGinfantryWinter", "weapon": "rifle_shotgun_gun_geo"},
	{"uniform": "MGdesertInfantry", "weapon": "smg_mp40_gun_geo"}
]

func initialize(p_game):
	game = p_game
	name = "BotManager"

func get_active_bots():
	return active_bots

func clear_bots():
	for b in active_bots:
		if is_instance_valid(b):
			if is_instance_valid(game) and is_instance_valid(game.network_session):
				game.network_session.scores.erase(b.bot_id)
			b.queue_free()
	active_bots.clear()
	bot_count = 0
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		game.network_session.broadcast_scores()

# Breadcrumbs: DebugLogger flushes every line, so the last BOT_TRACE line in
# boot_debug.log shows how far bot creation got if the console crashes.
func trace(message):
	var logger = get_node_or_null("/root/DebugLogger")
	if logger: logger.log_event("BOT_TRACE", "[%d ms] %s" % [OS.get_ticks_msec(), message])

# The weapons the player has equipped (primary, sidearm, grenade), not the whole 19-weapon catalog: prewarming every weapon's sounds
# would cache hundreds of samples. Picked-up weapons outside this set load their sounds on first use.
func _hold_player_weapon_scenes():
	if not is_instance_valid(game.player): return
	for slot in game.player.active_loadout:
		var index = int(slot)
		if index >= 0 and index < game.player.weapons.size(): game.hold_weapon_scene(game.player.weapons[index].get("path", ""))

func _player_loadout_ids():
	var ids = []
	if not is_instance_valid(game.player): return ids
	for slot in game.player.active_loadout:
		var index = int(slot)
		if index >= 0 and index < game.player.weapons.size(): ids.append(str(game.player.weapons[index].get("id", "")))
	return ids

# The guns this match can leave on the ground, built while the loading screen is up. A client does not know the host's bots
# yet, so it takes the front of the same two loadout tables the host uses.
func prepare_dropped_guns(staged):
	if not is_instance_valid(game.player): return
	var indices = []
	for bot in active_bots:
		if is_instance_valid(bot): indices.append(int(bot.weapon_index))
	if indices.empty():
		for i in range(ALLIES_LOADOUTS.size()):
			for spec in [ALLIES_LOADOUTS[i], AXIS_LOADOUTS[i % AXIS_LOADOUTS.size()]]: indices.append(game.player.find_weapon_index(spec.weapon))
	preload("res://scripts/load_slice.gd").mark(self, "soldiers placed")
	var building = game.player.prepare_spare_viewmodels(indices, staged)
	if building is GDScriptFunctionState: yield(building, "completed")
	preload("res://scripts/load_slice.gd").mark(self, "spare guns")
	building = _prepare_kill_models(indices, staged)
	if building is GDScriptFunctionState: yield(building, "completed")
	preload("res://scripts/load_slice.gd").mark(self, "dropped gun models")

# Every kill drops a gun and most bots throw grenades. Reading those models from storage at that moment froze the Vita for
# 90-230 ms (24 December profile), so they are loaded here and kept for the match.
func _prepare_kill_models(indices, staged):
	var paths = []
	for index in indices + Array(game.player.active_loadout):
		if int(index) >= 0 and int(index) < game.weapons.size() and not game.weapons[int(index)].path in paths: paths.append(game.weapons[int(index)].path)
	var grenades = {"Allies": game.player.find_weapon_index("grenade_frag_gun_geo"), "Axis": game.player.find_weapon_index("grenade_stick_geo")}
	for index in grenades.values():
		if index >= 0 and not game.weapons[index].path in paths: paths.append(game.weapons[index].path)
	game.keep_weapon_models(paths)
	for path in paths:
		game.prepare_weapon_model(path)
		if staged: yield(get_tree(), "idle_frame")
	if not game.player.keep_spare_viewmodels: return # consoles only: the grenade each bot will hold
	for bot in active_bots.duplicate():
		if not is_instance_valid(bot) or not is_instance_valid(bot.actor) or bot.grenade_phase != "": continue
		var index = grenades["Allies" if bot.team == "Allies" else "Axis"]
		if index < 0 or not bot.actor.has_method("set_weapon"): continue
		bot.actor.set_weapon(game.weapons[index])
		bot.actor.set_weapon(bot.weapon)
		if staged: yield(get_tree(), "idle_frame")

func set_bot_count(target_count, staged = false):
	# Clients render host snapshots; they never run a second AI simulation.
	if is_instance_valid(game) and is_instance_valid(game.network_session) and game.network_session.active and not multiplayer.is_network_server():
		return
	clear_bots()
	bot_count = min(31, max(0, target_count))
	if bot_count <= 0:
		return

	if not is_instance_valid(game) or not is_instance_valid(game.recovered_map):
		return
	trace("set_bot_count begin count=%d staged=%s" % [bot_count, str(staged)])
	if has_node("/root/AssetLibrary"): get_node("/root/AssetLibrary").prewarm_character_clips()
	if is_instance_valid(game.get("audio_manager")) and is_instance_valid(game.player):
		game.audio_manager.prewarm_combat_audio(_player_loadout_ids())
		_hold_player_weapon_scenes()
	trace("clips prewarmed")

	if not nav_graph_ready:
		var navigation_build = build_navigation_graph(staged)
		if navigation_build is GDScriptFunctionState: yield(navigation_build, "completed")
		trace("navigation graph built")

	for i in range(bot_count):
		trace("spawn %d begin" % i)
		_spawn_bot(i, "Allies" if i % 2 == 0 else "Axis")
		trace("spawn %d done" % i)
		if staged: yield(get_tree(), "idle_frame")
	if staged:
		var guns = prepare_dropped_guns(true)
		if guns is GDScriptFunctionState: yield(guns, "completed")

	if is_instance_valid(game.network_session):
		game.network_session.broadcast_scores()
	print("[BotManager] Spawned %d autonomous bots (Allies: %d bots | Axis: %d bots)" % [
		active_bots.size(), int(ceil(float(bot_count) / 2.0)), int(floor(float(bot_count) / 2.0))
	])


func available_name(bot_team):
	var pool = ALLIES_NAMES if bot_team == "Allies" else AXIS_NAMES
	var used = []
	for bot in active_bots:
		if is_instance_valid(bot): used.append(bot.bot_name)
	# Retired grenade throwers can still appear in feeds/scoreboards.
	if is_instance_valid(game.network_session):
		for row in game.network_session.scores.values():
			if row.get("is_bot",false): used.append(str(row.get("name","")))
	for candidate in pool:
		if not candidate in used: return candidate
	# Only temporary retired actors or unsupported oversized teams exhaust16.
	var suffix = 2
	while true:
		for candidate in pool:
			var unique = candidate+" %d" % suffix
			if not unique in used: return unique
		suffix += 1

func _spawn_bot(i, bot_team):
	var waypoints = game.recovered_map.get_authentic_waypoints()
	var library = get_node_or_null("/root/AssetLibrary")
	var uniforms = library.uniforms if library else []
	var weapons = game.weapons
	var is_allies = (bot_team == "Allies")
	var bot_name = available_name(bot_team)
	var team_idx = max(0,(ALLIES_NAMES if is_allies else AXIS_NAMES).find(bot_name))
	var loadout_spec = ALLIES_LOADOUTS[posmod(team_idx, ALLIES_LOADOUTS.size())] if is_allies else AXIS_LOADOUTS[posmod(team_idx, AXIS_LOADOUTS.size())]

	# Find uniform
	var chosen_u = uniforms[0] if uniforms.size() > 0 else {}
	for u in uniforms:
		if u.get("id") == loadout_spec.uniform:
			chosen_u = u
			break

	# Find weapon
	var chosen_w = weapons[0] if weapons.size() > 0 else {}
	var chosen_w_idx = 0
	for w_idx in range(weapons.size()):
		if weapons[w_idx].get("id") == loadout_spec.weapon:
			chosen_w = weapons[w_idx]
			chosen_w_idx = w_idx
			break

	var bot = KinematicBody.new()
	bot.set_script(BotAgentScript)
	bot.configure(game, 1000 + i, bot_name, bot_team, chosen_u, chosen_w, chosen_w_idx)
	trace("bot %d configured (%s uniform=%s weapon=%s)" % [i, bot_name, str(chosen_u.get("id", "")), str(chosen_w.get("id", ""))])
	if is_instance_valid(game.get("audio_manager")): game.audio_manager.prewarm_combat_audio([str(chosen_w.get("id", ""))])
	game.hold_weapon_scene(chosen_w.get("path", ""))
	bot.set_waypoints(waypoints)
	game.add_child(bot)
	trace("bot %d added to tree" % i)

	# Spawn at authentic location (safe from collision and occupied actors)
	if game.recovered_map.has_method("get_safe_spawn_point"):
		var sp = get_patrol_spawn(bot_team, bot)
		bot.global_transform.origin = sp[0]
		bot.rotation.y = float(sp[1])
		if sp.size() > 2 and not sp[2]: bot.wait_for_clear_spawn()
	else:
		bot.global_transform.origin = Vector3(float(i * 2.0 - 15.0), 3.5, float(20.0 if not is_allies else -20.0))

	bot.invulnerable_timer = 0.0 if (is_instance_valid(game) and bool(game.get("hardcore"))) else 3.0
	bot.previous_position = bot.global_transform.origin
	bot.current_position = bot.global_transform.origin
	bot.previous_yaw = bot.rotation.y
	bot.current_yaw = bot.rotation.y
	active_bots.append(bot)
	bot._pick_next_patrol_goal()

	# Register with scoreboard if network session exists
	if is_instance_valid(game.network_session):
		game.network_session.scores[bot.bot_id] = {
			"name": bot_name,
			"team": bot_team,
			"kills": 0,
			"deaths": 0,
			"score": 0,
			"ping": 0,
			"is_bot": true
		}


func on_map_loaded(_map_id, staged = false):
	var navigation_build = build_navigation_graph(staged)
	if navigation_build is GDScriptFunctionState: yield(navigation_build, "completed")
	if bot_count > 0:
		var bots_build = set_bot_count(bot_count, staged)
		if bots_build is GDScriptFunctionState: yield(bots_build, "completed")

func get_patrol_spawn(bot_team, requester):
	if game.game_mode_manager.current_mode_id == "campaign":
		var own = game.game_mode_manager.current_mode.bot_spawn(requester)
		if own != null: return own
	var chosen = game.recovered_map.get_safe_spawn_point(bot_team, requester)
	if game.recovered_map.map_id.begins_with("h2_") and nav_graph_ready:
		for _attempt in range(8):
			if reachable_anchor(chosen[0]) >= 0:
				break
			chosen = game.recovered_map.get_safe_spawn_point(bot_team, requester)
	return chosen

func reconcile_fill(total_slots, human_teams, team_based, staged = false):
	if game.network_session.active and not multiplayer.is_network_server():
		return
	# The skirmish path fills bots here, not in set_bot_count: load the shared clips during the loading
	# screen instead of pulling animation chunk files mid-fight.
	if has_node("/root/AssetLibrary"): get_node("/root/AssetLibrary").prewarm_character_clips()
	if is_instance_valid(game.get("audio_manager")) and is_instance_valid(game.player):
		game.audio_manager.prewarm_combat_audio(_player_loadout_ids())
		_hold_player_weapon_scenes()
	var remaining = max(0, min(32, int(total_slots)) - human_teams.size()) if total_slots > 0 else 0
	var desired = {"Allies": 0, "Axis": 0}
	var occupants = {"Allies": 0, "Axis": 0}
	for team in human_teams:
		if occupants.has(team):
			occupants[team] += 1
	for _i in range(remaining):
		var team = "Allies" if occupants.Allies + desired.Allies < occupants.Axis + desired.Axis else "Axis"
		if not team_based:
			team = "Allies" if _i % 2 == 0 else "Axis"
		desired[team] += 1
	# Retain existing actors and scores; only remove excess slots on each side.
	var kept = {"Allies": 0, "Axis": 0}
	var used = []
	for bot in active_bots.duplicate():
		if kept[bot.team] < desired[bot.team]:
			kept[bot.team] += 1
			used.append(bot.bot_id - 1000)
		else:
			active_bots.erase(bot)
			if not game.network_session.retire_bot(bot):
				game.network_session.scores.erase(bot.bot_id)
				bot.queue_free()
	if remaining > 0 and not nav_graph_ready:
		var navigation_build = build_navigation_graph(staged)
		if navigation_build is GDScriptFunctionState: yield(navigation_build, "completed")
	for id in game.network_session.retired_bots.keys():
		used.append(int(id) - 1000)
	for team in ["Allies", "Axis"]:
		while kept[team] < desired[team]:
			var slot = 0
			while slot in used:
				slot += 1
			used.append(slot)
			_spawn_bot(slot, team)
			kept[team] += 1
			if staged:
				game.loading_screen.set_progress(0.85 + 0.15 * float(kept.Allies + kept.Axis) / max(1, remaining), "DEPLOYING PLAYERS...")
				yield(get_tree(), "idle_frame")
	bot_count = active_bots.size()
	if staged:
		var guns = prepare_dropped_guns(true)
		if guns is GDScriptFunctionState: yield(guns, "completed")
	game.network_session.broadcast_scores()

func get_network_snapshot():
	var snapshot = {}
	for bot in active_bots:
		if not is_instance_valid(bot):
			continue
		var uniform_index = 0
		for i in range(game.player.uniforms.size()):
			if game.player.uniforms[i].get("id", "") == bot.uniform.get("id", ""):
				uniform_index = i
				break
		snapshot[bot.bot_id] = {"position": bot.global_transform.origin, "yaw": bot.rotation.y,
			"weapon": bot.weapon_index, "visual_weapon":bot.visual_weapon_index(), "grenade_phase":bot.grenade_phase, "uniform": uniform_index, "team": bot.team,
			"moving": bot.velocity.length() > 0.5 and bot.still_time < 0.3, "aiming": bot.actor.aiming,
			"crouched": bot.actor.crouched, "health": bot.health, "run_clip": bot.combat_run_clip}
	return snapshot

func build_navigation_graph(staged = false):
	nav_routes_id = ""
	var build_budget = OS.get_ticks_msec()
	nav_astar.clear()
	nav_points.clear()
	_reset_anchor_search()
	nav_graph_ready = false
	_nav_components = []
	if not is_instance_valid(game) or not is_instance_valid(game.recovered_map):
		return

	navigation_cache_hit = false
	nav_drops = []
	steepest_floor = 0.707 if game.recovered_map.map_id in ["2_285", "2_286"] else preload("res://scripts/map_floor.gd").STAIRS # Holland keeps the graph its author tuned
	if allow_navigation_cache and _restore_navigation_cache(): return
	if GameplayEdits.data_for(game.recovered_map.map_id).get("navigation", null) == null and _use_generated_routes(): return
	var space = game.get_world().direct_space_state if game.is_inside_tree() else null
	var map_id = game.recovered_map.map_id
	var is_holland = map_id in ["2_285", "2_286"]
	var raw_wps = game.recovered_map.get_authentic_waypoints()
	var raw_spawns = game.recovered_map.get_authentic_spawns("all") if game.recovered_map.has_method("get_authentic_spawns") else []
	for w in raw_wps:
		if staged and OS.get_ticks_msec() - build_budget >= LoadSlice.ms():
			yield(get_tree(), "idle_frame")
			build_budget = OS.get_ticks_msec()
		var skip_wp = false
		for bp in (HOLLAND_BLACKLIST_POINTS if is_holland else []):
			if Vector2(w.x, w.z).distance_to(Vector2(bp.x, bp.z)) < 1.5:
				skip_wp = true
				break
		if skip_wp:
			continue
		if space:
			var hit = preload("res://scripts/map_floor.gd").find_floor(space, w)
			if not hit.empty():
				var floor_y = hit.position.y
				# Filter out rooftop points (> 5.0m on Holland Bridge) and subterranean voids (< -3.5m)
				if not is_holland or (floor_y <= 5.0 and floor_y >= -3.5):
					nav_points.append(Vector3(w.x, floor_y + 0.9, w.z))
		else:
			nav_points.append(w)
	for s in raw_spawns:
		if staged and OS.get_ticks_msec() - build_budget >= LoadSlice.ms():
			yield(get_tree(), "idle_frame")
			build_budget = OS.get_ticks_msec()
		var sp = s[0]
		var skip_sp = false
		for bp in (HOLLAND_BLACKLIST_POINTS if is_holland else []):
			if Vector2(sp.x, sp.z).distance_to(Vector2(bp.x, bp.z)) < 1.5:
				skip_sp = true
				break
		if skip_sp:
			continue
		if space:
			var h_hit = preload("res://scripts/map_floor.gd").find_floor(space, sp)
			if h_hit.empty():
				continue
			var floor_y = h_hit.position.y
			if is_holland and (floor_y > 5.0 or floor_y < -3.5):
				continue
			sp.y = floor_y + 0.9
		nav_points.append(sp)

	var road_spine = []
	var walkway_spine = []
	var under_spine = []
	var north_bank = []
	var south_bank = []
	var north_stairs = []
	var south_ramp = []
	var holland_chains = []
	var chain_start_offset = 0

	if map_id in ["2_285", "2_286", ""]:
		# 1. Middle Roadway across bridge deck
		road_spine = [
			Vector3(-20.0, 3.45, -60.0),
			Vector3(-20.0, 3.45, -45.0),
			Vector3(-20.0, 3.45, -30.0),
			Vector3(-20.0, 3.45, -15.0),
			Vector3(-20.0, 3.45, 0.0),
			Vector3(-20.0, 3.45, 15.0),
			Vector3(-20.0, 3.45, 30.0),
			Vector3(-20.0, 3.45, 45.0),
			Vector3(-20.0, 3.45, 60.0),
		]
		# 2. West Cantilever Walkway along bridge side
		walkway_spine = [
			Vector3(-28.0, 3.45, -60.0),
			Vector3(-28.0, 3.45, -45.0),
			Vector3(-28.0, 3.45, -30.0),
			Vector3(-28.0, 3.45, -15.0),
			Vector3(-28.0, 3.45, 0.0),
			Vector3(-28.0, 3.45, 15.0),
			Vector3(-28.0, 3.45, 30.0),
			Vector3(-28.0, 3.45, 45.0),
			Vector3(-28.0, 3.45, 60.0),
		]
		# 3. Underneath river crossing passage
		under_spine = [
			Vector3(-16.5, -1.75, -28.0),
			Vector3(-16.5, -1.75, -20.0),
			Vector3(-16.5, -1.75, -10.0),
			Vector3(-16.5, -1.75, 0.0),
			Vector3(-16.5, -1.75, 10.0),
			Vector3(-16.5, -1.75, 18.0),
		]
		# North riverbank to stairs
		north_bank = [
			Vector3(-17.0, -1.75, -40.0),
			Vector3(-5.0, -1.70, -55.0),
			Vector3(10.0, -1.68, -75.0),
		]
		# South riverbank to ramp
		south_bank = [
			Vector3(-5.0, -1.40, 25.0),
			Vector3(15.0, -1.10, 35.0),
			Vector3(33.0, -0.80, 50.0),
		]
		# North staircase removed per user request (#90-#95 removed)
		north_stairs = []
		# South ramp (riverbank to bridge deck)
		south_ramp = [
			Vector3(33.0, -0.80, 50.0),
			Vector3(25.0, 0.45, 50.0),
			Vector3(21.0, 1.50, 50.0),
			Vector3(17.0, 2.80, 50.0),
			Vector3(12.0, 3.45, 50.0),
			Vector3(0.0, 3.45, 50.0),
			Vector3(-15.0, 3.45, 50.0),
			Vector3(-20.0, 3.45, 50.0),
			Vector3(-28.0, 3.45, 50.0),
		]
		holland_chains = [road_spine, walkway_spine, under_spine, north_bank, south_bank, north_stairs, south_ramp]
		chain_start_offset = nav_points.size()
		for ch in holland_chains:
			for pt in ch:
				nav_points.append(pt)

	var authored = GameplayEdits.data_for(map_id).get("navigation", null)
	# Source spawns are also the waypoint fallback. Do not create coincident
	# A* pairs that look connected but provide no actual patrol movement.
	if authored == null and map_id.begins_with("h2_"):
		var unique = []
		for point in nav_points:
			var duplicate = false
			for existing in unique:
				if point.distance_to(existing) < 0.05:
					duplicate = true
					break
			if not duplicate:
				unique.append(point)
		nav_points = unique
	var fallback_grid_start = nav_points.size()
	if authored == null and map_id.begins_with("h2_") and space:
		# H2 DM worlds contain player starts, not a dense patrol network.
		# Add nearby, capsule-clear floor samples only until the user supplies
		# an authored route. Links still pass the full corridor/floor test.
		var seeds = nav_points.duplicate()
		for radius in [4.0, 8.0]:
			for seed_point in seeds:
				if staged and OS.get_ticks_msec() - build_budget >= LoadSlice.ms():
					yield(get_tree(), "idle_frame")
					build_budget = OS.get_ticks_msec()
				for offset in [Vector3(radius, 0, 0), Vector3(-radius, 0, 0), Vector3(0, 0, radius), Vector3(0, 0, -radius), Vector3(radius, 0, radius), Vector3(-radius, 0, radius), Vector3(radius, 0, -radius), Vector3(-radius, 0, -radius)]:
					if nav_points.size() >= 384:
						break
					var probe = seed_point + offset - Vector3(0, 0.9, 0)
					var resolved = game.recovered_map.resolve_spawn_position(probe, navigation_exclusions())
					if not resolved.ok:
						continue
					var point = resolved.position - Vector3(0, 0.05, 0)
					var duplicate = false
					for existing in nav_points:
						if point.distance_to(existing) < 1.5:
							duplicate = true
							break
					if not duplicate:
						nav_points.append(point)
	nav_point_ids.clear()
	if authored != null:
		nav_points.clear()
		holland_chains.clear()
		for point in authored:
			nav_point_ids.append(point.id)
			nav_points.append(Vector3(point.position[0], point.position[1], point.position[2]))
	else:
		for i in range(nav_points.size()):
			nav_point_ids.append("nav_%d" % i)
	for i in range(nav_points.size()):
		nav_astar.add_point(i, nav_points[i])

	if space:
		for i in range(nav_points.size()):
			if staged and OS.get_ticks_msec() - build_budget >= LoadSlice.ms():
				yield(get_tree(), "idle_frame")
				build_budget = OS.get_ticks_msec()
			var p1 = nav_points[i]
			for j in range(i + 1, nav_points.size()):
				var p2 = nav_points[j]
				var d = p1.distance_to(p2)
				var dy = abs(p1.y - p2.y)
				var maximum_link = 6.2 if authored == null and map_id.begins_with("h2_") and (i >= fallback_grid_start or j >= fallback_grid_start) else 26.0
				if d <= maximum_link and dy <= 5.5:
					if can_traverse(p1, p2, space):
						nav_astar.connect_points(i, j)

	# Ensure all 3 Holland Bridge corridors and bank connectors are explicitly linked
	if holland_chains.size() > 0:
		var cur_offset = chain_start_offset
		var offsets = []
		for ch in holland_chains:
			offsets.append(cur_offset)
			for k in range(ch.size() - 1):
				if not nav_astar.are_points_connected(cur_offset + k, cur_offset + k + 1):
					connect_walkable_points(cur_offset + k, cur_offset + k + 1)
			cur_offset += ch.size()

		var road_st = offsets[0]
		var walk_st = offsets[1]
		var under_st = offsets[2]
		var n_bank_st = offsets[3]
		var s_bank_st = offsets[4]
		var n_stairs_st = offsets[5]
		var s_ramp_st = offsets[6]

		# Lateral links between road and walkway spines
		for k in range(road_spine.size()):
			if k in [0, 2, 4, 6, 8]:
				if not nav_astar.are_points_connected(road_st + k, walk_st + k):
					connect_walkable_points(road_st + k, walk_st + k)

		# Link north stairs to road and walkway if present
		if north_stairs.size() >= 8:
			if not nav_astar.are_points_connected(n_stairs_st + 6, road_st + 0):
				connect_walkable_points(n_stairs_st + 6, road_st + 0)
			if not nav_astar.are_points_connected(n_stairs_st + 7, walk_st + 0):
				connect_walkable_points(n_stairs_st + 7, walk_st + 0)

		# Link south ramp to road and walkway
		if not nav_astar.are_points_connected(s_ramp_st + 7, road_st + 7):
			connect_walkable_points(s_ramp_st + 7, road_st + 7)
		if not nav_astar.are_points_connected(s_ramp_st + 7, road_st + 8):
			connect_walkable_points(s_ramp_st + 7, road_st + 8)
		if not nav_astar.are_points_connected(s_ramp_st + 8, walk_st + 7):
			connect_walkable_points(s_ramp_st + 8, walk_st + 7)
		if not nav_astar.are_points_connected(s_ramp_st + 8, walk_st + 8):
			connect_walkable_points(s_ramp_st + 8, walk_st + 8)

		# Link north bank to under spine and stairs base if present
		if not nav_astar.are_points_connected(under_st + 0, n_bank_st + 0):
			connect_walkable_points(under_st + 0, n_bank_st + 0)
		if north_stairs.size() > 0 and not nav_astar.are_points_connected(n_bank_st + 2, n_stairs_st + 0):
			connect_walkable_points(n_bank_st + 2, n_stairs_st + 0)

		# Link south bank to under spine and ramp base
		if not nav_astar.are_points_connected(under_st + under_spine.size() - 1, s_bank_st + 0):
			connect_walkable_points(under_st + under_spine.size() - 1, s_bank_st + 0)
		if not nav_astar.are_points_connected(s_bank_st + 2, s_ramp_st + 0):
			connect_walkable_points(s_bank_st + 2, s_ramp_st + 0)

	nav_graph_ready = (nav_points.size() > 0)
	_nav_components = []

var nav_drops = [] # [from, to]: ledges a bot can walk off but not climb
var steepest_floor = 0.707

var nav_routes_id = "" # the campaign mission whose own routes are in use
func use_routes(routes, id):
	nav_astar.clear()
	nav_points.clear()
	nav_drops = []
	_nav_components = []
	_reset_anchor_search()
	_nav_grid.clear()
	_nav_grid_size = -1
	_fill_routes(routes)
	nav_routes_id = str(id)

func _use_generated_routes():
	var routes = GameplayEdits.routes_for(game.recovered_map.map_id)
	if routes.empty(): return false
	return _fill_routes(routes)

func _fill_routes(routes):
	nav_point_ids.clear()
	for point in routes.navigation:
		nav_point_ids.append(str(point.id))
		nav_points.append(Vector3(point.position[0], point.position[1], point.position[2]))
	for i in range(nav_points.size()): nav_astar.add_point(i, nav_points[i])
	for link in routes.links: nav_astar.connect_points(int(link[0]), int(link[1]))
	for drop in routes.get("drops", []): nav_drops.append([int(drop[0]), int(drop[1])])
	_connect_drops()
	nav_graph_ready = not nav_points.empty()
	return nav_graph_ready

func _connect_drops():
	for drop in nav_drops: nav_astar.connect_points(drop[0], drop[1], false)

func _restore_navigation_cache():
	var cache = game.recovered_map.runtime_cache_data.get("navigation",{})
	if cache.get("signature", "") != preload("res://scripts/map_runtime_cache.gd").navigation_signature(game.recovered_map): return false
	var points = cache.get("points",[])
	var ids = cache.get("ids",[])
	var edges = cache.get("edges",[])
	if not points is Array or not ids is Array or not edges is Array or points.empty() or points.size() != ids.size(): return false
	for point in points:
		if not point is Vector3: return false
	for edge in edges:
		if not edge is Array or edge.size() != 2 or int(edge[0]) < 0 or int(edge[1]) < 0 or int(edge[0]) >= points.size() or int(edge[1]) >= points.size(): return false
	nav_point_ids = ids.duplicate()
	nav_points = points.duplicate()
	for i in range(points.size()): nav_astar.add_point(i,points[i])
	for edge in edges: nav_astar.connect_points(int(edge[0]),int(edge[1]))
	nav_drops = cache.get("drops", []).duplicate(true)
	_connect_drops()
	nav_graph_ready = true
	_nav_components = []
	navigation_cache_hit = true
	return true

func navigation_cache_snapshot():
	var edges = []
	for i in range(nav_points.size()):
		for j in nav_astar.get_point_connections(i):
			if j > i and nav_astar.are_points_connected(j, i, false): edges.append([i,j])
	return {"drops":nav_drops.duplicate(true),"signature":preload("res://scripts/map_runtime_cache.gd").navigation_signature(game.recovered_map),"points":nav_points.duplicate(),"ids":nav_point_ids.duplicate(),"edges":edges}

func get_closest_connected_point(pos: Vector3) -> int:
	if not nav_graph_ready or nav_points.empty():
		return -1
	var closest_id = -1
	var min_dist = 999999.0
	for i in range(nav_points.size()):
		if nav_astar.get_point_connections(i).empty():
			continue
		var d = pos.distance_to(nav_points[i])
		if d < min_dist:
			min_dist = d
			closest_id = i
	return closest_id

func connect_walkable_points(a, b):
	if can_traverse(nav_points[a], nav_points[b]):
		nav_astar.connect_points(a, b)

var _exclusions_frame = -1
var _exclusions_cache = []
func navigation_exclusions():
	# Built once per physics frame: every kinematic bot move and every can_traverse call used to rebuild this array.
	var frame = Engine.get_physics_frames()
	if frame == _exclusions_frame: return _exclusions_cache
	_exclusions_cache = _build_navigation_exclusions()
	_exclusions_frame = frame
	return _exclusions_cache

func _build_navigation_exclusions():
	var excluded = []
	if not is_instance_valid(game):
		return excluded
	for key in ["player", "practice_bot"]:
		var actor = game.get(key)
		if is_instance_valid(actor):
			excluded.append(actor)
	for bot in active_bots:
		if is_instance_valid(bot):
			excluded.append(bot)
	var session = game.get("network_session")
	if is_instance_valid(session):
		for actor in session.remote_players.values():
			if is_instance_valid(actor):
				excluded.append(actor)
	return excluded

func can_traverse(from_pos, to_pos, space = null):
	if space == null:
		if not is_instance_valid(game) or not game.is_inside_tree():
			return false
		space = game.get_world().direct_space_state
	var delta = to_pos - from_pos
	var flat = Vector3(delta.x, 0, delta.z)
	var side = Vector3(-flat.z, 0, flat.x).normalized() * 0.4
	var excluded = navigation_exclusions()
	# Body-width corridor at shin, torso and head height, not a single eye ray.
	for offset in [-side, Vector3.ZERO, side]:
		for height in [-0.5, 0.0, 0.65]:
			var lift = offset + Vector3(0, height, 0)
			if not space.intersect_ray(from_pos + lift, to_pos + lift, excluded, 1).empty():
				return false
	# Clear air alone does not prove there is a walkable floor underneath.
	var steps = max(1, int(ceil(flat.length() / 0.75)))
	for step in range(steps + 1):
		var sample = from_pos.linear_interpolate(to_pos, float(step) / steps)
		if game.recovered_map.is_fatal_position(sample):
			return false
		var floor_hit = preload("res://scripts/map_floor.gd").find_floor(space, sample, excluded, steepest_floor)
		if floor_hit.empty() or abs(floor_hit.position.y + 0.9 - sample.y) > 0.65:
			return false
	return true

# The nearest nav point the body can actually walk to. The old loop called can_traverse (nine rays
# plus a floor probe every 0.75 m) on EVERY point that beat the best traversable one so far, which for
# a blocked neighbourhood or an exact nav-point goal meant hundreds of calls: ~250 ms per path on Vita.
# Now: candidates are tested in distance order (a small sorted shortlist), so the first traversable one
# is the same nearest-traversable answer, usually after one or two tests. An exact nav-point position
# needs no test, and the exhaustive scan remains as the rare fallback.
var anchor_stats = {"tests": 0, "fallbacks": 0, "unstandable": 0, "deferred": 0}
const ANCHOR_SHORTLIST = 6
const ANCHOR_WIDE = 24
const NAV_CELL = 12.0
var _nav_grid = {}
var _nav_grid_size = -1

# Scanning every nav point in GDScript costs ~1 ms on PC and ~50 ms on Vita per anchor, so points are
# bucketed on a coarse grid once and a query only looks at the rings of cells around it.
func _ensure_nav_grid():
	if _nav_grid_size == nav_points.size() and not _nav_grid.empty(): return
	_nav_grid.clear()
	for i in range(nav_points.size()):
		if nav_astar.get_point_connections(i).empty(): continue
		var key = Vector2(floor(nav_points[i].x / NAV_CELL), floor(nav_points[i].z / NAV_CELL))
		if not _nav_grid.has(key): _nav_grid[key] = []
		_nav_grid[key].append(i)
	_nav_grid_size = nav_points.size()

func _nearest_nav_points(position, count):
	_ensure_nav_grid()
	var shortlist = [] # [squared distance, index], ascending, at most `count` entries
	var cx = int(floor(position.x / NAV_CELL))
	var cz = int(floor(position.z / NAV_CELL))
	var ring = 0
	while ring < 64:
		for gx in range(cx - ring, cx + ring + 1):
			for gz in range(cz - ring, cz + ring + 1):
				if ring > 0 and abs(gx - cx) != ring and abs(gz - cz) != ring: continue # perimeter only
				var bucket = _nav_grid.get(Vector2(gx, gz))
				if bucket == null: continue
				for i in bucket:
					var candidate_distance = position.distance_squared_to(nav_points[i])
					if shortlist.size() >= count and candidate_distance >= shortlist[shortlist.size() - 1][0]: continue
					var at = shortlist.size()
					while at > 0 and shortlist[at - 1][0] > candidate_distance: at -= 1
					shortlist.insert(at, [candidate_distance, i])
					if shortlist.size() > count: shortlist.pop_back()
		# Every unscanned point is at least ring * NAV_CELL away, so a full shortlist inside that radius is final.
		if shortlist.size() >= count and shortlist[count - 1][0] <= float(ring * ring) * NAV_CELL * NAV_CELL: break
		ring += 1
	return shortlist

var _anchor_cache_frame = -1
var _anchor_cache = {}

func reachable_anchor(position):
	# A bot picks a goal and then paths from the same spot within one tick: remember answers per physics frame.
	var frame = Engine.get_physics_frames()
	if frame != _anchor_cache_frame:
		_anchor_cache_frame = frame
		_anchor_cache.clear()
	if _anchor_cache.has(position): return _anchor_cache[position]
	var anchor = _compute_reachable_anchor(position)
	_anchor_cache[position] = anchor
	return anchor

func _compute_reachable_anchor(position):
	var shortlist = _nearest_nav_points(position, ANCHOR_SHORTLIST)
	if shortlist.empty(): return _reachable_anchor_exhaustive(position)
	if shortlist[0][0] < 0.0025: return shortlist[0][1]
	if not _standable(position):
		anchor_stats.unstandable += 1
		return -1
	if nav_budgeted: return _budgeted_anchor(position, shortlist)
	for entry in shortlist:
		anchor_stats.tests += 1
		if can_traverse(position, nav_points[entry[1]]): return entry[1]
	# Awkward spot: keep walking outward in distance order before ever scanning the whole graph.
	var wider = _nearest_nav_points(position, ANCHOR_WIDE)
	for at in range(ANCHOR_SHORTLIST, wider.size()):
		anchor_stats.tests += 1
		if can_traverse(position, nav_points[wider[at][1]]): return wider[at][1]
	anchor_stats.fallbacks += 1
	return _reachable_anchor_exhaustive(position)

# can_traverse's first floor sample is the starting point itself: if that fails, no nav point can ever pass, and testing all of
# them anyway froze the Vita for 270-420 ms each time a bot stood on a ledge or prop edge (24 December profile).
func _standable(position):
	if game.recovered_map.is_fatal_position(position): return false
	var hit = preload("res://scripts/map_floor.gd").find_floor(game.get_world().direct_space_state, position, navigation_exclusions(), steepest_floor)
	return not hit.empty() and abs(hit.position.y + 0.9 - position.y) <= 0.65

# Consoles: at most a few walk tests per call. The rest of the search continues a slice per physics step and the bot, which asks
# again shortly (anchor_pending), then picks up the answer. The answer is the one the immediate search would have given.
var nav_budgeted = OS.get_name() in ["Vita", "PSVita", "Switch"]
var anchor_pending = false # callers clear it, then read it: true = no answer YET, ask again soon
const ANCHOR_INLINE_TESTS = 2
const ANCHOR_SLICE_US = 2500
const ANCHOR_RESULT_MS = 3000
const ANCHOR_RESULT_RADIUS_SQ = 0.25
var _anchor_jobs = []
var _anchor_results = []
var _goal_anchors = {} # pickups and other fixed goals: the scenery never changes, so neither does the answer

func _reset_anchor_search():
	_anchor_jobs.clear()
	_anchor_results.clear()
	_goal_anchors.clear()

func _budgeted_anchor(position, shortlist):
	if _goal_anchors.has(position): return _goal_anchors[position]
	var now = OS.get_ticks_msec()
	for at in range(_anchor_results.size() - 1, -1, -1):
		var result = _anchor_results[at]
		if now > result.until: _anchor_results.remove(at)
		elif result.position.distance_squared_to(position) <= ANCHOR_RESULT_RADIUS_SQ:
			if result.anchor == -1: return -1
			anchor_stats.tests += 1
			if can_traverse(position, nav_points[result.anchor]): return result.anchor
			_anchor_results.remove(at)
	for job in _anchor_jobs:
		if job.position.distance_squared_to(position) <= ANCHOR_RESULT_RADIUS_SQ:
			anchor_pending = true
			return -1
	for at in range(min(ANCHOR_INLINE_TESTS, shortlist.size())):
		anchor_stats.tests += 1
		if can_traverse(position, nav_points[shortlist[at][1]]): return shortlist[at][1]
	anchor_stats.deferred += 1
	_anchor_jobs.append({"position": position, "points": shortlist, "at": ANCHOR_INLINE_TESTS, "stage": 0, "closest": -1, "distance": INF})
	anchor_pending = true
	set_physics_process(true)
	return -1

func _physics_process(_delta):
	var started = OS.get_ticks_usec()
	while not _anchor_jobs.empty():
		if _advance_anchor_job(_anchor_jobs[0]): _anchor_jobs.pop_front()
		if OS.get_ticks_usec() - started >= ANCHOR_SLICE_US: return
	set_physics_process(false)

# One walk test at most. Same order as the immediate search: 6 nearest, 24 nearest, then every point.
func _advance_anchor_job(job):
	if job.stage < 2:
		if job.at < job.points.size():
			var index = job.points[job.at][1]
			job.at += 1
			anchor_stats.tests += 1
			if can_traverse(job.position, nav_points[index]): return _finish_anchor_job(job, index)
			return false
		job.stage += 1
		if job.stage == 1:
			job.points = _nearest_nav_points(job.position, ANCHOR_WIDE)
			return false
		anchor_stats.fallbacks += 1
		job.at = 0
		job.tested = {}
		for entry in job.points: job.tested[entry[1]] = true
	while job.at < nav_points.size():
		var i = job.at
		job.at += 1
		if job.tested.has(i) or nav_astar.get_point_connections(i).empty(): continue
		var candidate_distance = job.position.distance_squared_to(nav_points[i])
		if candidate_distance >= job.distance: continue
		anchor_stats.tests += 1
		if can_traverse(job.position, nav_points[i]):
			job.closest = i
			job.distance = candidate_distance
		return false
	return _finish_anchor_job(job, job.closest)

func _finish_anchor_job(job, anchor):
	_anchor_results.append({"position": job.position, "anchor": anchor, "until": OS.get_ticks_msec() + ANCHOR_RESULT_MS})
	return true

func _reachable_anchor_exhaustive(position):
	var closest = -1
	var distance = INF
	for i in range(nav_points.size()):
		if nav_astar.get_point_connections(i).empty():
			continue
		var candidate_distance = position.distance_squared_to(nav_points[i])
		if candidate_distance < distance and can_traverse(position, nav_points[i]):
			closest = i
			distance = candidate_distance
	return closest

func get_nav_path(from_pos: Vector3, to_pos: Vector3) -> PoolVector3Array:
	var profiler = get_node_or_null("/root/RuntimeProfiler")
	if profiler == null or not profiler.enabled: return _profile_body_get_nav_path(from_pos, to_pos)
	var start_us = OS.get_ticks_usec()
	var path = _profile_body_get_nav_path(from_pos, to_pos)
	profiler.add_time("ai.nav_path", OS.get_ticks_usec() - start_us)
	return path

func _profile_body_get_nav_path(from_pos: Vector3, to_pos: Vector3) -> PoolVector3Array:
	# Never turn an A* failure into an unchecked straight line through a wall.
	if not nav_graph_ready or nav_points.empty():
		return PoolVector3Array([to_pos]) if can_traverse(from_pos, to_pos) else PoolVector3Array()
	var start_id = reachable_anchor(from_pos)
	var goal_pending = anchor_pending
	anchor_pending = false
	var end_id = reachable_anchor(to_pos)
	if nav_budgeted and not anchor_pending:
		if _goal_anchors.size() >= 256: _goal_anchors.clear()
		_goal_anchors[to_pos] = end_id
	anchor_pending = anchor_pending or goal_pending
	if start_id == -1 or end_id == -1:
		return PoolVector3Array()
	var path = nav_astar.get_point_path(start_id, end_id)
	if path.empty():
		return path
	if path[path.size() - 1].distance_to(to_pos) > 0.5 and can_traverse(path[path.size() - 1], to_pos):
		path.append(to_pos)
	return path

var _nav_exits = {} # a ledge or upper floor -> the network a bot lands in when it walks off
func _build_nav_components():
	# The walk graph is static once built; flood-filling it per goal pick caused
	# 50-60 ms bot hitches. Label connected components once instead.
	_nav_component_of = PoolIntArray()
	_nav_component_of.resize(nav_points.size())
	for i in range(nav_points.size()): _nav_component_of[i] = -1
	_nav_components = []
	for start in range(nav_points.size()):
		if _nav_component_of[start] != -1: continue
		var id = _nav_components.size()
		var members = PoolIntArray()
		var pending = [start]
		_nav_component_of[start] = id
		while not pending.empty():
			var node = pending.pop_back()
			members.append(node)
			for next in nav_astar.get_point_connections(node):
				if _nav_component_of[next] == -1 and (nav_drops.empty() or nav_astar.are_points_connected(next, node, false)):
					_nav_component_of[next] = id
					pending.append(next)
		_nav_components.append(members)
	_nav_exits = {}
	for drop in nav_drops: _nav_exits[_nav_component_of[drop[0]]] = _nav_component_of[drop[1]]

func _patrol_target_ok(p, current_pos, prefer_cross):
	if prefer_cross: return (current_pos.z < 0 and p.z > 20.0) or (current_pos.z > 0 and p.z < -20.0)
	return p.distance_to(current_pos) > 15.0

# Objectives stand on the ground, walkers' positions are at chest height: the place to walk to for touching one.
func standing_at(place: Vector3) -> Vector3:
	var hit = game.get_world().direct_space_state.intersect_ray(place + Vector3(0, 0.9, 0), place - Vector3(0, 2.5, 0), [], 1)
	return place if hit.empty() else hit.position + Vector3(0, 0.9, 0)

# A random walk point inside an objective's area, or the middle of it when it has none.
func point_in_zone(center: Vector3, radius: float) -> Vector3:
	var found = []
	for p in nav_points:
		if abs(p.y - center.y) < 2.2 and Vector2(p.x - center.x, p.z - center.z).length() < radius: found.append(p)
	return standing_at(center) if found.empty() else found[randi() % found.size()]

func get_patrol_goal(current_pos: Vector3, is_allies: bool) -> Vector3:
	if not nav_graph_ready or nav_points.empty():
		return current_pos
	var anchor = reachable_anchor(current_pos)
	if anchor == -1:
		return current_pos
	if _nav_components.empty(): _build_nav_components()
	var home = _nav_component_of[anchor]
	var members = _nav_components[_nav_exits.get(home, home)]
	var prefer_cross = randf() < 0.75
	# Sampling keeps the same random-goal distribution without scanning the whole graph.
	for _attempt in range(24):
		var p = nav_points[members[randi() % members.size()]]
		if _patrol_target_ok(p, current_pos, prefer_cross): return p
	var targets = []
	for i in members:
		if _patrol_target_ok(nav_points[i], current_pos, prefer_cross): targets.append(nav_points[i])
	if targets.empty():
		for i in members:
			if nav_points[i].distance_to(current_pos) > 0.75: targets.append(nav_points[i])
	if targets.empty():
		return current_pos
	return targets[randi() % targets.size()]
