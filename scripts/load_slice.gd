extends Reference
# How long staged work may run before it lets a frame be drawn. Behind the loading screen nobody needs smooth frames,
# only a turning badge: with 4 ms a frame a Vita spent most of its loading time waiting for the next one. In play it stays short.
const PLAY_MS = 4
const LOADING_MS = 45

static func ms():
	return Engine.get_meta("load_slice_ms") if Engine.has_meta("load_slice_ms") else PLAY_MS

static func loading(on):
	Engine.set_meta("load_slice_ms", LOADING_MS if on else PLAY_MS)


# Timing lines for boot_debug.log: how long each stage of a load took since the line before it.
static func start():
	Engine.set_meta("load_mark", OS.get_ticks_msec())

static func mark(node, stage):
	if not Engine.has_meta("load_mark") or not node.has_node("/root/DebugLogger"): return
	var now = OS.get_ticks_msec()
	node.get_node("/root/DebugLogger").log_event("LOAD_STEP", "%s %d ms" % [stage, now - Engine.get_meta("load_mark")])
	Engine.set_meta("load_mark", now)
