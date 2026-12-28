extends Reference
# Vita only. The engine draws on a second CPU core (tools/vita_render_thread.py). While user://render_thread.pending exists the
# engine treats a run that dies as a failure of that feature and starts the next one on the old single-thread path.
# The engine covers start-up; this covers map loading and the first seconds of play, where new shaders are compiled.
const PENDING = "user://render_thread.pending"
const FAILED = "user://render_thread.failed"
const STATE = "user://render_thread.txt"
const SETTLE_SECONDS = 10.0

static func threaded():
	if not OS.get_name() in ["Vita", "PSVita"]: return false
	var file = File.new()
	if file.open(STATE, File.READ) != OK: return false
	var on = file.get_line().begins_with("render thread on")
	file.close()
	return on

static func begin(what):
	if not threaded(): return
	var file = File.new()
	if file.open(PENDING, File.WRITE) == OK:
		file.store_line(str(what))
		file.close()

# Call when the map is up; the marker goes once play has been stable for a while.
static func settle(tree):
	if not threaded(): return
	yield(tree.create_timer(SETTLE_SECONDS), "timeout")
	var dir = Directory.new()
	if dir.file_exists(PENDING): dir.remove(PENDING)
	# A full map played: earlier single failures no longer count.
	if dir.file_exists(FAILED): dir.remove(FAILED)
