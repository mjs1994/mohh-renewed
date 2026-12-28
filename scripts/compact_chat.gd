extends Control

var lines = []
var font

func _ready():
	font = load("res://assets/ui/original/mainhud.fnt")
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func set_lines(value):
	lines = value
	update()

func _draw():
	if not font:
		return
	for i in range(lines.size()):
		draw_string(font, Vector2(0, 12 + i * 15), str(lines[i]), Color(0.96, 0.95, 0.9))
