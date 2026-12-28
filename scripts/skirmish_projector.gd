extends Control
# The Skirmish screen's slide projector, from the original's own art and timing (measured in the running game):
# the lamp alternates between two brightnesses, and a new map's slide slides in: the old one leaves to the left,
# the bare lamp shows, then the new picture arrives out of focus and sharpens.
const ART = "res://assets/ui/original/netcore/ScrSkirmishSettings_ScrSkirmishSettings_%d.png"
const SLIDE_AT = Vector2(56, 98) # of 960 x 544; everything is drawn at twice the PSP's size
const LEAVE = 0.22
const BARE = 0.18
const FOCUS = 0.40
# Seconds bright, dark, bright, dark: two frames lit, then one or two not, at the PSP's 30 frames.
const FLICKER = [0.0667, 0.0333, 0.0667, 0.0667]
const GLOW = 0.4

var screen = load(ART % 7)
var glow = TextureRect.new()
var shown = null
var wanted = null
var clock = 0.0
var step = 0
var step_left = 0.0

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = MOUSE_FILTER_IGNORE
	glow.texture = load(ART % 4)
	glow.expand = true
	glow.rect_size = Vector2(638, 544)
	glow.mouse_filter = MOUSE_FILTER_IGNORE
	glow.modulate.a = 0.0
	add_child(glow)

static func pictures(map_id):
	var path = "res://assets/ui/original/frontend/slides/%s_%s.png"
	if not ResourceLoader.exists(path % [map_id, "f"]): return null
	return [load(path % [map_id, "f"]), load(path % [map_id, "b"]), map_id]

func show_map(map_id, at_once = false):
	if wanted != null and wanted[2] == map_id and not at_once: return
	var leaving = wanted if clock >= LEAVE + BARE else shown
	wanted = pictures(map_id)
	if at_once or leaving == null:
		shown = null
		clock = LEAVE + BARE + (FOCUS if at_once else 0.0)
	else:
		shown = leaving
		# pressing on through the maps: the last one never got to the screen, so nothing has to leave again
		clock = 0.0 if clock >= LEAVE + BARE else max(clock, 0.0)
	update()

func _process(delta):
	if not is_visible_in_tree(): return
	step_left -= delta
	if step_left <= 0.0:
		step = (step + 1) % FLICKER.size()
		step_left = max(0.0, step_left + FLICKER[step])
		glow.modulate.a = GLOW if step % 2 == 0 else 0.0
	if clock < LEAVE + BARE + FOCUS:
		clock += delta
		update()

func _slide(texture, share = 1.0, alpha = 1.0):
	var size = Vector2(180, 202)
	draw_texture_rect_region(texture, Rect2(SLIDE_AT, Vector2(size.x * 2 * share, size.y * 2)), Rect2(0, 0, size.x * share, size.y), Color(1, 1, 1, alpha))

func _draw():
	draw_texture_rect(screen, Rect2(0, 0, 670, 544), false)
	if clock < LEAVE:
		if shown: _slide(shown[0], 1.0 - clock / LEAVE)
	elif wanted and clock >= LEAVE + BARE:
		var sharp = clamp((clock - LEAVE - BARE) / FOCUS, 0.0, 1.0)
		if sharp < 1.0: _slide(wanted[1], 1.0, min(1.0, sharp * 5.0))
		if sharp > 0.25: _slide(wanted[0], 1.0, smoothstep(0.25, 1.0, sharp))
