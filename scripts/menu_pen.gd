extends Reference
# Draws pages in the originals' own 480 x 272 units with their pictures and fonts (tools/export_campaign_menus.py), and remembers
# what can be clicked or touched. Pictures are loaded when first drawn and let go with the pen.
const Prompts = preload("res://scripts/menu_prompts.gd")
const Ink = preload("res://scripts/comms_text.gd")
const FOLDER = "res://assets/ui/menu/"
const GOLD = Color8(229, 147, 0)
const YELLOW = Color8(255, 175, 2)
const DARK = Color8(50, 50, 50)
const RED = Color8(132, 0, 0)
var canvas
var game = "h1"
var pictures = {}
var fonts = {}
var hot = [] # [[Rect2, action, value], ...], the last one on top
var shift = Vector2.ZERO # where a part of the page that is drawn on a node of its own begins, in pixels

func begin(on, which):
	canvas = on
	game = which
	hot = []
	shift = Vector2.ZERO
	_plain()

func finish(): canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
func _plain(): canvas.draw_set_transform(-shift, 0, Vector2(2, 2))

func pic(name, folder = ""):
	var path = FOLDER + (game if folder == "" else folder) + "/" + str(name) + ".png"
	if not pictures.has(path): pictures[path] = load(path) if ResourceLoader.exists(path) else null
	return pictures[path]

func font(name):
	var path = FOLDER + game + "/" + name + ".fnt"
	if not fonts.has(path): fonts[path] = preload("res://scripts/menu_font.gd").load_font(path)
	return fonts[path]

# A negative scale mirrors; x, y is always the left upper corner.
func draw(name, x, y, tint = Color.white, sx = 1.0, sy = 1.0):
	var texture = pic(name) if name is String else name
	if texture == null: return
	canvas.draw_texture_rect(texture, Rect2(Vector2(x, y), texture.get_size() * Vector2(sx, sy)), false, tint)

func box(x, y, w, h, colour): canvas.draw_rect(Rect2(x, y, w, h), colour)

# Over everything, also beside the 16:9 page.
func cover(colour):
	canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	canvas.draw_rect(preload("res://scripts/display_layout.gd").background_rect(canvas), colour)
	_plain()

func wide(face, words, size = 1.0): return font(face).get_string_size(str(words)).x * size

# align 0 left, 1 right, 2 centred in w. y is the top of the letters' line, as in the layouts.
func words(face, words, x, y, colour = Color.white, w = 0.0, align = 0, size = 1.0):
	words = str(words)
	var letters = font(face)
	if align == 1: x += w - letters.get_string_size(words).x * size
	elif align == 2: x += (w - letters.get_string_size(words).x * size) / 2.0
	canvas.draw_set_transform(Vector2(round(x * 2.0), round((y + (3.0 if game == "h1" else 2.0)) * 2.0)) - shift, 0, Vector2(2, 2) * size)
	canvas.draw_string(letters, Vector2(0, letters.get_ascent()), words, colour)
	_plain()

# The same, narrowed until it fits.
func fitted(face, words, x, y, colour, w, align = 0, size = 1.0):
	words(face, words, x, y, colour, w, align, size * min(1.0, w / max(1.0, wide(face, words, size))))

func lines(face, text, w, size = 1.0):
	var result = []
	for part in str(text).split("\n"):
		var line = ""
		for word in part.split(" "):
			var longer = word if line == "" else line + " " + word
			if line != "" and wide(face, longer, size) > w:
				result.append(line)
				line = word
			else: line = longer
		result.append(line)
	return result

func paragraph(face, text, x, y, colour, w, step, align = 0, size = 1.0):
	for line in lines(face, text, w, size):
		words(face, line, x, y, colour, w, align, size)
		y += step
	return y

func spot(x, y, w, h, action, value = 0): hot.append([Rect2(x, y, w, h), action, value])

# What lies under a point of the 960 x 544 page.
func at(point):
	for i in range(hot.size() - 1, -1, -1): if hot[i][0].has_point(point / 2.0): return hot[i]
	return null

const KEYS = {"cancel": "ESC", "accept": "ENTER", "details": "TAB"}
const GLYPHS = {"cancel": "C", "accept": "A", "details": "D"}

func _glyph(letter, x, y, colour):
	var icons = load("res://assets/ui/original/auxgraph.fnt") if game == "h1" else font("auxgraph")
	canvas.draw_set_transform(Vector2(x, y) * 2.0 - shift, 0, Vector2(2, 2))
	canvas.draw_string(icons, Ink.offset(icons, letter), letter, colour)
	_plain()

# What the buttons do: [["SELECT", "accept"], ...]. Heroes lists them in the right upper corner, Heroes 2 in a row at the bottom.
func prompts(list, y = 0.0, ink = Color.white, x = -1.0):
	var mouse = Prompts.mouse_ui(canvas)
	var touch = Prompts.touch_prompts()
	if game == "h1":
		for i in range(list.size()):
			var width = wide("moh_8", list[i][0])
			var row = 16.0 + i * 12.0
			if mouse or touch:
				var key = "" if touch else KEYS[list[i][1]]
				var all = width + (0.0 if key == "" else wide("moh_8", key) + 8.0) + 12.0
				row = 14.0 + i * (21.0 if touch else 17.0)
				var tall = 18.0 if touch else 14.0
				var place = Rect2(470 - all, row - tall / 2.0, all, tall)
				var over = mouse and place.has_point(canvas.get_local_mouse_position() / 2.0)
				canvas.draw_rect(place, Color(0.56, 0.55, 0.50, 0.75) if over else Color(0.05, 0.055, 0.05, 0.72))
				canvas.draw_rect(place, Color(0.65, 0.65, 0.59, 0.8), false, 0.75)
				words("moh_8", list[i][0], place.position.x + 6.0, row - 6.0)
				words("moh_8", key, place.end.x - 6.0 - wide("moh_8", key), row - 6.0, Color(0.62, 0.62, 0.57))
				spot(place.position.x, place.position.y, all, tall, list[i][1])
			else:
				words("moh_8", list[i][0], 455.5 - width, row - 7.0)
				_glyph(GLYPHS[list[i][1]], 464, row, Color.white)
		return
	if touch:
		var across = -10.0
		for item in list: across += wide("typewriter_13", item[0]) + 24.0
		var left = 468.0 - across if x < 0 else x
		var middle = 258.0 if y == 0.0 else y
		for item in list:
			var place = Rect2(left, middle - 10.0, wide("typewriter_13", item[0]) + 14.0, 20.0)
			canvas.draw_rect(place, Color(0.05, 0.055, 0.05, 0.82))
			canvas.draw_rect(place, Color(0.65, 0.65, 0.59, 0.9), false, 0.75)
			words("typewriter_13", item[0], left + 7.0, middle - 8.5)
			spot(place.position.x - 3, place.position.y - 4, place.size.x + 6, 28, item[1])
			left = place.end.x + 10.0
		return
	var total = -14.0
	for item in list: total += wide("typewriter_13", item[0]) + 19.0 + (max(0.0, wide("futura_11", KEYS[item[1]]) - 6.0) if mouse else 0.0) + 14.0
	var from = 468.0 - total if x < 0 else x
	if y == 0.0: y = 258.0
	for item in list:
		var width = wide("typewriter_13", item[0])
		var start = from
		if mouse:
			var key = wide("futura_11", KEYS[item[1]]) + 6.0
			canvas.draw_rect(Rect2(from - 1, y - 6, key, 12), Color(ink.r, ink.g, ink.b, 0.75), false, 0.75)
			words("futura_11", KEYS[item[1]], from + 2, y - 7.5, ink)
			from += key + 5.0
		else:
			_glyph(GLYPHS[item[1]], from + 6, y, ink)
			from += 19.0
		words("typewriter_13", item[0], from, y - 8.5, ink)
		from += width
		spot(start - 4, y - 8, from - start + 8, 16, item[1])
		from += 14.0
