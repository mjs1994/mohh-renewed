extends Node

var _log_file: File = null
var _log_path: String = "user://boot_debug.log"
var _init_time_ms: int = 0

func _init():
	_init_time_ms = OS.get_ticks_msec()
	_log_file = File.new()
	if _log_file.open(_log_path, File.WRITE) == OK:
		var banner = "========================================================\n"
		banner += "MOH HEROES BOOT DIAGNOSTIC LOG\n"
		banner += "Time: %s (Ticks: %d ms)\n" % [OS.get_datetime(), _init_time_ms]
		banner += "OS: %s | Name: %s | Model: %s\n" % [OS.get_name(), OS.get_model_name(), OS.get_name()]
		banner += "Engine: %s\n" % Engine.get_version_info().string
		banner += "Video Driver: %s (GLES2)\n" % OS.get_video_driver_name(OS.get_current_video_driver())
		banner += "Screen Size: %s | Window Size: %s\n" % [str(OS.get_screen_size()), str(OS.get_window_size())]
		banner += "Joypads: %s\n" % str(Input.get_connected_joypads())
		banner += "Static Memory: %d bytes\n" % OS.get_static_memory_usage()
		banner += "========================================================\n"
		_log_file.store_string(banner)
		_log_file.flush()
		print(banner)
	VisualServer.connect("frame_pre_draw", self, "_on_vs_pre_draw")
	VisualServer.connect("frame_post_draw", self, "_on_vs_post_draw")

var _vs_draw_count: int = 0

func _on_vs_pre_draw():
	_vs_draw_count += 1
	if _vs_draw_count <= 20 and not OS.get_name() in ["Vita", "PSVita", "Switch"]:
		log_event("VSERVER", "frame_pre_draw #%d" % _vs_draw_count)

func _on_vs_post_draw():
	if _vs_draw_count <= 20 and not OS.get_name() in ["Vita", "PSVita", "Switch"]:
		log_event("VSERVER", "frame_post_draw #%d" % _vs_draw_count)

var _quiet = "--dedicated" in OS.get_cmdline_args() # a server runs for months
func log_event(category: String, message: String):
	if _quiet: return
	var elapsed = OS.get_ticks_msec()
	var line = "[+%6d ms] [%-12s] %s\n" % [elapsed, category, message]
	print(line.strip_edges())
	if _log_file and _log_file.is_open():
		_log_file.store_string(line)
		_log_file.flush()

var _profile_marks = {}
var _profile_history = []

func profile_start(section_name: String):
	var profiler = get_node_or_null("/root/RuntimeProfiler")
	if profiler: profiler.event("load_stage_begin", {"section": section_name})
	var t = OS.get_ticks_msec()
	var m = OS.get_static_memory_usage()
	_profile_marks[section_name] = {"time": t, "mem": m}
	log_event("PROF_START", section_name)

func profile_end(section_name: String) -> int:
	var t_end = OS.get_ticks_msec()
	var m_end = OS.get_static_memory_usage()
	var data = _profile_marks.get(section_name, {"time": t_end, "mem": m_end})
	var elapsed_ms = t_end - int(data.time)
	var profiler = get_node_or_null("/root/RuntimeProfiler")
	if profiler: profiler.event("load_stage_end", {"section": section_name, "wall_ms": elapsed_ms})
	var mem_diff_kb = (m_end - int(data.mem)) / 1024
	log_event("PROF_END", "%-30s : %6d ms  (%+6d KB)" % [section_name, elapsed_ms, mem_diff_kb])
	_profile_history.append({"name": section_name, "ms": elapsed_ms, "mem_kb": mem_diff_kb})
	return elapsed_ms

func print_profile_summary():
	if _profile_history.empty():
		return
	var banner = "\n================ PERFORMANCE PROFILER SUMMARY ================\n"
	var total_ms = 0
	for entry in _profile_history:
		banner += "  %-32s : %6d ms  (%+6d KB)\n" % [entry.name, entry.ms, entry.mem_kb]
		total_ms += int(entry.ms)
	banner += "  --------------------------------------------------------------\n"
	banner += "  %-32s : %6d ms  (%.2f seconds)\n" % ["TOTAL PROFILED TIME", total_ms, float(total_ms) / 1000.0]
	banner += "==============================================================\n"
	print(banner)
	if _log_file and _log_file.is_open():
		_log_file.store_string(banner)
		_log_file.flush()
	_profile_history.clear()

func _notification(what):
	if what == MainLoop.NOTIFICATION_CRASH:
		log_event("ENGINE", "FATAL: MainLoop.NOTIFICATION_CRASH received!")
	elif what == MainLoop.NOTIFICATION_WM_QUIT_REQUEST:
		log_event("ENGINE", "MainLoop.NOTIFICATION_WM_QUIT_REQUEST received.")
		if _log_file and _log_file.is_open():
			_log_file.close()
