extends Control
# The PSP's ring of twelve dashes, one lit, over a darkened page while something is being waited for. A node of its own: only this is drawn in every picture.
const CANCEL = Rect2(388, 336, 184, 44)
const DASHES = 12
const STEP_TIME = 0.1 # seconds the light rests on one dash
const RADIUS = 42.0 # to the middle of a dash
var menu # draws the words and the button in its own look
var title = ""
var step = ""
var turned = 0.0
var dash = _box(Color("147aab"))
var lit = _box(Color(1, 1, 1))
var glow = _box(Color(1, 1, 1, 0.14))

func _init():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false

static func _box(color):
	var box = StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(2)
	return box

# The light goes round clockwise from the top.
func lit_dash():
	return int(turned / STEP_TIME) % DASHES

func _draw_ring(middle):
	for i in range(DASHES):
		draw_set_transform(middle, TAU * i / DASHES, Vector2.ONE) # each dash is drawn as the top one, turned
		var box = Rect2(-2.5, -RADIUS - 8.0, 5.0, 16.0)
		if i == lit_dash():
			for grow in [4.0, 2.0]: draw_style_box(glow, box.grow(grow))
			draw_style_box(lit, box.grow(0.5))
		else: draw_style_box(dash, box)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func show_wait(new_title, new_step):
	title = new_title
	step = new_step
	if not visible: turned = 0.0
	visible = true
	update()

func _process(delta):
	if not visible: return
	turned += min(delta, 0.1)
	update()

func _draw():
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0, 0, 0, 0.72))
	draw_rect(Rect2(230, 134, 500, 266), Color(0.035, 0.043, 0.047)) # solid, or the form shows through the ring
	_draw_ring(Vector2(480, 204))
	menu.centred(self, title, 284, 2.0)
	menu.centred(self, step + "...".substr(0, 1 + int(turned * 2.5) % 3), 316, 1.5, Color(0.8, 0.84, 0.86), step + "...")
	draw_style_box(menu.lobby.highlight_style, CANCEL)
	menu.centred(self, "CANCEL", 367, 2.0, preload("res://scripts/menu_selection.gd").button_text(true))
