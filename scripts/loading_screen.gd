extends CanvasLayer

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const TexturePolicy = preload("res://scripts/texture_policy.gd")

var artwork
var padded_artwork = false
var vita_texture_storage = OS.get_name() in ["Vita", "PSVita"]
const Coin = preload("res://scripts/loading_coin.gd")
var coin_phase = 0.0
var heroes_2 = false
var title_font
var body_font
var small_font
var fallback = preload("res://assets/ui/original/frontend/bg2.png")
var fallback_header = preload("res://assets/ui/original/loading/2_285.png")

var progress: float = 0.0
var target_progress: float = 0.0
# A skirmish loads in two parts (the map, then the soldiers) that each report 0-1 or 0.85-1 of their own. They share one bar here:
# reported values from `part_from` up to 1 fill the bar from `bar_from` to `bar_to`, and within one load it never moves back.
const MAP_SHARE = 0.63 # measured on a Vita: 57 s for the map, 33 s for seven bots
var part_from = 0.0
var bar_from = 0.0
var bar_to = 1.0
var status_message: String = "INITIALIZING OPERATIONAL THEATER..."
var map_name: String = "MEDAL OF HONOR : HEROES"
var is_active: bool = false
var fade_alpha: float = 1.0
var step_ms = 0 # when the load last got further
const DEAD_AFTER_MS = 120000 # a load that has not moved for this long will not finish

func _init():
	layer = 100

func _ready():
	pause_mode = Node.PAUSE_MODE_PROCESS
	title_font = load("res://assets/ui/original/moh_18.fnt")
	body_font = load("res://assets/ui/original/moh_14.fnt")
	small_font = load("res://assets/ui/original/moh_11.fnt")
	if not body_font:
		body_font = load("res://assets/ui/original/mainhud.fnt")

	if title_font:
		TexturePolicy.nearest(title_font)
	if body_font:
		TexturePolicy.nearest(body_font)
	if small_font:
		TexturePolicy.nearest(small_font)

	var control = Control.new()
	control.rect_min_size = Vector2(960, 544)
	control.rect_size = Vector2(960, 544)
	control.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	control.visible = false
	add_child(control)
	control.connect("draw", self, "_on_draw")
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("LOADING_SCREEN", "_ready initialized")

# Call before the map part when soldiers follow it.
func expect_second_part():
	bar_to = MAP_SHARE

# The second part: keeps the bar where the first one left it. `reported_from` is the lowest value this part will report.
func continue_loading(p_map_name, p_status, map_id, reported_from, share_of_rest = 0.8):
	var reached = progress
	show_loading(p_map_name, p_status, map_id)
	part_from = reported_from
	bar_from = reached
	bar_to = reached + (1.0 - reached) * share_of_rest
	progress = reached
	target_progress = reached

func show_loading(p_map_name = "MEDAL OF HONOR : HEROES", initial_status = "INITIALIZING DEPLOYMENT...", map_id = "2_285"):
	var path = "res://assets/ui/original/loading/" + str(map_id) + ".png"
	var padded_path = "res://assets/ui/original/loading/vita/" + str(map_id) + ".png"
	padded_artwork = vita_texture_storage and ResourceLoader.exists(padded_path)
	if padded_artwork: path = padded_path
	artwork = load(path) if ResourceLoader.exists(path) else null
	coin_phase = 0.0
	heroes_2 = str(map_id).begins_with("h2_")
	map_name = p_map_name
	status_message = initial_status
	progress = 0.0
	target_progress = 0.0
	part_from = 0.0
	bar_from = 0.0
	bar_to = 1.0
	fade_alpha = 1.0
	is_active = true
	_hush(true)
	step_ms = OS.get_ticks_msec()
	var ctrl = get_child(0) as Control
	if is_instance_valid(ctrl):
		ctrl.mouse_filter = Control.MOUSE_FILTER_STOP
		ctrl.visible = true
		ctrl.update()
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("LOADING_SCREEN", "show_loading: " + map_name)

# The match can already be running behind this screen (online, or soldiers being placed): none of it is heard yet.
func _hush(value):
	preload("res://scripts/load_slice.gd").loading(value)
	# A load takes a minute without a button being touched: the Vita must not dim its screen (tools/vita_screen_on.py).
	if OS.get_name() in ["Vita", "PSVita"]: OS.keep_screen_on = value
	var bus = AudioServer.get_bus_index("MOH SFX")
	if bus >= 0: AudioServer.set_bus_mute(bus, value)

func hide_loading():
	is_active = false
	_hush(false)
	var ctrl = get_child(0) as Control
	if is_instance_valid(ctrl):
		ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ctrl.visible = false
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("LOADING_SCREEN", "hide_loading")

func set_progress(p_ratio: float, p_status: String = ""):
	var part = clamp((p_ratio - part_from) / max(0.001, 1.0 - part_from), 0.0, 1.0)
	target_progress = max(progress, lerp(bar_from, bar_to, part))
	progress = target_progress
	step_ms = OS.get_ticks_msec()
	if not p_status.empty():
		status_message = p_status
	var ctrl = get_child(0) as Control
	if is_instance_valid(ctrl):
		ctrl.update()

func _process(delta):
	if not is_active: return
	if OS.get_ticks_msec() - step_ms > DEAD_AFTER_MS:
		if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("LOADING_SCREEN", "gave up at %d%%: %s" % [int(progress * 100), status_message])
		hide_loading()
		return
	coin_phase += delta * Coin.TURN
	get_child(0).update()

func artwork_rect():
	if not artwork: return Rect2(0, 0, 960, 544)
	var size = Vector2(480, 272) if padded_artwork else artwork.get_size()
	var fitted = size * min(960.0 / size.x, 544.0 / size.y)
	return Rect2((Vector2(960, 544) - fitted) * 0.5, fitted)

func _on_draw():
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_on_draw()
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_on_draw()
	_runtime_profiler.add_time("script.loading_ui.draw", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_on_draw():
	if not is_active: return
	var ctrl = get_child(0) as Control
	# The project's 2D stretch already maps this logical canvas to the display.
	# A second viewport-sized scale can crop it on platform-specific viewports.
	ctrl.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	var viewport=ctrl.get_viewport_rect().size
	ctrl.draw_rect(Rect2(Vector2.ZERO,viewport),Color.black)
	# Stretch the original canvas once across the whole viewport.
	var canvas_scale=viewport/Vector2(960,544)
	ctrl.draw_set_transform(Vector2.ZERO,0,canvas_scale)
	if artwork:
		if padded_artwork:
			ctrl.draw_texture_rect_region(artwork, artwork_rect(), Rect2(0, 0, 480, 272))
		else:
			ctrl.draw_texture_rect(artwork, artwork_rect(), false)
	else:
		ctrl.draw_texture_rect(fallback, Rect2(0,98,960,346), false)
		ctrl.draw_texture_rect_region(fallback_header, Rect2(0,0,480,98), Rect2(0,0,240,49))
	var white = Color(0.83,0.84,0.79)
	var gold = Color(0.56,0.49,0.22)
	# Thin, quiet progress meter within the original black footer. Bar, percentage, word and coin are all centred on y = 506.
	ctrl.draw_rect(Rect2(32,501,570,10), Color(0.17,0.18,0.15))
	ctrl.draw_rect(Rect2(34,503,566*clamp(progress,0,1),6), gold)
	ctrl.draw_line(Vector2(32,501.5), Vector2(602,501.5), Color(0.36,0.36,0.27))
	if small_font:
		ctrl.draw_set_transform(Vector2(616,498)*canvas_scale, 0, canvas_scale * 2.0)
		ctrl.draw_string(small_font, Vector2(0,10), "%d%%" % int(round(progress*100)), white)
	if body_font:
		ctrl.draw_set_transform(Vector2(708,504)*canvas_scale, 0, canvas_scale * 2.0)
		ctrl.draw_string(body_font, Vector2(0,10), "LOADING", white)
	ctrl.draw_set_transform(Vector2.ZERO,0,canvas_scale)
	Coin.draw(ctrl, Vector2(904, 506), coin_phase, heroes_2)
	ctrl.draw_set_transform(Vector2.ZERO,0,canvas_scale)
