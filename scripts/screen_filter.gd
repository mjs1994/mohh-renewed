extends Node2D
# Makes the finished picture look like a PSP's LCD or an old CRT television. One quad on the topmost interface layer, multiplied over the picture,
# so it needs no copy of the screen (the Vita's main view cannot be read back since v29) and costs one drawing call.
const MODES = ["Off", "PSP", "CRT"]
var mode = -1
var pattern
var cell = 0

func _ready():
	name = "ScreenFilter"
	material = CanvasItemMaterial.new()
	material.blend_mode = CanvasItemMaterial.BLEND_MODE_MUL
	get_viewport().connect("size_changed", self, "rebuild")

func set_mode(value):
	value = int(clamp(value, 0, MODES.size() - 1))
	if value == mode: return
	mode = value
	rebuild()

# Screen pixels per PSP pixel, always a power of two: the Vita cannot repeat any other texture size. 544 lines: 2, 1080: 4, 2160: 8.
static func cell_size(height):
	return 2 if height < 816 else (4 if height < 1632 else 8)

static func make_pattern(kind, size):
	var image = Image.new()
	image.create(size, size, false, Image.FORMAT_RGB8)
	image.lock()
	for y in range(size):
		for x in range(size):
			var color
			if kind == 1:
				# Warm-to-cool stripes stand in for the LCD's red, green and blue parts; the last column and row are the gaps between pixels.
				color = Color(1.0, 0.98, 0.94) if x < size / 2 else Color(0.95, 0.98, 1.0)
				if x == size - 1: color = color * Color(0.95, 0.95, 0.95)
				if y == size - 1: color = color * Color(0.88, 0.88, 0.88)
			else:
				# Green/magenta phosphor stripes and one dark gap per scan line.
				color = Color(1.0, 0.92, 1.0) if x < size / 2 else Color(0.92, 1.0, 0.92)
				if y >= size - max(1, size / 4): color = color * Color(0.74, 0.74, 0.74)
			image.set_pixel(x, y, color)
	image.unlock()
	var texture = ImageTexture.new()
	texture.create_from_image(image, Texture.FLAG_REPEAT)
	return texture

func rebuild():
	visible = mode > 0
	if not visible: return
	cell = cell_size(get_viewport().size.y)
	pattern = make_pattern(mode, cell)
	update()

func _draw():
	if mode <= 0 or pattern == null: return
	var area = get_viewport().get_visible_rect().size
	var repeats = get_viewport().size / float(cell)
	# The CRT darkens towards its corners, through the corner colours of a coarse grid.
	var columns = 8 if mode == 2 else 1
	var rows = 6 if mode == 2 else 1
	var points = PoolVector2Array()
	var uvs = PoolVector2Array()
	var colors = PoolColorArray()
	var indices = PoolIntArray()
	for y in range(rows + 1):
		for x in range(columns + 1):
			var at = Vector2(float(x) / columns, float(y) / rows)
			points.append(at * area)
			uvs.append(at * repeats)
			var shade = 1.0
			if mode == 2:
				var edge = (at - Vector2(0.5, 0.5)) * 2.0
				shade = 1.0 - 0.34 * pow(edge.length_squared() * 0.5, 1.6)
			colors.append(Color(shade, shade, shade))
	for y in range(rows):
		for x in range(columns):
			var a = y * (columns + 1) + x
			for i in [a, a + 1, a + columns + 1, a + 1, a + columns + 2, a + columns + 1]: indices.append(i)
	VisualServer.canvas_item_add_triangle_array(get_canvas_item(), indices, points, colors, uvs, PoolIntArray(), PoolRealArray(), pattern.get_rid())
