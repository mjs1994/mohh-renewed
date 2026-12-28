extends Reference
# Vita only. 100% resolution needs a full-size screen buffer for the whole run. If a run ends while starting or loading a map, the
# next one plays at 75%, the size every build up to v28 used; after two such runs in a row this build stays at 75%.
# Closing the game during loading counts as well: the run after that is back at 100%.
const PENDING = "user://full_resolution.pending"
const FAILED = "user://full_resolution.failed"
const FULL = 100
const SAFE = 75
const SETTLE_SECONDS = 10.0
const STATE = {"percent": FULL, "turn": 0} # shared by every script that loads this file

static func active():
	return OS.get_name() in ["Vita", "PSVita"] or OS.get_environment("MOHH_RESOLUTION_GUARD") == "1"

static func build_info(key, otherwise):
	var file = File.new()
	if file.open("res://assets/profiling/build.json", File.READ) != OK: return otherwise
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	return str(parsed.result.get(key, otherwise)) if parsed.error == OK and parsed.result is Dictionary else otherwise

# Failed runs in a row with this build. A new build starts from zero.
static func failures():
	var file = File.new()
	if not file.file_exists(FAILED) or file.open(FAILED, File.READ) != OK: return 0
	var words = file.get_line().split(" ")
	file.close()
	return int(words[1]) if words.size() == 2 and words[0] == build_info("build_id", "none") else 0

# Once at start-up: the resolution of this run.
static func choose():
	STATE.percent = FULL
	if not active(): return FULL
	var dir = Directory.new()
	var count = failures()
	var died = dir.file_exists(PENDING)
	if died:
		dir.remove(PENDING)
		count += 1
		_write(FAILED, "%s %d" % [build_info("build_id", "none"), count])
	if died or count >= 2: STATE.percent = SAFE
	return STATE.percent

static func begin(what):
	STATE.turn += 1
	if active() and STATE.percent == FULL: _write(PENDING, str(what))

# Call when the menu or the map is up; the marker goes once it has been stable for a while, unless something newer began.
static func settle(tree):
	if not active() or STATE.percent != FULL: return
	var turn = STATE.turn
	yield(tree.create_timer(SETTLE_SECONDS), "timeout")
	if turn != STATE.turn: return
	var dir = Directory.new()
	if dir.file_exists(PENDING): dir.remove(PENDING)
	if dir.file_exists(FAILED): dir.remove(FAILED)

# For boot_debug.log: what the picture really uses, and the memory left (MB; 0 on engines without the readout).
static func report(viewport):
	var free = []
	for kind in [101, 102, 103]: free.append("%.1f" % (VisualServer.get_render_info(kind) / 1048576.0))
	return "%d%% %dx%d free main/video/contiguous MB %s, failed starts %d" % [STATE.percent, viewport.size.x, viewport.size.y, PoolStringArray(free).join("/"), failures()]

static func _write(path, text):
	var file = File.new()
	if file.open(path, File.WRITE) == OK:
		file.store_line(text)
		file.close()
