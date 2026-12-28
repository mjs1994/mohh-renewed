extends Reference
# Protects the frame rate from bot AI: every bot's tick period is multiplied by `scale`. When frames
# keep missing the budget while bots exist, the scale steps up (bots think and move less often, still
# interpolated); when frames are healthy for a while it steps back down. Bots get slower and less sharp
# under load instead of the whole game falling to 4-8 FPS (measured: ~46 ms of AI for 4 live bots on Vita).
const SCALES = [1.0, 1.5, 2.0, 3.0, 4.0]
const MISS_FACTOR = 1.26
const HITCH_MS = 800.0
const WINDOW = 1.0
const MISS_RATE_UP = 0.25
const MISS_RATE_OK = 0.05
const CALM_WINDOWS_BEFORE_DOWN = 8
var level = 0
var window_time = 0.0
var window_frames = 0
var window_misses = 0
var calm_windows = 0
var scale = 1.0

func reset():
	level = 0
	scale = 1.0
	window_time = 0.0
	window_frames = 0
	window_misses = 0
	calm_windows = 0

func update(delta, target_ms, bots_present):
	if not bots_present:
		if level != 0 or window_frames != 0: reset()
		return scale
	var ms = delta * 1000.0
	if ms < HITCH_MS:
		window_frames += 1
		if ms > target_ms * MISS_FACTOR: window_misses += 1
	window_time += delta
	if window_time >= WINDOW:
		var rate = float(window_misses) / float(max(1, window_frames))
		if rate > MISS_RATE_UP:
			calm_windows = 0
			if level < SCALES.size() - 1: level += 1
		elif rate <= MISS_RATE_OK:
			calm_windows += 1
			if calm_windows >= CALM_WINDOWS_BEFORE_DOWN and level > 0:
				level -= 1
				calm_windows = 0
		else:
			calm_windows = 0
		scale = SCALES[level]
		window_time = 0.0
		window_frames = 0
		window_misses = 0
	return scale
