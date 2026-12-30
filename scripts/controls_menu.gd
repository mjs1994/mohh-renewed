extends Control
# The page where buttons and keys are chosen (bindings.gd), opened from Options over whatever menu is there.
const Bindings = preload("res://scripts/bindings.gd")
const Prompts = preload("res://scripts/menu_prompts.gd")
const TOP = 92
const STEP = 21
var game
var font
var selection = 0
var column = 1 # 1: controller, 2: keyboard and mouse
var waiting = false

static func open(owner):
	var layer = CanvasLayer.new()
	layer.name = "Controls"
	layer.layer = 120
	layer.pause_mode = Node.PAUSE_MODE_PROCESS
	var page = load("res://scripts/controls_menu.gd").new()
	page.game = owner
	layer.add_child(page)
	owner.add_child(layer)
	return page

func _ready():
	font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt")
	mouse_filter = MOUSE_FILTER_IGNORE
	if not _keys(): column = 1
	elif Prompts.mouse_ui(self): column = 2

func _keys(): return not OS.get_name() in ["Vita", "PSVita", "Switch"] and not Prompts.touch_device()
func _count(): return Bindings.ROWS.size() + 2 # then Reset and Back
func _offset(): return Vector2(round((get_viewport_rect().size.x - 960) / 2), 0)
func _box(row): return Rect2(120, TOP + row * STEP, 720, STEP)
func _cell(row, which): return Rect2(420 if which == 1 else 630, TOP + row * STEP, 200, STEP) if _keys() else Rect2(540, TOP + row * STEP, 280, STEP)

func _write(text, at, color, factor = 1.35):
	Prompts.draw_at(self, font, text, at + _offset(), factor, color)

func _draw():
	rect_size = get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, rect_size), Color(0.05, 0.035, 0.02, 1.0))
	_write("CONTROLS", Vector2(480, 30), Color(0.96, 0.94, 0.88), 2.2)
	_write("Controller", Vector2(_cell(0, 1).position.x + _cell(0, 1).size.x / 2, TOP - 20), Color(0.7, 0.7, 0.64))
	if _keys(): _write("Keyboard and Mouse", Vector2(_cell(0, 2).position.x + 100, TOP - 20), Color(0.7, 0.7, 0.64))
	for row in range(_count()):
		var box = _box(row)
		box.position += _offset()
		if row == selection: draw_rect(box, Color(0.6, 0.6, 0.55, 0.3))
		var color = Color(0.96, 0.95, 0.92) if row == selection else Color(0.72, 0.72, 0.68)
		if row >= Bindings.ROWS.size():
			_write("Reset to Default" if row == Bindings.ROWS.size() else "Back", Vector2(480, box.position.y + STEP / 2), color)
			continue
		var entry = Bindings.ROWS[row]
		_write(entry[0], Vector2(260, box.position.y + STEP / 2), color)
		for which in ([1, 2] if _keys() else [1]):
			var kind = "pad" if which == 1 else "key"
			var cell = _cell(row, which)
			var chosen = row == selection and which == column
			if chosen:
				var frame = cell
				frame.position += _offset()
				draw_rect(frame, Color(0.94, 0.94, 0.91), false, 1.5)
			var text = "Left Stick"
			if entry[which] != "":
				var value = Bindings.current(kind, entry[which])
				text = Bindings.unbound(kind, entry[which]) if str(value) in ["-1", ""] else Bindings.label(kind, value)
			if chosen and waiting: text = "Press..."
			_write(text, Vector2(cell.position.x + cell.size.x / 2, box.position.y + STEP / 2), Color(1.0, 0.82, 0.35) if chosen and waiting else color)
	var hint = ("Press a button. Start cancels." if column == 1 else "Press a key or mouse button. Esc cancels.") if waiting else "Choose one and confirm to change it."
	_write(hint, Vector2(480, 530), Color(0.7, 0.7, 0.64), 1.2)

func close():
	get_parent().queue_free()

func _take(value):
	Bindings.assign(selection, "pad" if column == 1 else "key", value)
	for split in get_tree().get_nodes_in_group("split_screen"): split.rebind()
	waiting = false

func _confirm():
	if selection == Bindings.ROWS.size():
		Bindings.reset(game)
		for split in get_tree().get_nodes_in_group("split_screen"): split.rebind()
	elif selection > Bindings.ROWS.size(): close()
	elif Bindings.ROWS[selection][column] != "": waiting = true

func _capture(event):
	if event is InputEventJoypadButton and event.pressed:
		if column == 1 and event.button_index != Bindings.START: _take(event.button_index)
		else: waiting = false
	elif event is InputEventJoypadMotion and column == 1 and event.axis in [JOY_L2, JOY_R2] and event.axis_value > 0.6: _take(event.axis)
	elif event is InputEventKey and event.pressed and not event.echo:
		if column == 2 and event.scancode != KEY_ESCAPE: _take("key:%d" % Prompts.key_at(event))
		else: waiting = false
	elif event is InputEventMouseButton and event.pressed and column == 2 and not event.button_index in [BUTTON_WHEEL_UP, BUTTON_WHEEL_DOWN]:
		_take("mouse:%d" % event.button_index)

func _input(event):
	if event is InputEventAction: return
	get_tree().set_input_as_handled() # nothing below this page hears anything
	if waiting:
		_capture(event)
		update()
		return
	var pad = event is InputEventJoypadButton and event.pressed
	var key = Prompts.key_at(event) if event is InputEventKey and event.pressed else 0
	var switch = OS.get_name() == "Switch"
	if event is InputEventMouseMotion or Prompts.clicked(event):
		var point = event.position - _offset()
		for row in range(_count()):
			if not _box(row).has_point(point): continue
			selection = row
			if _keys() and row < Bindings.ROWS.size(): column = 2 if point.x >= _cell(row, 2).position.x else 1
			if Prompts.clicked(event): _confirm()
	elif pad and event.button_index == JOY_DPAD_UP or key in [KEY_UP, KEY_W]: selection = posmod(selection - 1, _count())
	elif pad and event.button_index == JOY_DPAD_DOWN or key in [KEY_DOWN, KEY_S]: selection = posmod(selection + 1, _count())
	elif _keys() and (pad and event.button_index in [JOY_DPAD_LEFT, JOY_DPAD_RIGHT] or key in [KEY_LEFT, KEY_RIGHT, KEY_A, KEY_D]): column = 3 - column
	elif pad and event.button_index == (JOY_BUTTON_1 if switch else JOY_BUTTON_0) or key in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]: _confirm()
	elif pad and event.button_index in [JOY_BUTTON_0 if switch else JOY_BUTTON_1, Bindings.START] or key == KEY_ESCAPE: close()
	update()
