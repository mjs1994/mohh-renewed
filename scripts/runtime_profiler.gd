extends Node

# Inclusive wall-clock timings; never interpret these as hardware GPU timers.
const SCHEMA = 1
const WINDOW_US = 5000000
const MAX_SAMPLES = 4096
const MAX_EVENTS = 128
const MAX_FILE_BYTES = 8 * 1024 * 1024
var enabled = false
var game
var log_path = ""
var native_monitors = true
var _file
var _session_start = 0
var _window_start = 0
var _last_frame = 0
var _render_start = 0
var _next_monitor_us = 0
var _context = {"phase": "boot"}
var _context_key = ""
var _samples = []
var _frame_count = 0
var _frame_sum = 0
var _frame_max = 0
var _spans = {}
var _monitors = {}
var _events = []
var _dropped_events = 0
var _previous_write_us = 0
var _write_frame_pending = false
var _hitches = []
var monitor_interval_us = 2000000 if OS.get_name() in ["Vita", "PSVita", "Switch"] else 500000 # one sample costs the Vita ~15 ms
var _build = {"build_id": "runtime-profiler-20261106-01"}

func _ready():
	pause_mode = Node.PAUSE_MODE_PROCESS
	var config = ConfigFile.new()
	config.load("user://settings.cfg")
	native_monitors = bool(config.get_value("performance", "profiler_native_monitors", true))
	var file = File.new()
	if file.open("res://assets/profiling/build.json", File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		if parsed.error == OK: _build = parsed.result
		file.close()
	VisualServer.connect("frame_pre_draw", self, "_pre_draw")
	VisualServer.connect("frame_post_draw", self, "_post_draw")
	if OS.get_name() in ["Vita", "PSVita", "Switch"]:
		set_enabled(OS.get_cmdline_args().has("--runtime-profile") or File.new().file_exists("user://script_profile.on"))
	else:
		var saved = preload("res://scripts/developer_tools.gd").enabled() and bool(config.get_value("performance", "profiler_enabled", false))
		set_enabled(OS.get_cmdline_args().has("--runtime-profile") or saved)

func set_enabled(value):
	value = bool(value)
	if value == enabled: return
	if not value:
		finish("disabled")
		return
	var directory = Directory.new()
	if not directory.dir_exists("user://profiling") and directory.make_dir_recursive("user://profiling") != OK: return
	var now = OS.get_datetime(true)
	var stem = "profile_%04d%02d%02d_%02d%02d%02d_%d" % [now.year, now.month, now.day, now.hour, now.minute, now.second, OS.get_ticks_msec()]
	log_path = "user://profiling/" + stem + ".jsonl"
	var suffix = 1
	while directory.file_exists(log_path):
		log_path = "user://profiling/" + stem + "_" + str(suffix) + ".jsonl"
		suffix += 1
	_file = File.new()
	if _file.open(log_path, File.WRITE) != OK:
		_file = null
		return
	enabled = true
	_session_start = OS.get_ticks_usec()
	_window_start = _session_start
	_last_frame = 0
	_render_start = 0
	_previous_write_us = 0
	_write_frame_pending = false
	_context = {"phase": "boot"}
	_context_key = ""
	_next_monitor_us = 0
	_reset_window()
	var probe_start = OS.get_ticks_usec()
	for _i in range(200):
		var start = OS.get_ticks_usec()
		add_time("profiler.timer_probe", OS.get_ticks_usec() - start)
	var probe_cost = float(OS.get_ticks_usec() - probe_start) / 200.0
	_spans.clear()
	var header = {"type": "session", "schema": SCHEMA, "build": _build,
		"platform": OS.get_name(), "engine": Engine.get_version_info().string,
		"debug_build": OS.is_debug_build(), "utc": now,
		"user_data_dir": OS.get_user_data_dir(), "log_path": log_path,
		"native_monitors": native_monitors, "window_seconds": 5,
		"timer_probe_us_per_iteration": probe_cost,
		"limits": "Inclusive wall timings overlap. Render window includes driver/presentation waits; not GPU time. Audio mixing and engine skinning are not separately timed. Release monitors may return unsupported zeros. File writes affect following frame intervals."}
	_file.store_line(JSON.print(header))
	_file.flush()
	var latest = File.new()
	if latest.open("user://profiling/latest.txt", File.WRITE) == OK:
		latest.store_string(ProjectSettings.globalize_path(log_path))
		latest.close()
	print("PERF_LOG " + ProjectSettings.globalize_path(log_path))
	var logger = get_node_or_null("/root/DebugLogger")
	if logger: logger.log_event("PROFILER", "PERF_LOG " + ProjectSettings.globalize_path(log_path))

func add_time(section, usec):
	if not enabled: return
	if not _spans.has(section):
		if _spans.size() >= 64: return
		_spans[section] = [0, 0, 0]
	var value = _spans[section]
	value[0] += 1
	value[1] += max(0, int(usec))
	value[2] = max(value[2], int(usec))

func event(kind, data):
	if not enabled: return
	if _events.size() >= MAX_EVENTS:
		_dropped_events += 1
		return
	_events.append({"elapsed_ms": float(OS.get_ticks_usec() - _session_start) / 1000.0, "kind": kind, "data": data})

func run_task(target, method, arguments, section):
	var started = OS.get_ticks_usec()
	event("load_task_begin", {"section": section})
	var result = target.callv(method, arguments)
	if result is GDScriptFunctionState: result = yield(result, "completed")
	event("load_task_end", {"section": section, "wall_ms": (OS.get_ticks_usec() - started) / 1000.0})
	return result

func _pre_draw():
	if enabled: _render_start = OS.get_ticks_usec()

func _post_draw():
	if enabled and _render_start > 0:
		add_time("render.draw_window_wall", OS.get_ticks_usec() - _render_start)
		_render_start = 0

func _process(_delta):
	if not enabled: return
	var now = OS.get_ticks_usec()
	if _last_frame > 0:
		var usec = now - _last_frame
		_frame_count += 1
		_frame_sum += usec
		_frame_max = max(_frame_max, usec)
		if _samples.size() < MAX_SAMPLES: _samples.append(usec)
		if usec >= 50000 and (_hitches.size() < 8 or usec > _hitches[_hitches.size() - 1].frame_us):
			_hitches.append({"frame_us": usec, "elapsed_ms": (now - _session_start) / 1000.0,
				"after_profiler_write": _write_frame_pending, "state": _capture_state()})
			_hitches.sort_custom(self, "_slower_first")
			if _hitches.size() > 8: _hitches.pop_back()
	_write_frame_pending = false
	_last_frame = now
	if now >= _next_monitor_us:
		_next_monitor_us = now + monitor_interval_us
		var context = _capture_context()
		var key = JSON.print(context)
		if key != _context_key:
			snapshot("context_change")
			_context = context
			_context_key = key
		if native_monitors: _sample_monitors()
	if now - _window_start >= WINDOW_US: snapshot("interval")

func _capture_context():
	if not is_instance_valid(game): return {"phase": "boot"}
	var phase = "range"
	if game.map_active: phase = "gameplay"
	if is_instance_valid(game.main_menu) and game.main_menu.visible: phase = "main_menu"
	if is_instance_valid(game.lobby_menu) and game.lobby_menu.visible: phase = "lobby"
	if is_instance_valid(game.options_menu) and game.options_menu.visible: phase = "loadout"
	if is_instance_valid(game.main_menu) and is_instance_valid(game.main_menu.skirmish_setup) and game.main_menu.skirmish_setup.visible: phase = "skirmish_setup"
	if get_tree().paused: phase = "paused"
	if is_instance_valid(game.loading_screen) and game.loading_screen.is_active: phase = "loading"
	var value = {"phase": phase, "map": game.recovered_map.map_id if is_instance_valid(game.recovered_map) else "",
		"bots": game.bot_manager.bot_count if is_instance_valid(game.bot_manager) else 0,
		"root_3d_disabled": get_viewport().disable_3d, "network": "offline"}
	var window=OS.window_size
	var logical=get_viewport().get_visible_rect().size
	value.window_pixels=[int(window.x),int(window.y)]
	value.logical_viewport=[int(logical.x),int(logical.y)]
	if is_instance_valid(game.network_session) and game.network_session.active:
		value.network = "host" if multiplayer.is_network_server() else "client"
		value.remote_humans = game.network_session.remote_players.size()
		value.remote_bots = game.network_session.remote_bots.size()
	if is_instance_valid(game.performance_options):
		var options = game.performance_options
		value.rain_count = options.rain_count
		value.rain_clipping = options.rain_clipping
		value.view_distance_m = options.view_distance
		value.menu_video = options.menu_video
		value.combat_effects = options.combat_effects
		value.effects_scale = options.effects_scale()
		value.distant_ai = options.distant_ai
		value.physics_hz = Engine.iterations_per_second
		value.render_percent = options.render_percent
		value.render_pixels = [get_viewport().size.x,get_viewport().size.y]
		value.animation_hz = options.animation_hz
		value.ambient_smoke = options.ambient_smoke
		value.potato_mode = options.potato_mode
		value.show_viewmodel=options.show_viewmodel
		value.world_textures=options.world_textures
		value.actor_culling=options.actor_culling
		value.visibility_mode = options.visibility_mode
		var visibility = game.recovered_map.visibility_controller if is_instance_valid(game.recovered_map) else null
		if is_instance_valid(visibility):
			value.visibility_effective_mode = visibility.mode
			value.visibility_chunks = visibility.chunk_count
			value.visibility_occluders = visibility.occluders.size()
			value.visibility_native_occlusion = visibility.native_occlusion
	if is_instance_valid(game.weather):
		value.weather_visible = game.weather.visible
		value.sheltered = game.weather.is_indoors if game.weather.visible else false
	return value

func _capture_state():
	var value = {}
	var library = get_node_or_null("/root/AssetLibrary")
	if is_instance_valid(library):
		value.weapon_animation_libraries = library.animation_cache.size()
		value.character_chunk_loads = library.character_chunk_loads
		value.character_clip_cache_hits = library.character_clip_cache_hits
	if not is_instance_valid(game) or not game.is_inside_tree(): return value
	if is_instance_valid(game.player):
		var position = game.player.translation
		value.player_position = [position.x, position.y, position.z]
		value.player_health = game.player.health
		value.player_stair_probes=game.player.stair_probe_count
		value.aim_assist_enabled=game.player.aim_assist_enabled
		value.aim_assist_active_frames=game.player.aim_assist.active_frames
		value.aim_assist_movement_frames=game.player.aim_assist.movement_active_frames
		value.aim_assist_acquisition_frames=game.player.aim_assist.acquisition_frames
		value.aim_assist_blocked_frames=game.player.aim_assist.blocked_frames
		value.aim_assist_scans=game.player.aim_assist.scans
		value.aim_assist_reason=game.player.aim_assist.last_reason
		value.aim_assist_look_strength=game.player.aim_assist.last_look_strength
		value.controller_input_active=game.player.controller_input_active
		value.player_rest_movement_skips=game.player.rest_movement_skips
	var pose_count=0
	var clip_count=0
	for actor in get_tree().get_nodes_in_group("character_actors"):
		pose_count+=actor.pose_updates
		clip_count+=actor.clip_resolutions
	value.actor_pose_updates=pose_count
	value.actor_clip_resolutions=clip_count
	if is_instance_valid(game.recovered_map): value.river_cache_hit = game.recovered_map.river_cache_applied
	if is_instance_valid(game.bot_manager): value.navigation_cache_hit = game.bot_manager.navigation_cache_hit
	if is_instance_valid(game.player):
		var sleeping = 0
		for vm in game.player.cached_viewmodels.values():
			if is_instance_valid(vm) and vm.get("dormant") == true: sleeping += 1
		value.dormant_viewmodels = sleeping
		value.cached_viewmodels = game.player.cached_viewmodels.size()
	if is_instance_valid(game.bot_manager):
		var distant = 0
		var full = 0
		var stair_probes = 0
		var perception_queries = 0
		for bot in game.bot_manager.active_bots:
			if is_instance_valid(bot):
				distant += bot.distant_think_updates
				full += bot.full_think_updates
				stair_probes += bot.stair_probe_count
				perception_queries += bot.perception_queries
		value.distant_think_updates = distant
		value.full_think_updates = full
		value.bot_stair_probes=stair_probes
		value.bot_perception_queries=perception_queries
	var effects = game.get_node_or_null("TracerManager")
	if is_instance_valid(effects):
		value.effect_sparks = effects.sparks.size()
		value.effect_smoke = effects.smoke.puffs.size()
		value.effect_explosions = effects.explosions.size()
	if is_instance_valid(game.weather): value.live_rain_streaks = game.weather.gpu_count if is_instance_valid(game.weather.gpu_node) and game.weather.gpu_node.visible else game.weather.drops.size()
	return value

func _slower_first(a, b): return a.frame_us > b.frame_us

func _sample_monitors():
	# No joypad/axis, skeleton, mesh-array or lazy map getter queries.
	var fields = {"engine_frame_reported_ms": [Performance.TIME_PROCESS, 1000.0],
		"engine_physics_tick_reported_ms": [Performance.TIME_PHYSICS_PROCESS, 1000.0],
		"draw_calls_3d": [Performance.RENDER_DRAW_CALLS_IN_FRAME, 1.0],
		"draw_calls_2d": [Performance.RENDER_2D_DRAW_CALLS_IN_FRAME, 1.0],
		"vertices_3d": [Performance.RENDER_VERTICES_IN_FRAME, 1.0],
		"material_changes_3d": [Performance.RENDER_MATERIAL_CHANGES_IN_FRAME, 1.0],
		"shader_changes_3d": [Performance.RENDER_SHADER_CHANGES_IN_FRAME, 1.0],
		"surface_changes_3d": [Performance.RENDER_SURFACE_CHANGES_IN_FRAME, 1.0],
		"video_memory_reported_bytes": [Performance.RENDER_VIDEO_MEM_USED, 1.0],
		"nodes": [Performance.OBJECT_NODE_COUNT, 1.0],
		"physics_collision_pairs": [Performance.PHYSICS_3D_COLLISION_PAIRS, 1.0]}
	for name in fields:
		var sample = Performance.get_monitor(fields[name][0]) * fields[name][1]
		if not _monitors.has(name): _monitors[name] = [0, 0.0, 0.0]
		var value = _monitors[name]
		value[0] += 1
		value[1] += sample
		value[2] = max(value[2], sample)

func snapshot(reason):
	if not enabled or _file == null: return
	var write_start = OS.get_ticks_usec()
	if _frame_count == 0 and _spans.empty() and _events.empty():
		_window_start = write_start
		return
	var sorted_samples = _samples.duplicate()
	sorted_samples.sort()
	var p95 = sorted_samples[int(ceil(sorted_samples.size() * 0.95)) - 1] if not sorted_samples.empty() else 0
	var p99 = sorted_samples[int(ceil(sorted_samples.size() * 0.99)) - 1] if not sorted_samples.empty() else 0
	var sections = {}
	for name in _spans:
		var value = _spans[name]
		sections[name] = {"calls": value[0], "total_ms": value[1] / 1000.0,
			"mean_call_ms": value[1] / 1000.0 / max(1, value[0]), "max_call_ms": value[2] / 1000.0,
			"inclusive_ms_per_frame": value[1] / 1000.0 / _frame_count if _frame_count > 0 else null}
	var monitors = {}
	for name in _monitors:
		var value = _monitors[name]
		monitors[name] = {"samples": value[0], "mean": value[1] / max(1, value[0]), "max": value[2]}
	var report = {"type": "window", "reason": reason, "context": _context,
		"elapsed_ms": (write_start - _session_start) / 1000.0,
		"window_wall_ms": (write_start - _window_start) / 1000.0,
		"frame_count": _frame_count, "frame_samples_us": _samples,
		"distribution_samples_dropped": max(0, _frame_count - _samples.size()),
		"mean_frame_ms": _frame_sum / 1000.0 / max(1, _frame_count),
		"p95_frame_ms": p95 / 1000.0, "p99_frame_ms": p99 / 1000.0, "max_frame_ms": _frame_max / 1000.0,
		"previous_profiler_write_ms": _previous_write_us / 1000.0,
		"sections": sections, "monitors": monitors, "events": _events, "events_dropped": _dropped_events,
		"state": _capture_state(), "worst_hitches": _hitches}
	_file.store_line(JSON.print(report))
	_file.flush()
	_previous_write_us = OS.get_ticks_usec() - write_start
	_write_frame_pending = true
	_window_start = OS.get_ticks_usec()
	_reset_window()
	if _file.get_position() >= MAX_FILE_BYTES: finish("file_size_limit")

func _reset_window():
	_samples = []
	_frame_count = 0
	_frame_sum = 0
	_frame_max = 0
	_spans = {}
	_monitors = {}
	_events = []
	_dropped_events = 0
	_hitches = []

func finish(reason):
	if not enabled: return
	snapshot("final_" + reason)
	if _file != null:
		_file.store_line(JSON.print({"type": "end", "reason": reason, "elapsed_ms": (OS.get_ticks_usec() - _session_start) / 1000.0}))
		_file.close()
		_file = null
	enabled = false
	_last_frame = 0

func _exit_tree():
	finish("shutdown")
