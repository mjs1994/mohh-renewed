extends Spatial
const LoadSlice = preload("res://scripts/load_slice.gd")

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

signal world_fog_changed

const render_thread_guard = preload("res://scripts/render_thread_guard.gd")
const resolution_guard = preload("res://scripts/resolution_guard.gd")
var dedicated_server = OS.get_cmdline_args().has("--dedicated")
var server_controller
var personal_stats

var performance_options



const PlayerScript = preload("res://scripts/player.gd")

const HudScript = preload("res://scripts/hud.gd")

const TargetScript = preload("res://scripts/target.gd")

const ModelTools = preload("res://scripts/model_tools.gd")

const RecoveredMapScript = preload("res://scripts/recovered_map.gd")

const PlayerOptions = preload("res://scripts/player_options.gd")

const LoadingScreenScript = preload("res://scripts/loading_screen.gd")

var loading_screen

var weapons = []

var player

var hud

var gallery = []

var targets = []

var range_root

var recovered_map

var map_active = false

var is_map_loaded = false

var available_maps = ["2_285", "2_286", "2_181", "2_182", "2_183", "2_184", "2_185", "2_281", "2_282", "2_283", "2_381", "2_382", "2_383", "2_384", "2_386"]

var current_map_idx = 0

var display_layout
var main_menu

var lobby_menu

var options_menu

var pause_menu
var touch_controls

var dev_menu
var aim_debug
var hit_debug_enabled = false

var weather
var pickup_manager

var practice_bot

var practice_bot_enabled = false

var freecam

var network_session

var game_mode_manager
var world_view = preload("res://scripts/world_view.gd").new()

var seat_pad = 0 # its controller
var seat = -1 # in split screen: whose game this is
# The first player's things lie where they always do, the others have their own.
func saved(name): return "user://" + ("" if seat < 1 else "player%d_" % (seat + 1)) + name
var audio_manager
var voices # soldier_voices.gd

var bot_manager

var world_environment_node

var field_environment

var map_sun

const MAX_DROPPED_WEAPONS = 20
var dropped_weapon_order = []
var weapon_pickups = {}

var next_pickup_id = 1

var active_grenades = {}

var next_grenade_id = 1


var friendly_fire = false
var hardcore = false
var skirmish_active = false
var normal_friendly_fire = false

var _frame_counter = 0



var open_map_count = 1 # how many of available_maps every mode may use

func discover_maps():

	var list = ["2_285"]

	var dir = Directory.new()

	if dir.open("res://assets/maps") == OK:

		dir.list_dir_begin(true, true)

		var file_name = dir.get_next()

		var found = []

		while file_name != "":

			if dir.current_is_dir() and file_name != "2_285":

				var map_file = "res://assets/maps/" + file_name + "/map.json"

				var f = File.new()

				if f.file_exists(map_file):

					found.append(file_name)

			file_name = dir.get_next()

		dir.list_dir_end()

		found.sort()

		# The Heroes 2 campaign has maps of its own: last in the list, and only the campaign counts them.
		var stories = []
		for map in found:
			if str(map).begins_with("h2_1_"): stories.append(map)
			else: list.append(map)
		open_map_count = list.size()
		list += stories

	available_maps = list



func get_map_label(map_id):

	var path = "res://assets/maps/" + map_id + "/map.json"

	var f = File.new()

	if f.open(path, File.READ) == OK:

		var parsed = JSON.parse(f.get_as_text())

		f.close()

		if parsed.error == OK and parsed.result is Dictionary:

			return parsed.result.get("label", map_id)

	return map_id



func material(color):

	var result = SpatialMaterial.new()

	result.albedo_color = color

	result.roughness = 1.0

	return result



func box(parent, position, size, color, collision = true):

	var root = StaticBody.new() if collision else Spatial.new()

	parent.add_child(root)

	root.translation = position

	var mesh = MeshInstance.new()

	var shape = CubeMesh.new()

	shape.size = size

	mesh.mesh = shape

	mesh.material_override = material(color)

	mesh.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF

	root.add_child(mesh)

	if collision:

		root.collision_layer = 1 | 2 | 4

		var collider = CollisionShape.new()

		var collision_shape = BoxShape.new()

		collision_shape.extents = size * 0.5

		collider.shape = collision_shape

		root.add_child(collider)

	return root



func _notification(what):
	if what == NOTIFICATION_PREDELETE: keep_weapon_models([])

	if what == MainLoop.NOTIFICATION_WM_FOCUS_OUT:

		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)



func _ready():
	render_thread_guard.forget()
	if dedicated_server: VisualServer.render_loop_enabled=false
	else: personal_stats=preload("res://scripts/personal_stats.gd").new(saved("personal_stats.json"))
	_runtime_profiler.game = self
	var profiler_ready_us = OS.get_ticks_usec()
	_runtime_profiler.event("main_ready_begin", {})

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").log_event("MAIN", "main.gd _ready() begin")

	loading_screen = LoadingScreenScript.new()

	add_child(loading_screen)

	configure_input()

	discover_maps()

	# Benchmark-only builds ship this marker and skip the menus entirely.
	if File.new().file_exists("res://assets/benchmark/vita_sweep.json"):
		call_deferred("_start_vita_sweep")

	var file = File.new()

	if file.open("res://assets/weapons/catalog.json", File.READ) != OK:

		push_error("Missing weapon catalog")

		return

	var parsed = JSON.parse(file.get_as_text())

	file.close()

	if parsed.error != OK:

		push_error("Invalid weapon catalog")

		return

	weapons = parsed.result

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").log_event("MAIN", "Weapons loaded: %d" % weapons.size())

	range_root = Spatial.new()

	range_root.name = "ShootingRange"

	range_root.visible = false

	add_child(range_root)

	build_arena()

	recovered_map = Spatial.new()

	recovered_map.name = "HollandBridge"

	recovered_map.set_script(RecoveredMapScript)


	recovered_map.visible = false

	add_child(recovered_map)

	hud = CanvasLayer.new()

	hud.set_script(HudScript)

	add_child(hud)

	player = KinematicBody.new()

	player.set_script(PlayerScript)
	if seat >= 0:
		player.keys = "@%d" % seat
		player.pad = seat_pad

	player.weapons = weapons

	player.translation = Vector3(6, 1.1, 10)

	player.connect("weapon_changed", self, "on_weapon_changed")

	player.connect("shot_fired", hud, "on_shot")

	add_child(player)

	player.network_session = null

	hud.player = player

	player.visible = false

	if is_instance_valid(player.camera):

		player.camera.current = false

	weather = Spatial.new()

	weather.set_script(preload("res://scripts/bridge_weather.gd"))

	weather.player = player

	weather.visible = false

	add_child(weather)

	practice_bot = preload("res://scripts/practice_bot.gd").new()

	practice_bot.translation = Vector3(-20, 4.25, -16)

	practice_bot.visible = false

	practice_bot.collision_layer = 0

	practice_bot.collision_mask = 0

	add_child(practice_bot)

	var tracer_mgr = preload("res://scripts/tracer_manager.gd").new()

	add_child(tracer_mgr)

	network_session = Node.new()

	network_session.name = "NetworkSession"

	network_session.set_script(preload("res://scripts/ea_nation_session.gd"))

	network_session.game = self

	add_child(network_session)

	player.network_session = network_session

	game_mode_manager = Node.new()

	game_mode_manager.name = "GameModeManager"

	game_mode_manager.set_script(preload("res://scripts/game_mode_manager.gd"))

	add_child(game_mode_manager)

	game_mode_manager.initialize(self, "dm")
	pickup_manager = preload("res://scripts/pickup_manager.gd").new()
	pickup_manager.game = self
	add_child(pickup_manager)

	voices = preload("res://scripts/soldier_voices.gd").new()
	voices.game = self
	audio_manager = preload("res://scripts/audio_manager.gd").new()

	add_child(audio_manager)
	add_child(voices)

	bot_manager = Node.new()

	bot_manager.set_script(preload("res://scripts/bot_manager.gd"))

	add_child(bot_manager)

	bot_manager.initialize(self)

	if preload("res://scripts/developer_tools.gd").enabled():

		var FreecamScript = preload("res://scripts/freecam.gd")

		freecam = FreecamScript.new()

		freecam.game = self

		freecam.player = player

		freecam.hud = hud

		add_child(freecam)

	hud.set_weapon(0, weapons)

	hud.get_child(0).visible = false

	map_active = false

	is_map_loaded = false

	var options_layer = CanvasLayer.new()

	options_layer.layer = 20

	add_child(options_layer)

	touch_controls = preload("res://scripts/touch_controls.gd").new()

	touch_controls.game = self

	add_child(touch_controls)

	options_menu = Control.new()

	options_menu.set_script(PlayerOptions)

	options_menu.game = self

	options_menu.uniforms = player.uniforms

	options_menu.weapons = weapons

	options_layer.add_child(options_menu)

	pause_menu = Control.new()

	pause_menu.set_script(preload("res://scripts/pause_menu.gd"))

	pause_menu.game = self

	options_layer.add_child(pause_menu)

	main_menu = Control.new()

	main_menu.set_script(preload("res://scripts/main_menu.gd"))

	main_menu.game = self

	options_layer.add_child(main_menu)

	lobby_menu = Control.new()

	lobby_menu.set_script(preload("res://scripts/lobby_menu.gd"))

	lobby_menu.game = self

	options_layer.add_child(lobby_menu)

	if preload("res://scripts/developer_tools.gd").enabled():
		dev_menu = Control.new()

		dev_menu.set_script(preload("res://scripts/dev_menu.gd"))

		dev_menu.game = self

		options_layer.add_child(dev_menu)
		aim_debug = preload("res://scripts/aim_debug.gd").new()
		aim_debug.game = self
		options_layer.add_child(aim_debug)

	add_child(world_view)
	# The Vita may sleep as usual, except while loading and during films.
	if OS.get_name() in ["Vita", "PSVita"]: OS.keep_screen_on = false
	performance_options = preload("res://scripts/performance_options.gd").new()
	performance_options.game = self
	add_child(performance_options)

	if not dedicated_server and seat < 0 and not OS.get_name() in ["Vita","PSVita","Switch"]:
		var device = get_node_or_null("/root/InputDevice")
		if device == null:
			device = preload("res://scripts/input_device.gd").new()
			device.name = "InputDevice"
			get_tree().root.call_deferred("add_child", device)
		device.game = self
	display_layout = preload("res://scripts/display_layout.gd").new()
	display_layout.game = self
	display_layout.menu_layer = options_layer
	add_child(display_layout)

	loading_screen.hide_loading()

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").log_event("MAIN", "Opening main menu...")

	if dedicated_server:
		server_controller=preload("res://scripts/dedicated_server.gd").new()
		server_controller.game=self
		add_child(server_controller)
		server_controller.call_deferred("start")
	else: main_menu.open_menu()

	var diagnostics = {"build":"2026-10-31-debug-telemetry","platform":OS.get_name(),"engine":Engine.get_version_info().string,"weapons":weapons.size(),"uniforms":player.uniforms.size(),"arm_joints":player.weapon_model.arms_skeleton.get_bone_count(),"joypads":Input.get_connected_joypads()}

	diagnostics["network"]={"enet":ClassDB.class_exists("NetworkedMultiplayerENet"),"tcp":ClassDB.class_exists("StreamPeerTCP"),"udp":ClassDB.class_exists("PacketPeerUDP"),"custom_peer":ClassDB.class_exists("NetworkedMultiplayerCustom"),"client_only":preload("res://scripts/console_policy.gd").client_only()}
	var diagnostics_file = File.new()

	if diagnostics_file.open("user://runtime_diagnostics.json",File.WRITE)==OK:

		diagnostics_file.store_string(JSON.print(diagnostics,"  "))

		diagnostics_file.close()

	_runtime_profiler.event("main_ready_end", {"wall_ms": (OS.get_ticks_usec() - profiler_ready_us) / 1000.0})
	print("HEROES_READY weapons=%d targets=%d renderer=GLES2" % [weapons.size(), targets.size()])

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").log_event("MAIN", "main.gd _ready() completed successfully")



func return_to_main_menu():
	options_menu.deployment=false
	player.deployment_pending=false
	skirmish_active = false
	if is_instance_valid(game_mode_manager.results): game_mode_manager.results.reset()
	pause_menu.close_menu()
	options_menu.visible = false
	options_menu.started = false
	if network_session.active:
		network_session.leave_session()
	bot_manager.clear_bots()
	for id in weapon_pickups.keys():
		remove_weapon_pickup(id)
	for grenade in active_grenades.values():
		if is_instance_valid(grenade):
			grenade.queue_free()
	active_grenades.clear()
	dropped_weapon_order.clear()
	network_session.scores.clear()
	game_mode_manager.current_mode.cleanup_round_entities()
	game_mode_manager.current_mode.state = game_mode_manager.current_mode.MatchState.WARMUP
	player.apply_server_respawn()
	pickup_manager.clear()
	pickup_manager.map_id = ""
	hud.reset_match_ui()
	main_menu.open_menu()

func set_match_rules(hardcore_enabled, normal_ff = false):
	hardcore = bool(hardcore_enabled)
	normal_friendly_fire = bool(normal_ff)
	friendly_fire = hardcore or normal_friendly_fire
	if hardcore and is_instance_valid(player):
		player.invulnerable_timer = 0.0
	if is_instance_valid(game_mode_manager) and is_instance_valid(game_mode_manager.current_mode):
		game_mode_manager.current_mode.friendly_fire = friendly_fire
	if is_instance_valid(hud) and is_instance_valid(hud.radar_frame):
		hud.radar_frame.visible = not hardcore
		hud.marks.update()

# Weapon data is in the original game's units, where a soldier has 200 health; ours has 100.
const ORIGINAL_DAMAGE_SCALE = 0.5
func scale_combat_damage(amount):
	return int(floor(float(amount) * ORIGINAL_DAMAGE_SCALE * (2.0 if hardcore else 1.0) + 0.5))

func weapon_hit_damage(weapon_id, distance, raw_damage = -1.0, region = 1.0):
	var balance = player.weapon_balance.get(str(weapon_id),{})
	return scale_combat_damage(preload("res://scripts/weapon_ballistics.gd").damage_at_distance(balance,distance,raw_damage) * region)

# A menu outside of any match is open.
func in_frontend():
	if is_instance_valid(lobby_menu) and lobby_menu.visible: return true
	if not is_instance_valid(main_menu): return false
	for menu in [main_menu, main_menu.skirmish_setup, main_menu.campaign_setup]: if is_instance_valid(menu) and menu.visible: return true
	return false

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.main.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if dedicated_server: return
	var frontend = in_frontend() or (is_instance_valid(options_menu) and options_menu.visible and not options_menu.started)
	var loading_active = is_instance_valid(loading_screen) and loading_screen.is_active
	var world_hidden = ((frontend or loading_active) and not has_node("TracerManager/EffectsWarmup")) or hold_3d_disabled
	if is_instance_valid(game_mode_manager) and is_instance_valid(game_mode_manager.results): world_hidden = world_hidden or game_mode_manager.results.covers_world()
	get_viewport().disable_3d = world_view.refresh(not world_hidden) or world_hidden
	if is_instance_valid(audio_manager):
		audio_manager.ui_muted = loading_active
		audio_manager.set_frontend_active(frontend and not loading_active, main_menu.style() if is_instance_valid(main_menu) else 0)
	if get_tree().paused:
		return

	_frame_counter += 1

	if _frame_counter <= 30 and not OS.get_name() in ["Vita", "PSVita", "Switch"]:

		if has_node("/root/DebugLogger"):

			get_node("/root/DebugLogger").log_event("FRAME", "Frame %d delta=%.4f fps=%d main_menu_vis=%s" % [

				_frame_counter, delta, Engine.get_frames_per_second(),

				str(main_menu.visible) if is_instance_valid(main_menu) else "null"

			])

	elif _frame_counter % 180 == 0 and not OS.get_name() in ["Vita", "PSVita", "Switch"]:

		if has_node("/root/DebugLogger"):

			get_node("/root/DebugLogger").log_event("HEARTBEAT", "Frame %d fps=%d mem=%d joypads=%s" % [

				_frame_counter, Engine.get_frames_per_second(),

				OS.get_static_memory_usage(), str(Input.get_connected_joypads())

			])



# Dropped-weapon models are loaded with load(path) every time a bot dies; a scene nothing else references is read from the pack again
# (100-300 ms on the Vita). Holding a reference from loading keeps the next load() instant.
var weapon_scene_cache = {}
func hold_weapon_scene(path):
	path = str(path)
	if path.empty() or weapon_scene_cache.has(path): return
	var scene = load(path)
	if scene is PackedScene: weapon_scene_cache[path] = scene

# Finished third-person gun and grenade models. Building one (instance, materials, bounds) at the moment of a kill or a throw is a
# visible freeze on the Vita; a copy shares the meshes and materials and only creates the nodes.
var weapon_model_masters = {}
func prepare_weapon_model(path):
	path = str(path)
	if path.empty() or is_instance_valid(weapon_model_masters.get(path)): return
	hold_weapon_scene(path)
	var model = ModelTools.centered_instance(path)
	if model: weapon_model_masters[path] = model

func weapon_model_copy(path):
	prepare_weapon_model(path)
	var master = weapon_model_masters.get(str(path))
	return master.duplicate(0) if is_instance_valid(master) else null

func keep_weapon_models(paths):
	for path in weapon_model_masters.keys():
		if path in paths: continue
		if is_instance_valid(weapon_model_masters[path]): weapon_model_masters[path].free()
		weapon_model_masters.erase(path)

func spawn_weapon_pickup(drop_id, weapon_index, position):
	var id_int = int(drop_id)
	if weapon_pickups.has(id_int):
		return weapon_pickups[id_int]
	
	# Enforce max dropped weapon limit: remove oldest pickups when exceeding 20
	dropped_weapon_order.append(id_int)
	while dropped_weapon_order.size() > MAX_DROPPED_WEAPONS:
		var oldest_id = dropped_weapon_order.pop_front()
		if weapon_pickups.has(oldest_id):
			remove_weapon_pickup(oldest_id)

	var pickup = Spatial.new()
	pickup.set_script(preload("res://scripts/weapon_pickup.gd"))
	pickup.game = self
	weapon_pickups[id_int] = pickup
	add_child(pickup)
	pickup.configure(self, id_int, int(weapon_index), position)
	next_pickup_id = max(next_pickup_id, id_int + 1)
	return pickup

func remove_weapon_pickup(drop_id):
	var id_int = int(drop_id)
	dropped_weapon_order.erase(id_int)
	if weapon_pickups.has(id_int):
		if is_instance_valid(weapon_pickups[id_int]):
			weapon_pickups[id_int].queue_free()
		weapon_pickups.erase(id_int)

func get_nearby_weapon_pickup():

	if not is_instance_valid(player):

		return null

	var best = null

	var best_distance = 2.4

	for drop_id in weapon_pickups.keys():

		var pickup = weapon_pickups[drop_id]

		var distance = player.global_transform.origin.distance_to(pickup.global_transform.origin)

		if distance < best_distance:

			best = pickup

			best_distance = distance

	return best



func try_pickup_weapon():

	var pickup = get_nearby_weapon_pickup()

	if not pickup:

		return false

	if network_session.active:

		network_session.request_weapon_pickup(pickup.drop_id)

	else:

		grant_weapon_pickup(pickup.weapon_index, pickup.drop_id)

	return true



func grant_weapon_pickup(weapon_index, drop_id):

	var id = weapons[weapon_index].id

	var capacity = player.magazine_capacity(id)

	var reserve = int(player.get_weapon_stat(id, "reserve_ammo", 120))

	player.ammunition[id] = {"loaded": capacity, "reserve": reserve}

	player.select_weapon(weapon_index)
	if is_instance_valid(player.weapon_model) and player.weapon_model.has_method("play_action"):
		player.weapon_model.play_action("in")

	remove_weapon_pickup(drop_id)



func spawn_grenade(grenade_id, owner_peer_id, weapon_index, position, launch_velocity):

	if active_grenades.has(int(grenade_id)):

		return active_grenades[int(grenade_id)]

	var grenade = RigidBody.new()

	grenade.set_script(preload("res://scripts/grenade_projectile.gd"))

	grenade.game = self

	active_grenades[int(grenade_id)] = grenade

	add_child(grenade)

	grenade.configure(self, grenade_id, owner_peer_id, weapon_index, position, launch_velocity)

	next_grenade_id = max(next_grenade_id, int(grenade_id) + 1)

	return grenade



func remove_grenade(grenade_id):

	if active_grenades.has(int(grenade_id)):

		active_grenades[int(grenade_id)].queue_free()

		active_grenades.erase(int(grenade_id))



func detonate_local_grenade(grenade):
	var origin=grenade.global_transform.origin
	var effects=get_node_or_null("TracerManager")
	if is_instance_valid(effects): effects.add_explosion(origin)
	var source=grenade.source_bot if grenade.bot_owned else (player if int(grenade.owner_peer_id)==0 else null)
	if not is_instance_valid(source) and is_instance_valid(bot_manager):
		for bot in bot_manager.get_active_bots():
			if int(bot.bot_id)==int(grenade.owner_peer_id): source=bot
	var throw = preload("res://scripts/grenade_throw.gd")
	var power = throw.blast(weapons[grenade.weapon_index].get("id", ""), grenade.bot_owned and game_mode_manager.current_mode_id == "campaign")
	set_kill_cause("grenade")
	for blast in rocket_blast_targets(origin, power[0], source if grenade.cooked_in_hand else null, power[1]):
		var accepted=blast.target.take_hit(scale_combat_damage(blast.damage),source)
		if accepted and source==player and blast.target!=player:
			hud.show_hitmarker(blast.target.get("health")!=null and int(blast.target.health)<=0)
	set_kill_cause("")
	if is_instance_valid(audio_manager): audio_manager.play_explosion(origin)
	remove_grenade(grenade.grenade_id)


func _unhandled_input(event):
	if is_instance_valid(loading_screen) and loading_screen.is_active:
		get_tree().set_input_as_handled()
		return

	if preload("res://scripts/developer_tools.gd").enabled() and event.is_action_pressed("collision_view") and map_active:

		recovered_map.toggle_collision_view()

		var map_title = recovered_map.metadata.get("label", "HOLLAND BRIDGE")

		hud.set_location((map_title + " / COLLISION") if recovered_map.collision_view else map_title)



func _input(event):
	if dedicated_server: return
	if is_instance_valid(player) and player.typing_input_active():
		if hud.chat_active and event is InputEventKey and event.pressed and event.scancode==KEY_ESCAPE:
			hud.close_chat()
			get_tree().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_F9 and preload("res://scripts/developer_tools.gd").enabled():
		performance_options.toggle_diagnostics()
		get_tree().set_input_as_handled()
		return
	if is_instance_valid(loading_screen) and loading_screen.is_active:
		get_tree().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_F7:
		if preload("res://scripts/developer_tools.gd").enabled():
			toggle_hit_debug()
			get_tree().set_input_as_handled()
			return
	if event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_F6 and preload("res://scripts/developer_tools.gd").enabled():
		if is_instance_valid(aim_debug):
			if aim_debug.visible: aim_debug.close_panel()
			else: aim_debug.open_panel()
		get_tree().set_input_as_handled()
		return
	if is_instance_valid(aim_debug) and aim_debug.visible:
		return
	if is_instance_valid(game_mode_manager) and is_instance_valid(game_mode_manager.communication) and game_mode_manager.communication.active:
		return
	if is_instance_valid(game_mode_manager) and is_instance_valid(game_mode_manager.results) and game_mode_manager.results.active:
		return

	if is_instance_valid(hud) and hud.chat_active:

		if event is InputEventKey and event.pressed and event.scancode == KEY_ESCAPE:

			hud.close_chat()

			get_tree().set_input_as_handled()

		return

	if event is InputEventKey and event.pressed and not event.echo and event.scancode in [KEY_ENTER, KEY_KP_ENTER] and is_instance_valid(network_session) and network_session.active and not pause_menu.visible and not options_menu.visible:

		hud.open_chat()

		get_tree().set_input_as_handled()

		return

	if event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_F1 and preload("res://scripts/developer_tools.gd").enabled():
		if is_instance_valid(main_menu) and main_menu.visible:
			return
		if is_instance_valid(lobby_menu) and lobby_menu.visible:
			return
		if is_instance_valid(dev_menu):
			if dev_menu.visible:
				dev_menu.close_menu()
			else:
				if is_instance_valid(pause_menu) and pause_menu.visible:
					pause_menu.close_menu()
				if is_instance_valid(options_menu) and options_menu.visible:
					options_menu.close_menu(false)
				dev_menu.open_menu()
			get_tree().set_input_as_handled()
			return

	if event.is_action_pressed("pause"):
		if is_instance_valid(dev_menu) and dev_menu.visible:
			dev_menu.close_menu()
			get_tree().set_input_as_handled()
			return

		if is_instance_valid(main_menu) and main_menu.visible:

			return

		if is_instance_valid(lobby_menu) and lobby_menu.visible:

			return

		if pause_menu.visible:

			pause_menu.close_menu()

		elif options_menu.visible:

			if event is InputEventJoypadButton:

				options_menu.close_menu(true)

			else:

				return

		else:

			pause_menu.open_menu()

		get_tree().set_input_as_handled()

	elif (event is InputEventKey and not event.echo and event.scancode == KEY_TAB) or (event is InputEventJoypadButton and event.button_index == JOY_SELECT):

		if is_instance_valid(hud) and game_mode_manager.current_mode_id != "campaign":

			if is_instance_valid(network_session):

				var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1

				hud.update_scoreboard(network_session.scores, local_id)

			hud.show_scoreboard(event.pressed)

		get_tree().set_input_as_handled()

	elif preload("res://scripts/developer_tools.gd").enabled() and (event.is_action_pressed("dev_freecam") or (event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_SEMICOLON)):

		if not (pause_menu and pause_menu.visible) and not (options_menu and options_menu.visible):

			toggle_freecam()

			get_tree().set_input_as_handled()





func toggle_hit_debug():
	if not preload("res://scripts/developer_tools.gd").enabled():
		return
	hit_debug_enabled = not hit_debug_enabled
	if is_instance_valid(hud) and hud.has_method("show_shot_feedback"):
		hud.show_shot_feedback("HIT DEBUG: %s" % ("ON" if hit_debug_enabled else "OFF"), Color(0.4, 1.0, 0.4) if hit_debug_enabled else Color(1.0, 0.4, 0.4))

func toggle_freecam():

	if not preload("res://scripts/developer_tools.gd").enabled() or not is_instance_valid(freecam):

		return

	freecam.toggle_active()



func set_range_collision(node, enabled):

	if node is CollisionObject:

		node.collision_layer = (1 | 2 | 4) if enabled else 0
		node.collision_mask = 1 if enabled else 0

	for child in node.get_children():

		set_range_collision(child, enabled)



var hold_3d_disabled = false # benchmark: resize the render target while 3D is idle

func _start_vita_sweep():
	var sweep = preload("res://scripts/vita_sweep.gd").new()
	sweep.name = "VitaSweep"
	add_child(sweep)
	sweep.start(self)

func set_map_active(active):

	map_active = active

	range_root.visible = not active

	set_range_collision(range_root, not active)

	if not active:

		populate_gallery()

	recovered_map.set_active(active)

	_apply_map_environment(active)

	var tm = get_node_or_null("TracerManager")

	if is_instance_valid(tm):

		tm.clear_decals()

	player.spawn_position = recovered_map.spawn if active else Vector3(6, 1.1, 10)

	player.spawn_yaw = recovered_map.metadata.get("spawn_yaw", 0.0) if active else 0.0

	if active:

		player.invulnerable_timer = 0.0 if hardcore else 3.0

	player.camera.far = 650.0 if active else 120.0

	player.visible = active and not (is_instance_valid(loading_screen) and loading_screen.visible)

	if is_instance_valid(player.camera):

		player.camera.current = active and not (is_instance_valid(loading_screen) and loading_screen.visible)

	if is_instance_valid(weather):

		weather.visible = active and (recovered_map.map_id == "2_285")

	if is_instance_valid(practice_bot):

		var bot_active = active and (recovered_map.map_id == "2_285") and practice_bot_enabled

		practice_bot.visible = bot_active

		practice_bot.collision_layer = (1 | 4) if bot_active else 0

		practice_bot.collision_mask = 1 if bot_active else 0

	player.reset_to_spawn()

	if is_instance_valid(freecam) and freecam.is_active:

		freecam.global_transform.origin = (recovered_map.spawn if active else Vector3(6, 1.1, 10)) + Vector3(0, 2.0, 0)

		freecam.yaw = recovered_map.metadata.get("spawn_yaw", 0.0) if active else 0.0

		freecam.pitch = 0.0

		freecam.rotation = Vector3.ZERO

		freecam.rotate_y(freecam.yaw)

	var map_title = recovered_map.metadata.get("label", "HOLLAND BRIDGE")

	hud.set_location(((map_title + " / COLLISION") if recovered_map.collision_view else map_title) if active else "FIELD LAB / SHOOTING RANGE")



func cycle_map(direction = 1):

	current_map_idx = posmod(current_map_idx + direction, open_map_count)

	load_map_by_id(available_maps[current_map_idx])



func _preload_map_resources(id):
	var paths = []
	if is_instance_valid(performance_options) and performance_options.visibility_mode > 0:
		paths.append("res://assets/map_visibility/" + id + "/chunks.scn")
	if id in ["2_285", "2_286"]: paths.append("res://scenes/holland_bridge.tscn")
	if id != "2_285":
		paths.append("res://assets/maps/" + id + "/scenery.glb")
		paths.append("res://assets/maps/" + id + "/recovered_foliage.glb")
	if id == "2_285":
		paths.append("res://assets/maps/2_285/recovered_wire.glb")
		paths.append("res://assets/maps/2_285/recovered_gate.glb")
	var file = File.new()
	if file.open("res://assets/maps/" + id + "/map.json", File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		file.close()
		if parsed.error == OK:
			var sky_path = str(parsed.result.get("sky_profile", {}).get("mesh", ""))
			if not sky_path.empty() and id != "2_285": paths.append(sky_path)
	for i in range(paths.size()):
		var path = paths[i]
		if not ResourceLoader.exists(path): continue
		# In split screen the seats want the same file at once; the engine reads it for one of them, the others find it ready.
		var turn = "loading " + path
		var patience = OS.get_ticks_msec() + 20000
		while seat >= 0 and Engine.has_meta(turn) and OS.get_ticks_msec() < patience: yield(get_tree(), "idle_frame")
		var loader = ResourceLoader.load_interactive(path, "")
		if loader == null: continue
		if seat >= 0: Engine.set_meta(turn, true)
		var budget_start = OS.get_ticks_msec()
		while true:
			var poll_start = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
			var error = loader.poll()
			if poll_start > 0:
				var poll_us = OS.get_ticks_usec()-poll_start
				_runtime_profiler.add_time("load.resource_poll",poll_us)
				if poll_us >= 100000:
					_runtime_profiler.event("slow_resource_poll",{"path":path,"stage":loader.get_stage(),"stages":loader.get_stage_count(),"ms":poll_us/1000.0})
			if error == ERR_FILE_EOF:
				recovered_map.staged_resources[path] = loader.get_resource()
				break
			if error != OK: break # Normal loader reports the failure if needed.
			if OS.get_ticks_msec() - budget_start >= LoadSlice.ms():
				var fraction = float(loader.get_stage()) / max(1, loader.get_stage_count())
				loading_screen.set_progress(0.05 + 0.35 * (float(i) + fraction) / paths.size(), "READING MAP RESOURCES...")
				yield(get_tree(), "idle_frame")
				budget_start = OS.get_ticks_msec()
		LoadSlice.mark(self, "read " + path.get_file())
		loader = null # the engine counts the file as being read for as long as this lives
		if seat >= 0 and Engine.has_meta(turn): Engine.remove_meta(turn)
		yield(get_tree(), "idle_frame")

var loading_map = false
var load_serial = 0

func load_map_by_id(id, synchronous = true):
	load_serial += 1
	var mine = load_serial
	# One load at a time: a second one used to clear the map under the first and could leave the loading screen up for good.
	while loading_map and not synchronous:
		yield(get_tree(), "idle_frame")
		if OS.get_ticks_msec() - loading_screen.step_ms > loading_screen.DEAD_AFTER_MS: break
	if mine != load_serial: return # a newer request took this one's place
	loading_map = true
	var prior_menu_open = player.menu_open
	player.menu_open = true
	# Loading can be synchronous (and block _process), so stop frontend audio and
	# silence UI cues here instead of waiting for the next regular frame.
	if is_instance_valid(audio_manager):
		audio_manager.ui_muted = true
		audio_manager.stop_frontend_audio()
		audio_manager.set_frontend_active(false)

	var idx = available_maps.find(id)

	if idx != -1:

		current_map_idx = idx

	resolution_guard.begin("map " + str(id))
	LoadSlice.start()
	var label = get_map_label(id)

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").log_event("MAP_LOAD", "load_map_by_id: %s (sync=%s)" % [id, str(synchronous)])

		get_node("/root/DebugLogger").profile_start("TOTAL_MAP_LOAD")

	if is_instance_valid(loading_screen):

		loading_screen.show_loading(label, "DISPATCHING TO " + label.to_upper() + "...", id)

		if not synchronous and is_instance_valid(main_menu) and is_instance_valid(main_menu.skirmish_setup) and main_menu.skirmish_setup.pending_launch: loading_screen.expect_second_part()
		if not synchronous and is_instance_valid(main_menu) and is_instance_valid(main_menu.campaign_setup) and main_menu.campaign_setup.pending_launch: loading_screen.expect_second_part()

		loading_screen.set_progress(0.02, "CLEARING PREVIOUS THEATER...")

	if not synchronous and get_tree():

		yield(get_tree(), "idle_frame")

		yield(VisualServer, "frame_post_draw")

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_start("CLEAR_MAP")

	var tm = get_node_or_null("TracerManager")

	if is_instance_valid(tm):

		tm.clear_decals()

	recovered_map.clear_map()

	recovered_map.map_id = id

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_end("CLEAR_MAP")

	if is_instance_valid(loading_screen):

		loading_screen.set_progress(0.05, "STREAMING GEOMETRY & COLLISION...")

	if not synchronous and get_tree():

		yield(get_tree(), "idle_frame")

		yield(VisualServer, "frame_post_draw")

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_start("LOAD_MAP_DATA")

	if not synchronous:
		var preloading = _runtime_profiler.run_task(self, "_preload_map_resources", [id], "map.resource_preload")
		if preloading is GDScriptFunctionState: yield(preloading, "completed")
	LoadSlice.mark(self, "clear and read the rest")
	var map_loading = _runtime_profiler.run_task(recovered_map, "load_map", [not synchronous], "map.geometry_and_collision")
	if map_loading is GDScriptFunctionState: yield(map_loading, "completed")
	LoadSlice.mark(self, "map built")
	recovered_map.staged_resources.clear()
	if is_instance_valid(pickup_manager):
		pickup_manager.reload()

	is_map_loaded = true

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_end("LOAD_MAP_DATA")

	if is_instance_valid(loading_screen):

		loading_screen.set_progress(0.48, "DEPLOYING COMBAT UNITS...")

	if is_instance_valid(player):

		# The whole loadout (primary, sidearm, grenade) is built here: on Vita each first switch built a
		# viewmodel mid-fight (~1.5 s inside the physics step) and its first draw compiled shaders. They are
		# drawn once at the end of loading (effects_warmup.gd). Desktop also builds the rest.
		player.prewarm_viewmodels(3 if OS.get_name() in ["Vita", "PSVita", "Switch"] else 5)

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_start("SET_MAP_ACTIVE")

	set_map_active(true)

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_end("SET_MAP_ACTIVE")

	if is_instance_valid(loading_screen):

		LoadSlice.mark(self, "own weapons and world on")
		loading_screen.set_progress(0.52, "DEPLOYING COMBAT OBJECTIVES...")

	if not synchronous and get_tree():

		yield(get_tree(), "idle_frame")

		yield(VisualServer, "frame_post_draw")

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_start("GAME_MODES_AND_BOTS")

	if is_instance_valid(network_session):
		var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
		if not dedicated_server: network_session.ensure_score(local_id)

	if is_instance_valid(game_mode_manager) and is_instance_valid(game_mode_manager.current_mode):

		game_mode_manager.current_mode.setup_objectives(id)

	if is_instance_valid(bot_manager):

		var navigation_loading = _runtime_profiler.run_task(bot_manager, "on_map_loaded", [id, not synchronous], "map.navigation_and_existing_bots")
		if navigation_loading is GDScriptFunctionState: yield(navigation_loading, "completed")

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_end("GAME_MODES_AND_BOTS")

	if is_instance_valid(loading_screen):

		LoadSlice.mark(self, "objectives, navigation, bots")
		loading_screen.set_progress(0.56, "ENGAGING THEATER OF WAR...")

	# Clients never spawn bots themselves, so the bot stage above never prepares the soldiers, sounds and dropped guns for them.
	if not synchronous and network_session.active and not multiplayer.is_network_server():
		var squad = network_session.prepare_client_match()
		if squad is GDScriptFunctionState: yield(squad, "completed")

	if not synchronous and get_tree():

		yield(get_tree(), "idle_frame")

		yield(VisualServer, "frame_post_draw")

	# Compile the shaders of every loadout weapon and combat effect now, behind the loading screen, instead of on first use.
	# Until here the player and camera are hidden, so nothing of theirs has been drawn yet.
	var tracers = get_node_or_null("TracerManager")
	if is_instance_valid(tracers) and is_instance_valid(player):
		player.visible = true
		if is_instance_valid(player.camera): player.camera.current = true
		var warmup = tracers.warm_up(player)
		for _frame in range(10):
			if synchronous or not is_instance_valid(warmup): break
			yield(VisualServer, "frame_post_draw")
			loading_screen.set_progress(0.56 + 0.044 * (_frame + 1))

	if is_instance_valid(loading_screen):

		loading_screen.hide_loading()
	LoadSlice.mark(self, "client squad and shader warm-up")
	player.menu_open = prior_menu_open

	if is_instance_valid(player):

		player.visible = true

		if is_instance_valid(player.camera):

			player.camera.current = true

	resolution_guard.settle(get_tree())
	if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("RESOLUTION", resolution_guard.report(get_viewport()))

	if has_node("/root/DebugLogger"):

		get_node("/root/DebugLogger").profile_end("TOTAL_MAP_LOAD")

		get_node("/root/DebugLogger").log_event("MAP_LOAD", "load_map_by_id complete: " + id)

		get_node("/root/DebugLogger").print_profile_summary()

	loading_map = false



func on_weapon_changed(index):

	if is_instance_valid(hud):

		hud.set_weapon(index, weapons)



# The old test range: only the engine tests stand in it (a test replaces the tree's script). The game gets one unseen floor
# under the soldier waiting in the menus.
func range_wanted(): return get_tree().get_script() != null and OS.get_environment("MOHH_NO_RANGE") != "1"

func build_arena():

	world_environment_node = WorldEnvironment.new()

	field_environment = Environment.new()

	field_environment.background_mode = Environment.BG_COLOR

	field_environment.background_color = Color(0.23, 0.29, 0.33)

	field_environment.ambient_light_color = Color(0.79, 0.82, 0.75)

	field_environment.ambient_light_energy = 0.70

	world_environment_node.environment = field_environment

	add_child(world_environment_node)

	map_sun = DirectionalLight.new()

	map_sun.rotation_degrees = Vector3(-48, -32, 0)

	map_sun.light_color = Color(1.0, 0.89, 0.72)

	map_sun.light_energy = 0.75

	map_sun.directional_shadow_mode = DirectionalLight.SHADOW_ORTHOGONAL

	map_sun.shadow_enabled = false

	add_child(map_sun)

	if not range_wanted():
		var floor_body = StaticBody.new()
		var shape = CollisionShape.new()
		shape.shape = BoxShape.new()
		shape.shape.extents = Vector3(14, 0.25, 18)
		floor_body.add_child(shape)
		floor_body.translation = Vector3(0, -0.25, 0)
		range_root.add_child(floor_body)
		return

	box(range_root, Vector3(0, -0.25, 0), Vector3(28, 0.5, 36), Color(0.32, 0.34, 0.28))

	box(range_root, Vector3(0, 1.0, -18), Vector3(28, 2, 0.5), Color(0.38, 0.39, 0.33))

	box(range_root, Vector3(-14, 1.0, 0), Vector3(0.5, 2, 36), Color(0.30, 0.33, 0.30))

	box(range_root, Vector3(14, 1.0, 0), Vector3(0.5, 2, 36), Color(0.30, 0.33, 0.30))

	box(range_root, Vector3(0, 1.0, 18), Vector3(28, 2, 0.5), Color(0.30, 0.33, 0.30))

	for index in range(9):

		box(range_root, Vector3(0, 0.004, -16 + index * 4), Vector3(27, 0.008, 0.025), Color(0.39, 0.41, 0.33), false)

	box(range_root, Vector3(2.7, 0.008, 0), Vector3(0.07, 0.016, 30), Color(0.67, 0.57, 0.33), false)

	box(range_root, Vector3(6, 0.32, 2), Vector3(4.5, 0.64, 0.7), Color(0.36, 0.30, 0.21))

	box(range_root, Vector3(10, 0.40, -1), Vector3(1.5, 0.80, 1.5), Color(0.35, 0.30, 0.23))

	box(range_root, Vector3(10, 0.80, -3), Vector3(1.5, 1.60, 1.5), Color(0.35, 0.30, 0.23))

	for index in range(3):

		make_target(Vector3(4 + index * 3, 1.6, -11 - index * 1.6))

	for index in range(weapons.size()):

		var position = Vector3(-10.5 + (index % 4) * 3.0, 0.75, 5.0 - int(index / 4) * 4.5)

		box(range_root, position - Vector3(0, 0.35, 0), Vector3(1.55, 0.80, 1.1), Color(0.17, 0.23, 0.23))

		box(range_root, position + Vector3(0, 0.07, 0), Vector3(1.62, 0.06, 1.17), Color(0.65, 0.55, 0.34), false)



func populate_gallery():

	if not range_wanted() or gallery.size() >= weapons.size() or not is_instance_valid(range_root):

		return

	for index in range(weapons.size()):

		var position = Vector3(-10.5 + (index % 4) * 3.0, 0.75, 5.0 - int(index / 4) * 4.5)

		var pivot = Spatial.new()

		pivot.translation = position + Vector3(0, 0.40, 0)

		pivot.rotation_degrees.y = 65

		range_root.add_child(pivot)

		var model = ModelTools.centered_instance(weapons[index]["path"])

		if model:

			pivot.add_child(model)

			gallery.append(model)



func _profile_color(profile, key, fallback):

	var value = str(profile.get(key, ""))

	if value.empty():

		return fallback

	return Color(value)



func _apply_map_environment(active):
	emit_signal("world_fog_changed")

	if not is_instance_valid(world_environment_node):

		return

	if not active or not is_instance_valid(recovered_map):

		world_environment_node.environment = field_environment

		if is_instance_valid(map_sun):

			map_sun.rotation_degrees = Vector3(-48, -32, 0)

			map_sun.light_color = Color(1.0, 0.89, 0.72)

			map_sun.light_energy = 0.75

		if is_instance_valid(audio_manager):

			audio_manager.set_map_ambience({}, false)

		return

	var profile = recovered_map.metadata.get("sky_profile", {})

	if not profile is Dictionary or profile.empty():

		profile = {"type": "original_mesh", "background": "26323a", "ambient": "929995", "ambient_energy": 0.45, "sun": "d0c8b6", "sun_energy": 0.48, "sun_rotation": [-30, 0, 0]}

	var environment = Environment.new()

	environment.ambient_light_color = _profile_color(profile, "ambient", Color(0.58, 0.61, 0.59))

	environment.ambient_light_energy = float(profile.get("ambient_energy", 0.45))

	environment.background_mode = Environment.BG_COLOR

	environment.background_color = _profile_color(profile, "background", Color(0.15, 0.19, 0.22))
	var fog = profile.get("fog", {})
	recovered_map.set_distance_fog(fog if fog is Dictionary else {})
	if fog is Dictionary and not fog.empty():
		environment.fog_enabled = true
		environment.fog_color = _profile_color(fog, "color", Color(0.57, 0.60, 0.57))
		environment.fog_sun_amount = 0.0
		environment.fog_depth_enabled = true
		environment.fog_depth_begin = float(fog.get("begin", 16.0))
		environment.fog_depth_end = float(fog.get("end", 125.0))
		environment.fog_depth_curve = float(fog.get("curve", 1.0))

	world_environment_node.environment = environment

	if is_instance_valid(map_sun):

		var rotation = profile.get("sun_rotation", [-30, 0, 0])

		map_sun.rotation_degrees = Vector3(float(rotation[0]), float(rotation[1]), float(rotation[2]))

		map_sun.light_color = _profile_color(profile, "sun", Color(0.82, 0.80, 0.75))

		map_sun.light_energy = float(profile.get("sun_energy", 0.45))

	if is_instance_valid(audio_manager):

		audio_manager.set_map_ambience(recovered_map.metadata.get("ambience", {}), true)



func make_target(position):

	box(range_root, Vector3(position.x, 0.65, position.z), Vector3(0.10, 1.3, 0.10), Color(0.23, 0.20, 0.16))

	var target = StaticBody.new()

	target.set_script(TargetScript)

	target.collision_layer = 1 | 4

	target.translation = position

	var mesh = MeshInstance.new()

	var shape = CylinderMesh.new()

	shape.top_radius = 0.48

	shape.bottom_radius = 0.48

	shape.height = 0.12

	shape.radial_segments = 16

	mesh.mesh = shape

	mesh.rotation_degrees.x = 90

	target.active_material = material(Color(0.66, 0.29, 0.17))

	target.hit_material = material(Color(0.39, 0.58, 0.34))

	mesh.material_override = target.active_material

	target.mesh_instance = mesh

	target.add_child(mesh)

	var collider = CollisionShape.new()

	var hit_shape = BoxShape.new()

	hit_shape.extents = Vector3(0.48, 0.48, 0.10)

	collider.shape = hit_shape

	target.add_child(collider)

	range_root.add_child(target)

	targets.append(target)



func configure_input(platform=""):
	if platform.empty(): platform=OS.get_name()

	for action_name in ["next_weapon", "previous_weapon"]:
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name)

	for binding in [["move_forward", KEY_W], ["move_back", KEY_S], ["move_left", KEY_A], ["move_right", KEY_D], ["jump", KEY_SPACE], ["sprint", KEY_SHIFT], ["lean_right", KEY_E], ["lean_left", KEY_Q], ["crouch_hold",KEY_CONTROL],["crouch_toggle",KEY_C],["pause", KEY_ESCAPE], ["quick_communication", KEY_H], ["reload_weapon", KEY_R], ["equip_grenade", KEY_G], ["melee", KEY_V], ["use", KEY_F]]:

		if not InputMap.has_action(binding[0]):

			InputMap.add_action(binding[0])

		var event = InputEventKey.new()

		# Letters by their place on the keyboard: ZQSD on AZERTY. The consoles report no places.
		if binding[1] >= KEY_A and binding[1] <= KEY_Z and not platform in ["Vita","PSVita","Switch"]: event.physical_scancode = binding[1]
		else: event.scancode = binding[1]

		InputMap.action_add_event(binding[0], event)

	if preload("res://scripts/developer_tools.gd").enabled():
		if not InputMap.has_action("collision_view"):

			InputMap.add_action("collision_view")

		var debug_key = InputEventKey.new()

		debug_key.scancode = KEY_F4

		InputMap.action_add_event("collision_view", debug_key)

	if not InputMap.has_action("inspect_weapon"):

		InputMap.add_action("inspect_weapon")

	var inspect_key = InputEventKey.new()

	if platform in ["Vita","PSVita","Switch"]: inspect_key.scancode = KEY_F
	else: inspect_key.physical_scancode = KEY_F

	InputMap.action_add_event("inspect_weapon", inspect_key)

	if preload("res://scripts/developer_tools.gd").enabled():
		for binding in [["third_person",KEY_B],["next_animation",KEY_PAGEDOWN],["previous_animation",KEY_PAGEUP]]:

			if not InputMap.has_action(binding[0]):

				InputMap.add_action(binding[0])

			var key = InputEventKey.new()

			key.scancode = binding[1]

			InputMap.action_add_event(binding[0], key)

	var controller_bindings=[["quick_communication",JOY_DPAD_RIGHT],["jump",0],["use",JOY_DPAD_UP],["reload_weapon",2],["next_weapon",3],["crouch_toggle",1],["aim",4],["aim",6],["fire",5],["fire",7],["controller_lean_left",8],["controller_lean_right",9],["sprint",12],["pause",11]]
	if not platform in ["Vita","PSVita","Switch"]:
		controller_bindings=[["quick_communication",JOY_DPAD_RIGHT],["jump",0],["use",JOY_DPAD_UP],["reload_weapon",2],["next_weapon",3],["crouch_toggle",1],["aim",6],["fire",7],["controller_lean_left",4],["controller_lean_right",5],["sprint",8],["pause",11]]
	if platform in ["Vita","PSVita"]: controller_bindings.append(["melee",JOY_DPAD_DOWN])
	# Rebuilding a game scene must not accumulate earlier controller bindings.
	for action in ["quick_communication","jump","use","reload_weapon","next_weapon","crouch_toggle","aim","fire","controller_lean_left","controller_lean_right","sprint","pause","melee"]:
		if not InputMap.has_action(action): InputMap.add_action(action)
		for event in InputMap.get_action_list(action):
			if event is InputEventJoypadButton: InputMap.action_erase_event(action,event)
	for binding in controller_bindings:

		if not InputMap.has_action(binding[0]):

			InputMap.add_action(binding[0])

		var event = InputEventJoypadButton.new()

		event.button_index = binding[1]

		InputMap.action_add_event(binding[0], event)

	if not InputMap.has_action("fire"):

		InputMap.add_action("fire")

	var fire = InputEventMouseButton.new()

	fire.button_index = BUTTON_LEFT

	InputMap.action_add_event("fire", fire)
	var melee_mouse=InputEventMouseButton.new()
	melee_mouse.button_index=BUTTON_MIDDLE
	if not InputMap.action_has_event("melee",melee_mouse): InputMap.action_add_event("melee",melee_mouse)

	if not InputMap.has_action("aim"):

		InputMap.add_action("aim")

	var aim = InputEventMouseButton.new()

	aim.button_index = BUTTON_RIGHT

	InputMap.action_add_event("aim", aim)

	var l_trigger = InputEventJoypadMotion.new()

	l_trigger.axis = 6

	l_trigger.axis_value = 1.0

	InputMap.action_add_event("aim", l_trigger)

	var r_trigger = InputEventJoypadMotion.new()

	r_trigger.axis = 7

	r_trigger.axis_value = 1.0

	InputMap.action_add_event("fire", r_trigger)

	if preload("res://scripts/developer_tools.gd").enabled():

		if not InputMap.has_action("dev_freecam"):

			InputMap.add_action("dev_freecam")

		var freecam_key = InputEventKey.new()

		freecam_key.scancode = KEY_SEMICOLON

		InputMap.action_add_event("dev_freecam", freecam_key)

	preload("res://scripts/bindings.gd").apply() # the player's own, over the defaults

# Shared visible-geometry blast query. Each actor receives at most one hit.
const ROCKET_BLAST_RADIUS = 2.5 # metres, from the original projectile data
func rocket_blast_targets(origin, raw_damage, direct_target = null, radius = ROCKET_BLAST_RADIUS):
	var targets = [player, practice_bot]
	if is_instance_valid(bot_manager): targets += bot_manager.get_active_bots()
	if is_instance_valid(network_session): targets += network_session.remote_players.values()
	var hits = []
	if game_mode_manager.current_mode_id == "campaign": hits = game_mode_manager.current_mode.blast_objects(origin, raw_damage, radius)
	var seen = []
	for target in targets:
		if not is_instance_valid(target) or target in seen or not target.has_method("take_hit"): continue
		if target==player and player.deployment_pending: continue
		seen.append(target)
		var center = target.global_transform.origin + Vector3(0, 0.6, 0)
		var distance = origin.distance_to(center)
		if target != direct_target:
			if distance >= radius: continue
			if not get_world().direct_space_state.intersect_ray(origin, center, [], 2).empty(): continue
		var damage = raw_damage if target == direct_target else raw_damage * (1.0 - distance / radius)
		hits.append({"target":target,"position":center,"damage":damage})
	return hits

func apply_local_rocket_blast(origin, raw_damage, shooter, direct_target = null, radius = ROCKET_BLAST_RADIUS):
	var accepted = false
	for blast in rocket_blast_targets(origin, raw_damage, direct_target, radius):
		accepted = blast.target.take_hit(scale_combat_damage(blast.damage), shooter) or accepted
	return accepted

func melee_hit(view, shooter):
	# A small cross of short rays gives the swing some width without reaching
	# through walls or accepting a client-supplied victim.
	var nearest = {}
	var nearest_distance = 2.0
	for offset in [Vector2.ZERO,Vector2(.22,0),Vector2(-.22,0),Vector2(0,.22),Vector2(0,-.22)]:
		var start=view.origin
		var finish=start-view.basis.z*1.8+view.basis.x*offset.x+view.basis.y*offset.y
		var hit=get_world().direct_space_state.intersect_ray(start,finish,[shooter],6 if map_active else 5)
		if hit and hit.collider.has_method("take_hit") and start.distance_to(hit.position)<nearest_distance:
			nearest=hit
			nearest_distance=start.distance_to(hit.position)
	return nearest

func set_kill_cause(cause):
	if game_mode_manager.current_mode_id == "campaign": game_mode_manager.current_mode.kill_cause = cause

# The original's rifle butt does 180 of 200 health; with a grenade or launcher in hand it is only 25.
func melee_damage(shooter):
	var held = 0
	if shooter == player: held = player.current_weapon
	elif is_instance_valid(shooter) and shooter.has_method("get_network_peer_id"): held = int(network_session.states.get(shooter.get_network_peer_id(), {}).get("weapon", 0))
	elif is_instance_valid(shooter) and "weapon_index" in shooter: held = shooter.weapon_index
	var id = str(weapons[held].id) if held >= 0 and held < weapons.size() else ""
	return 25 if id.begins_with("grenade") or id.begins_with("misc_") else 180

func resolve_local_melee(shooter, view):
	var hit=melee_hit(view,shooter)
	if hit.empty(): return false
	set_kill_cause("melee")
	var accepted=hit.collider.take_hit(scale_combat_damage(melee_damage(shooter)),shooter)
	set_kill_cause("")
	if accepted and is_instance_valid(audio_manager): audio_manager.play_melee_impact(hit.position,shooter==player)
	if accepted and shooter==player and hit.collider!=player:
		hud.show_hitmarker(hit.collider.get("health")!=null and int(hit.collider.health)<=0)
	return accepted
