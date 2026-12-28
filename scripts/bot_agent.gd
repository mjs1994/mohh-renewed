extends KinematicBody
var stair_probe_count = 0

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const CharacterActor = preload("res://scripts/character_actor.gd")

enum BotState { PATROL, COMBAT, RELOAD, DEAD }

var bot_id = 101
var bot_name = "Pvt. Miller"
var team = "Axis" # "Allies" or "Axis" or "DM"
var bot_team = "Axis"
var game = null
var actor = null
var collider = null

var max_health = 100
var health = 100
var is_dead = false
var respawn_timer = 0.0
var waiting_for_spawn = false

var uniform = {}
var weapon = {}
var weapon_index = 0
var weapon_id = ""
var weapon_damage = 25
var fire_rate = 8.0 # rounds per sec
var mag_capacity = 30
var ammo_loaded = 30
var reserve_ammo = 120
var perception_timer=0.0
var perception_target=0
var perception_eye=Vector3.ZERO
var perception_point=Vector3.ZERO
var perception_clear=false
var perception_queries=0
var grenade_charges = 2
var grenade_phase=""
var grenade_elapsed=0.0
var grenade_target=Vector3.ZERO
var grenade_weapon_index=-1
var grenade_projectile=null
var reload_time = 2.4
var reload_timer = 0.0

var state = BotState.PATROL
var current_target = null
var distant_think_accum = 0.0
var distant_think_updates = 0
var full_think_updates = 0
var target_check_timer = 0.0
var waypoints = []
var waypoint_idx = 0
var stuck_timer = 0.0
var last_pos = Vector3.ZERO

# Combat tuning
var burst_shots_left = 0
var burst_timer = 0.0
var burst_cooldown = 0.0
var reaction_timer = 0.0
var aim_accuracy = 0.35
var avoid_dir = Vector3.ZERO
var avoid_timer = 0.0
var invulnerable_timer = 0.0
var grenade_timer = 8.0
var grenade_cooldown = 14.0
var target_lost_timer = 0.0
var target_last_pos = Vector3.ZERO
var strafe_timer = 0.0
var strafe_dir_sign = 1.0
var crouch_combat_timer = 0.0
var combat_stuck_timer = 0.0
var combat_run_clip = "ras_xx_mv_run_a_fwd"
var combat_run_timer = 0.0
var run_clip_bag = []
var firing_window = 1.8
var repositioning = false
var tactical_goal = Vector3.ZERO
var tactical_move_timer = 0.0
var ineffective_timer = 0.0
var observed_target_health = 100
var ignored_target = null
var ignored_target_timer = 0.0
var seeking_reload_cover = false
const STEP_HEIGHT = 0.36
const FLOOR_SNAP = 0.40
const SteepStart = preload("res://scripts/steep_start.gd")
const FLOOR_ANGLE = 1.117 # as the player

var current_path = PoolVector3Array()
var path_idx = 0
var current_goal = Vector3.ZERO
var goal_wait_timer = 0.0
var path_retry_timer = 0.0
# Some scenery has gaps a body can slide into but not walk out of (Holland Bridge -36.2, 4.4, -42.2 kept a bot for five minutes).
var lost_picks = 0 # goal choices in a row that found no way to walk from here
var stuck_place = Vector3.INF
var stuck_repeats = 0
var progress_place = Vector3.INF # shuffling to and fro in front of an obstacle is not standing still, but gets nowhere either
var progress_timer = 0.0
var trapped_since = -1.0

# Render interpolation state
var previous_position = Vector3.ZERO
var current_position = Vector3.ZERO
var previous_yaw = 0.0
var current_yaw = 0.0

var velocity = Vector3.ZERO
var hit_reactions = ["rifle_ras_mp_hitchest", "rifle_ras_mp_hitright", "rifle_ras_mp_hitstomach", "rifle_ras_mp_hitarmlft"]
var reaction_idx = 0

func _ready():
	# A body put somewhere else under our feet (a comrade who respawns) counts as a platform at 90 m/s: never take its speed along.
	moving_platform_apply_velocity_on_leave = PLATFORM_VEL_ON_LEAVE_NEVER
	name = "Bot_%s" % bot_name.replace(" ", "_")
	collision_layer = 1 | 4 # Layer 1: Floor/Snap, Layer 3: Hitbox
	collision_mask = 1 # Collide with map

	collider = CollisionShape.new()
	var capsule = CapsuleShape.new()
	capsule.radius = 0.36
	capsule.height = 1.0
	collider.shape = capsule
	collider.rotation_degrees.x = 90
	collider.translation.y = 0.0
	add_child(collider)

	actor = Spatial.new()
	actor.set_script(preload("res://scripts/server_actor.gd") if is_instance_valid(game) and game.dedicated_server else CharacterActor)
	actor.uniform = uniform
	actor.weapon = weapon
	actor.translation.y = -0.8
	add_child(actor)

	_init_weapon_stats()
	previous_position = global_transform.origin
	current_position = global_transform.origin
	previous_yaw = rotation.y
	current_yaw = rotation.y
	# Stagger scan timers so not all bots scan simultaneously
	target_check_timer = randf() * 0.4
	_setup_bot_rate()
	kinematic_moves = is_instance_valid(game) and is_instance_valid(game.performance_options) and bool(game.performance_options.kinematic_bots)

# Bots tick every `period_steps` physics steps instead of every step (performance_options.bot_hz),
# staggered by id so the work spreads across physics steps. Timers get the accumulated delta, and
# _process interpolates over the whole bot period.
var period_steps = 1
var base_period_steps = 1
var base_steps_float = 0.0 # 0 = bot scheduling disabled
var step_counter = 0
var steps_since_tick = 0
var tick_accum = 0.0

# Bots near a human keep the full bot_hz; mid-range bots tick at two thirds of it, distant ones at a
# third (5 Hz at bot_hz 15). Bots nobody can see do not need smooth 15 Hz collision movement.
func _relevance_period_steps():
	if base_steps_float <= 0.0: return 1
	var scale = float(game.performance_options.bot_rate_scale) if is_instance_valid(game) and is_instance_valid(game.performance_options) else 1.0
	var tier = _tier_multiplier()
	# The load governor may slow far bots a lot, but bots near a human or fighting keep reacting: at most 2x their tier period.
	if tier <= 1.5: scale = min(scale, 2.0)
	return int(max(1, ceil(base_steps_float * tier * scale - 0.001)))

func _tier_multiplier():
	var nearest = INF
	if is_instance_valid(game):
		if is_instance_valid(game.player): nearest = global_transform.origin.distance_squared_to(game.player.global_transform.origin)
		if is_instance_valid(game.network_session) and game.network_session.active:
			for peer in game.network_session.remote_players.values():
				if is_instance_valid(peer): nearest = min(nearest, global_transform.origin.distance_squared_to(peer.global_transform.origin))
	if nearest < 900.0: return 1.0
	if nearest < 3025.0 or is_instance_valid(current_target): return 1.5
	return 3.0

func _setup_bot_rate():
	var options = game.performance_options if is_instance_valid(game) else null
	var hz = float(options.bot_hz) if is_instance_valid(options) else 0.0
	# Periods are kept as fractional steps so tiers and the AI governor still work when the physics rate
	# is at or below the bot rate (potato mode runs 15 Hz physics: base 1 step, far bots 3, overloaded 12).
	base_steps_float = float(Engine.iterations_per_second) / hz if hz > 0.0 else 0.0
	base_period_steps = int(max(1, round(base_steps_float)))
	period_steps = base_period_steps
	step_counter = bot_id % period_steps
	steps_since_tick = 0
	tick_accum = 0.0

func configure(p_game, p_id, p_name, p_team, p_uniform, p_weapon, p_weapon_idx):
	game = p_game
	bot_id = p_id
	bot_name = p_name
	team = p_team
	bot_team = p_team
	uniform = p_uniform
	weapon = p_weapon
	weapon_index = p_weapon_idx
	weapon_id = str(weapon.get("id", ""))
	
	if is_instance_valid(actor):
		actor.load_uniform(uniform)
		actor.set_weapon(weapon)
	_init_weapon_stats()

func _init_weapon_stats():
	weapon_id = str(weapon.get("id", "smg_thompson_gun_geo"))
	if is_instance_valid(game) and is_instance_valid(game.player):
		weapon_damage = int(game.player.get_weapon_stat(weapon_id, "damage", 25))
		var fr = float(game.player.get_weapon_stat(weapon_id, "fire_rate", 8.0))
		fire_rate = max(1.0, fr)
		mag_capacity = int(game.player.magazine_capacity(weapon_id))
		reserve_ammo = int(game.player.get_weapon_stat(weapon_id, "reserve_ammo", 120))
	else:
		weapon_damage = 25
		fire_rate = 8.0
		mag_capacity = 30
		reserve_ammo = 120
	ammo_loaded = mag_capacity
	grenade_charges = 2

func set_waypoints(wp_list):
	waypoints = wp_list
	# A bot not yet in the world has no place to plan from; it picks its first goal on its first tick.
	if is_inside_tree(): _pick_next_patrol_goal()

func _pick_initial_waypoint():
	_pick_next_patrol_goal()

func _pick_next_patrol_goal():
	if not is_instance_valid(game) or not is_instance_valid(game.get("bot_manager")):
		return
	var my_pos = global_transform.origin if is_inside_tree() else translation
	game.bot_manager.anchor_pending = false
	var obj_target = _get_objective_target_pos()
	if obj_target != null:
		current_goal = obj_target
	else:
		current_goal = game.bot_manager.get_patrol_goal(my_pos, team == "Allies")
	current_path = game.bot_manager.get_nav_path(my_pos, current_goal)
	path_idx = 0
	if game.bot_manager.anchor_pending: return
	if not current_path.empty():
		lost_picks = 0
	elif game.bot_manager.reachable_anchor(my_pos) == -1 and not game.bot_manager.anchor_pending:
		lost_picks += 1
	elif obj_target != null:
		# This objective or pickup cannot be walked to from here: do something else instead of standing still.
		current_goal = game.bot_manager.get_patrol_goal(my_pos, team == "Allies")
		current_path = game.bot_manager.get_nav_path(my_pos, current_goal)

const TRAPPED_PICKS = 4
const TRAPPED_REPEATS = 3
const TRAPPED_PATIENCE = 6.0 # seconds: a bot in plain view waits this long for the player to look away

# Moves a trapped bot to the nearest free walkable point, unseen if it can be.
func _leave_trap():
	if lost_picks < TRAPPED_PICKS and stuck_repeats < TRAPPED_REPEATS:
		trapped_since = -1.0
		return false
	var now = float(Engine.get_physics_frames()) / Engine.iterations_per_second
	if trapped_since < 0.0: trapped_since = now
	var player = game.player
	if is_instance_valid(player) and not player.is_dead and now - trapped_since < TRAPPED_PATIENCE:
		var away = global_transform.origin - player.global_transform.origin
		if away.length() < 40.0 and away.normalized().dot(-player.global_transform.basis.z) > 0.3: return false
	var manager = game.bot_manager
	for entry in manager._nearest_nav_points(global_transform.origin, 12):
		var point = manager.nav_points[entry[1]]
		if manager.nav_astar.get_point_connections(entry[1]).empty() or entry[0] < 1.0 or not manager._standable(point): continue
		var free = true
		for other in [player] + manager.get_active_bots():
			if other != self and is_instance_valid(other) and other.global_transform.origin.distance_to(point) < 1.2: free = false
		if not free: continue
		global_transform.origin = point
		velocity = Vector3.ZERO
		previous_position = translation
		current_position = translation
		last_pos = point
		idle_move_skips = 99 # make a real move there to find the floor
		lost_picks = 0
		stuck_repeats = 0
		stuck_place = Vector3.INF
		trapped_since = -1.0
		_pick_next_patrol_goal()
		return true
	return false

func _pick_next_waypoint():
	_pick_next_patrol_goal()

# Vita: physics runs on every second frame, and the bots' work on top of the player's made those frames ~17 ms longer than the
# ones between (24 December profile). Due bots now tick from _process on a frame without a physics step, and share a time budget
# per frame, so the same work is spread evenly. A bot never waits more than BALANCE_WAIT frames.
var balance_ticks = OS.get_name() in ["Vita", "PSVita"]
const BALANCE_WAIT = 2
const BALANCE_BUDGET_US = 7000
const BALANCE_LOAD = {"frame": -1, "us": 0} # shared by all bots
var tick_due = false
var frames_unmoved = 0
var due_frames = 0
var seen_steps = -1
var since_tick = 0.0
var tick_span = 0.1

func _render_fraction():
	if balance_ticks: return clamp(since_tick / tick_span, 0.0, 1.0)
	var fraction = Engine.get_physics_interpolation_fraction()
	if period_steps > 1: fraction = clamp((float(steps_since_tick) + fraction) / float(period_steps), 0.0, 1.0)
	return fraction

func _balanced_tick(delta):
	since_tick += delta
	var steps = Engine.get_physics_frames()
	var stepped = steps != seen_steps
	seen_steps = steps
	if not tick_due: return
	var frame = Engine.get_idle_frames()
	if BALANCE_LOAD.frame != frame:
		BALANCE_LOAD.frame = frame
		BALANCE_LOAD.us = 0
	due_frames += 1
	if due_frames <= BALANCE_WAIT and (stepped or BALANCE_LOAD.us >= BALANCE_BUDGET_US): return
	var started = OS.get_ticks_usec()
	var was_dead = is_dead
	var shown = _render_fraction()
	var shown_position = previous_position.linear_interpolate(current_position, shown)
	var shown_yaw = lerp_angle(previous_yaw, current_yaw, shown)
	var elapsed = tick_accum
	tick_due = false
	due_frames = 0
	step_counter = 0
	steps_since_tick = 0
	tick_accum = 0.0
	period_steps = _relevance_period_steps()
	_profile_body_physics_process(elapsed)
	frames_unmoved = 99 # the drawn body hangs from the one that just moved, so it must be placed again on this frame
	since_tick = 0.0
	tick_span = max(0.02, float(period_steps) / float(Engine.iterations_per_second))
	# Continue from where the body is drawn, so an early or late tick never shows as a jump. Respawns do jump.
	if not was_dead and not is_dead and shown_position.distance_squared_to(current_position) < 36.0:
		previous_position = shown_position
		previous_yaw = shown_yaw
	var spent = OS.get_ticks_usec() - started
	BALANCE_LOAD.us += spent
	if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled: _runtime_profiler.add_time("script.bots.physics", spent)

func _physics_process(delta):
	# Scheduling must run whenever it is enabled, including a base period of 1 (potato/Vita: 15 Hz physics, 15 Hz bots). It used to be
	# gated on period_steps > 1, so at a base of 1 it never re-evaluated and the distance tiers and load governor never applied.
	if base_steps_float > 0.0:
		tick_accum += delta
		step_counter += 1
		if step_counter < period_steps:
			steps_since_tick += 1
			return
		if balance_ticks:
			tick_due = true # _process runs it on a frame without a physics step
			return
		step_counter = 0
		steps_since_tick = 0
		delta = tick_accum
		tick_accum = 0.0
		period_steps = _relevance_period_steps()
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_physics_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_physics_process(delta)
	_runtime_profiler.add_time("script.bots.physics", OS.get_ticks_usec() - profiler_start_us)

var trace_frames = 0
const TRACE_AT = [1, 2, 3, 5, 10, 30, 100, 300]

func _trace_frame():
	trace_frames += 1
	if trace_frames in TRACE_AT and is_instance_valid(game) and is_instance_valid(game.bot_manager):
		game.bot_manager.trace("bot %d physics frame %d state=%s dead=%s pos=%s" % [bot_id, trace_frames, str(state), str(is_dead), str(global_transform.origin)])

func _profile_body_physics_process(delta):
	_trace_frame()
	if is_instance_valid(game) and game.player.menu_open and not game.multiplayer.has_network_peer():
		return
	previous_position = current_position
	previous_yaw = current_yaw
	var void_height = game.recovered_map.void_height()
	var past_void = global_transform.origin.y < void_height
	if past_void or game.recovered_map.is_fatal_position(global_transform.origin):
		if not is_dead:
			invulnerable_timer = 0.0
			take_hit(9999, null)
		else:
			velocity = Vector3.ZERO
			if past_void:
				global_transform.origin.y = void_height

	if is_dead:
		var mode = game.game_mode_manager.current_mode
		if is_instance_valid(mode) and not mode.allow_respawn and not waiting_for_spawn:
			return
		respawn_timer -= delta
		if respawn_timer <= 0.0:
			respawn()
		return

	var throwing = _advance_grenade(delta)
	var think_delta = 0.0 if throwing else _take_think_delta(delta)
	if think_delta > 0.0:
		ignored_target_timer = max(0.0, ignored_target_timer - think_delta)
		# Target scanning (check every 0.3s)
		target_check_timer -= think_delta
		if target_check_timer <= 0.0:
			target_check_timer = 0.25 + randf() * 0.15
			_scan_for_targets()
	
		match state:
			BotState.PATROL:
				_process_patrol(think_delta)
			BotState.COMBAT:
				_process_combat(think_delta)
			BotState.RELOAD:
				_process_reload(think_delta)

	update_stance_collision()

	if invulnerable_timer > 0.0:
		var is_hardcore = is_instance_valid(game) and bool(game.get("hardcore"))
		if is_hardcore:
			invulnerable_timer = 0.0
		else:
			invulnerable_timer = max(0.0, invulnerable_timer - delta)

	if is_instance_valid(actor):
		var is_hardcore = is_instance_valid(game) and bool(game.get("hardcore"))
		actor.invulnerable_flash = (invulnerable_timer > 0.0) and not is_hardcore

	# Apply gravity & grounded motion with authentic stair stepping
	velocity.y -= 18.0 * delta
	_move_grounded(delta)
	var covered_ground = Vector2(translation.x - previous_position.x, translation.z - previous_position.z).length()
	still_time = still_time + delta if covered_ground < 0.4 * delta else 0.0
	if not kin_moved and is_on_wall():
		for ci in range(get_slide_count()):
			var col = get_slide_collision(ci)
			if col.normal.y < 0.6:
				velocity = velocity.slide(col.normal)
	current_position = translation
	current_yaw = rotation.y

func update_stance_collision():
	if not is_instance_valid(collider) or not is_instance_valid(actor): return
	var height=0.4 if actor.crouched else 1.0
	var offset=-0.3 if actor.crouched else 0.0
	# CapsuleShape setters rebuild physics data even for identical values.
	if not is_equal_approx(collider.shape.height,height): collider.shape.height=height
	if not is_equal_approx(collider.translation.y,offset): collider.translation.y=offset

func _distant_patrol_thinking():
	if state != BotState.PATROL or is_dead or is_instance_valid(current_target): return false
	if not is_instance_valid(game) or not is_instance_valid(game.performance_options) or not game.performance_options.distant_ai: return false
	if is_instance_valid(game.player) and global_transform.origin.distance_squared_to(game.player.global_transform.origin) < 1600.0: return false
	if is_instance_valid(game.network_session):
		for peer in game.network_session.remote_players.values():
			if is_instance_valid(peer) and global_transform.origin.distance_squared_to(peer.global_transform.origin) < 1600.0: return false
	return true

func _take_think_delta(delta):
	distant_think_accum += delta
	if _distant_patrol_thinking():
		if distant_think_accum < 0.1 - 0.000001: return 0.0
		distant_think_updates += 1
	else:
		full_think_updates += 1
	var elapsed = distant_think_accum
	distant_think_accum = 0.0
	return elapsed

func get_engagement_distance() -> float:
	if weapon_id in ["rifle_gewehrScoped_gun_geo", "rifle_enfieldScoped_gun_geo"]:
		return 70.0
	elif weapon_id.begins_with("rifle_") and weapon_id != "rifle_shotgun_gun_geo":
		return 50.0
	elif weapon_id.begins_with("mg_") or weapon_id.begins_with("mmg_"):
		return 45.0
	elif weapon_id.begins_with("smg_"):
		return 32.0
	elif weapon_id == "rifle_shotgun_gun_geo":
		return 20.0
	elif weapon_id.to_lower().begins_with("pistol"):
		return 25.0
	return 40.0

func _scan_for_targets():
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_scan_for_targets()
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_scan_for_targets()
	_runtime_profiler.add_time("ai.target_scan", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_scan_for_targets():
	if ammo_loaded <= 0 and reserve_ammo <= 0:
		current_target = null
		state = BotState.PATROL
		return
	if not is_instance_valid(game):
		return

	var is_team_mode = false
	if is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
		is_team_mode = bool(game.game_mode_manager.current_mode.team_based)

	# Evaluate candidate enemies: player and other bots
	var candidates = []
	if is_instance_valid(game.player) and not game.player.is_dead:
		var p_team = "Allies"
		if is_instance_valid(game.network_session) and game.network_session.active:
			p_team = game.network_session.get_local_team()
		elif is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
			p_team = game.game_mode_manager.current_mode.get_player_team(1)

		if not is_team_mode or team == "DM" or p_team == "DM" or p_team != team:
			candidates.append(game.player)

	# Check other bots in bot_manager
	if is_instance_valid(game.network_session) and game.network_session.active and multiplayer.is_network_server():
		for peer_actor in game.network_session.remote_players.values():
			if is_instance_valid(peer_actor) and peer_actor.health > 0:
				if not is_team_mode or peer_actor.team == "DM" or peer_actor.team != team:
					candidates.append(peer_actor)
	if game.has_node("BotManager"):
		var bm = game.get_node("BotManager")
		for other_bot in bm.get_active_bots():
			if other_bot != self and is_instance_valid(other_bot) and not other_bot.is_dead:
				if not is_team_mode or team == "DM" or other_bot.team == "DM" or other_bot.team != team:
					candidates.append(other_bot)

	# Find closest candidate with clear Line of Sight within weapon engagement range
	var best = null
	var best_dist = get_engagement_distance()
	var eye_pos = global_transform.origin + Vector3(0, 0.25, 0)
	var direct_state = get_world().direct_space_state
	var los_mask = 2 if (is_instance_valid(game) and is_instance_valid(game.recovered_map) and game.recovered_map.has_method("has_scenery_collision") and game.recovered_map.has_scenery_collision()) else 1

	for c in candidates:
		if c == ignored_target and ignored_target_timer > 0.0:
			continue
		var target_eye = _target_torso(c)
		var dist = eye_pos.distance_to(target_eye)
		if dist < best_dist and direct_state:
			var hit = direct_state.intersect_ray(eye_pos, target_eye, [self, c], los_mask)
			if hit.empty():
				best = c
				best_dist = dist

	if is_instance_valid(best):
		if current_target != best:
			if is_instance_valid(game.voices): game.voices.shout(self, "ESPT" if current_target == null else "MESP", 0.7 if current_target == null else 0.3, 0.3)
			firing_window = rand_range(1.3, 2.1)
			repositioning = false
			ineffective_timer = 0.0
			observed_target_health = best.health
			target_last_pos = best.global_transform.origin
			reaction_timer = rand_range(0.65, 1.0)
		current_target = best
		if state != BotState.RELOAD:
			state = BotState.COMBAT
	else:
		if state == BotState.COMBAT and target_lost_timer > 3.0:
			_abandon_engagement()

func _get_objective_target_pos():
	if is_instance_valid(game.pickup_manager):
		var supply = game.pickup_manager.supply_goal(self)
		if supply != null:
			return supply
	return _mode_goal()

# Where this bot's team needs it. Null: nothing to do for the mode, walk around.
func _mode_goal():
	if not is_instance_valid(game) or not is_instance_valid(game.game_mode_manager): return null
	var gm = game.game_mode_manager.current_mode
	if not is_instance_valid(gm) or gm.state != gm.MatchState.ACTIVE: return null
	match gm.mode_id:
		"campaign": return gm.bot_goal(self)
		"infiltration": return _flag_goal(gm)
		"demolition": return _bomb_goal(gm)
		"domination", "battlelines", "hold_the_line": return _zone_goal(gm)
	return null

func _flag_goal(gm):
	var home = gm.allies_flag_base if team == "Allies" else gm.axis_flag_base
	var enemy = gm.axis_flag_base if team == "Allies" else gm.allies_flag_base
	if not is_instance_valid(home) or not is_instance_valid(enemy): return null
	if enemy.carrier == self: return game.bot_manager.standing_at(home.global_transform.origin)
	if home.state == home.FlagState.DROPPED: return game.bot_manager.standing_at(home.flag_node.global_transform.origin)
	if enemy.state == enemy.FlagState.CARRIED: return null
	if bot_id % 4 == 3 and randf() < 0.6: return game.bot_manager.point_in_zone(home.global_transform.origin, 9.0)
	return game.bot_manager.standing_at(enemy.flag_node.global_transform.origin)

func _zone_goal(gm):
	var open = []
	var ours = []
	for zone in gm.objectives:
		if not is_instance_valid(zone): continue
		if zone.current_team != team or zone.contested or zone.progress < 1.0:
			# team mates spread out: every bot finds some of the zones a little nearer than others do
			var bias = 1.0 + 0.5 * float((bot_id + open.size() * 2) % 3)
			open.append([global_transform.origin.distance_to(zone.global_transform.origin) * bias, zone])
		else:
			ours.append(zone)
	var chosen = null
	var nearest = INF
	for entry in open:
		if entry[0] < nearest:
			nearest = entry[0]
			chosen = entry[1]
	if chosen == null:
		if ours.empty() or (gm.mode_id != "hold_the_line" and randf() > 0.5): return null
		chosen = ours[randi() % ours.size()]
	return game.bot_manager.point_in_zone(chosen.global_transform.origin, chosen.capture_radius * 0.75)

func _bomb_goal(gm):
	var sites = []
	for site in [gm.site_a, gm.site_b]:
		if is_instance_valid(site): sites.append(site)
	if sites.empty(): return null
	for site in sites:
		if site.state in [site.SiteState.ARMED, site.SiteState.DEFUSING]:
			return game.bot_manager.point_in_zone(site.global_transform.origin, 9.0 if team == "Allies" else site.arm_radius * 0.7)
	if team == "Allies":
		# one target a round for the whole squad, so the one with the bomb has company
		var target = sites[(gm.current_round + gm.bomb_carrier_id) % sites.size()]
		var carrying = bot_id == gm.bomb_carrier_id
		return game.bot_manager.point_in_zone(target.global_transform.origin, target.arm_radius * 0.7 if carrying else 8.0)
	return game.bot_manager.point_in_zone(sites[bot_id % sites.size()].global_transform.origin, 10.0)

func _process_patrol(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process_patrol(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process_patrol(delta)
	_runtime_profiler.add_time("ai.patrol", OS.get_ticks_usec() - profiler_start_us)

var feeler_rest = 0
var feeler_waypoint = -1
func _profile_body_process_patrol(delta):
	var direct_state = get_world().direct_space_state if is_inside_tree() else null
	if (lost_picks >= TRAPPED_PICKS or stuck_repeats >= TRAPPED_REPEATS) and _leave_trap(): return
	if current_path.empty() or path_idx >= current_path.size():
		goal_wait_timer -= delta
		if goal_wait_timer <= 0.0:
			_pick_next_patrol_goal()
			goal_wait_timer = 0.15 if game.bot_manager.anchor_pending else rand_range(0.4, 1.2)
		if current_path.empty() or path_idx >= current_path.size():
			velocity.x = lerp(velocity.x, 0.0, delta * 6.0)
			velocity.z = lerp(velocity.z, 0.0, delta * 6.0)
			actor.play_state("idle")
			return

	var target_wp = current_path[path_idx]
	var to_wp = target_wp - global_transform.origin
	var vert_dist = abs(to_wp.y)
	to_wp.y = 0.0
	var dist = to_wp.length()

	# Reaching a node from two metres away cuts across obstacle corners.
	var arrived = dist < 0.65 and vert_dist < 0.75
	# Somebody else, or the post itself, stands on the very spot: close enough. He holds the place from here.
	if not arrived and still_time > 0.3 and path_idx == current_path.size() - 1 and dist < 2.0 and vert_dist < 1.5 and _holds_places(): arrived = true
	if arrived:
		path_idx += 1
		if path_idx >= current_path.size():
			goal_wait_timer = rand_range(2.5, 6.0) if _holds_places() else 0.0
			stuck_timer = 0.0
			progress_timer = 0.0
			if goal_wait_timer > 0.0: return
		if path_idx < current_path.size():
			target_wp = current_path[path_idx]
			to_wp = target_wp - global_transform.origin
			vert_dist = abs(to_wp.y)
			to_wp.y = 0.0
			dist = to_wp.length()

	# Stuck detection and active recovery
	var moved_dist = (global_transform.origin - last_pos).length()
	if moved_dist < 0.6 * delta:
		stuck_timer += delta
		if stuck_timer > 1.2:
			stuck_timer = 0.0
			stuck_repeats = stuck_repeats + 1 if stuck_place.distance_squared_to(global_transform.origin) < 1.0 else 1
			stuck_place = global_transform.origin
			_pick_next_patrol_goal()
			var jolt = transform.basis.x * (4.0 if randf() < 0.5 else -4.0)
			velocity.x += jolt.x
			velocity.z += jolt.z
	else:
		stuck_timer = max(0.0, stuck_timer - delta * 2.0)
	last_pos = global_transform.origin
	if progress_place.distance_squared_to(last_pos) > 2.25:
		progress_place = last_pos
		progress_timer = 0.0
		stuck_repeats = 0
	else:
		progress_timer += delta
		if progress_timer > 5.0:
			progress_timer = 0.0
			stuck_repeats += 2 # first another goal, then out of here
			stuck_place = last_pos
			_pick_next_patrol_goal()
			return

	var move_dir = to_wp.normalized() if to_wp.length() > 0.01 else -transform.basis.z

	# Dynamic whisker raycast obstacle avoidance with persistent steering
	if avoid_timer > 0.0:
		avoid_timer -= delta
		move_dir = avoid_dir
	elif feeler_rest > 0 and feeler_waypoint == path_idx:
		feeler_rest -= 1
	elif direct_state:
		var feeler_origin = global_transform.origin + Vector3(0, 0.8, 0)
		var feeler_hit = direct_state.intersect_ray(feeler_origin, feeler_origin + move_dir * 1.8, [self], 1 | 2)
		# A steep bank or stair on the way up is where the path goes, not a wall to walk round.
		if feeler_hit.empty() or (target_wp.y > global_transform.origin.y + 0.3 and feeler_hit.normal.y >= cos(FLOOR_ANGLE)):
			# Vita: a clear 1.8 m covers the next two ticks (about 0.25 m each) on the same leg of the path.
			if balance_ticks:
				feeler_rest = 2
				feeler_waypoint = path_idx
		else:
			var left_whisker = move_dir.rotated(Vector3.UP, deg2rad(45.0))
			var right_whisker = move_dir.rotated(Vector3.UP, deg2rad(-45.0))
			var left_hit = direct_state.intersect_ray(feeler_origin, feeler_origin + left_whisker * 2.2, [self], 1 | 2)
			var right_hit = direct_state.intersect_ray(feeler_origin, feeler_origin + right_whisker * 2.2, [self], 1 | 2)
			if left_hit.empty():
				avoid_dir = left_whisker.normalized()
				avoid_timer = 0.65
				move_dir = avoid_dir
			elif right_hit.empty():
				avoid_dir = right_whisker.normalized()
				avoid_timer = 0.65
				move_dir = avoid_dir
			else:
				var wall_n = feeler_hit.normal
				var slide_steer = move_dir.slide(wall_n).normalized()
				avoid_dir = slide_steer if slide_steer.length() > 0.1 else move_dir.rotated(Vector3.UP, PI * 0.5)
				avoid_timer = 0.65
				move_dir = avoid_dir

	var patrol_speed = 3.6
	velocity.x = move_dir.x * patrol_speed
	velocity.z = move_dir.z * patrol_speed

	var target_yaw = atan2(-move_dir.x, -move_dir.z)
	rotation.y = lerp_angle(rotation.y, target_yaw, delta * 7.0)
	_play_combat_run(delta)


var still_time = 0.0 # seconds without getting anywhere
func _holds_places():
	var mode = game.game_mode_manager.current_mode
	return is_instance_valid(mode) and mode.mode_id in ["domination", "battlelines", "hold_the_line"]

func _play_combat_run(delta):
	if still_time > 0.3: # held up: nobody runs on the spot
		actor.play_state("idle")
		return
	combat_run_timer -= delta
	if combat_run_timer <= 0.0 or actor.action != "preview":
		combat_run_timer = rand_range(2.2, 4.2)
		if run_clip_bag.empty():
			for clip in [actor.state_clip("run"), "ras_xx_mv_run_a_fwd", "ras_xx_mv_run_a_fwd_helmetgrab", "ras_xx_mv_run_a_fwd_duck"]:
				if clip in actor.available and not clip in run_clip_bag:
					run_clip_bag.append(clip)
			run_clip_bag.shuffle()
		# Avoid repeats both within a cycle and across its boundary.
		if run_clip_bag.size() > 1 and run_clip_bag.back() == combat_run_clip:
			var swap = run_clip_bag[0]
			run_clip_bag[0] = run_clip_bag.back()
			run_clip_bag[run_clip_bag.size() - 1] = swap
		if not run_clip_bag.empty():
			combat_run_clip = run_clip_bag.pop_back()
	if actor.current_clip != combat_run_clip or not actor.animation.is_playing():
		actor.play_clip(combat_run_clip, true)

func _process_combat(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process_combat(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process_combat(delta)
	_runtime_profiler.add_time("ai.combat", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process_combat(delta):
	if not is_instance_valid(current_target) or (current_target.has_method("is_dead") and current_target.is_dead) or current_target.get("health") <= 0:
		current_target = null
		state = BotState.PATROL
		actor.aiming = false
		actor.crouched = false
		return

	var to_enemy = current_target.global_transform.origin - global_transform.origin
	to_enemy.y = 0.0
	var dist = to_enemy.length()
	# Disengage if target has moved beyond maximum weapon engagement range
	if dist > get_engagement_distance() * 1.25:
		current_target = null
		state = BotState.PATROL
		actor.aiming = false
		actor.crouched = false
		return

	# Turn to face enemy
	var aim_dir = to_enemy.normalized()
	var target_yaw = atan2(-aim_dir.x, -aim_dir.z)
	if not repositioning:
		rotation.y = lerp_angle(rotation.y, target_yaw, delta * 12.0)
	actor.aiming = true

	# Update LOS tracking for grenade / cover behavior
	var eye_pos = global_transform.origin + Vector3(0, 0.25, 0)
	var tgt_pos = _target_torso(current_target)
	var muzzle = actor.get_muzzle_position()
	if muzzle != Vector3.ZERO:
		eye_pos = muzzle
	var direct_state = get_world().direct_space_state
	# Perception can run at 10 Hz for distant combat; every fired bullet still
	# performs its own fresh collision ray. Near combat remains full rate.
	perception_timer-=delta
	if dist<20.0 or perception_timer<=0 or perception_target!=current_target.get_instance_id() or perception_eye.distance_squared_to(eye_pos)>1.0 or perception_point.distance_squared_to(tgt_pos)>1.0:
		perception_timer=0.1
		perception_target=current_target.get_instance_id()
		perception_eye=eye_pos
		perception_point=tgt_pos
		var los_mask = 2 if game.recovered_map.has_scenery_collision() else 1
		perception_clear=direct_state==null or direct_state.intersect_ray(eye_pos,tgt_pos,[self,current_target],los_mask).empty()
		perception_queries+=1
	var has_clear_los=perception_clear

	if has_clear_los:
		if target_lost_timer > 0.25:
			reaction_timer = max(reaction_timer, rand_range(0.35, 0.65))
		target_lost_timer = 0.0
		target_last_pos = current_target.global_transform.origin
	else:
		target_lost_timer += delta

	ineffective_timer += delta
	if current_target.health < observed_target_health:
		ineffective_timer = 0.0
	observed_target_health = current_target.health
	if ineffective_timer > 12.0:
		_abandon_engagement()
		return
	if ammo_loaded <= 0:
		if reserve_ammo <= 0:
			_abandon_engagement()
			return
		_start_reload()
		return
	if has_clear_los:
		firing_window -= delta
	if not repositioning and firing_window <= 0.0:
		_begin_tactical_move(false)
		if is_instance_valid(game) and is_instance_valid(game.voices): game.voices.shout(self, "MCRS", 0.3)
	if repositioning:
		if _move_tactical(delta):
			# Original bots can fire while crossing a clear engagement lane,
			# then stop again. Pursuit behind cover still never fires.
			if has_clear_los:
				actor.aiming = true
				rotation.y = lerp_angle(rotation.y, target_yaw, min(delta * 12.0, 1.0))
				_process_combat_fire(delta)
			return
		repositioning = false
		actor.moving = false
		firing_window = rand_range(1.3, 2.1)
		reaction_timer = 0.2
		actor.play_state("idle")

	# Tactical Grenade Throwing
	grenade_timer -= delta
	if grenade_timer <= 0.0 and dist >= 6.0 and dist <= 24.0:
		if target_lost_timer > 1.2 or (dist > 11.0 and randf() < 0.25):
			_throw_grenade(target_last_pos if not has_clear_los else current_target.global_transform.origin)
			grenade_timer = grenade_cooldown + randf() * 6.0

	# Tactical Crouch & Strafe Timers
	if crouch_combat_timer > 0.0:
		crouch_combat_timer -= delta
		actor.crouched = true
	else:
		actor.crouched = false

	strafe_timer -= delta
	if strafe_timer <= 0.0:
		strafe_timer = 1.4 + randf() * 1.8
		strafe_dir_sign = -strafe_dir_sign if randf() < 0.55 else strafe_dir_sign

	# Combat movement with obstacle avoidance & authentic animations
	var combat_dir = Vector3.ZERO
	if not has_clear_los:
		# Route along navigation path towards enemy's last known location
		if is_instance_valid(game) and is_instance_valid(game.get("bot_manager")):
			path_retry_timer = max(0.0, path_retry_timer - delta)
			if (path_retry_timer <= 0.0 and (current_path.empty() or path_idx >= current_path.size())) or (target_last_pos - current_goal).length() > 5.0:
				current_goal = target_last_pos
				game.bot_manager.anchor_pending = false
				current_path = game.bot_manager.get_nav_path(global_transform.origin, target_last_pos)
				path_idx = 0
				path_retry_timer = 0.15 if game.bot_manager.anchor_pending else 0.6
			if not current_path.empty() and path_idx < current_path.size():
				var wp = current_path[path_idx]
				var to_node = wp - global_transform.origin
				to_node.y = 0.0
				if to_node.length() < 0.65 and abs(wp.y - global_transform.origin.y) < 0.75:
					path_idx += 1
					if path_idx < current_path.size():
						wp = current_path[path_idx]
						to_node = wp - global_transform.origin
						to_node.y = 0.0
				combat_dir = to_node.normalized()
				_play_combat_run(delta)
	else:
		# Visible enemies are engaged from a stationary firing stance.
		actor.moving = false
		if actor.action in ["", "preview"]:
			actor.play_state("idle")

	# Whisker avoidance during combat so bots don't run into obstacles
	if direct_state and combat_dir != Vector3.ZERO:
		var c_origin = global_transform.origin + Vector3(0, 0.8, 0)
		var c_hit = direct_state.intersect_ray(c_origin, c_origin + combat_dir.normalized() * 1.6, [self], 1 | 2)
		if not c_hit.empty():
			var alt_dir = combat_dir.rotated(Vector3.UP, deg2rad(90.0 if strafe_dir_sign > 0 else -90.0))
			if direct_state.intersect_ray(c_origin, c_origin + alt_dir.normalized() * 1.6, [self], 1 | 2).empty():
				combat_dir = alt_dir
			else:
				strafe_dir_sign = -strafe_dir_sign

	# Combat stuck detection & recovery (only when trying to move, not during stillness when shooting)
	var is_shooting = (burst_shots_left > 0 or burst_timer > 0.0)
	var moved = (global_transform.origin - last_pos).length()
	if moved < 0.35 * delta and combat_dir != Vector3.ZERO and not is_shooting:
		combat_stuck_timer += delta
		if combat_stuck_timer > 0.8:
			combat_stuck_timer = 0.0
			strafe_dir_sign = -strafe_dir_sign
			var escape_jolt = transform.basis.x * (3.5 * strafe_dir_sign)
			velocity.x += escape_jolt.x
			velocity.z += escape_jolt.z
	else:
		combat_stuck_timer = max(0.0, combat_stuck_timer - delta * 2.0)
	if has_clear_los:
		velocity.x = 0.0
		velocity.z = 0.0
	else:
		var c_speed = 3.8 if dist > 14.0 else (2.0 if dist < 5.0 else 1.8)
		velocity.x = combat_dir.normalized().x * c_speed if combat_dir != Vector3.ZERO else 0.0
		velocity.z = combat_dir.normalized().z * c_speed if combat_dir != Vector3.ZERO else 0.0

	# If target lost for > 3.5 seconds behind cover, break off and patrol
	if target_lost_timer > 3.5:
		ignored_target = current_target
		ignored_target_timer = 4.0
		current_target = null
		state = BotState.PATROL
		actor.aiming = false
		actor.crouched = false
		target_lost_timer = 0.0
		return

	# Never fire while pursuing an obscured target.
	if not has_clear_los:
		return
	_process_combat_fire(delta)

func _process_combat_fire(delta):
	if grenade_phase!="": return
	# Firing bursts
	burst_timer -= delta
	burst_cooldown -= delta

	if ammo_loaded <= 0:
		_start_reload()
		return

	if reaction_timer > 0.0:
		reaction_timer -= delta
		return

	var is_bolt = weapon_id in ["rifle_karabiner_gun_geo", "rifle_enfieldScoped_gun_geo"]
	var is_semi = weapon_id in ["rifle_m1_gun_geo", "rifle_gewehrScoped_gun_geo", "PISTOL_45auto_gun_geo", "pistol_p08_gun_geo", "rifle_shotgun_gun_geo"]
	if burst_cooldown <= 0.0:
		if burst_shots_left <= 0:
			if is_bolt:
				burst_shots_left = 1
			elif is_semi:
				burst_shots_left = int(rand_range(1, 3))
			else:
				burst_shots_left = int(rand_range(2, 4))
			burst_timer = 0.0

		if burst_shots_left > 0 and burst_timer <= 0.0:
			_fire_shot()
			burst_shots_left -= 1
			var interval = 1.0 / fire_rate
			if Engine.iterations_per_second == 30:
				interval = ceil(interval * 60.0 - 0.00001) / 60.0 + clamp(burst_timer, -delta, 0.0)
			burst_timer = interval
			if burst_shots_left <= 0:
				if is_bolt:
					burst_cooldown = rand_range(1.1, 1.5)
				elif is_semi:
					burst_cooldown = rand_range(0.45, 0.75)
				else:
					burst_cooldown = rand_range(0.55, 1.05)

func _fire_shot():
	ammo_loaded -= 1
	if is_instance_valid(game.hud): game.hud.marks.note_firing(self)
	actor.play_state("fire")

	var muzzle_pos = actor.get_muzzle_position()
	if muzzle_pos == Vector3.ZERO:
		var eye_h = 0.0 if actor.crouched else 0.25
		muzzle_pos = global_transform.origin + Vector3(0, eye_h, 0) - transform.basis.z * 0.5

	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_weapon_fire(weapon_id, muzzle_pos, false, actor.aiming, false, "bot_%d" % get_instance_id())

	# Target torso center-of-mass (y = 0.25 for standing, y = -0.1 for crouched)
	var tgt_crouched = false
	if is_instance_valid(current_target):
		if current_target.has_method("is_crouched"):
			tgt_crouched = current_target.is_crouched()
		elif "actor" in current_target and is_instance_valid(current_target.actor):
			tgt_crouched = current_target.actor.crouched
		elif "crouched" in current_target:
			tgt_crouched = bool(current_target.crouched)

	var target_torso_h = -0.1 if tgt_crouched else 0.25
	var target_pos = current_target.global_transform.origin + Vector3(0, target_torso_h, 0)
	var tgt_dist = muzzle_pos.distance_to(target_pos)
	var spread = clamp(tgt_dist * 0.055, 0.55, 6.0) * (1.35 - aim_accuracy)
	target_pos += Vector3(rand_range(-spread, spread), rand_range(-spread * 0.5, spread * 0.5), rand_range(-spread, spread))

	var fire_dir = (target_pos - muzzle_pos).normalized()
	var max_dist = 300.0 if weapon_id in ["rifle_gewehrScoped_gun_geo", "rifle_enfieldScoped_gun_geo"] else (get_engagement_distance() * 1.25)
	var count = int(game.player.get_weapon_stat(weapon_id, "pellets", 1))
	var cone = float(game.player.get_weapon_stat(weapon_id, "spread_hip", 0.085)) if count > 1 else 0.0
	for ray in preload("res://scripts/weapon_ballistics.gd").pellet_directions(fire_dir, count, cone, randi()):
		_resolve_bot_pellet(muzzle_pos, ray, max_dist)

func _resolve_bot_pellet(muzzle_pos, fire_dir, max_dist):
	var hit_pos = muzzle_pos + fire_dir * max_dist
	var hit_normal = Vector3.UP
	var hit_surface = "none"

	var bullet_mask = 4
	if is_instance_valid(game) and is_instance_valid(game.recovered_map) and game.recovered_map.has_method("has_scenery_collision") and game.recovered_map.has_scenery_collision():
		bullet_mask |= 2
	else:
		bullet_mask |= 1

	var direct_state = get_world().direct_space_state
	if direct_state:
		var hit = direct_state.intersect_ray(muzzle_pos, hit_pos, [self], bullet_mask)
		if not hit.empty():
			hit_pos = hit.position
			hit_normal = hit.normal
			hit_surface = preload("res://scripts/impact_surface.gd").from_hit(hit)
			var collider_node = hit.collider
			if is_instance_valid(collider_node):
				var target_team = ""
				if is_instance_valid(game) and is_instance_valid(game.player) and collider_node == game.player:
					target_team = "Allies"
					if is_instance_valid(game.network_session) and game.network_session.active:
						target_team = game.network_session.get_local_team()
					elif is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
						target_team = game.game_mode_manager.current_mode.get_player_team(1)
				elif "team" in collider_node:
					target_team = str(collider_node.team)

				var is_team_mode = false
				if is_instance_valid(game) and is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
					is_team_mode = bool(game.game_mode_manager.current_mode.team_based)

				var ff_enabled = true
				if is_instance_valid(game) and "friendly_fire" in game:
					ff_enabled = bool(game.friendly_fire)
				elif is_instance_valid(game) and is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
					ff_enabled = bool(game.game_mode_manager.current_mode.get("friendly_fire"))

				var can_damage = not is_team_mode or ff_enabled or team == "DM" or target_team == "DM" or target_team != team
				if can_damage and collider_node.has_method("take_hit"):
					var dmg = weapon_damage
					if is_instance_valid(game.network_session) and game.network_session.active and (collider_node == game.player or collider_node.has_method("get_network_peer_id")):
						game.network_session.server_bot_hit(self, collider_node, dmg, hit_pos)
					else:
						collider_node.take_hit(game.weapon_hit_damage(str(game.weapons[weapon_index].id),muzzle_pos.distance_to(hit_pos),dmg,preload("res://scripts/hit_region.gd").damage_scale(collider_node, hit_pos) if collider_node is KinematicBody else 1.0), self)
					if is_instance_valid(game) and is_instance_valid(game.audio_manager):
						game.audio_manager.play_bullet_impact("flesh", hit_pos)
				elif is_instance_valid(game) and is_instance_valid(game.audio_manager):
					game.audio_manager.play_bullet_impact(hit_surface, hit_pos)

	# Spawn visual bullet tracer
	if is_instance_valid(game.network_session):
		game.network_session.server_bot_shot(self, muzzle_pos, hit_pos, hit_normal, hit_surface)
	if is_instance_valid(game) and game.has_node("TracerManager"):
		var tracer = game.get_node("TracerManager")
		tracer.add_tracer(muzzle_pos, hit_pos, game.weapons[weapon_index].id)
		if game.weapons[weapon_index].id.begins_with("misc_") and hit_surface != "none":
			tracer.add_explosion(hit_pos + hit_normal*0.08,true)
		elif hit_surface == "flesh":
			tracer.add_flesh_impact(hit_pos, hit_normal)
		elif hit_surface != "none":
			tracer.add_impact(hit_pos, hit_normal, hit_surface, fire_dir, game.weapons[weapon_index].id)

func _target_torso(target):
	var crouching = false
	if "actor" in target and is_instance_valid(target.actor):
		crouching = target.actor.crouched
	elif "crouched" in target:
		crouching = target.crouched
	return target.global_transform.origin + Vector3(0, -0.1 if crouching else 0.25, 0)

func _abandon_engagement():
	ignored_target = current_target
	ignored_target_timer = 5.0
	current_target = null
	state = BotState.PATROL
	repositioning = false
	actor.aiming = false
	actor.crouched = false
	actor.moving = false
	burst_shots_left = 0
	_pick_next_patrol_goal()

func _begin_tactical_move(prefer_cover):
	repositioning = false
	if not is_instance_valid(current_target) or not is_instance_valid(game.bot_manager):
		return false
	var origin = global_transform.origin
	var toward = current_target.global_transform.origin - origin
	toward.y = 0
	toward = toward.normalized()
	var side = toward.cross(Vector3.UP) * strafe_dir_sign
	var directions = [side, -side, -toward, (side - toward).normalized(), (-side - toward).normalized(), toward]
	var space = get_world().direct_space_state
	var mask = 2 if game.recovered_map.has_scenery_collision() else 1
	var distance = 3.2 if prefer_cover else 2.5
	# Score every direction first (cheap), then test walkability best-first and stop at the first walkable one. That is the same
	# answer as testing all six (the best-scoring walkable direction) for ~1-2 can_traverse calls (9 rays + floor probes each) instead
	# of six: this used to cost 60-100 ms in one physics step on the Vita every time a bot repositioned or looked for reload cover.
	var scored = []
	for direction in directions:
		var candidate = origin + direction * distance
		var score = randf() * 0.3 + direction.dot(side) * 0.2
		if prefer_cover:
			var blocked = not space.intersect_ray(_target_torso(current_target), candidate + Vector3(0, 0.25, 0), [self, current_target], mask).empty()
			score += 10.0 if blocked else -direction.dot(toward)
		elif ineffective_timer > 4.0:
			score += direction.dot(toward) # Close distance after ineffective volleys.
		var slot = scored.size()
		while slot > 0 and scored[slot - 1][0] < score: slot -= 1
		scored.insert(slot, [score, candidate])
	# Consoles try the two best directions; a boxed-in bot simply tries again after its next burst.
	if game.bot_manager.nav_budgeted: scored.resize(2)
	for entry in scored:
		if game.bot_manager.can_traverse(origin, entry[1], space):
			tactical_goal = entry[1]
			repositioning = true
			break
	tactical_move_timer = 1.8
	burst_shots_left = 0
	burst_timer = 0.0
	strafe_dir_sign = -strafe_dir_sign
	if not repositioning:
		firing_window = 0.7
	return repositioning

func _move_tactical(delta):
	tactical_move_timer -= delta
	var direction = tactical_goal - global_transform.origin
	direction.y = 0
	if direction.length() < 0.45 or tactical_move_timer <= 0.0:
		velocity.x = 0.0
		velocity.z = 0.0
		return false
	actor.aiming = false
	actor.crouched = false
	actor.moving = true
	rotation.y = lerp_angle(rotation.y, atan2(-direction.x, -direction.z), delta * 12.0)
	_play_combat_run(delta)
	velocity.x = direction.normalized().x * 3.0
	velocity.z = direction.normalized().z * 3.0
	return true

func _start_reload():
	state = BotState.RELOAD
	seeking_reload_cover = _begin_tactical_move(true)
	reload_timer = reload_time
	actor.aiming = false
	if is_instance_valid(game) and is_instance_valid(game.voices): game.voices.shout(self, "MCIN" if seeking_reload_cover and randf() < 0.4 else "RLOD", 0.6)
	if not seeking_reload_cover:
		_begin_reload_animation()

func _begin_reload_animation():
	repositioning = false
	actor.moving = false
	velocity.x = 0.0
	velocity.z = 0.0
	actor.crouched = true
	actor.play_state("reload")
	if is_instance_valid(game.network_session) and game.network_session.active and multiplayer.is_network_server():
		game.network_session.rpc("receive_remote_action", bot_id, "reload", false)
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_reload(weapon_id, false, global_transform.origin, "start")

func _process_reload(delta):
	if seeking_reload_cover:
		if _move_tactical(delta):
			return
		seeking_reload_cover = false
		_begin_reload_animation()
	reload_timer -= delta
	actor.crouched = true
	velocity.x = 0.0
	velocity.z = 0.0
	if reload_timer <= 0.0:
		var transfer = min(mag_capacity - ammo_loaded, reserve_ammo)
		ammo_loaded += transfer
		reserve_ammo -= transfer
		actor.crouched = false
		firing_window = rand_range(1.3, 2.1)
		state = BotState.COMBAT if is_instance_valid(current_target) else BotState.PATROL
		actor.play_state("idle")

func take_hit(amount = 34, attacker = null):
	var is_hardcore = is_instance_valid(game) and bool(game.get("hardcore"))
	if is_dead or (invulnerable_timer > 0.0 and not is_hardcore):
		return false

	# Friendly fire protection (only applies to team-based game modes)
	if is_instance_valid(attacker) and attacker != self:
		var is_team_mode = false
		if is_instance_valid(game) and is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
			is_team_mode = bool(game.game_mode_manager.current_mode.team_based)

		if is_team_mode:
			var atk_team = attacker.team if "team" in attacker else ""
			if is_instance_valid(game) and is_instance_valid(game.player) and attacker == game.player:
				atk_team = "Allies"
				if is_instance_valid(game.network_session) and game.network_session.active:
					atk_team = game.network_session.get_local_team()
				elif is_instance_valid(game.game_mode_manager.current_mode):
					atk_team = game.game_mode_manager.current_mode.get_player_team(1)

			var ff_enabled = true
			if is_instance_valid(game) and "friendly_fire" in game:
				ff_enabled = bool(game.friendly_fire)
			elif is_instance_valid(game) and is_instance_valid(game.game_mode_manager.current_mode):
				ff_enabled = bool(game.game_mode_manager.current_mode.get("friendly_fire"))

			if not ff_enabled and atk_team == team:
				return false
			if game.game_mode_manager.current_mode_id == "campaign" and team == "Allies" and atk_team == "Axis": amount = max(1, int(round(amount * game.game_mode_manager.current_mode.SQUAD_HARM[game.game_mode_manager.current_mode.difficulty()])))

	health -= amount
	if health <= 0:
		health = 0
		is_dead = true
		state = BotState.DEAD
		respawn_timer = 12.0
		collision_layer = 0
		collision_mask = 0
		if is_instance_valid(collider):
			collider.set_deferred("disabled", true)
		velocity = Vector3.ZERO
		actor.death_locked = true
		actor.play_clip("ras_xx_dth_chest_01", false)

		if is_instance_valid(game):
			if is_instance_valid(game.voices): game.voices.fell(self, attacker)
			if is_instance_valid(game.network_session) and game.network_session.active:
				game.network_session.spawn_weapon_drop(bot_id, weapon_index, global_transform.origin, 0.0)
			else:
				game.spawn_weapon_pickup(game.next_pickup_id, weapon_index, global_transform.origin)
			
			var killer_name = ""
			if is_instance_valid(attacker) and attacker != self:
				if is_instance_valid(game.player) and attacker == game.player:
					killer_name = "You"
				elif "bot_name" in attacker:
					killer_name = str(attacker.bot_name)
				elif "name" in attacker:
					killer_name = game.network_session.actor_display_name(attacker)

			if is_instance_valid(game.hud):
				var killer_team = ""
				if is_instance_valid(attacker):
					if attacker==game.player: killer_team=game.network_session.get_local_team() if game.network_session.active else game.player.get_team()
					elif "team" in attacker: killer_team=str(attacker.team)
				var teamkill = attacker!=self and team in ["Allies","Axis"] and killer_team==team and is_instance_valid(game.game_mode_manager.current_mode) and game.game_mode_manager.current_mode.team_based
				game.hud.add_kill_feed(killer_name, bot_name, false, teamkill)
				var net = game.network_session
				if net.active and net.multiplayer.has_network_peer() and net.multiplayer.is_network_server():
					net.rpc("receive_kill_feed", net.actor_display_name(attacker) if killer_name == "You" else killer_name, bot_name, false, teamkill)

			var killer_id = 0
			if is_instance_valid(attacker):
				if attacker == game.player:
					killer_id = 1
				elif "bot_id" in attacker:
					killer_id = int(attacker.bot_id)
				elif attacker.has_method("get_network_peer_id"):
					killer_id = int(attacker.get_network_peer_id())
				elif attacker.has_method("get_network_master"):
					killer_id = int(attacker.get_network_master())

			var is_dm = false
			if is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
				var gm = game.game_mode_manager.current_mode
				is_dm = (gm.mode_id in ["dm","tdm"])
				if gm.has_method("on_player_killed"):
					gm.on_player_killed(killer_id, bot_id, false)

			# Attributed scoring for non-DM modes (team modes where game mode doesn't track individual kills/deaths)
			if not is_dm and is_instance_valid(game.network_session):
				var net = game.network_session
				if killer_id != 0:
					net.ensure_score(killer_id)
					net.scores[killer_id]["kills"] = net.scores[killer_id].get("kills", 0) + 1
					net.scores[killer_id]["score"] = net.scores[killer_id].get("score", 0) + 100
				net.ensure_score(bot_id)
				net.scores[bot_id]["deaths"] = net.scores[bot_id].get("deaths", 0) + 1
				net.broadcast_scores()
		return true
	else:
		var clip = hit_reactions[reaction_idx % hit_reactions.size()]
		reaction_idx += 1
		actor.play_clip(clip, false)
		if is_instance_valid(game) and is_instance_valid(game.voices):
			game.voices.cry(self, "HITS", 0.6)
			game.voices.shout(self, "LDMG", 0.15, 0.6)
		if health < 60:
			crouch_combat_timer = 2.2 + randf() * 1.5
		if is_instance_valid(attacker) and attacker != self:
			var atk_team = attacker.team if "team" in attacker else ""
			if is_instance_valid(game) and is_instance_valid(game.player) and attacker == game.player:
				atk_team = "Allies"
				if is_instance_valid(game.network_session) and game.network_session.active:
					atk_team = game.network_session.get_local_team()
			if team == "DM" or atk_team != team:
				current_target = attacker
				# A hit must not cancel a reload in progress (it restarted the reload every hit).
				if state != BotState.RELOAD: state = BotState.COMBAT
		return true

func wait_for_clear_spawn():
	waiting_for_spawn = true
	is_dead = true
	health = 0
	respawn_timer = 1.0
	actor.visible = false
	collision_layer = 0
	collision_mask = 0
	if is_instance_valid(collider): collider.set_deferred("disabled", true)

func respawn():
	var sp = game.bot_manager.get_patrol_spawn(team, self)
	if sp.size() > 2 and not sp[2]:
		wait_for_clear_spawn()
		return
	actor.visible = true
	idle_move_skips = 99 # the next tick must make a real move so the new spawn point is grounded
	waiting_for_spawn = false
	is_dead = false
	health = max_health
	ammo_loaded = mag_capacity
	reserve_ammo = int(game.player.get_weapon_stat(weapon_id, "reserve_ammo", 120)) if is_instance_valid(game.player) else 120
	grenade_charges = 2
	grenade_phase=""
	grenade_weapon_index=-1
	actor.set_weapon(game.weapons[weapon_index])
	state = BotState.PATROL
	current_target = null
	repositioning = false
	seeking_reload_cover = false
	ineffective_timer = 0.0
	actor.moving = false
	# A bot killed mid-reload must not respawn crouched with a shrunken capsule.
	actor.crouched = false
	actor.aiming = false
	crouch_combat_timer = 0.0
	burst_shots_left = 0
	burst_cooldown = 0.0
	ignored_target_timer = 0.0
	target_lost_timer = 0.0
	current_path = PoolVector3Array()
	lost_picks = 0
	stuck_repeats = 0
	trapped_since = -1.0
	firing_window = 1.8
	collision_layer = 1 | 4
	collision_mask = 1
	if is_instance_valid(collider):
		collider.shape.height = 1.0
		collider.translation.y = 0.0
		collider.set_deferred("disabled", false)
	actor.death_locked = false
	invulnerable_timer = 0.0 if (is_instance_valid(game) and bool(game.get("hardcore"))) else 3.0

	# Select authentic spawn point (safe from collision and existing actors)
	if is_instance_valid(game) and is_instance_valid(game.recovered_map):
		global_transform.origin = sp[0]
		rotation.y = float(sp[1])
	_pick_next_patrol_goal()
	previous_position = global_transform.origin
	current_position = global_transform.origin
	previous_yaw = rotation.y
	current_yaw = rotation.y
	actor.play_state("idle")

func _throw_grenade(target_pt: Vector3):
	if grenade_charges <= 0 or grenade_phase!="" or is_dead:
		return
	if not is_instance_valid(game) or not game.has_method("spawn_grenade"):
		return
	var grenade_idx = -1
	var desired_grenade = "grenade_frag_gun_geo" if team == "Allies" else "grenade_stick_geo"
	for i in range(game.weapons.size()):
		if game.weapons[i].id == desired_grenade:
			grenade_idx = i
			break
	if grenade_idx == -1:
		for i in range(game.weapons.size()):
			if "grenade" in game.weapons[i].id:
				grenade_idx = i
				break
	if grenade_idx == -1:
		return

	var spawn_pos = global_transform.origin + Vector3(0, 1.4, 0)
	var to_tgt = target_pt - spawn_pos
	var horiz = Vector3(to_tgt.x, 0, to_tgt.z)
	var h_dist = horiz.length()
	if h_dist < 4.0:
		return
	grenade_charges -= 1
	grenade_phase="windup"
	grenade_elapsed=0.0
	grenade_target=target_pt
	grenade_weapon_index=grenade_idx
	actor.aiming=false
	actor.moving=false
	actor.crouched=false
	velocity.x=0
	velocity.z=0
	actor.set_weapon(game.weapons[grenade_idx])
	actor.play_state("idle")
	return

func _release_grenade():
	var grenade_idx=grenade_weapon_index
	var spawn_pos=global_transform.origin+Vector3(0,1.0,0)
	var throw_vel=preload("res://scripts/grenade_throw.gd").lob(spawn_pos,grenade_target)

	if is_instance_valid(game.voices): game.voices.shout(self, "FITH", 0.9)
	if is_instance_valid(game.network_session) and game.network_session.active:
		grenade_projectile=game.network_session.server_spawn_bot_grenade(self, grenade_idx, spawn_pos, throw_vel)
	else:
		grenade_projectile=game.spawn_grenade(game.next_grenade_id, bot_id, grenade_idx, spawn_pos, throw_vel)
	if is_instance_valid(game.audio_manager):
		game.audio_manager.play_weapon_fire(game.weapons[grenade_idx].id, spawn_pos, false, false, false, "bot_grenade_%d" % bot_id)

func visual_weapon_index():
	return grenade_weapon_index if grenade_phase!="" else weapon_index

func _advance_grenade(delta):
	if grenade_phase=="": return false
	grenade_elapsed+=delta
	actor.moving=false
	actor.aiming=false
	velocity.x=0
	velocity.z=0
	if grenade_phase=="windup" and grenade_elapsed>=0.3:
		grenade_phase="throw"
		actor.play_state("fire")
	if grenade_phase=="throw" and grenade_elapsed>=0.65:
		_release_grenade()
		grenade_phase="recover"
	if grenade_phase=="recover" and grenade_elapsed>=2.0:
		var landed=not is_instance_valid(grenade_projectile) or grenade_projectile.has_landed or grenade_projectile.detonated
		if landed or grenade_elapsed>=5.2:
			grenade_phase=""
			grenade_weapon_index=-1
			actor.set_weapon(game.weapons[weapon_index])
			actor.play_state("idle")
			reaction_timer=max(reaction_timer,.25)
	return true

func _process(delta):
	if balance_ticks and base_steps_float > 0.0: _balanced_tick(delta)
	if is_dead or not is_instance_valid(actor):
		return
	if balance_ticks:
		# Vita: a bot nobody sees does not need its drawn body moved on every frame.
		frames_unmoved += 1
		if actor.budget_culled and frames_unmoved < 3: return
		frames_unmoved = 0
	var fraction = _render_fraction()
	if native != null:
		native.place_body(actor, self, previous_position, current_position, previous_yaw, current_yaw, fraction)
		return
	var render_pos = previous_position.linear_interpolate(current_position, fraction)
	# One assignment: every transform change visits all the nodes of the body and its gun.
	actor.transform = Transform(Basis(Vector3.UP, lerp_angle(previous_yaw, current_yaw, fraction) - rotation.y), Vector3(0, -0.8, 0) + global_transform.basis.xform_inv(render_pos - translation))


func try_step(horizontal):
	if horizontal.length_squared() < 0.000001:
		return false
	stair_probe_count+=1
	var obstacle = move_and_collide(horizontal, true, true, true)
	if not obstacle or obstacle.normal.dot(Vector3.UP) >= cos(FLOOR_ANGLE):
		return false
	horizontal = horizontal.normalized() * max(horizontal.length(), 0.18)
	var start = global_transform
	var lift = Vector3.UP * STEP_HEIGHT
	if test_move(start, lift):
		return false
	var raised = start
	raised.origin += lift
	if test_move(raised, horizontal):
		return false
	raised.origin += horizontal
	var landing = PhysicsTestMotionResult.new()
	var found = PhysicsServer.body_test_motion(get_rid(), raised, Vector3.DOWN * (STEP_HEIGHT + 0.04), true, landing)
	if not found or landing.get_collision_normal().dot(Vector3.UP) < cos(FLOOR_ANGLE):
		return false
	var displacement = lift + horizontal + landing.get_motion()
	if displacement.y <= 0.01 or displacement.y > STEP_HEIGHT + 0.005:
		return false
	global_transform.origin += displacement
	return true

func _move_grounded(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_move_grounded(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_move_grounded(delta)
	_runtime_profiler.add_time("physics.bot_movement", OS.get_ticks_usec() - profiler_start_us)

var idle_move_skips = 0
var kinematic_moves = false # console: walk along clear ground without move_and_slide (5.6 ms per call on Vita)
var kin_grounded = false
var native = preload("res://scripts/native_helpers.gd").get_native()
var kin_moved = false
const KIN_WALL_REACH = 0.5
const KIN_MAX_STEP = 0.38 # the real step limit is STEP_HEIGHT 0.36

# One ray ahead (waist height) and one down: if the way is clear and the floor is near the same height,
# just move there. Anything else (wall, drop, big step, no floor) returns false and the caller runs the
# full collision move, so walls and ledges behave exactly as before.
func _kinematic_move(horizontal, delta):
	var motion = horizontal * delta
	var length = motion.length()
	if length < 0.0001: return false
	var space = get_world().direct_space_state
	if space == null: return false
	var excluded = game.bot_manager.navigation_exclusions()
	if native != null:
		if not native.kinematic_move(self, space, motion, excluded): return false
		velocity.y = 0.0
		return true
	var origin = global_transform.origin
	var dir = motion / length
	# Waist and head height (the nav check also tests head height), so low ceilings still stop the bot.
	for height in [0.0, 0.65]:
		var from = origin + Vector3(0, height, 0)
		if not space.intersect_ray(from, from + dir * (length + KIN_WALL_REACH), excluded, 1).empty(): return false
	var target = origin + motion
	var floor_hit = space.intersect_ray(target + Vector3(0, 0.3, 0), target - Vector3(0, 1.4, 0), excluded, 1)
	if floor_hit.empty() or floor_hit.normal.y < 0.707: return false
	var new_y = floor_hit.position.y + 0.9
	if abs(new_y - origin.y) > KIN_MAX_STEP: return false
	# Headroom at the destination: the body is ~1.75 m tall, so a ceiling closer than that blocks the move.
	if not space.intersect_ray(floor_hit.position + Vector3(0, 0.05, 0), floor_hit.position + Vector3(0, 1.8, 0), excluded, 1).empty(): return false
	global_transform.origin = Vector3(target.x, new_y, target.z)
	velocity.y = 0.0
	return true

func _profile_body_move_grounded(delta):
	kin_moved = false
	var grounded = is_on_floor() or kin_grounded
	var horizontal = Vector3(velocity.x, 0, velocity.z)
	if kinematic_moves and grounded and velocity.y <= 0.0 and horizontal.length_squared() > 0.0004 and _kinematic_move(horizontal, delta):
		kin_grounded = true
		kin_moved = true
		idle_move_skips = 0
		return
	kin_grounded = false
	# A bot standing on the floor (aiming, reloading, waiting) does not need the ~4 ms collision call;
	# every ~0.5 s one real move still revalidates the floor.
	if grounded and horizontal.length_squared() < 0.0004 and velocity.y <= 0.0 and idle_move_skips < 14:
		kin_grounded = kin_grounded or grounded
		idle_move_skips += 1
		velocity = Vector3.ZERO
		return
	# Consoles revalidate with one ray: a full move while wedged between props cost the Vita 65-110 ms every couple of seconds.
	if kinematic_moves and grounded and idle_move_skips == 14 and horizontal.length_squared() < 0.0004 and velocity.y <= 0.0:
		var here = global_transform.origin
		var floor_hit = get_world().direct_space_state.intersect_ray(here + Vector3(0, 0.3, 0), here - Vector3(0, 1.4, 0), game.bot_manager.navigation_exclusions(), 1)
		if not floor_hit.empty() and abs(floor_hit.position.y + 0.9 - here.y) <= KIN_MAX_STEP:
			kin_grounded = true
			idle_move_skips = 0
			velocity = Vector3.ZERO
			return
	idle_move_skips = 0
	var stepped = grounded and is_on_wall() and velocity.y <= 0 and try_step(horizontal * delta)
	var motion = Vector3(0, velocity.y, 0) if stepped else velocity
	var snap = Vector3.DOWN * FLOOR_SNAP if grounded and velocity.y <= 0 else Vector3.ZERO
	if grounded and not stepped and velocity.y <= 0 and horizontal.length_squared() > 0.01 and get_floor_normal().y > 0.75:
		var up = SteepStart.way_up(self, horizontal, cos(FLOOR_ANGLE))
		if up != null:
			motion = up
			snap = Vector3.ZERO
	# move_and_slide always advances one physics step; a bot that ticks every N steps scales the
	# motion by the steps it covers (and scales the resulting velocity back).
	var covered = max(1.0, delta * float(Engine.iterations_per_second)) if period_steps > 1 else 1.0
	# Outside a physics step the engine moves by the frame's own duration instead.
	if not Engine.is_in_physics_frame() and balance_ticks: covered = max(1.0, delta / max(0.001, get_process_delta_time()))
	if covered > 1.01:
		velocity = move_and_slide_with_snap(motion * covered, snap, Vector3.UP, true, 4, FLOOR_ANGLE) / covered
	else:
		velocity = move_and_slide_with_snap(motion, snap, Vector3.UP, true, 4, FLOOR_ANGLE)
	if stepped:
		velocity.x = horizontal.x
		velocity.z = horizontal.z
