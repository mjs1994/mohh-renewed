extends Reference

static func is_capture_allowed() -> bool:
	if "--dedicated" in OS.get_cmdline_args(): return false
	if OS.get_environment("GODOT_NO_MOUSE_CAPTURE") == "1":
		return false
	if OS.get_environment("MOH_HEADLESS_TEST") == "1":
		return false
	for arg in OS.get_cmdline_args():
		if arg == "--no-mouse-lock" or arg == "--no-mouse-capture" or arg == "--no-window" or arg == "--automated":
			return false
		if arg.begins_with("--script"):
			return false
	return true

static func capture_mouse():
	if is_capture_allowed():
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)

static func release_mouse():
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
