extends Control
var stamina_ratio = 1.0
var embedded = false
var texture = preload("res://assets/ui/hud/heal_0f7b307e.png")
func _draw():
	if not embedded: draw_bar(self, Rect2(Vector2.ZERO, rect_size))

func draw_bar(canvas, box):
	canvas.draw_rect(box, Color(0.14, 0.15, 0.13))
	var ratio = clamp(stamina_ratio, 0.0, 1.0)
	if ratio > 0:
		canvas.draw_texture_rect_region(texture, Rect2(box.position, Vector2(box.size.x * ratio, box.size.y)), Rect2(0, 0, texture.get_width() * ratio, texture.get_height()), Color(0.84, 0.85, 0.81))
