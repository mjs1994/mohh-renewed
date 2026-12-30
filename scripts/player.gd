extends KinematicBody

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

signal weapon_changed(index)
signal shot_fired(hit)

const ModelTools = preload("res://scripts/model_tools.gd")
const WeaponViewModel = preload("res://scripts/weapon_viewmodel.gd")
const CharacterActor = preload("res://scripts/character_actor.gd")
var weapons = []
var current_weapon = 0
var camera
var weapon_pivot
var weapon_model
var velocity = Vector3()
var pitch = 0.0
var recoil = 0.0
var fire_cooldown = 0.0
var trigger_down = false
var movement_time = 0.0
var footstep_distance = 0.0
var automated = false
var spawn_position = Vector3(6, 1.1, 10)
var spawn_yaw = 0.0
var uniforms = []
var uniform_index = 0
var body_actor
var third_person = false
var menu_open = false setget _set_menu_open
# The button that closed a menu belongs to the menu until it is let go: X on Resume must not jump, a click must not shoot.
var menu_press_held = false
var menu_press_active = false # the same for this physics step, letting go included
func _set_menu_open(value):
	if menu_open and not value: menu_press_held = true
	menu_open = value

var touch_active = false
var touch_look_recent = Vector2.ZERO
var touch_slowdown = 1.0
var preview_clip_index = 0
const WALK_SPEED = 2.8
const RUN_SPEED = 4.3
const HIP_FOV = 70.0
const ADS_FOV = 18.0
const AIMED_FOV_MIN = 18.0 # Original maximum zoom.
const AIMED_FOV_MAX = 60.0 # Comfortable minimum zoom for desktop displays.
const STEP_HEIGHT = 0.36
# The Vita moves in 15 Hz ticks and stairs were a struggle there, so it may step a little higher.
var step_height = 0.44 if OS.get_name() in ["Vita", "PSVita"] else STEP_HEIGHT
const FLOOR_ANGLE = 1.117 # 64 degrees: the original's player walks up its 60 degree stairs (Airfield tunnel, Italy City)
const FLOOR_SNAP = 0.40
const SteepStart = preload("res://scripts/steep_start.gd")

const SENSITIVITY_VALUES = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
const SENSITIVITY_LABELS = ["0.5x", "0.75x", "1.0x", "1.25x", "1.5x", "2.0x"]
const AIM_SENSITIVITY_VALUES = [0.35, 0.50, 0.70, 0.85, 1.0, 1.25]
const AIM_SENSITIVITY_LABELS = ["0.35x", "0.5x", "0.7x", "0.85x", "1.0x", "1.25x"]
const SCOPED_SENSITIVITY_VALUES = [0.15, 0.25, 0.40, 0.60, 0.80, 1.0]
const SCOPED_SENSITIVITY_LABELS = ["0.15x", "0.25x", "0.4x", "0.6x", "0.8x", "1.0x"]
const CONTROLLER_LOOK_VALUES = [0.5,0.75,1.0,1.5,2.0,2.5,3.0,4.0]
const CONTROLLER_AIM_VALUES = [0.35,0.5,0.7,1.0,1.25,1.5,2.0,2.5]
const CONTROLLER_SCOPED_VALUES = [0.15,0.25,0.4,0.6,0.8,1.0,1.5,2.0]
var controller_look_index = 3
var controller_aim_index = 3
var controller_scoped_index = 3
const SCOPE_ZOOM_LEVELS = [24.0, 18.0, 12.0, 8.0]
const SCOPE_ZOOM_LABELS = ["2x", "3x", "4x", "6x"]
const SCOPE_MIN_MAGNIFICATION = 2.0
const SCOPE_MAX_MAGNIFICATION = 12.0
const SCOPE_DEFAULT_MAGNIFICATION = 4.0
const SCOPE_BASE_FOV = 48.0
const FOV_VALUES = [60.0, 65.0, 70.0, 75.0, 80.0, 85.0, 90.0]
const FOV_LABELS = ["60o", "65o", "70o", "75o", "80o", "85o", "90o"]

var invert_y = false
var move_deadzone = 0.18
var look_deadzone = 0.18
var sensitivity_index = 2
var aim_sensitivity_index = 2 setget set_aim_sensitivity_index
var aim_sensitivity_custom = -1.0
var debug_ads_fov = 18.0
var scoped_sensitivity_index = 2
var scope_zoom_index = 1
var scope_magnification = 4.0
var is_scope_zooming = false
var aim_toggle = false
var aim_toggled = false
var latched_lean = 0.0
var lean_from_stick = false
var lean_aim_seen = false
var controller_sprint_latched = false
var controller_sprint_button_down = false
var aim_assist_enabled = true
var vibration_enabled = true
var rumble_health = 0
var controller_input_active = false
var stair_probe_count = 0
var rest_movement_elapsed = 0.0
var rest_movement_skips = 0
var allow_rest_sleep = OS.get_name() in ["Vita","PSVita"]
var aim_assist = preload("res://scripts/controller_aim_assist.gd").new()
var fov_index = 2
var cached_viewmodels = {}
var cached_viewmodel_uniform_index = -1
# Guns that can be picked up mid-match, built during loading, plus guns swapped out: building one on pickup froze the Vita for
# about 1.5 s. Roughly 2 MB each. Oldest first.
const SPARE_VIEWMODEL_LIMIT = 6
var keep_spare_viewmodels = OS.get_name() in ["Vita", "PSVita", "Switch"]
var spare_viewmodels = {}
var stick_double_tap_sprint = false
var _stick_tap_timer = 0.0
var _last_stick_forward = false
var current_hip_fov = 70.0
var current_ads_fov = ADS_FOV
var aim_held = false
var ammunition = {}
var weapon_balance = {}
var dryfire_latched = false
var melee_cooldown = 0.0
var pending_reload = false
const RELOAD_IDLE = 0
const RELOAD_MAGAZINE = 1
const RELOAD_SHELLS = 2
var reload_state = RELOAD_IDLE
var reload_weapon_id = ""
var pending_uniform_index = -1
var pending_weapon_index = -1
var spawn_weapon_index = 0
var launcher_auto_reload = -1
var active_loadout = [0, -1, -1]

func selected_spawn_weapon():
	return pending_weapon_index if pending_weapon_index >= 0 else spawn_weapon_index

# The chosen uniform and gun together, so the models are built once, not once for each.
# In the campaign the mission says who one is and what one carries (campaign_data.gd kit()); the player's own choice stays saved.
var mission_kit = false
var pending_mission_kit = false

func apply_loadout(uniform, weapon, of_mission = false):
	mission_kit = of_mission
	pending_uniform_index = -1
	if posmod(uniform, uniforms.size()) != uniform_index:
		if weapon < 0 or weapon >= weapons.size():
			select_uniform(uniform)
			return
		spawn_weapon_index = weapon
		pending_weapon_index = -1
		select_uniform(uniform, weapon)
	else: set_spawn_weapon(weapon)

func set_spawn_weapon(index):
	if index < 0 or index >= weapons.size(): return
	spawn_weapon_index = index
	pending_weapon_index = -1
	select_weapon(index)

func apply_pending_player_options():
	if pending_uniform_index >= 0 and pending_uniform_index < uniforms.size():
		var of_mission = pending_mission_kit
		pending_mission_kit = false
		apply_loadout(pending_uniform_index, selected_spawn_weapon(), of_mission)
	elif pending_weapon_index >= 0 and pending_weapon_index < weapons.size():
		set_spawn_weapon(pending_weapon_index)
var previous_position = Vector3.ZERO
var current_position = Vector3.ZERO
var camera_offset = Vector3(0,0.62,0)
var crouched = false
var switch_target = -1
var invulnerable_timer = 0.0
var crouch_latched = false
var crouch_blend = 0.0
var ads_position_offsets = {}
var player_collider
var lean_amount = 0.0
var weapon_obstructed = false
var guard_shape = CapsuleShape.new()

var stamina = 100.0
const MAX_STAMINA = 100.0
const STAMINA_DRAIN_RATE = 20.0 # ~5s sprint
const STAMINA_REGEN_RATE = 25.0 # ~4s recovery
var stamina_cooldown = 0.0
var stamina_exhausted = false
var is_sprinting = false
var wall_tuck = 0.0
var scope_timer = 0.0
var network_session
var health = 100
var keys = "" # in split screen: the ending of this seat's own actions (split_screen.gd)
var pad = 0 # and its controller
var applying_server_health = false
var max_health = 100
var is_dead = false
var restoring_network_state = false
var death_timer = 0.0
var death_camera_was_third_person = false
var death_pan_remaining = 0.0
var spectate_timer = 0.0
var spectate_peer_id = 0
var spectate_orbit_yaw = 0.0
var spectate_orbit_pitch = 0.35
const SPECTATOR_CAMERA_RADIUS = 0.22
var spectator_camera_shape = SphereShape.new()
var respawn_delay = 12.0
var grenade_hold_time = 0.0
var grenade_throw_charge = 0.0
var deployment_pending = false
var grenade_primed_pose = false
var grenade_pending_fuse = 4.5
var grenade_underhand = false
var grenade_prime_pending = false

func load_weapon_balance():
	var file = File.new()
	if file.open("res://assets/weapons/balance.json", File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		if parsed.error == OK and typeof(parsed.result) == TYPE_DICTIONARY:
			weapon_balance = parsed.result
		file.close()

func get_weapon_stat(id, stat_name, default_val):
	if weapon_balance.has(id) and weapon_balance[id].has(stat_name):
		return weapon_balance[id][stat_name]
	return default_val

func is_scoped_weapon():
	if weapons.empty() or current_weapon >= weapons.size():
		return false
	return weapons[current_weapon].id in ["rifle_gewehrScoped_gun_geo", "rifle_enfieldScoped_gun_geo", "misc_panzerschrek_gun_geo"]

func is_automatic_weapon():
	if weapons.empty() or current_weapon >= weapons.size():
		return false
	var id = weapons[current_weapon].id
	if weapon_balance.has(id) and weapon_balance[id].has("automatic"):
		return bool(weapon_balance[id]["automatic"])
	return id in ["smg_thompson_gun_geo", "smg_mp40_gun_geo", "mg_bar_gun_geo", "mg_stg_gun_geo", "mmg_mg42_gun_geo"]

func get_fire_cooldown(id):
	if weapon_balance.has(id) and weapon_balance[id].has("fire_rate"):
		var rate = float(weapon_balance[id]["fire_rate"])
		if rate > 0.0:
			return 1.0 / rate
	match id:
		"mmg_mg42_gun_geo":
			return 0.08
		"smg_thompson_gun_geo":
			return 0.10
		"smg_mp40_gun_geo":
			return 0.12
		"mg_stg_gun_geo":
			return 0.12
		"mg_bar_gun_geo":
			return 0.14
		"rifle_m1_gun_geo":
			return 0.22
		"PISTOL_45auto_gun_geo", "pistol_p08_gun_geo":
			return 0.18
		"rifle_gewehrScoped_gun_geo":
			return 0.35
		"rifle_enfieldScoped_gun_geo":
			return 0.85
		"rifle_karabiner_gun_geo":
			return 0.80
		"rifle_shotgun_gun_geo":
			return 0.65
		"misc_M1bazooka_gun_geo", "misc_panzerschrek_gun_geo":
			return 0.50
		_:
			return 0.20

func is_scoped_aiming():
	if health <= 0 or not is_scoped_weapon() or not aim_held or pending_reload:
		return false
	var delay = 1.45 if weapons[current_weapon].id == "misc_panzerschrek_gun_geo" else 0.06
	return scope_timer >= delay

func get_weapon_spread():
	var id = weapons[current_weapon].id
	var hip = float(get_weapon_stat(id, "spread_hip", 0.024))
	var ads = float(get_weapon_stat(id, "spread_ads", 0.008))
	var base_spread = ads if aim_held else hip
	if is_scoped_aiming():
		base_spread = 0.0 # Pinpoint accuracy when looking through sniper optic
	if velocity.length() > 0.5:
		base_spread *= 1.4
	if crouched:
		base_spread *= 0.65
	return base_spread

func handle_console_lean(event,platform=""):
	if not preload("res://scripts/console_policy.gd").client_only(platform) or is_sprinting: return false
	if not (aim_held or Input.is_action_pressed("aim"+keys)) or not event is InputEventJoypadButton or not event.pressed: return false
	if event.button_index==JOY_DPAD_LEFT:
		latched_lean=0.0 if latched_lean==-1.0 else -1.0
	elif event.button_index==JOY_DPAD_RIGHT:
		latched_lean=0.0 if latched_lean==1.0 else 1.0
	else: return false
	lean_from_stick=true
	lean_aim_seen=true
	get_tree().set_input_as_handled()
	return true

func controller_aiming():
	return aim_held or aim_toggled or Input.is_action_pressed("aim"+keys)

func note_controller_input(look, move):
	if look.length_squared()>0 or move.length_squared()>0:
		controller_input_active=true
	return controller_input_active

func handle_controller_action(event):
	if not event is InputEventJoypadButton: return false
	if event.is_action_released("sprint"):
		controller_sprint_button_down=false
		return true
	if not event.pressed: return false
	controller_input_active=true
	if event.is_action_pressed("sprint"): controller_sprint_button_down=true
	# Vita/Switch share D-pad Up between use and sprint: something to use wins, and _unhandled_input then uses it.
	if event.is_action_pressed("use") and event.is_action_pressed("sprint") and can_use_something(): return false
	var Bindings = preload("res://scripts/bindings.gd")
	if event.button_index in [8,9] and controller_aiming() and Bindings.stick_free(event.button_index):
		var requested=-1.0 if event.button_index==8 else 1.0
		latched_lean=0.0 if lean_from_stick and latched_lean==requested else requested
		lean_from_stick=true
		lean_aim_seen=true
		controller_sprint_latched=false
		is_sprinting=false
	elif not controller_aiming() and (event.is_action_pressed("melee") or event.button_index==9 and Bindings.stick_free(9)):
		perform_melee()
	elif event.is_action_pressed("controller_lean_left") or event.is_action_pressed("controller_lean_right"):
		if is_sprinting and not controller_aiming(): return false
		if controller_aiming(): is_sprinting=false
		latched_lean=-1.0 if event.is_action_pressed("controller_lean_left") else 1.0
		lean_from_stick=false
		lean_aim_seen=controller_aiming()
	elif event.is_action_pressed("sprint") and not controller_aiming():
		if not stamina_exhausted and stamina>0: controller_sprint_latched=true
	else: return false
	get_tree().set_input_as_handled()
	return true

func update_controller_lean(aiming_now):
	if aiming_now and latched_lean!=0: lean_aim_seen=true
	if is_sprinting or (not aiming_now and (lean_from_stick or lean_aim_seen)):
		latched_lean=0.0
		lean_from_stick=false
		lean_aim_seen=false

func update_stance():
	var requested = crouch_latched or Input.is_action_pressed("crouch_hold"+keys)
	if not requested and crouched:
		# Overhead clearance check: only check above the crouched head (y from 0.2 to 0.8)
		# to ensure player doesn't stand up into a low ceiling.
		# Crucially, do not test down to the floor, which causes false collision with the ground.
		var query = PhysicsShapeQueryParameters.new()
		var head_check = SphereShape.new()
		head_check.radius = 0.28
		query.set_shape(head_check)
		query.transform = Transform(Basis(), global_transform.origin + Vector3(0, 0.55, 0))
		query.collision_mask = 1
		query.exclude = [self]
		if not get_world().direct_space_state.intersect_shape(query, 1).empty():
			requested = true
	var was_crouched = crouched
	crouched = requested
	var capsule_height=0.4 if crouched else 1.0
	var capsule_y=-.3 if crouched else 0.0
	if not is_equal_approx(player_collider.shape.height,capsule_height): player_collider.shape.height=capsule_height
	if not is_equal_approx(player_collider.translation.y,capsule_y): player_collider.translation.y=capsule_y
	if is_instance_valid(body_actor):
		body_actor.crouched = crouched
	if crouched != was_crouched:
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager._play_alias("Foley_Crouch", global_transform.origin, true, -6.0)

func update_weapon_guard():
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		if menu_open or health <= 0 or pending_reload:
			game.audio_manager.stop_weapon_fire("local", false)
		elif not automated and not Input.is_action_pressed("fire"+keys):
			game.audio_manager.stop_weapon_fire()
	if is_instance_valid(game) and is_instance_valid(game.aim_debug) and game.aim_debug.visible:
		weapon_pivot.visible = true
		return
	if is_instance_valid(game) and is_instance_valid(game.performance_options) and not game.performance_options.show_viewmodel:
		weapon_pivot.visible=false
		return
	var pause_backdrop = is_instance_valid(game.pause_menu) and game.pause_menu.visible and (not game.pause_menu.submenu_open or game.pause_menu.quit_confirming)
	if is_scoped_aiming() or (menu_open and not pause_backdrop):
		weapon_pivot.visible = false
	else:
		weapon_pivot.visible = not third_person

func magazine_capacity(id):
	if id.begins_with("grenade"):
		return 4
	if weapon_balance.has(id) and weapon_balance[id].has("magazine_size"):
		return int(weapon_balance[id]["magazine_size"])
	return {"smg_thompson_gun_geo":20,"smg_mp40_gun_geo":32,"rifle_m1_gun_geo":8,"rifle_karabiner_gun_geo":5,"rifle_gewehrScoped_gun_geo":10,"rifle_enfieldScoped_gun_geo":5,"rifle_shotgun_gun_geo":8,"mg_bar_gun_geo":20,"mg_stg_gun_geo":30,"mmg_mg42_gun_geo":250,"PISTOL_45auto_gun_geo":7,"pistol_p08_gun_geo":8,"misc_M1bazooka_gun_geo":1,"misc_panzerschrek_gun_geo":1,"grenade_frag_gun_geo":4,"grenade_stick_geo":4}.get(id,20)

func reload_current():
	launcher_auto_reload = -1
	if pending_reload:
		return
	if not is_instance_valid(weapon_model) or not weapon_model.has_method("reload"):
		return
	var id = weapons[current_weapon].id
	if id.begins_with("grenade") or (id == "rifle_m1_gun_geo" and ammunition[id].loaded > 0):
		return
	if ammunition[id].reserve <= 0 or ammunition[id].loaded >= magazine_capacity(id):
		return
	weapon_model.reload()
	pending_reload = weapon_model.is_reloading()
	if pending_reload:
		reload_state = RELOAD_SHELLS if id == "rifle_shotgun_gun_geo" else RELOAD_MAGAZINE
		reload_weapon_id = id
	if pending_reload and is_instance_valid(network_session) and network_session.active:
		network_session.request_reload(current_weapon)
	if pending_reload:
		body_actor.play_state("reload")
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			if not weapon_model.has_timed_reload_audio():
				game.audio_manager.play_reload(id, true, Vector3.ZERO, "start")

func finish_reload():
	pending_reload = false
	reload_state = RELOAD_IDLE
	reload_weapon_id = ""

func _play_reload_cue(weapon_id, phase):
	if is_dead or health <= 0: return
	if phase in ["start", "finish"] and is_instance_valid(weapon_model) and weapon_model.has_timed_reload_audio():
		return
	if weapon_id == "rifle_shotgun_gun_geo" and phase == "finish": return
	phase = str(phase).trim_prefix("timed_")
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_reload(weapon_id, true, Vector3.ZERO, phase)

func cancel_reload():
	if pending_reload and reload_state == RELOAD_SHELLS and is_instance_valid(network_session) and network_session.active:
		network_session.request_reload(current_weapon, "cancel")
	if not pending_reload:
		return
	if is_instance_valid(weapon_model):
		if reload_state == RELOAD_SHELLS and weapon_model.has_method("interrupt_shotgun_reload"):
			weapon_model.interrupt_shotgun_reload()
		elif weapon_model.has_method("cancel_reload"):
			weapon_model.cancel_reload()
		elif weapon_model.has_method("play_action"):
			weapon_model.play_action("aim_idle" if weapon_model.aiming else "idle")
	finish_reload()

func stick_axis(value, deadzone = -1.0):
	if deadzone < 0.0: deadzone = move_deadzone
	deadzone = clamp(deadzone,0.0,0.5)
	return sign(value) * max(0.0, (abs(value)-deadzone)/(1.0-deadzone))

func _process(delta):
	_feel_damage()
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.player.process", OS.get_ticks_usec() - profiler_start_us)

func _respawn_text(seconds):
	if get_parent().game_mode_manager.current_mode_id == "campaign": return "Waiting for the next checkpoint"
	return "Next respawn in %.1f seconds" % stepify(max(0.0, seconds), 0.1)

func _profile_body_process(delta):
	var typing=typing_input_active()
	if typing: clear_typing_gameplay_input()
	_update_launcher_auto_reload()
	if health > 0 and not automated:
		update_grenade_cooking(delta)
	if invulnerable_timer > 0.0:
		var parent = get_parent()
		var is_hardcore = is_instance_valid(parent) and bool(parent.get("hardcore"))
		if is_hardcore:
			invulnerable_timer = 0.0
			_clear_player_invulnerable_flash()
		else:
			if not menu_open or typing:
				invulnerable_timer = max(0.0, invulnerable_timer - delta)
			_update_player_invulnerable_flash()
	else:
		_clear_player_invulnerable_flash()
	if health <= 0:
		death_timer = max(0.0, death_timer - delta)
		if death_pan_remaining > 0.0:
			death_pan_remaining = max(0.0, death_pan_remaining - delta)
			weapon_pivot.visible = false
			body_actor.visible = true
			var progress = 4.0 - death_pan_remaining
			var orbit = progress * 1.15
			var focus = body_actor.global_transform.origin + Vector3(0, 0.55, 0)
			var desired = focus + Vector3(sin(orbit) * 4.8, 2.3 + sin(progress * 1.5) * 0.8, cos(orbit) * 4.8)
			camera.global_transform.origin = _spectator_camera_position(focus, desired, self)
			camera.look_at(focus, Vector3.UP)
			get_parent().hud.set_spectator_status(_respawn_text(death_timer), "")
			return
		# One death clock drives both the HUD and offline respawn. The server
		# uses the same 12-second mode rule; spectating follows the 4s pan.
		spectate_timer = death_timer
		if is_dead:
			if not typing and (Input.is_action_just_pressed("next_weapon"+keys) or Input.is_action_just_pressed("fire"+keys)):
				_cycle_spectator(1)
			elif not typing and (Input.is_action_just_pressed("previous_weapon"+keys) or Input.is_action_just_pressed("aim"+keys)):
				_cycle_spectator(-1)
			var look = Vector2.ZERO if typing else Vector2(stick_axis(Input.get_joy_axis(pad,2),look_deadzone), stick_axis(Input.get_joy_axis(pad,3),look_deadzone))
			if look.length_squared() > 0.01:
				var sens_mult = get_controller_look_multiplier()
				var invert_mult = -1.0 if invert_y else 1.0
				spectate_orbit_yaw -= look.x * delta * 2.5 * sens_mult
				spectate_orbit_pitch = clamp(spectate_orbit_pitch - look.y * delta * 2.0 * sens_mult * invert_mult, -0.3, 1.2)
			_update_spectator_camera()
			if is_instance_valid(get_parent().hud):
				get_parent().hud.set_spectator_status(_respawn_text(spectate_timer), _spectated_name())
			if spectate_timer <= 0.0:
				if not is_instance_valid(network_session) or not network_session.active:
					var mode = get_parent().game_mode_manager.current_mode
					if not is_instance_valid(mode) or mode.allow_respawn: _respawn_local()
		return
	if automated or (menu_open and not typing):
		if menu_open and is_instance_valid(weapon_model) and weapon_model.has_method("cancel_grenade"):
			weapon_model.cancel_grenade()
		return
	if pending_reload:
		var reload_id = reload_weapon_id
		if reload_id == "" or reload_id != weapons[current_weapon].id or not ammunition.has(reload_id):
			finish_reload()
			return
		var ammo = ammunition[reload_id]
		if reload_state == RELOAD_SHELLS and weapon_model.has_method("finish_shotgun_reload"):
			if weapon_model.finish_shotgun_reload(ammo.reserve > 0 and ammo.loaded < magazine_capacity(reload_id)):
				if ammo.reserve > 0 and ammo.loaded < magazine_capacity(reload_id):
					ammo.loaded += 1
					ammo.reserve -= 1
					if is_instance_valid(network_session) and network_session.active:
						network_session.request_reload(current_weapon, "insert")
					if ammo.reserve <= 0 or ammo.loaded >= magazine_capacity(reload_id):
						weapon_model.end_shotgun_reload()
						_play_reload_cue(reload_id, "finish")
						finish_reload()
				else:
					weapon_model.end_shotgun_reload()
					_play_reload_cue(reload_id, "finish")
					finish_reload()
		elif not weapon_model.is_reloading():
			var transfer = min(magazine_capacity(reload_id)-ammo.loaded,ammo.reserve)
			ammo.loaded += transfer
			ammo.reserve -= transfer
			if transfer > 0:
				_play_reload_cue(reload_id, "finish")
			if transfer > 0 and is_instance_valid(network_session) and network_session.active:
				network_session.request_reload(current_weapon, "finish")
			finish_reload()
	if typing: return
	if touch_active: _touch_assist(delta)
	var look = Vector2(stick_axis(Input.get_joy_axis(pad,2),look_deadzone),stick_axis(Input.get_joy_axis(pad,3),look_deadzone))
	var move_intent=Vector2(stick_axis(Input.get_joy_axis(pad,0),move_deadzone),stick_axis(Input.get_joy_axis(pad,1),move_deadzone))
	# Hip-fire assist needs to recognize movement-stick input too: some players
	# steer only by strafing past a target and leave the right stick neutral.
	note_controller_input(look,move_intent)
	var aim_pressed = Input.is_action_pressed("aim"+keys)
	aim_held = aim_toggled if aim_toggle else aim_pressed
	update_controller_lean(aim_held)
	var sens_mult = get_controller_look_multiplier()
	if aim_held:
		if is_scoped_aiming():
			var zoom_scale = (SCOPE_BASE_FOV / scope_magnification) / 24.0
			sens_mult *= get_controller_scoped_multiplier() * zoom_scale
		else:
			sens_mult *= get_controller_aim_multiplier()
	var invert_mult = -1.0 if invert_y else 1.0
	var assisted=aim_assist.adjust(self,look,delta,move_intent)
	rotate_y(-look.x * delta * 1.8 * sens_mult * assisted.slowdown + assisted.yaw)
	pitch = clamp(pitch - look.y * delta * 1.6 * sens_mult * invert_mult * assisted.slowdown + assisted.pitch, -1.25, 1.25)
	# Mouse events and camera pitch run at render rate, independent of physics.
	var fraction = Engine.get_physics_interpolation_fraction()
	var render_position = previous_position.linear_interpolate(current_position,fraction)
	aim_held = aim_toggled if aim_toggle else aim_pressed
	if weapons[current_weapon].id.begins_with("grenade"):
		aim_held = false
		aim_toggled = false
	if is_sprinting:
		latched_lean=0.0
		lean_amount=0.0
	var target_lean = latched_lean
	if not is_sprinting and Input.is_action_pressed("lean_left"+keys):
		target_lean = -1.0
	elif not is_sprinting and Input.is_action_pressed("lean_right"+keys):
		target_lean = 1.0
	lean_amount = lerp(lean_amount,clamp(target_lean,-1,1),1-exp(-delta*14))
	crouch_blend = lerp(crouch_blend, 1.0 if crouched else 0.0, 1.0 - exp(-delta * 12.0))
	var eye_offset = camera_offset + Vector3(0, -0.45 * crouch_blend, 0)
	var eye = render_position+global_transform.basis.xform(eye_offset)
	var lean_offset = global_transform.basis.x * lean_amount*.28
	var hit = get_world().direct_space_state.intersect_ray(eye,eye+lean_offset,[self],1) if lean_offset.length_squared()>0.000001 else {}
	if hit:
		lean_offset *= max(0,eye.distance_to(hit.position)-.10)/max(lean_offset.length(),.001)
	# One assignment for turn, position and lean: every camera change visits all the nodes of the gun and hands.
	camera.transform = Transform(Basis(Vector3(pitch, camera.rotation.y, -lean_amount*.12)), global_transform.basis.xform_inv(eye+lean_offset-translation))
	if is_instance_valid(body_actor):
		var body_offset = Vector3(0,-0.8,0)+global_transform.basis.xform_inv(render_position-translation)
		if body_actor.translation != body_offset: body_actor.translation = body_offset
		body_actor.lean_amount = lean_amount
		body_actor.look_pitch = pitch
	var is_scoped = is_scoped_weapon()
	if is_scoped and aim_held and not pending_reload:
		scope_timer += delta
	else:
		scope_timer = 0.0

	var is_scoped_aim = is_scoped_aiming()
	var zoom_dir = 0.0
	if is_scoped_aim:
		if Input.is_action_pressed("ui_up"+keys) or Input.is_joy_button_pressed(pad, JOY_DPAD_UP):
			zoom_dir += 1.0
		if Input.is_action_pressed("ui_down"+keys) or Input.is_joy_button_pressed(pad, JOY_DPAD_DOWN):
			zoom_dir -= 1.0

	var was_zooming = is_scope_zooming
	if zoom_dir != 0.0 and is_scoped_aim:
		var prev_mag = scope_magnification
		scope_magnification = clamp(scope_magnification + zoom_dir * delta * 5.0, SCOPE_MIN_MAGNIFICATION, SCOPE_MAX_MAGNIFICATION)
		is_scope_zooming = not is_equal_approx(prev_mag,scope_magnification)
	else:
		is_scope_zooming = false

	if is_scope_zooming != was_zooming:
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.set_scope_zoom_loop(is_scope_zooming)
		if was_zooming and not is_scope_zooming:
			save_settings()

	var target_ads_fov = (SCOPE_BASE_FOV / scope_magnification) if is_scoped_aim else current_ads_fov
	var target_fov = target_ads_fov if aim_held else current_hip_fov
	# The launcher stays at hip FOV throughout the authored sights-in clip.
	if weapons[current_weapon].id == "misc_panzerschrek_gun_geo" and not is_scoped_aim:
		target_fov = current_hip_fov
	if camera.fov != target_fov:
		camera.fov = target_fov if abs(camera.fov-target_fov) < 0.01 else lerp(camera.fov,target_fov,1.0-exp(-delta*13.0))
	# Let the weapon share the ADS perspective so zoom crops the close hands.
	if weapon_pivot.scale != Vector3.ONE: weapon_pivot.scale = Vector3.ONE
	update_weapon_guard()

func reset_to_spawn():
	controller_sprint_latched=false
	controller_sprint_button_down=false
	lean_from_stick=false
	lean_aim_seen=false
	latched_lean=0.0
	grenade_prime_pending=false
	translation = spawn_position
	rotation = Vector3(0, spawn_yaw, 0)
	pitch = 0.0
	velocity = Vector3.ZERO
	collision_layer = 1 | 4
	collision_mask = 1
	if is_instance_valid(player_collider):
		player_collider.set_deferred("disabled", false)
	camera.fov = current_hip_fov
	scope_timer = 0.0
	aim_held = false
	if is_scope_zooming:
		is_scope_zooming = false
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.set_scope_zoom_loop(false)
	previous_position = translation
	current_position = translation
	if is_instance_valid(camera):
		camera.rotation = Vector3.ZERO
		camera.translation = camera_offset

# cause: "" for bullets and blasts, "fall" for a hard landing, "hazard" for the map's edge.
func take_hit(amount, attacker = null, cause = ""):
	var game = get_parent()
	var is_hardcore = is_instance_valid(game) and bool(game.get("hardcore"))
	if deployment_pending or is_dead or (health <= 0 and not applying_server_health) or (invulnerable_timer > 0.0 and not is_hardcore):
		return false
	if is_instance_valid(attacker) and attacker != self and is_instance_valid(game):
		var atk_team = attacker.team if "team" in attacker else ""
		var my_team = "Allies"
		if is_instance_valid(network_session) and network_session.active:
			my_team = network_session.get_local_team()
		elif is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
			my_team = game.game_mode_manager.current_mode.get_player_team(1)

		var ff_enabled = true
		if "friendly_fire" in game:
			ff_enabled = bool(game.friendly_fire)
		elif is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
			ff_enabled = bool(game.game_mode_manager.current_mode.get("friendly_fire"))

		var is_team_mode = false
		if is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
			is_team_mode = bool(game.game_mode_manager.current_mode.team_based)
		if is_team_mode and not ff_enabled and atk_team == my_team:
			return false

		if is_instance_valid(game.hud) and attacker is Spatial:
			game.hud.show_damage_direction(attacker.global_transform.origin)

	var mission = game.game_mode_manager.current_mode if is_instance_valid(game) and is_instance_valid(game.get("game_mode_manager")) and game.game_mode_manager.current_mode_id == "campaign" else null
	if mission != null and not applying_server_health and (cause == "fall" or is_instance_valid(attacker)): amount = mission.soften(amount)
	health = max(0, health - int(amount))
	if mission != null: mission.note_wound(1)
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.feedback.show_damage_flash()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		var hit_snd_pos = camera.global_transform.origin if is_instance_valid(camera) else global_transform.origin
		if cause == "": game.audio_manager.play_bullet_impact("flesh", hit_snd_pos, true)
		var pain_alias = "GE_OFC_HITS" if get_team() == "Axis" else "US_OFC_HITS"
		if is_instance_valid(game.get("voices")): pain_alias = game.voices.cue_of(pain_alias)
		game.audio_manager._play_alias(pain_alias, global_transform.origin, true, 0.0, rand_range(0.95, 1.05))
	if health == 0:
		cancel_reload()
		launcher_auto_reload = -1
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.stop_weapon_fire("local",false)
		if is_instance_valid(weapon_model) and weapon_model.has_method("cancel_grenade"):
			weapon_model.cancel_grenade()
		is_dead = true
		if is_instance_valid(game) and is_instance_valid(game.get("voices")): game.voices.fell(self, attacker)
		collision_layer = 0
		collision_mask = 0
		if is_instance_valid(player_collider):
			player_collider.set_deferred("disabled", true)
		aim_held = false
		scope_timer = 0.0
		if is_scope_zooming:
			is_scope_zooming = false
			if is_instance_valid(game) and is_instance_valid(game.audio_manager):
				game.audio_manager.set_scope_zoom_loop(false)
		# Immediately reset camera FOV and zoom level upon death
		camera.fov = current_hip_fov
		scope_magnification = SCOPE_DEFAULT_MAGNIFICATION
		death_timer = 12.0
		death_pan_remaining = 4.0
		spectate_timer = 8.0
		respawn_delay = 12.0
		death_camera_was_third_person = third_person
		third_person = true
		body_actor.visible = true
		weapon_pivot.visible = false
		body_actor.death_locked = true
		body_actor.play_clip("ras_xx_dth_chest_01", false)
		spectate_peer_id = _first_spectatable_peer()

		var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
		var killer_id = 0
		var killer_name = "World"
		if is_instance_valid(attacker) and attacker != self:
			if "bot_id" in attacker:
				killer_id = int(attacker.bot_id)
				killer_name = str(attacker.bot_name) if "bot_name" in attacker else ("Bot %d" % killer_id)
			elif attacker.has_method("get_network_master") and attacker.get_network_master() != local_id:
				killer_id = int(attacker.get_network_master())
				killer_name = game.network_session.actor_display_name(attacker)

		if not restoring_network_state and is_instance_valid(game) and is_instance_valid(game.hud) and (not is_instance_valid(network_session) or not network_session.active):
			var teamkill = is_instance_valid(attacker) and attacker!=self and "team" in attacker and str(attacker.team)==get_team() and is_instance_valid(game.game_mode_manager.current_mode) and game.game_mode_manager.current_mode.team_based
			game.hud.add_kill_feed(killer_name, "You", false, teamkill)

		var is_dm = false
		if is_instance_valid(game) and is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
			var gm = game.game_mode_manager.current_mode
			is_dm = (gm.mode_id in ["dm","tdm"])
			if gm.has_method("on_player_killed") and not applying_server_health:
				gm.on_player_killed(killer_id, local_id, false)

		if not is_dm and is_instance_valid(network_session) and not applying_server_health:
			if killer_id != 0:
				network_session.ensure_score(killer_id)
				network_session.scores[killer_id]["kills"] = network_session.scores[killer_id].get("kills", 0) + 1
				network_session.scores[killer_id]["score"] = network_session.scores[killer_id].get("score", 0) + 100
			network_session.ensure_score(local_id)
			network_session.scores[local_id]["deaths"] = network_session.scores[local_id].get("deaths", 0) + 1
			network_session.broadcast_scores()

		if not restoring_network_state and is_instance_valid(network_session) and network_session.active and multiplayer.is_network_server():
			network_session.notify_death(multiplayer.get_network_unique_id())
		if is_instance_valid(game.hud):
			game.hud.set_spectator_status("Next respawn in %.1f seconds" % stepify(respawn_delay, 0.1), _spectated_name())
		if restoring_network_state:
			return true
		if is_instance_valid(network_session) and network_session.active:
			if multiplayer.is_network_server():
				network_session.spawn_weapon_drop(multiplayer.get_network_unique_id(), current_weapon, global_transform.origin)
		elif game.has_method("spawn_weapon_pickup"):
			_drop_weapon_after_death(game, current_weapon, global_transform.origin)
	return true

func _drop_weapon_after_death(game, weapon_index, drop_position):
	if mounted != null: weapon_index = mounted.before
	yield(get_tree().create_timer(3.0), "timeout")
	if not is_instance_valid(game):
		return
	game.spawn_weapon_pickup(game.next_pickup_id, weapon_index, drop_position)
	game.next_pickup_id += 1

func _first_spectatable_peer():
	var targets = _spectatable_targets()
	return int(targets[0]["id"]) if not targets.empty() else 0

func _spectatable_targets():
	var targets = []
	var my_team = "DM"
	var is_team_mode = false
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
		is_team_mode = bool(game.game_mode_manager.current_mode.team_based)

	if is_instance_valid(network_session) and network_session.active:
		my_team = network_session.get_local_team()
		for peer_id in network_session.remote_players.keys():
			var remote = network_session.remote_players[peer_id]
			if is_instance_valid(remote) and remote.health > 0:
				var team = str(network_session.scores.get(peer_id, {}).get("team", remote.team))
				if not is_team_mode or my_team == "DM" or team == my_team:
					targets.append({"id": int(peer_id), "name": str(network_session.scores.get(peer_id, {}).get("name", "Player %d" % peer_id)).capitalize(), "node": remote})

	if is_instance_valid(network_session) and network_session.active:
		for bot_id in network_session.remote_bots:
			var remote = network_session.remote_bots[bot_id]
			if is_instance_valid(remote) and remote.health>0:
				var row=network_session.scores.get(bot_id,{})
				if not is_team_mode or my_team=="DM" or remote.team==my_team:
					targets.append({"id":int(bot_id)+1000,"name":str(row.get("name","Bot")),"node":remote})
	if is_instance_valid(game) and is_instance_valid(game.get("bot_manager")):
		var local_team = "Allies"
		if is_instance_valid(network_session) and network_session.active:
			local_team = network_session.get_local_team()
		elif is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
			local_team = game.game_mode_manager.current_mode.get_player_team(1)
		for bot in game.bot_manager.active_bots:
			if is_instance_valid(bot) and not bot.is_dead and bot.health > 0:
				var team = bot.team
				if not is_team_mode or local_team == "DM" or team == local_team:
					targets.append({"id": bot.bot_id + 1000, "name": bot.bot_name, "node": bot})
	return targets

func _spectatable_peers():
	var targets = _spectatable_targets()
	var choices = []
	for t in targets:
		choices.append(t["id"])
	return choices

var _frame_targets = []
var _frame_targets_frame = -1
func _targets_this_frame():
	var frame = Engine.get_idle_frames()
	if frame != _frame_targets_frame:
		_frame_targets_frame = frame
		_frame_targets = _spectatable_targets()
	return _frame_targets

func _spectated_name():
	var targets = _targets_this_frame()
	for t in targets:
		if t["id"] == spectate_peer_id:
			return t["name"]
	return targets[0]["name"] if not targets.empty() else ""

func _cycle_spectator(direction):
	var targets = _spectatable_targets()
	if targets.empty():
		spectate_peer_id = 0
		return
	var idx = 0
	for i in range(targets.size()):
		if targets[i]["id"] == spectate_peer_id:
			idx = i
			break
	var next_idx = posmod(idx + int(direction), targets.size())
	spectate_peer_id = targets[next_idx]["id"]
	var target_node = targets[next_idx]["node"]
	if is_instance_valid(target_node):
		spectate_orbit_yaw = target_node.rotation.y
		spectate_orbit_pitch = 0.35

func _update_spectator_render_camera():
	if is_dead and health <= 0 and death_pan_remaining <= 0.0 and not menu_open:
		_update_spectator_camera()

func _update_spectator_camera():
	var targets = _targets_this_frame()
	if targets.empty():
		spectate_peer_id = 0
		return
	var chosen = null
	for t in targets:
		if t["id"] == spectate_peer_id:
			chosen = t
			break
	if chosen == null:
		chosen = targets[0]
		spectate_peer_id = chosen["id"]
	var target_node = chosen["node"]
	if not is_instance_valid(target_node):
		return
	var focus = target_node.global_transform.origin + Vector3(0, 0.75, 0)
	var visual_actor = target_node.get("actor")
	if is_instance_valid(visual_actor):
		focus = visual_actor.global_transform.origin + Vector3(0, 1.55, 0)
	var orbit_dist = 4.2
	var h_dist = orbit_dist * cos(spectate_orbit_pitch)
	var v_dist = orbit_dist * sin(spectate_orbit_pitch) + 0.5
	var offset = Vector3(sin(spectate_orbit_yaw) * h_dist, v_dist, cos(spectate_orbit_yaw) * h_dist)
	var desired_cam_pos = focus + offset
	camera.global_transform.origin = _spectator_camera_position(focus, desired_cam_pos, target_node)
	camera.look_at(focus, Vector3.UP)
	# This also runs immediately before drawing. Flush Camera's deferred
	# transform notification so the renderer and HUD use this same pose.
	camera.force_update_transform()

# Asked for up to three times a frame (player, name tags, just before drawing), usually with nothing moved in between.
var _spectator_memo = []
func _spectator_camera_position(focus, desired, target_node):
	var frame = Engine.get_idle_frames()
	if _spectator_memo.size() == 5 and _spectator_memo[0] == frame and _spectator_memo[1] == focus and _spectator_memo[2] == desired and _spectator_memo[3] == target_node: return _spectator_memo[4]
	var position = _find_spectator_camera_position(focus, desired, target_node)
	_spectator_memo = [frame, focus, desired, target_node, position]
	return position

func _find_spectator_camera_position(focus, desired, target_node):
	# A centre ray alone lets the camera's edges pass through corners, and
	# layer 1 misses the recovered maps' supplemental scenery collision.
	var space = get_world().direct_space_state
	var excluded = [self]
	if is_instance_valid(target_node) and target_node != self: excluded.append(target_node)
	spectator_camera_shape.radius = SPECTATOR_CAMERA_RADIUS
	var query = PhysicsShapeQueryParameters.new()
	query.set_shape(spectator_camera_shape)
	query.collision_mask = 1 | 2
	query.exclude = excluded
	query.margin = 0.01
	var start = focus
	# Shape casts ignore initial overlaps. Recover a clear start when the
	# interpolated target is tight against a wall or under a low ceiling.
	for _i in range(4):
		query.transform = Transform(Basis(), start)
		var overlap = space.get_rest_info(query)
		if overlap.empty(): break
		var clearance = SPECTATOR_CAMERA_RADIUS + 0.02 - (start - overlap.point).dot(overlap.normal)
		start += overlap.normal * max(0.02, clearance)
	var motion = desired - start
	if motion.length_squared() < 0.000001: return start
	query.transform = Transform(Basis(), start)
	var travel = space.cast_motion(query, motion)
	var fraction = float(travel[0]) if travel.size() == 2 else 1.0
	var ray = space.intersect_ray(start, desired, excluded, 1 | 2)
	if not ray.empty():
		fraction = min(fraction, max(0.0, (start.distance_to(ray.position) - SPECTATOR_CAMERA_RADIUS) / motion.length()))
	if fraction < 1.0:
		fraction = max(0.0, fraction - 0.01 / motion.length())
	query.transform = Transform(Basis(), start + motion * fraction)
	# Bullet's swept fraction can retain a small penetration at glancing
	# contacts. Verify the final camera volume and retreat along the same arm.
	if not space.intersect_shape(query, 1).empty():
		var clear_fraction = 0.0
		var blocked_fraction = fraction
		for _i in range(8):
			var middle = (clear_fraction + blocked_fraction) * 0.5
			query.transform = Transform(Basis(), start + motion * middle)
			if space.intersect_shape(query, 1).empty(): clear_fraction = middle
			else: blocked_fraction = middle
		fraction = clear_fraction
	return start + motion * fraction

func replenish_ammunition():
	for w in weapons:
		var wid = str(w.id)
		var cap = magazine_capacity(wid)
		var res = 0 if wid.begins_with("grenade") else int(get_weapon_stat(wid, "reserve_ammo", 120 if cap > 1 else 12))
		var loaded_count = 4 if wid.begins_with("grenade") else cap
		ammunition[wid] = {"loaded": loaded_count, "reserve": res}

func _pick_spawn_point():
	var game = get_parent()
	if not is_instance_valid(game):
		return
	var my_team = "Allies"
	if is_instance_valid(network_session) and network_session.active:
		my_team = network_session.get_local_team()
	elif is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
		my_team = game.game_mode_manager.current_mode.get_player_team(1)

	if is_instance_valid(game.get("game_mode_manager")) and game.game_mode_manager.current_mode_id == "campaign":
		if is_instance_valid(network_session) and network_session.active: return # the host has said where
		var place = game.game_mode_manager.current_mode.get_spawn_point("Allies", 1)
		spawn_position = place[0]
		spawn_yaw = place[1]
		return
	if is_instance_valid(game.get("recovered_map")):
		var target_bias = "allies" if my_team == "Allies" else ("axis" if my_team == "Axis" else "all")
		var sp = game.recovered_map.get_safe_spawn_point(target_bias, self)
		spawn_position = sp[0]
		spawn_yaw = float(sp[1])

func _respawn_local():
	if is_scope_zooming:
		is_scope_zooming = false
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.set_scope_zoom_loop(false)
	third_person = death_camera_was_third_person
	apply_pending_player_options()
	enforce_faction()
	# A new uniform drops the built guns: build them now, not when first drawn.
	prewarm_viewmodels(3)
	# Pickups and weapon switching affect this life only. Every new life
	# starts with the explicitly selected Player Options primary.
	select_weapon(spawn_weapon_index)
	_pick_spawn_point()
	health = max_health
	is_dead = false
	death_timer = 0.0
	death_pan_remaining = 0.0
	spectate_timer = 0.0
	body_actor.death_locked = false
	body_actor.visible = third_person
	weapon_pivot.visible = not third_person
	if is_instance_valid(weapon_model):
		weapon_model.visible = not third_person
	camera_offset = Vector3(0, 1.0, 3.3) if third_person else Vector3(0, 0.62, 0)
	crouched = false
	crouch_latched = false
	crouch_blend = 0.0
	if is_instance_valid(player_collider):
		player_collider.shape.height = 1.0
		player_collider.translation.y = 0.0
		player_collider.set_deferred("disabled", false)
	collision_layer = 1 | 4
	collision_mask = 1
	if is_instance_valid(body_actor):
		body_actor.crouched = false
	stamina = MAX_STAMINA
	stamina_exhausted = false
	aim_held = false
	aim_toggled = false
	lean_amount = 0.0
	latched_lean = 0.0
	replenish_ammunition()
	var is_hardcore = is_instance_valid(get_parent()) and bool(get_parent().get("hardcore"))
	invulnerable_timer = 0.0 if is_hardcore else 3.0
	reset_to_spawn()
	if is_instance_valid(get_parent().hud):
		get_parent().hud.set_spectator_status("", "")

func apply_server_respawn():
	_respawn_local()

func apply_server_spawn(pos, yaw):
	spawn_position = pos
	spawn_yaw = yaw
	_respawn_local()

puppet func receive_position_reconciliation(pos):
	translation = pos
	velocity = Vector3.ZERO
	previous_position = pos
	current_position = pos

func apply_authoritative_health(hp, is_dead_flag):
	var next_hp = 0 if is_dead_flag else clamp(int(hp), 0, max_health)
	if (next_hp <= 0 or is_dead_flag) and not is_dead:
		# Enter the normal death presentation before setting health to zero.
		var saved_invulnerability = invulnerable_timer
		invulnerable_timer = 0.0
		applying_server_health = true
		take_hit(max(1, health))
		applying_server_health = false
		invulnerable_timer = saved_invulnerability
	health = next_hp

func get_controller_look_multiplier():
	return get_sensitivity_multiplier() if OS.get_name() in ["Vita","PSVita","Switch"] else CONTROLLER_LOOK_VALUES[controller_look_index]
func get_controller_aim_multiplier():
	if OS.get_name() in ["Vita","PSVita","Switch"]: return get_aim_sensitivity_multiplier()
	var ratio=tan(deg2rad(current_ads_fov)*0.5)/tan(deg2rad(current_hip_fov)*0.5)
	return CONTROLLER_AIM_VALUES[controller_aim_index]*ratio
func get_controller_scoped_multiplier():
	return get_scoped_sensitivity_multiplier() if OS.get_name() in ["Vita","PSVita","Switch"] else CONTROLLER_SCOPED_VALUES[controller_scoped_index]

func get_sensitivity_multiplier():
	return SENSITIVITY_VALUES[sensitivity_index]

func get_aim_sensitivity_multiplier():
	var zoom_ratio = tan(deg2rad(current_ads_fov)*0.5) / tan(deg2rad(current_hip_fov)*0.5)
	return get_aim_sensitivity_setting() * zoom_ratio

func get_aim_sensitivity_setting():
	return aim_sensitivity_custom if aim_sensitivity_custom >= 0.0 else AIM_SENSITIVITY_VALUES[aim_sensitivity_index]

func set_aim_sensitivity_index(value):
	aim_sensitivity_index = clamp(int(value), 0, AIM_SENSITIVITY_VALUES.size()-1)
	aim_sensitivity_custom = -1.0

func set_debug_ads_fov(value):
	debug_ads_fov = clamp(float(value), 10.0, 70.0)
	current_ads_fov = debug_ads_fov

func default_aimed_fov(platform = ""):
	if platform.empty(): platform = OS.get_name()
	return 18.0 if platform in ["Vita", "PSVita", "Switch"] else 48.0

func set_aimed_fov(value):
	debug_ads_fov = clamp(float(value), AIMED_FOV_MIN, AIMED_FOV_MAX)
	current_ads_fov = debug_ads_fov

func get_scoped_sensitivity_multiplier():
	return SCOPED_SENSITIVITY_VALUES[scoped_sensitivity_index]

func apply_fov():
	current_hip_fov = FOV_VALUES[fov_index]
	current_ads_fov = debug_ads_fov
	if is_instance_valid(camera):
		camera.fov = current_hip_fov

func get_ads_position_offset(id = ""):
	if id.empty(): id = str(weapons[current_weapon].id)
	return ads_position_offsets.get(id, Vector3.ZERO)

func set_ads_position_offset(value):
	var id = str(weapons[current_weapon].id)
	ads_position_offsets[id] = value
	if is_instance_valid(weapon_model) and "custom_ads_offset" in weapon_model: weapon_model.custom_ads_offset = value

const SETTINGS_PATH = "user://settings.cfg"
func _settings_file(): return get_parent().saved("settings.cfg") if get_parent() != null and get_parent().has_method("saved") else SETTINGS_PATH

func load_settings():
	var config = ConfigFile.new()
	var err = config.load(_settings_file())
	var legacy_aimed_fov = float(config.get_value("display", "debug_ads_fov", default_aimed_fov()))
	# The old default was saved even when the user never opened aim tuning.
	if is_equal_approx(legacy_aimed_fov, ADS_FOV): legacy_aimed_fov = default_aimed_fov()
	set_aimed_fov(config.get_value("display", "aimed_fov", legacy_aimed_fov))
	if err == OK:
		aim_assist_enabled=bool(config.get_value("controls","aim_assist",true))
		vibration_enabled=bool(config.get_value("controls","vibration",true))
		controller_look_index=int(clamp(config.get_value("controls","controller_look_index",3),0,CONTROLLER_LOOK_VALUES.size()-1))
		controller_aim_index=int(clamp(config.get_value("controls","controller_aim_index",3),0,CONTROLLER_AIM_VALUES.size()-1))
		controller_scoped_index=int(clamp(config.get_value("controls","controller_scoped_index",3),0,CONTROLLER_SCOPED_VALUES.size()-1))
		invert_y = config.get_value("controls", "invert_y", false)
		move_deadzone = clamp(float(config.get_value("controls","move_deadzone",0.18)),0.05,0.4)
		look_deadzone = clamp(float(config.get_value("controls","look_deadzone",0.18)),0.05,0.4)
		sensitivity_index = clamp(config.get_value("controls", "sensitivity_index", 2), 0, SENSITIVITY_VALUES.size() - 1)
		aim_sensitivity_index = clamp(config.get_value("controls", "aim_sensitivity_index", 2), 0, AIM_SENSITIVITY_VALUES.size() - 1)
		aim_sensitivity_custom = clamp(float(config.get_value("controls", "aim_sensitivity_custom", -1.0)), -1.0, 1.25)
		scoped_sensitivity_index = clamp(config.get_value("controls", "scoped_sensitivity_index", 2), 0, SCOPED_SENSITIVITY_VALUES.size() - 1)
		aim_toggle = bool(config.get_value("controls", "aim_toggle", false))
		scope_zoom_index = clamp(config.get_value("controls", "scope_zoom_index", 1), 0, SCOPE_ZOOM_LEVELS.size() - 1)
		scope_magnification = clamp(config.get_value("controls", "scope_magnification", SCOPE_DEFAULT_MAGNIFICATION), SCOPE_MIN_MAGNIFICATION, SCOPE_MAX_MAGNIFICATION)
		fov_index = clamp(config.get_value("display", "fov_index", 2), 0, FOV_VALUES.size() - 1)
		var saved_u = config.get_value("player", "uniform", "")
		var saved_w = config.get_value("player", "weapon", "")
		for i in range(uniforms.size()):
			if uniforms[i].get("id", "") == saved_u:
				uniform_index = i
				break
		for i in range(weapons.size()):
			if weapons[i].get("id", "") == saved_w:
				current_weapon = i
				break
	ads_position_offsets.clear()
	for id in config.get_section_keys("ads_position") if config.has_section("ads_position") else []:
		var offset = config.get_value("ads_position", id, Vector3.ZERO)
		if typeof(offset) == TYPE_VECTOR3:
			ads_position_offsets[str(id)] = Vector3(clamp(offset.x,-0.5,0.5),clamp(offset.y,-0.5,0.5),clamp(offset.z,-0.5,0.5))
	for vm in cached_viewmodels.values():
		if is_instance_valid(vm) and "custom_ads_offset" in vm: vm.custom_ads_offset = get_ads_position_offset(str(vm.weapon.id))
	apply_fov()

func save_settings():
	var config = ConfigFile.new()
	config.load(_settings_file())
	config.set_value("controls","aim_assist",aim_assist_enabled)
	config.set_value("controls","vibration",vibration_enabled)
	config.set_value("controls", "invert_y", invert_y)
	config.set_value("controls","move_deadzone",move_deadzone)
	config.set_value("controls","look_deadzone",look_deadzone)
	config.set_value("controls","controller_look_index",controller_look_index)
	config.set_value("controls","controller_aim_index",controller_aim_index)
	config.set_value("controls","controller_scoped_index",controller_scoped_index)
	config.set_value("controls", "sensitivity_index", sensitivity_index)
	config.set_value("controls", "aim_sensitivity_index", aim_sensitivity_index)
	config.set_value("controls", "aim_sensitivity_custom", aim_sensitivity_custom)
	config.set_value("display", "debug_ads_fov", debug_ads_fov)
	config.set_value("display", "aimed_fov", clamp(debug_ads_fov, AIMED_FOV_MIN, AIMED_FOV_MAX))
	config.set_value("controls", "scoped_sensitivity_index", scoped_sensitivity_index)
	config.set_value("controls", "aim_toggle", aim_toggle)
	config.set_value("controls", "scope_zoom_index", scope_zoom_index)
	config.set_value("controls", "scope_magnification", scope_magnification)
	config.set_value("display", "fov_index", fov_index)
	if not mission_kit and uniforms.size() > uniform_index:
		config.set_value("player", "uniform", uniforms[uniform_index].get("id", ""))
	if not mission_kit and weapons.size() > current_weapon:
		config.set_value("player", "weapon", weapons[current_weapon].get("id", ""))
	for id in ads_position_offsets:
		config.set_value("ads_position", id, ads_position_offsets[id])
	config.save(_settings_file())

func _ready():
	# A body put somewhere else under our feet (a comrade who respawns) counts as a platform at 90 m/s: never take its speed along.
	moving_platform_apply_velocity_on_leave = PLATFORM_VEL_ON_LEAVE_NEVER
	VisualServer.connect("frame_pre_draw", self, "_update_spectator_render_camera")
	uniforms = get_node("/root/AssetLibrary").uniforms
	name = "Player"
	collision_layer = 1 | 4
	collision_mask = 1
	var collider = CollisionShape.new()
	var capsule = CapsuleShape.new()
	capsule.radius = 0.36
	capsule.height = 1.0
	collider.shape = capsule
	player_collider = collider
	# Godot 3's capsule is along Z; stand it upright before using its height.
	collider.rotation_degrees.x = 90
	add_child(collider)
	camera = Camera.new()
	camera.name = "Camera"
	camera.translation.y = 0.62
	camera.fov = HIP_FOV
	camera.near = 0.01
	camera.far = 650.0
	camera.current = true
	add_child(camera)
	load_weapon_balance()
	load_settings()
	weapon_pivot = Spatial.new()
	weapon_pivot.name = "ViewModel"
	camera.add_child(weapon_pivot)
	select_weapon(0)
	body_actor = Spatial.new()
	body_actor.set_script(CharacterActor)
	body_actor.uniform = uniforms[uniform_index]
	body_actor.weapon = weapons[current_weapon]
	body_actor.translation.y = -0.8
	add_child(body_actor)
	body_actor.visible = false

func get_team():
	if uniform_index >= 0 and uniform_index < uniforms.size():
		var id = str(uniforms[uniform_index].get("id", ""))
		if id.begins_with("MG"):
			return "Axis"
	return "Allies"

static func uniform_team(id): return "Axis" if str(id).begins_with("MG") else "Allies"

# The side whose uniforms may be worn: "" outside a team game.
func required_team():
	var game = get_parent()
	if not is_instance_valid(game) or not is_instance_valid(network_session) or not (network_session.active or game.skirmish_active): return ""
	var mode = game.game_mode_manager.current_mode
	if not is_instance_valid(mode) or not mode.team_based: return ""
	var team = network_session.get_local_team()
	return team if team in ["Allies", "Axis"] else ""

# The given uniform, or for the other side the one last worn on that side.
func uniform_for_team(index, team):
	if team == "" or uniform_team(uniforms[index].get("id", "")) == team: return index
	var config = ConfigFile.new()
	config.load(get_parent().saved("settings.cfg"))
	for wanted in [config.get_value("player", "uniform_" + team, ""), "MGgermanInfantry" if team == "Axis" else "MAinfantry"]:
		for i in range(uniforms.size()):
			if uniforms[i].get("id", "") == wanted and uniform_team(wanted) == team: return i
	for i in range(uniforms.size()):
		if uniform_team(uniforms[i].get("id", "")) == team: return i
	return index

# The next uniform of the side, in the direction asked for.
func next_uniform(index, direction, team):
	for _i in range(uniforms.size()):
		index = posmod(index + direction, uniforms.size())
		if team == "" or uniform_team(uniforms[index].get("id", "")) == team: break
	return index

# Puts the player into their side's uniform, with its pistol and grenades built at once.
func enforce_faction():
	if mission_kit or uniforms.empty(): return
	var wanted = uniform_for_team(uniform_index, required_team())
	if wanted == uniform_index: return
	pending_uniform_index = -1
	apply_loadout(wanted, selected_spawn_weapon())
	prewarm_viewmodels(3)

func find_weapon_index(weapon_id: String) -> int:
	for i in range(weapons.size()):
		if weapons[i].get("id", "") == weapon_id:
			return i
	return -1

func update_active_loadout():
	if weapons.empty():
		return
	var team = get_team()
	var sidearm_id = "pistol_p08_gun_geo" if team == "Axis" else "PISTOL_45auto_gun_geo"
	var grenade_id = "grenade_stick_geo" if team == "Axis" else "grenade_frag_gun_geo"
	var sidearm_idx = find_weapon_index(sidearm_id)
	var grenade_idx = find_weapon_index(grenade_id)

	if active_loadout.size() < 3:
		active_loadout = [current_weapon, sidearm_idx, grenade_idx]
	else:
		active_loadout[1] = sidearm_idx
		active_loadout[2] = grenade_idx

	if active_loadout[0] < 0 or active_loadout[0] >= weapons.size() or active_loadout[0] == sidearm_idx or active_loadout[0] == grenade_idx:
		active_loadout[0] = 0

func apply_look_delta(relative: Vector2, extra_scale := 1.0, from_touch := false):
	if from_touch:
		touch_look_recent += relative
		relative *= touch_slowdown
	# Mouse and touch look share this so sensitivity, ADS/scope scaling and invert-Y stay identical.
	controller_input_active=false
	var aim_factor = 1.0
	if aim_held:
		if is_scoped_aiming():
			var zoom_scale = (SCOPE_BASE_FOV / scope_magnification) / 24.0
			aim_factor = get_scoped_sensitivity_multiplier() * zoom_scale
		else:
			aim_factor = get_aim_sensitivity_multiplier()
	var sensitivity = 0.0016 * get_sensitivity_multiplier() * aim_factor * extra_scale
	var invert_mult = -1.0 if invert_y else 1.0
	rotate_y(-relative.x * sensitivity)
	pitch = clamp(pitch - relative.y * sensitivity * invert_mult, -1.25, 1.25)
	camera.rotation.x = pitch

func _touch_assist(delta):
	# Aim assist for touch look: the recent drag stands in for the right stick (gated by aim_assist_enabled, on by default).
	var look = (touch_look_recent / 45.0).limit_length(1.0)
	touch_look_recent = Vector2.ZERO
	var assisted = aim_assist.adjust(self, look, delta, Vector2.ZERO)
	touch_slowdown = assisted.slowdown
	if assisted.yaw != 0.0 or assisted.pitch != 0.0:
		rotate_y(assisted.yaw)
		pitch = clamp(pitch + assisted.pitch, -1.25, 1.25)
		camera.rotation.x = pitch

func flick_active_weapon(direction: int):
	update_active_loadout()
	var valid_slots = []
	for slot_idx in range(active_loadout.size()):
		var w_idx = active_loadout[slot_idx]
		if w_idx >= 0 and w_idx < weapons.size() and not valid_slots.has(w_idx):
			var wid = weapons[w_idx].id
			if wid.begins_with("grenade") and ammunition.has(wid) and ammunition[wid].loaded <= 0:
				continue
			valid_slots.append(w_idx)
	if valid_slots.empty():
		return
	var current_pos = valid_slots.find(current_weapon)
	var next_pos = 0
	if current_pos == -1:
		next_pos = 0 if direction >= 0 else (valid_slots.size() - 1)
	else:
		next_pos = posmod(current_pos + direction, valid_slots.size())
	request_weapon_switch(valid_slots[next_pos])

func select_active_slot(slot_index: int):
	update_active_loadout()
	if slot_index >= 0 and slot_index < active_loadout.size():
		var target_idx = active_loadout[slot_index]
		if target_idx >= 0 and target_idx < weapons.size():
			var wid = weapons[target_idx].id
			if wid.begins_with("grenade") and ammunition.has(wid) and ammunition[wid].loaded <= 0:
				flick_active_weapon(1)
				return
			request_weapon_switch(target_idx)

# G: the grenades, and with them in hand back to the gun before.
var before_grenades = -1
func toggle_grenades():
	update_active_loadout()
	if weapons[current_weapon].id.begins_with("grenade"):
		var back = active_loadout.find(before_grenades)
		select_active_slot(back if back in [0, 1] else 0)
	else:
		if ammunition.get(weapons[active_loadout[2]].id if active_loadout[2] >= 0 else "", {"loaded": 0}).loaded <= 0: return
		before_grenades = current_weapon
		select_active_slot(2)

func select_uniform(index, weapon = -1):
	var prev_team = get_team()
	var prev_arms = uniforms[uniform_index].get("arms_path", "")
	uniform_index = posmod(index, uniforms.size())
	if uniforms[uniform_index].get("arms_path", "") != prev_arms: _free_spare_viewmodels()
	var new_team = get_team()
	for vm in cached_viewmodels.values():
		if is_instance_valid(vm):
			vm.queue_free()
	cached_viewmodels.clear()
	cached_viewmodel_uniform_index = uniform_index
	update_active_loadout()
	var weapon_to_select = current_weapon
	if prev_team != new_team:
		var old_sidearm = find_weapon_index("pistol_p08_gun_geo" if prev_team == "Axis" else "PISTOL_45auto_gun_geo")
		var old_grenade = find_weapon_index("grenade_stick_geo" if prev_team == "Axis" else "grenade_frag_gun_geo")
		if current_weapon == old_sidearm and active_loadout[1] >= 0:
			weapon_to_select = active_loadout[1]
		elif current_weapon == old_grenade and active_loadout[2] >= 0:
			weapon_to_select = active_loadout[2]
	select_weapon(weapon if weapon >= 0 else weapon_to_select)
	if is_instance_valid(body_actor):
		body_actor.load_uniform(uniforms[uniform_index])

func set_third_person(value):
	third_person = value
	body_actor.visible = value
	weapon_pivot.visible = not value
	camera_offset = Vector3(0, 1.0, 3.3) if value else Vector3(0, 0.62, 0)
	camera.translation = camera_offset
	if not value:
		body_actor.action = ""

func preview_animation(direction):
	if not preload("res://scripts/developer_tools.gd").enabled():
		return
	set_third_person(true)
	preview_clip_index = posmod(preview_clip_index + direction, body_actor.available.size())
	body_actor.play_clip(body_actor.available[preview_clip_index])

func select_weapon(index):
	grenade_prime_pending=false
	launcher_auto_reload = -1
	switch_target = -1
	if is_instance_valid(get_parent()) and is_instance_valid(get_parent().audio_manager):
		get_parent().audio_manager.stop_weapon_fire("local", false)
	if is_scope_zooming:
		is_scope_zooming = false
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.set_scope_zoom_loop(false)
	if weapons.empty():
		return
	var requested = posmod(index, weapons.size())
	if mounted != null: requested = mounted.weapon
	elif weapons[requested].get("id", "") == "mmg_mg42_gun_geo":
		requested = _next_selectable_weapon(requested, 1)
	var req_check_id = weapons[requested].get("id", "")
	if req_check_id.begins_with("grenade") and ammunition.has(req_check_id) and ammunition[req_check_id].loaded <= 0:
		requested = active_loadout[0] if (active_loadout[0] >= 0 and active_loadout[0] < weapons.size()) else 0
	update_active_loadout()
	var req_id = weapons[requested].get("id", "")
	if mounted != null: pass # what he carries stays in its place
	elif req_id in ["PISTOL_45auto_gun_geo", "pistol_p08_gun_geo"]:
		active_loadout[1] = requested
	elif req_id.begins_with("grenade"):
		active_loadout[2] = requested
	else:
		active_loadout[0] = requested
	if pending_reload:
		cancel_reload()
	if requested != current_weapon and is_instance_valid(get_parent()) and is_instance_valid(get_parent().audio_manager):
		get_parent().audio_manager.play_weapon_swap(weapons[requested].get("id", ""))
	grenade_hold_time = 0.0
	grenade_primed_pose = false
	current_weapon = requested
	var id = weapons[current_weapon].id
	if not ammunition.has(id):
		var cap = magazine_capacity(id)
		var res = 0 if id.begins_with("grenade") else int(get_weapon_stat(id, "reserve_ammo", 120 if cap > 1 else 12))
		ammunition[id] = {"loaded": cap, "reserve": res}
	if is_instance_valid(weapon_model):
		weapon_model.visible = false
		if weapon_model.has_method("set_equipped"): weapon_model.set_equipped(false)

	if cached_viewmodel_uniform_index != uniform_index:
		for vm in cached_viewmodels.values():
			if is_instance_valid(vm):
				vm.queue_free()
		cached_viewmodels.clear()
		cached_viewmodel_uniform_index = uniform_index

	_prune_viewmodel_cache()
	weapon_model = _get_or_create_viewmodel(current_weapon)
	if is_instance_valid(weapon_model):
		if weapon_model.has_method("set_equipped"): weapon_model.set_equipped(true)
		weapon_model.visible = not third_person
		if "custom_ads_offset" in weapon_model: weapon_model.custom_ads_offset = get_ads_position_offset(str(id))
		if weapon_model.has_method("play_action"):
			weapon_model.play_action("idle")
	weapon_pivot.translation = Vector3(0.23, -0.24, -0.55) * 0.35
	if weapons[current_weapon].has("arms_animations"):
		weapon_pivot.translation = Vector3.ZERO
	weapon_pivot.rotation = Vector3.ZERO
	recoil = 0.0
	if is_instance_valid(body_actor):
		body_actor.set_weapon(weapons[current_weapon])
	emit_signal("weapon_changed", current_weapon)

# A gun that stands on the ground (mode_campaign.gd says who has it): {place, yaw, swing, weapon, before}
var mounted = null
func mount_gun(place, yaw, swing, index):
	if mounted != null: return
	if is_scoped_aiming() or aim_held: aim_held = false
	aim_toggled = false
	mounted = {"place": place, "yaw": yaw, "swing": swing, "weapon": index, "before": current_weapon}
	velocity = Vector3.ZERO
	translation = place
	previous_position = place
	current_position = place
	rotation.y = yaw
	pitch = 0.0
	camera.rotation.x = 0.0
	ammunition[weapons[index].id] = {"loaded": 999, "reserve": 0}
	select_weapon(index)
	weapon_pivot.visible = false

func leave_gun():
	if mounted == null: return
	var before = mounted.before
	mounted = null
	weapon_pivot.visible = health > 0 and not third_person
	select_weapon(before)

func _hold_gun():
	# as far round as the gun turns
	var away = wrapf(rotation.y - mounted.yaw, -PI, PI)
	rotation.y = mounted.yaw + clamp(away, -mounted.swing, mounted.swing)
	weapon_pivot.visible = false

func _next_selectable_weapon(from_index, direction):
	var index = int(from_index)
	for _i in range(weapons.size()):
		index = posmod(index + int(direction), weapons.size())
		if weapons[index].get("id", "") != "mmg_mg42_gun_geo":
			return index
	return 0

func request_weapon_switch(index):
	if mounted != null or switch_target >= 0 or index == current_weapon:
		return
	if index >= 0 and index < weapons.size():
		var wid = weapons[index].id
		if wid.begins_with("grenade") and ammunition.has(wid) and ammunition[wid].loaded <= 0:
			return
	if pending_reload: cancel_reload()
	if is_instance_valid(weapon_model) and weapon_model.has_method("cancel_grenade"):
		weapon_model.cancel_grenade()
	if is_instance_valid(weapon_model) and weapon_model.has_method("action_clip") and weapon_model.action_clip(weapon_model.arms_animation, "out") != "":
		switch_target = int(index)
		weapon_model.play_action("out")
		get_parent().audio_manager.stop_weapon_fire("local", false)
	else:
		select_weapon(index)

func update_weapon_switch():
	if switch_target < 0: return
	if not is_instance_valid(weapon_model) or not weapon_model.arms_animation.is_playing() or weapon_model.arms_animation.current_animation != "out":
		var next = switch_target
		select_weapon(next)
		if is_instance_valid(weapon_model) and weapon_model.has_method("play_action"):
			weapon_model.play_action("in")

func typing_input_active():
	var game=get_parent()
	if not is_instance_valid(game) or not is_instance_valid(game.hud): return false
	if game.hud.chat_active: return true
	var focus=game.hud.root.get_focus_owner()
	return (focus is LineEdit or focus is TextEdit) and focus.is_visible_in_tree()

func clear_typing_gameplay_input():
	velocity.x=0
	velocity.z=0
	is_sprinting=false
	stick_double_tap_sprint=false
	controller_sprint_latched=false
	controller_sprint_button_down=false
	lean_from_stick=false
	lean_aim_seen=false
	grenade_prime_pending=false
	_stick_tap_timer=0
	latched_lean=0
	lean_amount=0
	aim_held=false
	aim_toggled=false
	is_scope_zooming=false
	if health>0 and is_instance_valid(camera):
		camera.fov=current_hip_fov
		camera.translation=camera_offset+Vector3(0,-0.45*crouch_blend,0)
		camera.rotation.z=0
	if is_instance_valid(body_actor):
		body_actor.moving=false
		body_actor.sprinting=false
		body_actor.aiming=false
		body_actor.lean_amount=0
	if is_instance_valid(weapon_model) and weapon_model.has_method("set_aiming"): weapon_model.set_aiming(false)
	var game=get_parent()
	if is_instance_valid(game.audio_manager):
		game.audio_manager.stop_weapon_fire("local",false)
		game.audio_manager.set_scope_zoom_loop(false)

func _unhandled_input(event):
	if event.is_action_released("fire"): dryfire_latched=false
	if automated or menu_open or typing_input_active():
		return
	if health <= 0:
		if spectate_timer > 0.0 and event is InputEventMouseMotion and (Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED or not preload("res://scripts/mouse_helper.gd").is_capture_allowed()):
			var sensitivity = 0.003 * get_sensitivity_multiplier()
			var invert_mult = -1.0 if invert_y else 1.0
			spectate_orbit_yaw -= event.relative.x * sensitivity
			spectate_orbit_pitch = clamp(spectate_orbit_pitch - event.relative.y * sensitivity * invert_mult, -0.3, 1.2)
			get_tree().set_input_as_handled()
		return
	if event.is_action_pressed("pause"):
		var MouseHelper = preload("res://scripts/mouse_helper.gd")
		if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		else:
			MouseHelper.capture_mouse()
		get_tree().set_input_as_handled()
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == BUTTON_LEFT and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
			preload("res://scripts/mouse_helper.gd").capture_mouse()
			get_tree().set_input_as_handled()
			return
	if is_scoped_aiming():
		if event is InputEventMouseButton and event.pressed:
			if event.button_index in [BUTTON_WHEEL_UP,BUTTON_WHEEL_DOWN]:
				var old_mag=scope_magnification
				scope_magnification=clamp(scope_magnification+(0.8 if event.button_index==BUTTON_WHEEL_UP else -0.8),SCOPE_MIN_MAGNIFICATION,SCOPE_MAX_MAGNIFICATION)
				if not is_equal_approx(old_mag,scope_magnification):
					save_settings()
					var game=get_parent()
					if is_instance_valid(game.audio_manager): game.audio_manager.play_ui("navigate")
				get_tree().set_input_as_handled()
				return
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == BUTTON_WHEEL_UP:
			flick_active_weapon(-1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == BUTTON_WHEEL_DOWN:
			flick_active_weapon(1)
			get_tree().set_input_as_handled()
			return

	if event is InputEventKey and event.pressed and not event.echo:
		if event.scancode == KEY_1:
			select_active_slot(0)
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_2:
			select_active_slot(1)
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_3:
			select_active_slot(2)
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_LEFT:
			flick_active_weapon(-1)
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_RIGHT:
			flick_active_weapon(1)
			get_tree().set_input_as_handled()
			return

	if handle_controller_action(event) or handle_console_lean(event):
		return

	if aim_toggle and event.is_action_pressed("aim"):
		aim_toggled = not aim_toggled
		get_tree().set_input_as_handled()

	if event is InputEventMouseMotion and (Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED or not preload("res://scripts/mouse_helper.gd").is_capture_allowed()):
		apply_look_delta(event.relative)
	if event.is_action_pressed("next_weapon"):
		flick_active_weapon(1)
	if event.is_action_pressed("use"):
		var game = get_parent()
		if can_use_objective():
			get_tree().set_input_as_handled()
			return
		# D-pad Up is also scope zoom: do not swap guns through the scope.
		if event is InputEventJoypadButton and is_scoped_aiming(): return
		if game.has_method("try_pickup_weapon") and game.try_pickup_weapon():
			get_tree().set_input_as_handled()
			return
	if event.is_action_pressed("equip_grenade"):
		toggle_grenades()
	if event.is_action_pressed("crouch_toggle"):
		crouch_latched = not crouch_latched
	if event.is_action_pressed("previous_weapon"):
		flick_active_weapon(-1)
	if preload("res://scripts/developer_tools.gd").enabled() and event.is_action_pressed("third_person"):
		if preload("res://scripts/developer_tools.gd").enabled():
			set_third_person(not third_person)
	if preload("res://scripts/developer_tools.gd").enabled() and event.is_action_pressed("next_animation"):
		preview_animation(1)
	if preload("res://scripts/developer_tools.gd").enabled() and event.is_action_pressed("previous_animation"):
		preview_animation(-1)
	if is_instance_valid(weapon_model):
		if event.is_action_pressed("reload_weapon") and weapon_model.has_method("reload"):
			reload_current()
		if event.is_action_pressed("melee"):
			perform_melee()
		if event.is_action_pressed("inspect_weapon") and weapon_model.has_method("fidget"):
			weapon_model.fidget()

func rumble(weak, strong, seconds):
	if vibration_enabled and not automated: preload("res://scripts/rumble.gd").play(get_parent(), weak, strong, seconds)

# Whatever hurt, here or by the host's word, is felt.
func _feel_damage():
	if health < rumble_health: rumble(0.3, clamp((rumble_health - health) / 50.0, 0.35, 1.0), 0.25)
	rumble_health = health

func perform_melee():
	if is_dead or health<=0 or menu_open or typing_input_active() or melee_cooldown>0.0: return false
	if not is_instance_valid(weapon_model) or not weapon_model.has_method("melee") or not weapon_model.can_fire(): return false
	melee_cooldown=0.65
	rumble(0.5, 0.5, 0.15)
	weapon_model.melee()
	body_actor.play_state("melee")
	if is_instance_valid(get_parent().audio_manager): get_parent().audio_manager.play_melee(global_transform.origin,true)
	if is_instance_valid(network_session) and network_session.active:
		network_session.request_melee()
	else:
		get_parent().resolve_local_melee(self, camera.global_transform)
	return true

func can_use_something():
	if can_use_objective(): return true
	var game = get_parent()
	return not is_scoped_aiming() and game.has_method("get_nearby_weapon_pickup") and game.get_nearby_weapon_pickup() != null

func can_use_objective():
	var game = get_parent()
	var mode = game.game_mode_manager.current_mode
	var peer = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	return is_instance_valid(mode) and mode.has_method("can_interact") and mode.can_interact(self,peer)

func _physics_process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_physics_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_physics_process(delta)
	_runtime_profiler.add_time("script.player.physics", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_physics_process(delta):
	var chat_typing=typing_input_active()
	var typing=chat_typing or menu_open
	if typing: clear_typing_gameplay_input()
	menu_press_active = menu_press_held
	if menu_press_held and not menu_open and not Input.is_action_pressed("jump"+keys) and not Input.is_action_pressed("fire"+keys): menu_press_held = false
	if automated or health<=0: return
	# Network menus suppress controls while physics/stamina keep advancing.
	if menu_open and not (chat_typing and get_parent().hud.chat_active) and not (is_instance_valid(network_session) and network_session.active): return
	update_weapon_switch()
	var was_grounded = is_on_floor()
	previous_position = current_position
	if not typing: update_stance()
	var stick = Vector2(stick_axis(Input.get_joy_axis(pad,0)),stick_axis(Input.get_joy_axis(pad,1)))
	var movement = Vector2(Input.get_action_strength("move_right"+keys) - Input.get_action_strength("move_left"+keys), Input.get_action_strength("move_back"+keys) - Input.get_action_strength("move_forward"+keys)) + stick
	if typing or mounted != null: movement=Vector2.ZERO
	if movement.length() > 1.0:
		movement = movement.normalized()
	var direction = global_transform.basis.x * movement.x + global_transform.basis.z * movement.y
	var is_moving = movement.length() > 0.1
	if stamina <= 0.0:
		stamina_exhausted = true
	elif stamina >= 20.0 or not Input.is_action_pressed("sprint"+keys):
		stamina_exhausted = false

	var stick_y = Input.get_joy_axis(pad, 1)
	var stick_fwd = stick_y < -0.65
	if stick_fwd and not _last_stick_forward:
		if _stick_tap_timer > 0.0 and _stick_tap_timer < 0.35:
			stick_double_tap_sprint = true
		_stick_tap_timer = 0.35
	_last_stick_forward = stick_fwd
	if _stick_tap_timer > 0.0:
		_stick_tap_timer -= delta
	if not stick_fwd or not is_moving or stamina_exhausted or crouched or aim_held:
		stick_double_tap_sprint = false
	if movement.y>=-0.1 or not is_moving or stamina_exhausted or crouched or aim_held:
		controller_sprint_latched=false
	var sprint_held=Input.is_action_pressed("sprint"+keys) and not controller_sprint_button_down
	var sprint_requested = (sprint_held or stick_double_tap_sprint or controller_sprint_latched) and movement.y < -0.1 and not crouched and not stamina_exhausted and not aim_held
	if sprint_requested:
		latched_lean = 0.0
		lean_from_stick=false
		lean_aim_seen=false
		lean_amount = 0.0
		aim_toggled = false
		aim_held = false
	if sprint_requested and stamina > 0.0:
		is_sprinting = true
		stamina = max(0.0, stamina - STAMINA_DRAIN_RATE * delta)
		stamina_cooldown = 1.0
	else:
		is_sprinting = false
		_recover_stamina(delta)

	body_actor.moving = is_moving
	body_actor.sprinting = is_sprinting
	if is_instance_valid(weapon_model) and weapon_model.has_method("set_aiming"):
		var aim_value = aim_held
		var aim_changed = weapon_model.aiming != aim_value
		weapon_model.set_aiming(aim_value)
		if aim_changed and is_instance_valid(network_session) and network_session.active:
			network_session.request_remote_action("aim", aim_value)
		weapon_model.set_moving(is_moving, is_sprinting)
		weapon_model.crouched = crouched
	var speed = RUN_SPEED if is_sprinting else WALK_SPEED
	if aim_held:
		speed *= 0.65
	if crouched:
		speed *= .55
	velocity.x = direction.x * speed
	velocity.z = direction.z * speed
	velocity.y -= 24.0 * delta
	if is_on_floor():
		velocity.y = -0.3
		if not typing and not menu_press_active and Input.is_action_just_pressed("jump"+keys) and mounted == null and not (Input.is_action_pressed("use"+keys) and can_use_objective()):
			velocity.y = 7.0
			body_actor.play_state("jump")
	var prev_vertical_velocity = velocity.y
	move_grounded(delta)
	current_position = translation
	if not was_grounded and is_on_floor():
		if prev_vertical_velocity < -12.0:
			var fall_damage = int((abs(prev_vertical_velocity) - 12.0) * 8.0)
			if fall_damage > 0:
				take_hit(int(round(fall_damage * 0.67)), null, "fall")
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			var landing_surface = game.recovered_map.metadata.get("footstep_surface", "concrete") if game.map_active else "concrete"
			game.audio_manager.play_landing(landing_surface, global_transform.origin, true, prev_vertical_velocity < -12.0)
	if is_on_floor() and is_moving:
		footstep_distance += Vector2(translation.x - previous_position.x, translation.z - previous_position.z).length()
		var step_length = 0.50 if crouched else 0.92 if is_sprinting else 0.68
		if footstep_distance >= step_length:
			footstep_distance = fmod(footstep_distance, step_length)
			var game = get_parent()
			if is_instance_valid(game) and is_instance_valid(game.audio_manager):
				var surface = game.recovered_map.metadata.get("footstep_surface", "concrete") if game.map_active else "concrete"
				game.audio_manager.play_footstep(surface, global_transform.origin, true, is_sprinting, crouched)
	else:
		footstep_distance = 0.0
	update_weapon_guard()
	if mounted != null: _hold_gun()
	if is_dead or health <= 0: return
	var map_hazard = get_parent().map_active and get_parent().recovered_map.is_fatal_position(global_transform.origin)
	if map_hazard or translation.y < (get_parent().recovered_map.void_height() if get_parent().map_active else max(-15.0, spawn_position.y - 20.0)):
		if health > 0:
			invulnerable_timer = 0.0
			take_hit(9999, null, "hazard")
	if is_dead or health <= 0: return
	melee_cooldown=max(0.0,melee_cooldown-delta)
	if not Input.is_action_pressed("fire"+keys): dryfire_latched=false
	var is_auto = is_automatic_weapon()
	var carry_fire_phase = Engine.iterations_per_second < 60 and is_auto and Input.is_action_pressed("fire"+keys) and not Input.is_action_just_pressed("fire"+keys)
	fire_cooldown = max(-delta if carry_fire_phase else 0.0, fire_cooldown - delta)
	var is_grenade = weapons[current_weapon].id.begins_with("grenade")
	if not typing and is_grenade and ammunition[weapons[current_weapon].id].loaded > 0:
		update_grenade_input()
	else: grenade_prime_pending=false
	var fire_pressed = Input.is_action_just_released("fire"+keys) if is_grenade else (Input.is_action_pressed("fire"+keys) if is_auto else Input.is_action_just_pressed("fire"+keys))
	if menu_press_active: fire_pressed = false
	var can_capture_fire = (touch_active or Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED or not Input.get_connected_joypads().empty() or not preload("res://scripts/mouse_helper.gd").is_capture_allowed())
	if not typing and fire_pressed and can_capture_fire and (is_grenade or fire_cooldown <= 0.0):
		var overdue = -fire_cooldown if carry_fire_phase else 0.0
		var ammo_before = ammunition[weapons[current_weapon].id].loaded
		fire()
		if Engine.iterations_per_second < 60 and is_auto and ammunition[weapons[current_weapon].id].loaded < ammo_before:
			# Preserve normal 60Hz cadence at every lower simulation tier.
			var normal_interval = ceil(fire_cooldown * 60.0 - 0.00001) / 60.0
			fire_cooldown = max(0.0, normal_interval - overdue)
		grenade_primed_pose = false
	# Procedural weapon tuck/push-back near walls disabled per user request to match original game presentation.
	# Original MOH Heroes did not have procedural push-back; viewmodel depth scaling prevents geometry clipping.
	var tuck_target = 0.0
	# var forward = -camera.global_transform.basis.z
	# var tuck_hit = get_world().direct_space_state.intersect_ray(camera.global_transform.origin, camera.global_transform.origin + forward * 0.72, [self], 1)
	# if tuck_hit:
	# 	var dist = camera.global_transform.origin.distance_to(tuck_hit.position)
	# 	if dist < 0.70:
	# 		tuck_target = clamp((0.70 - dist) / 0.70, 0.0, 1.0)
	wall_tuck = lerp(wall_tuck, tuck_target, min(delta * 14.0, 1.0))
	recoil = lerp(recoil, 0.0, min(delta * 10.0, 1.0))
	movement_time += delta * movement.length() * 9.0
	var pivot = weapon_pivot.transform
	if weapons[current_weapon].has("arms_animations"):
		pivot = Transform(Basis(Vector3(-wall_tuck * 0.25 + recoil * 0.03, 0, 0)), Vector3(0, -wall_tuck * 0.12, wall_tuck * 0.25 + recoil * 0.03))
	else:
		pivot = Transform(Basis(Vector3(recoil * 0.04 - wall_tuck * 0.25, weapon_pivot.rotation.y, weapon_pivot.rotation.z)), (Vector3(0.23, -0.24 + sin(movement_time) * 0.007 * movement.length() - wall_tuck * 0.12, -0.55 + recoil * 0.055 + wall_tuck * 0.25)) * 0.35)
	if not pivot.is_equal_approx(weapon_pivot.transform): weapon_pivot.transform = pivot

func try_step(horizontal):
	if horizontal.length_squared() < 0.000001:
		return false
	stair_probe_count+=1
	var obstacle = move_and_collide(horizontal,true,true,true)
	if not obstacle or obstacle.normal.dot(Vector3.UP) >= cos(FLOOR_ANGLE):
		return false
	# A rounded capsule needs enough tread overlap to find its flat landing.
	horizontal = horizontal.normalized()*max(horizontal.length(),0.18)
	var start = global_transform
	var lift = Vector3.UP * step_height
	if test_move(start,lift):
		return false
	var raised = start
	raised.origin += lift
	if test_move(raised,horizontal):
		return false
	# Test the landing with the entire capsule, including head clearance above.
	raised.origin += horizontal
	var landing = PhysicsTestMotionResult.new()
	var found = PhysicsServer.body_test_motion(get_rid(),raised,Vector3.DOWN*(step_height+0.04),true,landing)
	if not found or landing.get_collision_normal().dot(Vector3.UP) < cos(FLOOR_ANGLE):
		return false
	var displacement = lift+horizontal+landing.get_motion()
	if displacement.y <= 0.01 or displacement.y > step_height+0.005:
		return false
	global_transform.origin += displacement
	return true

var step_fail_cooldown = 0.0
var step_fail_origin = Vector3.ZERO
var step_fail_heading = Vector3.ZERO
var move_us_max = 0 # slowest move_grounded since the spike log last read it (microseconds)
var move_stepped_count = 0
func move_grounded(delta):
	var start_us = OS.get_ticks_usec()
	_profile_body_move_grounded(delta)
	var elapsed = OS.get_ticks_usec() - start_us
	if elapsed > move_us_max: move_us_max = elapsed
	if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled:
		_runtime_profiler.add_time("physics.player_movement", elapsed)

func _profile_body_move_grounded(delta):
	var grounded = is_on_floor()
	var horizontal = Vector3(velocity.x,0,velocity.z)
	# Still periodically resweep support, so removing a floor wakes gravity.
	# Movement, jumps, slopes and moving platforms bypass this immediately.
	if allow_rest_sleep and grounded and horizontal.length_squared()<0.000001 and velocity.y<=0 and get_floor_normal().y>0.98 and get_floor_velocity().length_squared()<0.000001:
		rest_movement_elapsed+=delta
		if rest_movement_elapsed<0.1:
			rest_movement_skips+=1
			return
	else: rest_movement_elapsed=0.0
	rest_movement_elapsed=0.0
	# Sliding already reports obstructions. Probe stair clearance only after
	# contact, rather than sweeping the full capsule twice on every flat tick.
	var stepped = false
	if grounded and is_on_wall() and velocity.y <= 0:
		# Pressing into a wall repeats the same failed stair probe (four physics queries against the map's trimesh) every tick.
		# After a failure, skip it until the player has moved or turned: a real step is found by the first probe at a new contact.
		var heading = horizontal.normalized() if horizontal.length_squared() > 0.000001 else Vector3.ZERO
		var same_spot = step_fail_cooldown > 0.0 and global_transform.origin.distance_squared_to(step_fail_origin) < 0.0225 and heading.dot(step_fail_heading) > 0.9
		if same_spot:
			step_fail_cooldown -= delta
		else:
			stepped = try_step(horizontal*delta)
			if stepped:
				step_fail_cooldown = 0.0
			else:
				step_fail_cooldown = 0.3
				step_fail_origin = global_transform.origin
				step_fail_heading = heading
	else:
		step_fail_cooldown = 0.0
	var motion = Vector3(0,velocity.y,0) if stepped else velocity
	var snap = Vector3.DOWN*FLOOR_SNAP if grounded and velocity.y<=0 else Vector3.ZERO
	if grounded and not stepped and velocity.y <= 0 and horizontal.length_squared() > 0.01 and get_floor_normal().y > 0.75:
		var up = SteepStart.way_up(self, horizontal, cos(FLOOR_ANGLE))
		if up != null:
			motion = up
			snap = Vector3.ZERO
	velocity = move_and_slide_with_snap(motion,snap,Vector3.UP,true,4,FLOOR_ANGLE)
	if stepped:
		velocity.x = horizontal.x
		velocity.z = horizontal.z

func update_grenade_cooking(delta):
	if not is_instance_valid(weapon_model) or not weapons[current_weapon].id.begins_with("grenade") or not weapon_model.grenade_state in ["priming", "holding", "throwing"] or weapon_model.grenade_did_release:
		return
	grenade_hold_time += delta
	var prime_length = weapon_model.arms_animation.get_animation("prime").length
	if grenade_hold_time < prime_length + 4.5:
		return
	var ammo = ammunition[weapons[current_weapon].id]
	if ammo.loaded <= 0:
		return
	ammo.loaded -= 1
	if ammo.loaded <= 0:
		flick_active_weapon(1)
	weapon_model.cancel_grenade()
	grenade_hold_time = 0.0
	fire_cooldown = get_fire_cooldown(weapons[current_weapon].id)
	if is_instance_valid(network_session) and network_session.active:
		network_session.request_throw_grenade(global_transform.origin, -camera.global_transform.basis.z, current_weapon, 0.0, 0.0)
	else:
		var game = get_parent()
		var cooked = game.spawn_grenade(game.next_grenade_id, 0, current_weapon, global_transform.origin, Vector3.ZERO)
		cooked.cooked_in_hand = true
		cooked.detonated = true
		game.detonate_local_grenade(cooked)

func update_grenade_input():
	if not menu_press_active and (Input.is_action_just_pressed("fire"+keys) or Input.is_action_just_pressed("aim"+keys)):
		grenade_prime_pending=true
		grenade_underhand=Input.is_action_just_pressed("aim"+keys) and not Input.is_action_pressed("fire"+keys)
	if not grenade_prime_pending: return
	var held=Input.is_action_pressed("aim" if grenade_underhand else "fire")
	if not held:
		grenade_prime_pending=false
		return
	# Recovery/prime clips already limit grenade release cadence. Waiting for
	# the firearm timer before priming adds a second, unnecessary recovery.
	if weapon_model.grenade_state!="idle" or not weapon_model.can_fire(): return
	grenade_prime_pending=false
	grenade_hold_time=0.0
	grenade_throw_charge=0.0
	weapon_model.begin_grenade_prime()
	if is_instance_valid(get_parent().audio_manager): get_parent().audio_manager.play_grenade_prime(weapons[current_weapon].id)
	if grenade_underhand: fire()

func _on_grenade_released(position, source_model, weapon_index):
	if health <= 0 or source_model != weapon_model or weapon_index != current_weapon:
		return
	var id = weapons[weapon_index].id
	var ammo = ammunition[id]
	if ammo.loaded <= 0:
		return
	ammo.loaded -= 1
	if ammo.loaded <= 0:
		flick_active_weapon(1)
	fire_cooldown = get_fire_cooldown(id)
	var speed = preload("res://scripts/grenade_throw.gd").speed(grenade_throw_charge)
	var prime_length = source_model.arms_animation.get_animation("prime").length
	grenade_pending_fuse = max(0.01, 4.5 - max(0.0, grenade_hold_time - prime_length))
	grenade_hold_time = 0.0
	var direction = -camera.global_transform.basis.z.normalized()
	# Keep release close to the animated hand; prevent starting inside a wall.
	var hit = get_world().direct_space_state.intersect_ray(camera.global_transform.origin, position, [self], 2)
	if hit:
		position = hit.position + hit.normal * 0.12
	if is_instance_valid(network_session) and network_session.active:
		network_session.request_throw_grenade(position, direction, weapon_index, speed, grenade_pending_fuse)
	else:
		var thrown = get_parent().spawn_grenade(get_parent().next_grenade_id, 0, weapon_index, position, preload("res://scripts/grenade_throw.gd").velocity(direction,speed))
		thrown.add_collision_exception_with(self)
		thrown.fuse = grenade_pending_fuse
	body_actor.play_state("fire")
	emit_signal("shot_fired", false)

func fire():
	if is_dead or health <= 0: return false
	if typing_input_active(): return false
	var game = get_parent()
	var ammo = ammunition[weapons[current_weapon].id]
	if pending_reload and reload_state == RELOAD_MAGAZINE and reload_weapon_id == weapons[current_weapon].id:
		if ammo.loaded > 0:
			cancel_reload()
		else:
			return false
	# Original viewmodel clips; raycast damage/ammunition remain prototype logic.
	if pending_reload and weapons[current_weapon].id == "rifle_shotgun_gun_geo" and weapon_model.has_method("interrupt_shotgun_reload"):
		if ammo.loaded > 0:
			cancel_reload()
		else:
			return false
	if is_instance_valid(weapon_model) and weapon_model.has_method("can_fire") and not weapon_model.can_fire():
		if not (weapons[current_weapon].id.begins_with("grenade") and weapon_model.grenade_state in ["priming", "holding"]):
			return false
	if ammo.loaded <= 0:
		if weapons[current_weapon].id.begins_with("grenade"):
			flick_active_weapon(1)
			return false
		if ammo.reserve > 0:
			reload_current()
		else:
			if not dryfire_latched and is_instance_valid(game) and is_instance_valid(game.audio_manager):
				dryfire_latched=true
				game.audio_manager.play_dryfire(weapons[current_weapon].id)
			if is_instance_valid(game.hud):
				game.hud.show_out_of_ammo()
		return false
	var id = weapons[current_weapon].id
	if id.begins_with("grenade"):
		if not weapon_model.grenade_state in ["priming","holding"]:
			return false
		var prime_length = weapon_model.arms_animation.get_animation("prime").length
		grenade_pending_fuse = max(0.0, 4.5 - max(0.0, grenade_hold_time - prime_length))
		grenade_throw_charge=0.0 if grenade_underhand else preload("res://scripts/grenade_throw.gd").charge(grenade_hold_time)
		weapon_model.request_grenade_throw(grenade_underhand)
		return true
	# Freeze the firing transform before camera recoil changes pitch/yaw.
	var shot_transform = camera.global_transform
	ammo.loaded -= 1
	if mounted != null: ammo.loaded = 999
	if "shotgun" in id or "rocket" in id or "bazooka" in id or "panzer" in id: rumble(0.6, 0.8, 0.2)
	else: rumble(0.45, 0.15, 0.09)
	fire_cooldown = get_fire_cooldown(id)
	recoil = 1.0
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_weapon_fire(id, camera.global_transform.origin, true, aim_held, is_automatic_weapon(), "local")
	# Camera recoil kickback
	var base_kick = float(get_weapon_stat(id, "recoil_kick", 0.024))
	var kick = base_kick
	if is_scoped_aiming():
		# Dampen sniper recoil while scoped so high magnification doesn't violently throw the view
		var zoom_factor = clamp(scope_magnification / 4.0, 1.0, 3.0)
		kick = (base_kick * 0.20) / zoom_factor
	elif aim_held:
		kick = base_kick * 0.6
	pitch = clamp(pitch + kick, -1.25, 1.25)
	rotate_y(rand_range(-kick * 0.15, kick * 0.15))
	camera.rotation.x = pitch
	if is_instance_valid(weapon_model) and weapon_model.has_method("fire"):
		weapon_model.fire()
		if id=="rifle_m1_gun_geo" and ammo.loaded==0: weapon_model.eject_empty_clip()
	if id in ["misc_M1bazooka_gun_geo","misc_panzerschrek_gun_geo","rifle_m1_gun_geo"] and ammo.loaded == 0 and ammo.reserve > 0:
		launcher_auto_reload = current_weapon
	if is_instance_valid(body_actor):
		body_actor.play_state("fire")
	var start = shot_transform.origin
	var spread = 0.0 if automated or id == "rifle_shotgun_gun_geo" else get_weapon_spread()
	var angle = randf() * TAU
	var radius = randf() * spread
	var offset_x = cos(angle) * radius
	var offset_y = sin(angle) * radius
	var dir = (-shot_transform.basis.z + shot_transform.basis.x * offset_x + shot_transform.basis.y * offset_y).normalized()
	if is_instance_valid(network_session) and network_session.active:
		network_session.request_fire(start, dir, current_weapon)
		emit_signal("shot_fired", false)
		return true
	var campaign = get_parent().game_mode_manager.current_mode if get_parent().game_mode_manager.current_mode_id == "campaign" else null
	if campaign != null: campaign.note_shot(1)
	var count = int(get_weapon_stat(id, "pellets", 1))
	var pellet_spread = get_weapon_spread() if count > 1 else 0.0
	var any_hit = false
	for ray in preload("res://scripts/weapon_ballistics.gd").pellet_directions(dir, count, pellet_spread, randi()):
		any_hit = _fire_offline_ray(start, ray, id) or any_hit
	if any_hit and campaign != null: campaign.note_hit(1)
	emit_signal("shot_fired", any_hit)
	return any_hit

func _update_launcher_auto_reload():
	if launcher_auto_reload < 0: return
	if health <= 0 or is_dead or current_weapon != launcher_auto_reload or switch_target >= 0:
		launcher_auto_reload = -1
		return
	if menu_open or automated: return
	var ammo = ammunition.get(weapons[current_weapon].id,{})
	if pending_reload or ammo.empty() or ammo.loaded > 0 or ammo.reserve <= 0:
		launcher_auto_reload = -1
		return
	if not is_instance_valid(weapon_model): return
	if weapon_model.firing_timer > 0 or not weapon_model.can_fire(): return
	var animation = weapon_model.arms_animation
	if animation.is_playing() and animation.current_animation in [weapon_model.action_clip(animation,"fire"),weapon_model.action_clip(animation,"aim_fire")]: return
	launcher_auto_reload = -1
	reload_current()

func _fire_offline_ray(start, dir, id):
	var game = get_parent()
	var max_range = preload("res://scripts/weapon_ballistics.gd").reach(id)
	var end = start + dir * max_range
	# Mask: Layer 2 = visual scenery, Layer 3 = characters & targets (mask 4).
	# This traces against the visible mesh and characters, allowing bullets to pass through invisible collision blockers.
	# If map lacks Layer 2 visual scenery collision, fall back to Layer 1.
	var bullet_mask = 4
	if is_instance_valid(game) and is_instance_valid(game.recovered_map) and game.recovered_map.has_method("has_scenery_collision") and game.recovered_map.has_scenery_collision():
		bullet_mask |= 2
	else:
		bullet_mask |= 1
	var result = get_world().direct_space_state.intersect_ray(start, end, [self], bullet_mask)
	var hit = false
	var hit_pos = end
	var hit_normal = Vector3.UP
	var hit_flesh = false
	var hit_surface = "concrete"
	var headshot = false
	var headshot_kill = false
	if result:
		hit_pos = result.position
		hit_normal = result.normal
		var collider = result.collider
		hit_surface = preload("res://scripts/impact_surface.gd").from_hit(result)
		var dmg = game.weapon_hit_damage(id,start.distance_to(hit_pos))
		if preload("res://scripts/weapon_ballistics.gd").explosive(id):
			hit = game.apply_local_rocket_blast(hit_pos + hit_normal * 0.08, float(weapon_balance.get(id, {}).get("damage", 200)), self, collider, float(weapon_balance.get(id, {}).get("blast", game.ROCKET_BLAST_RADIUS)))
		elif collider.has_method("take_hit"):
			var head_region = preload("res://scripts/hit_region.gd").is_headshot(collider, hit_pos)
			if collider is KinematicBody: dmg = game.weapon_hit_damage(id, start.distance_to(hit_pos), -1.0, preload("res://scripts/hit_region.gd").damage_scale(collider, hit_pos))
			hit = collider.take_hit(dmg, self)
			if collider is KinematicBody:
				hit_flesh = true
				headshot = hit and head_region
				headshot_kill = headshot and collider.get("health") != null and int(collider.get("health")) <= 0
				if headshot_kill and game.game_mode_manager.current_mode_id == "campaign": game.game_mode_manager.current_mode.note_headshot(1)
				var target_name = collider.get("bot_name") if "bot_name" in collider else collider.name
				var rem_hp = collider.get("health") if "health" in collider else 0
				var hit_type = "HEADSHOT" if headshot else "HIT"
				var msg = "[%s] %s  (-%d HP)  [HP: %d]" % [hit_type, target_name, dmg, rem_hp]
				var col = Color(1.0, 0.28, 0.28) if headshot else Color(1.0, 0.90, 0.20)
				if is_instance_valid(game) and is_instance_valid(game.hud):
					if hit and game.hud.has_method("show_hitmarker"):
						game.hud.show_hitmarker(collider.get("health") != null and int(collider.health) <= 0)
					if hit and bool(game.get("hit_debug_enabled")) and game.hud.has_method("show_shot_feedback"):
						game.hud.show_shot_feedback(msg, col)
			if hit and is_instance_valid(game) and collider == game.practice_bot and collider.is_dead:
				if is_instance_valid(game.hud):
					game.hud.add_kill_feed("You", "Practice Dummy", headshot)
				var drop_index = 0
				for weapon_index in range(game.weapons.size()):
					if game.weapons[weapon_index].id == "rifle_karabiner_gun_geo":
						drop_index = weapon_index
						break
				game.spawn_weapon_pickup(game.next_pickup_id, drop_index, collider.global_transform.origin)
				game.next_pickup_id += 1
		else:
			if collider is KinematicBody:
				hit_flesh = true
			var col_name = collider.name if is_instance_valid(collider) else "World"
			var dist = start.distance_to(hit_pos)
			var msg = "[HIT] %s (%.1fm)" % [col_name, dist]
			if is_instance_valid(game) and bool(game.get("hit_debug_enabled")) and is_instance_valid(game.hud) and game.hud.has_method("show_shot_feedback"):
				game.hud.show_shot_feedback(msg, Color(0.75, 0.85, 0.95, 0.85))
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.play_bullet_impact("flesh" if hit_flesh else hit_surface, hit_pos)
	else:
		if is_instance_valid(game) and bool(game.get("hit_debug_enabled")) and is_instance_valid(game.hud) and game.hud.has_method("show_shot_feedback"):
			game.hud.show_shot_feedback("[MISS] No target hit", Color(0.65, 0.65, 0.65, 0.7))
	var tracer_mgr = game.get_node_or_null("TracerManager") if is_instance_valid(game) else null
	if is_instance_valid(tracer_mgr):
		var muzzle = camera.global_transform.origin - camera.global_transform.basis.z * 0.22 + camera.global_transform.basis.x * 0.06 - camera.global_transform.basis.y * 0.05
		if not third_person and is_instance_valid(weapon_model) and weapon_model.has_method("get_muzzle_position"):
			var custom_muzzle = weapon_model.get_muzzle_position()
			if custom_muzzle != Vector3.ZERO:
				muzzle = custom_muzzle
		elif third_person and is_instance_valid(body_actor) and body_actor.has_method("get_muzzle_position"):
			var custom_muzzle = body_actor.get_muzzle_position()
			if custom_muzzle != Vector3.ZERO:
				muzzle = custom_muzzle
		var effect_weapon = weapons[current_weapon].id
		tracer_mgr.add_tracer(muzzle, hit_pos, effect_weapon)
		if result:
			if preload("res://scripts/weapon_ballistics.gd").explosive(effect_weapon):
				tracer_mgr.add_explosion(hit_pos + hit_normal*0.08,true)
			elif hit_flesh:
				tracer_mgr.add_flesh_impact(hit_pos, hit_normal)
			else:
				tracer_mgr.add_impact(hit_pos, hit_normal, hit_surface, dir)
	if headshot_kill and is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.show_headshot()
	return hit

func _get_or_create_viewmodel(w_idx):
	if w_idx < 0 or w_idx >= weapons.size():
		return null
	if not w_idx in active_loadout: return null
	_prune_viewmodel_cache()
	if cached_viewmodels.has(w_idx) and is_instance_valid(cached_viewmodels[w_idx]):
		return cached_viewmodels[w_idx]
	var vm = spare_viewmodels.get(w_idx, null)
	spare_viewmodels.erase(w_idx)
	if not is_instance_valid(vm): vm = _build_viewmodel(w_idx)
	if vm: cached_viewmodels[w_idx] = vm
	_trim_spare_viewmodels()
	return vm

func _build_viewmodel(w_idx):
	var vm = null
	if weapons[w_idx].has("arms_animations"):
		vm = Spatial.new()
		vm.set_script(WeaponViewModel)
		vm.weapon = weapons[w_idx]
		vm.uniform = uniforms[uniform_index]
	else:
		vm = ModelTools.centered_instance(weapons[w_idx]["path"])
		if vm:
			vm.scale = Vector3.ONE * 0.35
			ModelTools.prepare_materials(vm, true)
	if vm:
		weapon_pivot.add_child(vm)
		if vm.has_signal("grenade_released"):
			vm.connect("grenade_released", self, "_on_grenade_released", [vm, w_idx])
			vm.connect("reload_audio_event", self, "_play_reload_cue")
		vm.visible = false
		if vm.has_method("set_equipped"): vm.set_equipped(false)
	return vm

func _prune_viewmodel_cache():
	for index in cached_viewmodels.keys():
		if index in active_loadout: continue
		var vm = cached_viewmodels[index]
		cached_viewmodels.erase(index)
		if is_instance_valid(vm):
			if vm == weapon_model: weapon_model = null
			if keep_spare_viewmodels and vm.has_method("set_equipped"):
				vm.visible = false
				vm.set_equipped(false)
				spare_viewmodels[index] = vm
				continue
			vm.get_parent().remove_child(vm)
			vm.queue_free()

# After the wanted gun has been taken out, so making room can never throw away the one being picked up.
func _trim_spare_viewmodels():
	while spare_viewmodels.size() > SPARE_VIEWMODEL_LIMIT:
		var oldest = spare_viewmodels.keys()[0]
		if is_instance_valid(spare_viewmodels[oldest]): spare_viewmodels[oldest].queue_free()
		spare_viewmodels.erase(oldest)

func _free_spare_viewmodels():
	for vm in spare_viewmodels.values():
		if is_instance_valid(vm): vm.queue_free()
	spare_viewmodels.clear()

# Loading time only: every gun built here is about a second on the Vita.
func prepare_spare_viewmodels(indices, staged = false):
	if not keep_spare_viewmodels: return
	var wanted = []
	for index in indices:
		if wanted.size() >= SPARE_VIEWMODEL_LIMIT: break
		if index < 0 or index >= weapons.size() or index in active_loadout or index in wanted: continue
		if weapons[index].has("arms_animations"): wanted.append(index)
	# Guns this match does not need make way first.
	for index in spare_viewmodels.keys():
		if index in wanted: continue
		if is_instance_valid(spare_viewmodels[index]): spare_viewmodels[index].queue_free()
		spare_viewmodels.erase(index)
	for index in wanted:
		if spare_viewmodels.has(index) or cached_viewmodels.has(index): continue
		var vm = _build_viewmodel(index)
		if vm: spare_viewmodels[index] = vm
		# The third-person body carries its own copy, otherwise built at the same moment.
		if is_instance_valid(body_actor): body_actor.set_weapon(weapons[index])
		if staged: yield(get_tree(), "idle_frame")
	if is_instance_valid(body_actor): body_actor.set_weapon(weapons[current_weapon])

# Show the not-yet-equipped viewmodels for one drawn frame (under the loading screen) so their shader
# variants compile at load time instead of on the first switch.
func set_viewmodel_warmup(on):
	for vm in cached_viewmodels.values():
		if is_instance_valid(vm) and vm != weapon_model: vm.visible = on

func prewarm_viewmodels(count = 3):
	update_active_loadout()
	if current_weapon >= 0 and current_weapon < weapons.size():
		var id = str(weapons[current_weapon].id)
		var slot = 2 if id.begins_with("grenade") else (1 if id in ["PISTOL_45auto_gun_geo","pistol_p08_gun_geo"] else 0)
		active_loadout[slot] = current_weapon
	_prune_viewmodel_cache()
	var to_warm = [current_weapon]
	for index in active_loadout:
		if not index in to_warm: to_warm.append(index)
	for w_idx in to_warm:
		if cached_viewmodels.size() >= min(3,count): break
		if w_idx in active_loadout: _get_or_create_viewmodel(w_idx)

var _player_flash_active = false
var _player_flash_pass_mat: SpatialMaterial = null

func _get_player_flash_pass_mat() -> SpatialMaterial:
	if _player_flash_pass_mat == null:
		_player_flash_pass_mat = SpatialMaterial.new()
		_player_flash_pass_mat.flags_unshaded = true
		_player_flash_pass_mat.params_blend_mode = SpatialMaterial.BLEND_MODE_ADD
		_player_flash_pass_mat.albedo_color = Color(0.26, 0.26, 0.26, 1.0)
		_player_flash_pass_mat.params_cull_mode = SpatialMaterial.CULL_DISABLED
		_player_flash_pass_mat.render_priority = 2
	return _player_flash_pass_mat

func _update_player_invulnerable_flash():
	var parent = get_parent()
	if is_instance_valid(parent) and ("hardcore" in parent) and parent.hardcore:
		_clear_player_invulnerable_flash()
		return
	if is_instance_valid(body_actor):
		body_actor.invulnerable_flash = true
	var pulse = 0.5 + 0.5 * sin((3.0 - invulnerable_timer) * (PI * 2.0 / 0.9))
	var brightness = pulse * 0.26
	var flash_mat = _get_player_flash_pass_mat()
	flash_mat.albedo_color = Color(brightness, brightness, brightness, 1.0)
	if not _player_flash_active:
		_player_flash_active = true
		_set_viewmodel_flash(true)

func _clear_player_invulnerable_flash():
	if is_instance_valid(body_actor):
		body_actor.invulnerable_flash = false
	if _player_flash_active:
		_player_flash_active = false
		_set_viewmodel_flash(false)

func _set_viewmodel_flash(active: bool):
	var flash_mat = _get_player_flash_pass_mat() if active else null
	if is_instance_valid(weapon_pivot):
		var stack = [weapon_pivot]
		while not stack.empty():
			var n = stack.pop_back()
			# The muzzle flash sprites are not part of the gun: the extra pass drew them as solid glowing rectangles.
			if n.is_in_group("combat_visuals"): continue
			if n is MeshInstance:
				for s in range(n.get_surface_material_count()):
					var mat = n.get_surface_material(s)
					if mat == null:
						mat = n.get_active_material(s)
					if mat is SpatialMaterial:
						mat.next_pass = flash_mat
			for ch in n.get_children():
				stack.append(ch)

func _recover_stamina(delta):
	var available=max(0.0,delta-stamina_cooldown)
	stamina_cooldown=max(0.0,stamina_cooldown-delta)
	stamina=min(MAX_STAMINA,stamina+STAMINA_REGEN_RATE*available)
	if stamina>=20.0: stamina_exhausted=false
