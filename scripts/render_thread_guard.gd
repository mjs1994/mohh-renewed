extends Reference
# Vita only. The engine draws on a second CPU core (tools/vita_render_thread.py) and, after a run that ended before it was
# confirmed stable, starts the next one on the old single-thread path: 15-20 frames a second instead of 30. Closing the game
# while it loaded counted as such a run. Drawing on the second core has proved safe, so that record is dropped as soon as
# the game is up. Holding L at start-up, or a file user://render_thread.off, still selects the old path.

static func forget():
	var dir = Directory.new()
	for path in ["user://render_thread.pending", "user://render_thread.failed"]:
		if dir.file_exists(path): dir.remove(path)
