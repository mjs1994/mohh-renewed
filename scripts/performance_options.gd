extends CanvasLayer

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const RAIN_COUNTS = [0, 36, 72, 144, 480]
const VITA_RAIN_COUNTS = [0, 18, 36, 72, 144, 288, 480]
const DEADZONES = [0.05,0.10,0.15,0.18,0.20,0.25,0.30,0.35,0.40]
var distant_ai = OS.get_name() in ["Vita","PSVita","Switch"]
const VIEW_DISTANCES = [40, 60, 80, 125, 180, 300, 650]
const PHYSICS_RATES = [15,20,30,60]
const RENDER_SCALES = [25,33,50,67,75,100]
# Vita crashed when set below 33%; hardware cause unproven, so keep the floor there.
# The Vita has one resolution and no menu row: 33% and 75% took the same time (drawing calls are the cost, not pixels). 100% since v29;
# resolution_guard.gd falls back to 75% after a run that died while starting or loading.
const VITA_RENDER_SCALES = [100]
const ResolutionGuard = preload("res://scripts/resolution_guard.gd")
var vita_render_percent = 100
const ANIMATION_RATES = [1,5,10,15,20,30]
# 0 = unlimited (also turns VSync off so uncapped rates are observable).
const FRAME_CAPS = [30,60,120,144,0]
var frame_cap = 144
var uncapped_benchmark = false # set only by the benchmark-only build
var render_percent = 100
var animation_hz = 30
var ambient_smoke = true
var potato_mode = false
var potato_restore = {}
var show_viewmodel = true
var world_textures = true
var actor_culling = OS.get_name() in ["Vita","PSVita"]
var show_name_tags = true
# Personal choice on every platform, the Vita included: 0 off, 1 PSP, 2 CRT (screen_filter.gd).
const ScreenFilter = preload("res://scripts/screen_filter.gd")
const DEFAULT_SCREEN_FILTER = 1
var screen_filter = DEFAULT_SCREEN_FILTER
var filter_view
var render_scaler = preload("res://scripts/render_scale.gd").new()
var visibility_benchmark
var game
func _settings_file(): return game.saved("settings.cfg") if is_instance_valid(game) and game.has_method("saved") else "user://settings.cfg"
var rain_count = 72
var rain_clipping = false
var view_distance = 650
# Vita: view_distance is a ceiling; the game lowers it (never below 150 m) only while frames miss 30 FPS.
var auto_view_distance = OS.get_name() in ["Vita", "PSVita", "Switch"]
# Testing aid: an empty user://view_fixed.on file turns the auto controller off so the menu's View Distance is used exactly
# (the controller otherwise drops to its floor whenever frames miss, which on a 15 fps Vita is always).
var view_fixed_flag = File.new().file_exists("user://view_fixed.on")
var auto_view = preload("res://scripts/auto_view_distance.gd").new()
var applied_view = -1.0
# Console: stretch bot tick periods when frames keep missing the budget while bots exist.
var auto_bot_rate = OS.get_name() in ["Vita", "PSVita", "Switch"]
var bot_rate = preload("res://scripts/auto_bot_rate.gd").new()
var bot_rate_scale = 1.0
const HudStyle = preload("res://scripts/hud_style.gd")
var show_fps = true
var hud_style = 0 # the display and menus away from a Heroes 2 match: Heroes 1 (not a setting; tests and shots set it)
var psp_world = false # the world at the PSP's 272 lines, menus and HUD sharp
var fullscreen = false
var applied_fullscreen = null # Mac: what the window was last asked for
var menu_video = not OS.get_name() in ["Vita", "PSVita", "Switch"]
var profiler_enabled = false
# Every platform uses the same combat effects. Consoles only show fewer simultaneous pieces (sparks, debris, explosions).
const EffectsWarmup = preload("res://scripts/effects_warmup.gd")
var effects_warmup_died = false # the previous run ended while compiling effect shaders: play this one without effects
var combat_effects = true
var physics_hz = 30 if OS.get_name() in ["Vita", "PSVita"] else 60
# Bots think and move this many times a second (0 = every physics tick). A bot's movement call
# alone costs ~3.7 ms on Vita, so ticking each bot at 15 Hz instead of 30 halves the AI bill.
var bot_hz = 15 if OS.get_name() in ["Vita", "PSVita"] else 0
# Console bots walk along clear ground without the full collision move (see BotAgent._kinematic_move).
var kinematic_bots = OS.get_name() in ["Vita", "PSVita", "Switch"] or OS.get_environment("MOHH_KINEMATIC_BOTS") == "1"
var visibility_mode = 1 if OS.get_name() in ["Vita", "PSVita"] else 0
var fps_label
var refresh_timer = 0.0

# The Vita plays one fixed profile, so every device and every log is comparable. It is what held closest to 30 FPS in the 24
# December device runs (15 Hz physics), with a 180 m view: 125 m until v30, but distance costs almost nothing (auto_view_distance.gd). Saved values
# are ignored. Only the Vita: the Switch stays adjustable until it has device measurements, and desktop is never locked.
const VITA_PROFILE = {"view_distance": 180, "physics_hz": 15, "bot_hz": 15, "animation_hz": 30, "distant_ai": true, "actor_culling": true,
	"visibility_mode": 1, "rain_count": 480, "rain_clipping": false, "ambient_smoke": true, "show_viewmodel": true, "world_textures": true,
	"potato_mode": false, "potato_restore": {}, "render_percent": 100}
const LOCKED_ROWS = [9, 10, 11, 15, 16, 19, 27, 28, 29, 30, 31, 32, 33, 36] # settings_platform.gd row ids those values belong to

static func locked_profile(platform = ""):
	if platform == "": platform = "Vita" if OS.get_environment("MOHH_FORCE_VITA_SETTINGS") == "1" else OS.get_name()
	return VITA_PROFILE if platform in ["Vita", "PSVita"] else {}

# Most bots a console may run itself. Fewer is always allowed. A match hosted elsewhere can still contain more, and
# desktop is never limited.
const CONSOLE_MAX_BOTS = 7
static func max_bots(platform = ""):
	if platform == "": platform = OS.get_environment("MOHH_FORCE_BOT_CAP") if OS.get_environment("MOHH_FORCE_BOT_CAP") != "" else OS.get_name()
	return CONSOLE_MAX_BOTS if platform in ["Vita", "PSVita", "Switch"] else 31

# The menu's bot numbers without those this platform may not run.
static func bot_choices(counts, limit = -1):
	if limit < 0: limit = max_bots()
	var result = []
	for count in counts:
		if count <= limit: result.append(count)
	return result

static func platform_policy(platform):
	var console = platform in ["Vita","PSVita","Switch"]
	return {"full":true,"video":not console}

func _ready():
	add_to_group("combat_effects_settings")
	effects_warmup_died = EffectsWarmup.previous_run_died()
	vita_render_percent = ResolutionGuard.choose()
	ResolutionGuard.begin("start")
	ResolutionGuard.settle(get_tree())
	layer = 101
	pause_mode = Node.PAUSE_MODE_PROCESS
	load_settings()
	visibility_benchmark=preload("res://scripts/visibility_benchmark.gd").new()
	visibility_benchmark.game=game
	add_child(visibility_benchmark)
	fps_label = Label.new()
	if is_instance_valid(game) and game.get("seat") != null and game.seat > 0: fps_label.modulate.a = 0.0 # split screen: counted once
	fps_label.rect_position = Vector2(828, 8)
	fps_label.rect_size = Vector2(120, 25)
	fps_label.align = Label.ALIGN_RIGHT
	fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fps_label.add_font_override("font", load("res://assets/ui/original/mainhud.fnt"))
	fps_label.add_color_override("font_color_shadow", Color.black)
	fps_label.add_constant_override("shadow_offset_x", 1)
	fps_label.add_constant_override("shadow_offset_y", 1)
	add_child(fps_label)
	# The build number is only in the log: the on-screen vN mark was removed in v31.
	if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("BUILD", str(ProjectSettings.get_setting("application/config/version")))
	filter_view = ScreenFilter.new()
	add_child(filter_view) # last, so it covers everything else
	get_viewport().connect("size_changed",self,"_layout_fps")
	_layout_fps()
	apply_settings()
	_process(0.25)

func _layout_fps():
	if is_instance_valid(fps_label):
		var viewport_width=get_viewport().get_visible_rect().size.x
		var compact_vita=OS.get_name() in ["Vita","PSVita"] and render_percent<=50
		var scale_factor=100.0/float(max(1,render_percent)) if compact_vita else 1.0
		fps_label.rect_scale=Vector2.ONE*scale_factor
		fps_label.rect_size=Vector2(120,25)
		fps_label.rect_position=Vector2(viewport_width-120*scale_factor-12*scale_factor,_fps_height()*scale_factor)

# In the corner, but below the scores that the multiplayer team modes keep there.
func _fps_height():
	if not is_instance_valid(game) or not is_instance_valid(game.game_mode_manager) or not is_instance_valid(game.main_menu): return 8.0
	var mode = game.game_mode_manager.current_mode
	if not is_instance_valid(mode) or not mode.team_based or mode.mode_id in ["tdm", "campaign"]: return 8.0
	for menu in [game.main_menu, game.main_menu.campaign_setup, game.lobby_menu]:
		if is_instance_valid(menu) and menu.visible: return 8.0
	return 134.0

func _input(event):
	if event is InputEventKey and event.pressed and not event.echo and event.scancode==KEY_F11:
		if OS.get_name() in ["Windows","X11","OSX"]:
			fullscreen=not fullscreen
			apply_settings()
			save_settings()
			get_tree().set_input_as_handled()

static func is_benchmark_build():
	return ResourceLoader.exists("res://assets/benchmark/vita_sweep.json")

func load_settings():
	var console = OS.get_name() in ["Vita", "PSVita", "Switch"]
	var config = ConfigFile.new()
	config.load(_settings_file())
	fullscreen = bool(config.get_value("display","fullscreen",false))
	var vita = OS.get_name() in ["Vita", "PSVita"]
	render_percent = int(config.get_value("performance","render_percent",vita_render_percent if vita else 100))
	# The benchmark-only build keeps the saved scale so 100% (no off-screen scaling pass) can be measured.
	if (vita or OS.get_environment("MOHH_FORCE_VITA_SETTINGS") == "1") and not is_benchmark_build(): render_percent = vita_render_percent # ignore any saved/potato value, including a stuck 33%
	if not render_percent in RENDER_SCALES: render_percent=100
	animation_hz = int(config.get_value("performance","animation_hz",20 if vita else 30))
	if not animation_hz in ANIMATION_RATES: animation_hz=30
	ambient_smoke = bool(config.get_value("performance","ambient_smoke",not vita))
	potato_mode = bool(config.get_value("performance","potato_mode",false))
	potato_restore = config.get_value("performance","potato_restore",{})
	if not potato_restore is Dictionary: potato_restore={}
	show_viewmodel=bool(config.get_value("performance","show_viewmodel",true))
	world_textures=bool(config.get_value("performance","world_textures",true))
	actor_culling=bool(config.get_value("performance","actor_culling",vita))
	show_name_tags=bool(config.get_value("performance","show_name_tags",true))
	screen_filter = int(clamp(int(config.get_value("performance","screen_filter",DEFAULT_SCREEN_FILTER)),0,ScreenFilter.MODES.size()-1))
	var default_rain = 18 if vita else (72 if console else 480)
	rain_count = int(config.get_value("performance", "rain_count", default_rain))
	if not rain_count in (VITA_RAIN_COUNTS + RAIN_COUNTS): rain_count = default_rain
	rain_clipping = bool(config.get_value("performance", "rain_clipping", not console))
	view_distance = int(config.get_value("performance", "view_distance", 650))
	if not view_distance in VIEW_DISTANCES: view_distance = 650
	show_fps = bool(config.get_value("performance", "show_fps", true))
	psp_world = bool(config.get_value("performance", "psp_world", false))
	menu_video = not console
	distant_ai = bool(config.get_value("performance","distant_ai",OS.get_name() in ["Vita","PSVita","Switch"]))
	visibility_mode = int(clamp(int(config.get_value("performance", "visibility_mode", 0)), 0, 2))
	if OS.get_name() in ["Vita", "PSVita"]: visibility_mode = 1 # Chunks measured best on Vita; not user-selectable
	frame_cap = int(config.get_value("performance","frame_cap",144))
	if not frame_cap in FRAME_CAPS: frame_cap = 144
	bot_hz = int(config.get_value("performance", "bot_hz", 15 if OS.get_name() in ["Vita", "PSVita"] else 0))
	if OS.get_environment("MOHH_BOT_HZ") != "": bot_hz = int(OS.get_environment("MOHH_BOT_HZ")) # PC testing of the console schedule
	physics_hz = int(config.get_value("performance", "physics_hz", 30 if OS.get_name() in ["Vita", "PSVita"] else 60))
	if not physics_hz in PHYSICS_RATES: physics_hz = 30 if OS.get_name() in ["Vita", "PSVita"] else 60
	combat_effects = not effects_warmup_died
	# Consoles: the script profiler (a timer around every script, ~2-3 ms/frame on the Vita) is opt-in via an empty user://script_profile.on
	# file instead of on by default and persisted; the engine-level render_profile.on report does not need it.
	var console_profiler = OS.get_name() in ["Vita", "PSVita", "Switch"]
	if console_profiler: profiler_enabled = OS.get_cmdline_args().has("--runtime-profile") or File.new().file_exists("user://script_profile.on")
	else: profiler_enabled = OS.get_cmdline_args().has("--runtime-profile") or bool(config.get_value("performance", "profiler_enabled", false))
	# One-time Vita migration (22 Nov 2026): the old Potato preset (33% scale, 1 Hz animation, textures off)
	# looked terrible and bought nothing, and saved copies of it (plus a restore snapshot that would put
	# "textures off" back) left some devices stuck. Reset those; the new Potato keeps the picture.
	preset_version = int(config.get_value("performance", "preset_version", 0))
	if (OS.get_name() in ["Vita", "PSVita"] or OS.get_environment("MOHH_FORCE_VITA_SETTINGS") == "1") and preset_version < 2:
		if potato_mode:
			potato_mode = false
			potato_restore = {}
			physics_hz = 30
		if animation_hz == 1: animation_hz = 20
		world_textures = true
		preset_version = 2
	if not preload("res://scripts/developer_tools.gd").enabled(): _player_build_settings(console)
	if not is_benchmark_build():
		var locked = locked_profile()
		for key in locked: set(key, locked[key].duplicate() if locked[key] is Dictionary else locked[key])
		if not locked.empty(): render_percent = vita_render_percent
		# The last run died compiling effect shaders, which include the Vita's rain and smoke: play this one without them.
		if not locked.empty() and effects_warmup_died:
			rain_count = 0
			ambient_smoke = false

var preset_version = 2

# A released game has no row for these (settings_platform.gd), so a value saved by an earlier version must not stick.
# An empty user://fps.on file still shows the frame rate, for reports from a device.
func _player_build_settings(console):
	show_fps = File.new().file_exists("user://fps.on")
	show_name_tags = true
	profiler_enabled = OS.get_cmdline_args().has("--runtime-profile") or (console and File.new().file_exists("user://script_profile.on"))
	physics_hz = 30 if OS.get_name() in ["Vita", "PSVita"] else 60
	distant_ai = console
	visibility_mode = 1 if OS.get_name() in ["Vita", "PSVita"] else 0
	potato_mode = false
	potato_restore = {}
	if console:
		rain_count = 72
		rain_clipping = false
		view_distance = 650

func save_settings():
	var config = ConfigFile.new()
	config.load(_settings_file())
	config.set_value("performance", "preset_version", preset_version)
	config.set_value("display","fullscreen",fullscreen)
	config.set_value("performance", "rain_count", rain_count)
	config.set_value("performance", "rain_clipping", rain_clipping)
	config.set_value("performance", "view_distance", view_distance)
	config.set_value("performance", "show_fps", show_fps)
	config.set_value("performance", "psp_world", psp_world)
	config.set_value("performance", "profiler_enabled", profiler_enabled)
	for key in ["hud_style","menu_video","objective_labels","combat_effects","vita_lite_effects","vita_lite_detail"]:
		if config.has_section_key("performance",key): config.erase_section_key("performance",key)
	config.set_value("performance", "physics_hz", physics_hz)
	config.set_value("performance", "frame_cap", frame_cap)
	for key in ["render_percent","animation_hz","ambient_smoke","potato_mode","potato_restore","show_viewmodel","world_textures","actor_culling","show_name_tags","screen_filter"]:
		config.set_value("performance",key,get(key))
	config.set_value("performance","distant_ai",distant_ai)
	config.set_value("performance", "visibility_mode", visibility_mode)
	config.save(_settings_file())

func cycle_option(index, direction):
	if index in LOCKED_ROWS and not locked_profile().empty() and not is_benchmark_build(): return
	match index:
		8: show_fps = not show_fps
		9:
			var counts = VITA_RAIN_COUNTS if OS.get_name() in ["Vita", "PSVita"] else RAIN_COUNTS
			rain_count = counts[posmod(counts.find(rain_count) + direction, counts.size())]
		10: rain_clipping = not rain_clipping
		11: view_distance = VIEW_DISTANCES[posmod(VIEW_DISTANCES.find(view_distance) + direction, VIEW_DISTANCES.size())]
		13: profiler_enabled = not _runtime_profiler.enabled
		15: physics_hz = PHYSICS_RATES[posmod(PHYSICS_RATES.find(physics_hz)+direction,PHYSICS_RATES.size())]
		16: visibility_mode = posmod(visibility_mode + direction, 3)
		17,18:
			var key = "move_deadzone" if index == 17 else "look_deadzone"
			var current = float(game.player.get(key))
			var closest = 0
			for i in range(DEADZONES.size()):
				if abs(DEADZONES[i]-current) < abs(DEADZONES[closest]-current): closest = i
			game.player.set(key,DEADZONES[posmod(closest+direction,DEADZONES.size())])
			game.player.save_settings()
		19: distant_ai = not distant_ai
		21:
			if OS.get_name() == "OSX":
				fullscreen = not OS.window_fullscreen # the green button may have changed it
				applied_fullscreen = not fullscreen
			elif OS.get_name() in ["Windows","X11"]: fullscreen = not fullscreen
		27:
			var scales=VITA_RENDER_SCALES if OS.get_name() in ["Vita","PSVita"] else RENDER_SCALES
			render_percent=scales[posmod(scales.find(render_percent)+direction,scales.size())]
		28: animation_hz=ANIMATION_RATES[posmod(ANIMATION_RATES.find(animation_hz)+direction,ANIMATION_RATES.size())]
		29: ambient_smoke=not ambient_smoke
		30: toggle_potato()
		31: show_viewmodel=not show_viewmodel
		32: world_textures=not world_textures
		33: actor_culling=not actor_culling
		34:
			visibility_benchmark.start()
			return
		35: show_name_tags=not show_name_tags
		36: frame_cap=FRAME_CAPS[posmod(FRAME_CAPS.find(frame_cap)+direction,FRAME_CAPS.size())]
		37: screen_filter=posmod(screen_filter+direction,ScreenFilter.MODES.size())
		38: psp_world=not psp_world
	apply_settings()
	save_settings()

func option_values():
	return ["On" if show_fps else "Off", "Off" if rain_count == 0 else str(rain_count),
		"Off (Vita)" if OS.get_name() in ["Vita", "PSVita"] else ("On" if rain_clipping else "Off"), str(view_distance) + " m", "", "On" if _runtime_profiler.enabled else "Off", "", str(physics_hz) + " Hz", ["Off", "Chunks", "Occlusion"][visibility_mode], "%d%%" % int(round(game.player.move_deadzone*100)), "%d%%" % int(round(game.player.look_deadzone*100)), "10 Hz" if distant_ai else "Full", "", "On" if (OS.window_fullscreen if OS.get_name() == "OSX" else fullscreen) else "Off"]

func toggle_diagnostics():
	if not preload("res://scripts/developer_tools.gd").enabled(): return false
	# The full input/rig overlay crashes on the user's Vita; keep it inaccessible
	# there until a device crash log establishes its cause. FPS never uses it.
	if OS.get_name() in ["Vita", "PSVita"]:
		game.hud.status_label.visible = false
		return
	game.hud.status_label.visible = not game.hud.status_label.visible

func apply_settings():
	if OS.get_name() in ["Vita", "PSVita"] and render_percent != vita_render_percent and not is_benchmark_build():
		render_percent=vita_render_percent
	apply_render_scale()
	if OS.get_name() == "OSX":
		# The Mac's own full screen. A window without a title bar cannot enter it, so the frame is left alone; and the
		# green button uses it too, so the window is only changed when this setting is.
		if fullscreen != applied_fullscreen:
			if fullscreen or applied_fullscreen != null: OS.window_fullscreen = fullscreen
			applied_fullscreen = fullscreen
	elif OS.get_name() in ["Windows","X11"]:
		# Explicitly remove decorations too; some desktop drivers retain a frame
		# when switching an already maximized window into fullscreen.
		if fullscreen: OS.window_borderless=true
		if OS.window_fullscreen != fullscreen: OS.window_fullscreen=fullscreen
		if not fullscreen: OS.window_borderless=false
	if is_instance_valid(game.display_layout): game.display_layout.refresh()
	_layout_fps()
	combat_effects = not effects_warmup_died
	menu_video = not OS.get_name() in ["Vita","PSVita","Switch"]
	Engine.iterations_per_second = physics_hz
	apply_frame_cap()
	# Menu decoding is too expensive on Vita, including with older saved settings.
	if OS.get_name() in ["Vita", "PSVita"]:
		menu_video = false
		rain_clipping = false
	_runtime_profiler.set_enabled(profiler_enabled)
	if is_instance_valid(game.main_menu): game.main_menu.video_enabled = menu_video
	_show_fps_label()
	apply_hud_style()
	if is_instance_valid(game.world_view): game.world_view.set_active(psp_world)
	if is_instance_valid(filter_view): filter_view.set_mode(screen_filter)
	if is_instance_valid(game.weather):
		if game.weather.rain_count_override != rain_count or game.weather.lightweight_rain == rain_clipping:
			game.weather.rain_count_override = rain_count
			game.weather.lightweight_rain = not rain_clipping
			game.weather.drops.clear()
			game.weather.roof_check_timer = 0.0
	for node in get_tree().get_nodes_in_group("combat_visuals"):
		node.effects_enabled = combat_effects
		if "effects_scale" in node: node.effects_scale = effects_scale()
		if not node.effects_enabled: node.clear_effects()
	if not combat_effects:
		for casing in get_tree().get_nodes_in_group("ejected_cases"): casing.queue_free()
	if is_instance_valid(game.recovered_map): game.recovered_map.set_visibility_mode(visibility_mode)
	for actor in get_tree().get_nodes_in_group("character_actors"):
		actor.vita_animation_hz=animation_hz
		actor.budget_culling=actor_culling
	if is_instance_valid(game.recovered_map) and is_instance_valid(game.recovered_map.visibility_controller):
		game.recovered_map.visibility_controller.set_world_textures(world_textures)
	for smoke in get_tree().get_nodes_in_group("ambient_smoke"):
		smoke.visible=ambient_smoke
		smoke.set_process(ambient_smoke)
		if not ambient_smoke: smoke.clear()
	apply_view_distance()

# In a match the display is that of the map's own game, so nobody has the other game's grenade warning.
func match_style():
	if is_instance_valid(game) and game.map_active and is_instance_valid(game.recovered_map):
		return HudStyle.HEROES2 if str(game.recovered_map.map_id).begins_with("h2_") else HudStyle.HEROES1
	return hud_style

func apply_hud_style():
	if not is_instance_valid(game) or not is_instance_valid(game.hud) or not is_instance_valid(game.hud.root): return
	var wanted = match_style()
	if game.hud.style == wanted: return
	game.hud.set_style(wanted)
	if is_instance_valid(game.display_layout): game.display_layout.refresh()

func _show_fps_label():
	if not is_instance_valid(fps_label): return
	var loading = is_instance_valid(game) and is_instance_valid(game.loading_screen) and game.loading_screen.is_active
	fps_label.visible = show_fps and not loading
	_layout_fps()

func apply_frame_cap():
	if uncapped_benchmark:
		Engine.target_fps = 0
		# Vsync quantises frames to 16.7/33.3/50 ms and hides the real cost.
		OS.vsync_enabled = false
	elif OS.get_name() in ["Vita","PSVita"]:
		Engine.target_fps = 30 # Fixed: steady pacing beats an uneven 30-40 FPS.
	elif OS.has_feature("standalone") and not OS.get_name() in ["Switch"]:
		# Editor-run tests keep their historical uncapped timing.
		Engine.target_fps = frame_cap
		OS.vsync_enabled = frame_cap != 0

func frame_cap_label():
	return "Unlimited" if frame_cap == 0 else "%d FPS" % frame_cap

func apply_render_scale():
	# Desktop keeps its existing stretch policy at 100%; explicit lower scales
	# also work in the test harness without impersonating a console OS.
	if render_percent!=100 or render_scaler.percent!=100:
		render_scaler.apply(get_viewport(),render_percent)

func toggle_potato():
	# Measured on Vita: render scale (33% vs 75%) and world textures made no frame-time difference, so the
	# preset keeps the picture and cuts only what costs CPU (physics rate, animation rate, effect count, tags).
	var values={"physics_hz":15,"animation_hz":10,"ambient_smoke":false,"rain_count":0,"view_distance":60,"visibility_mode":1,"distant_ai":true,"actor_culling":true,"show_name_tags":false}
	if potato_mode:
		for key in values:
			if potato_restore.has(key): set(key,potato_restore[key])
		potato_restore.clear()
	else:
		for key in values:
			potato_restore[key]=get(key)
			set(key,values[key])
	potato_mode=not potato_mode

func effects_scale():
	if potato_mode: return 0.35
	if OS.get_name() in ["Vita","PSVita"]: return 1.0 # effects step and draw in C++ there since v27
	return 0.6 if OS.get_name() == "Switch" else 1.0

# Frame-rate target per console: Vita is locked to 30, Switch aims for 60.
func target_fps():
	return 60 if OS.get_name() == "Switch" else 30

const DRAW_TIME_INFO = 100 # tools/vita_draw_time.py: last frame's drawing time in microseconds; 0 on engines without it

func apply_view_distance(delta = 0.0):
	var distance = float(view_distance) if game.map_active else 120.0
	if auto_view_distance and not view_fixed_flag and game.map_active and not uncapped_benchmark:
		distance = auto_view.update(delta, distance, 1000.0 / float(target_fps()), VisualServer.get_render_info(DRAW_TIME_INFO) / 1000.0)
		if abs(distance - applied_view) >= 1.0:
			applied_view = distance
			if is_instance_valid(game.recovered_map):
				game.recovered_map.set_fog_cap(distance)
				var scenery = game.recovered_map.visibility_controller
				var shortest = auto_view.DRAW_MIN_DISTANCE
				if is_instance_valid(scenery): scenery.follow_view((distance - shortest) / max(1.0, float(view_distance) - shortest))
	elif auto_view.current >= 0.0:
		auto_view.reset()
		applied_view = -1.0
	# Camera lookups only when the distance changed, on a direct call (delta 0) or twice a second: scope/spectator/freecam switches
	# change the active camera, but not every frame.
	_far_timer += delta
	if distance == _far_applied and delta > 0.0 and _far_timer < 0.5: return
	_far_timer = 0.0
	_far_applied = distance
	if is_instance_valid(game.player) and is_instance_valid(game.player.camera):
		if game.player.camera.far != distance: game.player.camera.far = distance
	var camera = get_viewport().get_camera()
	if is_instance_valid(camera):
		if camera.far != distance: camera.far = distance

var _far_timer = 0.0
var _far_applied = -1.0

# Crash trail: one flushed line per frame for the first moments of a match (then sparser), so a
# native crash right after loading shows how far the game got. Cheap: ~330 lines per match.
var trail_frames = 0
func _trail(delta):
	if not game.map_active:
		trail_frames = 0
		return
	trail_frames += 1
	if trail_frames > 600 or (trail_frames > 60 and trail_frames % 10 != 0): return
	var logger = get_node_or_null("/root/DebugLogger")
	if logger:
		logger.log_event("TRAIL", "frame %d dt=%.0fms dc=%d verts=%d bots=%d far=%d botscale=%.1f" % [trail_frames, delta * 1000.0,
			int(Performance.get_monitor(Performance.RENDER_DRAW_CALLS_IN_FRAME)), int(Performance.get_monitor(Performance.RENDER_VERTICES_IN_FRAME)),
			game.bot_manager.active_bots.size() if is_instance_valid(game.bot_manager) else 0,
			int(game.player.camera.far) if is_instance_valid(game.player) and is_instance_valid(game.player.camera) else 0, bot_rate_scale])

# Spike log: one line per hitch (frame over SPIKE_MS, at most one per half second, 80 per run) in boot_debug.log with what the engine
# says it was busy with, so a stutter can be tied to a cause (physics step, many nodes, shader/asset first use, a fight starting).
const SPIKE_MS = 140.0
var spike_lines = 0
var last_spike_ms = 0
func _spike(delta):
	if delta * 1000.0 < SPIKE_MS or spike_lines >= 80 or not is_instance_valid(game) or not game.map_active: return
	var now = OS.get_ticks_msec()
	if now - last_spike_ms < 500: return
	last_spike_ms = now
	spike_lines += 1
	var logger = get_node_or_null("/root/DebugLogger")
	if not logger: return
	var bots = []
	if is_instance_valid(game.bot_manager):
		for bot in game.bot_manager.active_bots:
			if is_instance_valid(bot): bots.append("%d%s" % [int(bot.state), "x" if bot.is_dead else ""])
	var player_pos = Vector3.ZERO
	var move_ms = 0.0
	if is_instance_valid(game.player):
		player_pos = game.player.global_transform.origin
		move_ms = float(game.player.move_us_max) / 1000.0
		game.player.move_us_max = 0
	logger.log_event("SPIKE", "steps=%d player_move_max=%.1fms pos=(%.1f,%.1f,%.1f) dt=%dms phys=%.1fms proc=%.1fms nodes=%d orphans=%d draws=%d objs=%d phys_active=%d pairs=%d islands=%d mem=%dMB bots=[%s] player_hp=%d" % [
		_steps_this_frame, move_ms, player_pos.x, player_pos.y, player_pos.z,
		int(delta * 1000.0), Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)), int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		int(Performance.get_monitor(Performance.RENDER_DRAW_CALLS_IN_FRAME)), int(Performance.get_monitor(Performance.RENDER_OBJECTS_IN_FRAME)),
		int(Performance.get_monitor(Performance.PHYSICS_3D_ACTIVE_OBJECTS)), int(Performance.get_monitor(Performance.PHYSICS_3D_COLLISION_PAIRS)), int(Performance.get_monitor(Performance.PHYSICS_3D_ISLAND_COUNT)),
		int(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0), ",".join(bots),
		int(game.player.health) if is_instance_valid(game.player) else -1])

var _last_physics_frames = 0
var _steps_this_frame = 0
func _process(delta):
	var physics_frames = Engine.get_physics_frames()
	_steps_this_frame = physics_frames - _last_physics_frames
	_last_physics_frames = physics_frames
	_trail(delta)
	_spike(delta)
	apply_view_distance(delta)
	if auto_bot_rate and game.map_active and not uncapped_benchmark:
		bot_rate_scale = bot_rate.update(delta, 1000.0 / float(target_fps()), is_instance_valid(game.bot_manager) and not game.bot_manager.active_bots.empty())
	elif bot_rate_scale != 1.0:
		bot_rate_scale = 1.0
		bot_rate.reset()
	_show_fps_label()
	refresh_timer += delta
	if refresh_timer < 0.25: return
	refresh_timer = 0.0
	apply_hud_style()
	apply_render_scale()
	_layout_fps()
	if not show_fps: return
	var fps = Engine.get_frames_per_second()
	fps_label.text = (visibility_benchmark.status+" ") if is_instance_valid(visibility_benchmark) and visibility_benchmark.running else ""
	fps_label.text += "%d FPS" % fps
	var target = 30 if OS.get_name() in ["Vita", "PSVita"] else 60
	fps_label.modulate = Color(0.65, 0.95, 0.65) if fps >= target else Color(0.95, 0.8, 0.35)
