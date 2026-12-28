extends Control
# One sheet of a page drawn with menu_pen.gd. The engine keeps what was drawn, so only the sheet whose content moves is drawn anew:
# writing a whole page takes a Vita some thirty milliseconds.
var owner_menu
var part = ""

static func add(menu, name, below = false):
	var sheet = load("res://scripts/page_layer.gd").new()
	sheet.owner_menu = menu
	sheet.part = name
	sheet.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.show_behind_parent = below
	sheet.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	menu.add_child(sheet)
	return sheet

func _draw(): owner_menu.draw_part(self, part)
