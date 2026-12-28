extends Control
# "Are you sure" modal drawn exactly like the pause menu's quit prompt (same fonts, layout, brackets and colours),
# used by the main menu on touch devices. Add as a child of a menu; it eats input while shown and emits answered(true/false).
signal answered(yes)
const Style = preload("res://scripts/pause_options_style.gd")
var title = "QUIT"
var prompt = "Are you sure you wish to quit the game?"
var title_font
var selection = 1 # "No" is highlighted first, like a careful default
var press_index = -1

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_STOP
	if title_font == null:
		title_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_18.fnt")
	set_process_input(true)

func _boxes():
	return [Rect2(284, 290, 392, 36), Rect2(284, 326, 392, 36)]

func _draw():
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0, 0, 0, 0.48))
	var modal = Rect2(160, 168, 640, 196)
	draw_rect(modal, Color(0.08, 0.08, 0.07, 0.94))
	draw_rect(modal, Color(0.65, 0.65, 0.59, 0.8), false)
	draw_rect(Rect2(162, 170, 636, 42), Color(0.5, 0.5, 0.45, 0.3))
	draw_string(title_font, Vector2(480 - title_font.get_string_size(title).x / 2, 214), title, Color(0.96, 0.94, 0.88))
	var white = Color(0.94, 0.94, 0.91)
	Style.label(self, prompt, Vector2(480, 246), white, true)
	var boxes = _boxes()
	var labels = ["Yes", "No"]
	var highlighted = press_index if press_index >= 0 else selection
	for i in range(2):
		var box = boxes[i]
		draw_line(Vector2(162, box.position.y), Vector2(798, box.position.y), Color(0.56, 0.54, 0.50, 0.6))
		if highlighted == i:
			draw_rect(box, Color(0.70, 0.69, 0.65, 0.38))
			Style.small_brackets(self, box)
		Style.label(self, labels[i], Vector2(480, box.position.y + 27), preload("res://scripts/menu_selection.gd").text(highlighted == i), true)

func _input(event):
	if not visible: return
	# The wheel, or a finger dragged up and down, moves between the answers as in the pause menu.
	if event is InputEventMouseButton and event.button_index in [BUTTON_WHEEL_UP, BUTTON_WHEEL_DOWN]:
		if event.pressed:
			selection = 1 - selection
			update()
		get_tree().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == BUTTON_LEFT:
		var local = preload("res://scripts/display_layout.gd").local_mouse_event(self, event)
		var boxes = _boxes()
		var hit = -1
		for i in range(2):
			if boxes[i].has_point(local.position): hit = i
		if event.pressed:
			press_index = hit
			update()
		else:
			var chosen = press_index if press_index == hit else -1
			press_index = -1
			update()
			if chosen >= 0: emit_signal("answered", chosen == 0)
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_up") or event.is_action_pressed("ui_down") or (event is InputEventJoypadButton and event.pressed and event.button_index in [JOY_DPAD_UP, JOY_DPAD_DOWN]):
		selection = 1 - selection
		update()
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_1):
		emit_signal("answered", false)
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_accept") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_0):
		emit_signal("answered", selection == 0)
		get_tree().set_input_as_handled()
