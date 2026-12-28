extends Control
# Heroes 2 has no health bar: the picture closes in dark red from its edges the more one is hurt, and the side a hit came from
# flares up. Lies below the rest of the display, across the whole screen.
const Style = preload("res://scripts/hud_style.gd")
const DARK = Color8(80, 4, 3)
const FLARE = Color8(170, 8, 6)
var hud
var shown = 0.0 # how far the edges have closed in, 0..1
var drawn = 0.0
var corner = Style.art("healthmask_corner")
var middle = Style.art("healthmask_middle")
var hit_corner = Style.art("hitcorner")
var hit_edge = Style.art("hitedge")

func _init():
	name = "Wounds"
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _process(delta):
	var active = hud.style == Style.HEROES2 and is_instance_valid(hud.player)
	var wanted = 1.0 - clamp(float(hud.player.health) / float(hud.player.max_health), 0.0, 1.0) if active else 0.0
	shown = move_toward(shown, wanted, delta * 3.0) if active else 0.0
	if rect_size != hud.feedback.rect_size or rect_position != hud.feedback.rect_position:
		rect_position = hud.feedback.rect_position
		rect_size = hud.feedback.rect_size
	var flaring = active and not hud.feedback.hits.empty()
	if abs(shown - drawn) > 0.01 or (shown == 0.0 and drawn != 0.0) or flaring or was_flaring: update()
	was_flaring = flaring

var was_flaring = false

# One picture, given for the top left or the top, laid at any corner or side by mirroring.
func _piece(texture, size, side, colour):
	var place = Vector2(0.0 if side.x < 0 else (rect_size.x if side.x > 0 else rect_size.x * 0.5), 0.0 if side.y < 0 else (rect_size.y if side.y > 0 else rect_size.y * 0.5))
	if side.x != 0 and side.y != 0:
		draw_set_transform(place, 0.0, Vector2(-side.x, -side.y))
		draw_texture_rect(texture, Rect2(Vector2.ZERO, size), false, colour)
	else:
		draw_set_transform(place, side.angle() + PI / 2, Vector2.ONE)
		draw_texture_rect(texture, Rect2(Vector2(-size.x * 0.5, 0), size), false, colour)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw():
	drawn = shown
	if hud.style != Style.HEROES2: return
	var zoom = Vector2(rect_size.x / 960.0, rect_size.y / 544.0)
	if shown > 0.01:
		var colour = Color(DARK.r, DARK.g, DARK.b, min(0.96, shown * 1.15))
		for x in [-1, 1]:
			for y in [-1, 1]: _piece(corner, Vector2(368, 272) * zoom, Vector2(x, y), colour)
		# Exactly the room the corners leave: an overlap of the two shows as a darker line.
		for y in [-1, 1]: _piece(middle, Vector2(960 - 2 * 368, 100) * zoom, Vector2(0, y), colour)
	for hit in hud.feedback.hits:
		var colour = Color(FLARE.r, FLARE.g, FLARE.b, clamp(hit[1] / hud.feedback.HIT_SECONDS, 0.0, 1.0) * 0.85)
		var sector = int(round(hit[0] / (PI / 4))) # 0 = ahead, clockwise
		var side = Vector2(round(sin(sector * PI / 4)), -round(cos(sector * PI / 4)))
		if side.x != 0 and side.y != 0: _piece(hit_corner, Vector2(244, 142), side, colour)
		else: _piece(hit_edge, Vector2(206, 86), side, colour)
