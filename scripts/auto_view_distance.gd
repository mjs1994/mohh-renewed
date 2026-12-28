extends Reference
# Keeps the Vita near its 30 FPS lock by trading view distance for frame time.
# The 30 FPS cap hides headroom (a fast frame still takes 33 ms), so the signal is
# missed frames: it steps down quickly when frames miss the budget and creeps
# back up only after a calm stretch. Hitches (loading, GC) are ignored.
const MIN_DISTANCE = 90.0
const START_DISTANCE = 125.0 # a match opens light (fewer first-use shader compiles, lighter first frames) and grows
const STEP_DOWN = 10.0 # minimum step; larger when far above the floor
const STEP_UP = 5.0
const MISS_FACTOR = 1.26 # a missed vsync interval lands well past the budget (42 ms at 30 FPS, 21 ms at 60)
const HITCH_MS = 200.0
const WINDOW = 1.0
const MISS_RATE = 0.08
const CALM_WINDOWS_BEFORE_UP = 6
# With drawing on its own core a late frame is usually late because of game code, which a shorter view cannot help. Where the
# engine reports drawing time (tools/vita_draw_time.py) only that counts: start at the full distance, step down only while
# drawing alone nearly fills the frame, and never go below 150 m. Distance is nearly free: on all 20 maps 175 m draws only 0-6
# more calls than 90 m (~0.13 ms each), so a shorter view never bought back the frames it was cut for.
const DRAW_MIN_DISTANCE = 150.0
const DRAW_MISS = 0.94 # of the frame budget: ~31 ms at 30 FPS
const DRAW_CALM = 0.82 # ~27 ms: room for the extra distance before stepping back up
var window_draw_peak = 0.0
var current = -1.0
var window_time = 0.0
var window_frames = 0
var window_misses = 0
var calm_windows = 0
var changes = 0

func reset():
	current = -1.0
	window_draw_peak = 0.0
	window_time = 0.0
	window_frames = 0
	window_misses = 0
	calm_windows = 0

# Returns the distance to use this frame. `maximum` is the user's chosen distance and
# `target_ms` the frame budget (33.3 for the Vita's 30 FPS lock, 16.7 for a 60 FPS target).
# `draw_ms` is the last frame's drawing time, 0 where the engine does not report it.
func update(delta, maximum, target_ms = 33.3, draw_ms = 0.0):
	var ceiling = float(maximum)
	var by_draw = draw_ms > 0.0
	var lowest = DRAW_MIN_DISTANCE if by_draw else MIN_DISTANCE
	if ceiling <= lowest: return ceiling
	if current < 0.0: current = ceiling if by_draw else min(ceiling, START_DISTANCE)
	elif current > ceiling: current = ceiling
	var ms = delta * 1000.0
	if ms < HITCH_MS:
		window_frames += 1
		if by_draw:
			window_draw_peak = max(window_draw_peak, draw_ms)
			if draw_ms > target_ms * DRAW_MISS: window_misses += 1
		elif ms > target_ms * MISS_FACTOR: window_misses += 1
	window_time += delta
	if window_time >= WINDOW:
		var rate = float(window_misses) / float(max(1, window_frames))
		if rate > MISS_RATE:
			calm_windows = 0
			if current > lowest:
				current = max(lowest, current - max(STEP_DOWN, (current - lowest) * 0.4))
				changes += 1
		elif not by_draw or window_draw_peak < target_ms * DRAW_CALM or current >= ceiling:
			calm_windows += 1
			if calm_windows >= CALM_WINDOWS_BEFORE_UP and current < ceiling:
				current = min(ceiling, current + max(STEP_UP, (ceiling - current) * 0.05))
				calm_windows = 0
				changes += 1
		window_time = 0.0
		window_frames = 0
		window_misses = 0
		window_draw_peak = 0.0
	return current
