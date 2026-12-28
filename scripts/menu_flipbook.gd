extends Reference
# The menu's moving backdrop without a video decoder: see tools/make_menu_flipbook.py. Two pictures are kept, and the
# newer one is blended over the older one, so five a second look like a steady drift.
const PATH = "res://assets/ui/original/frontend/menu_backdrop.bin"
const TOO_SLOW_US = 28000 # a picture that takes this long to load would be felt
var file = File.new()
var offsets = []
var rate = 5.0
var clock = 0.0
var index = 0
var older = ImageTexture.new()
var newer = ImageTexture.new()
var ready = false
var slow = 0
var load_us = 0

func open(path = PATH):
	if file.open(path, File.READ) != OK or file.get_buffer(4).get_string_from_ascii() != "FLIP": return false
	rate = float(file.get_32())
	for _i in range(file.get_32() + 1): offsets.append(file.get_32())
	ready = offsets.size() > 2 and _read(0, older) and _read(1, newer)
	index = 1
	return ready

func _read(number, texture):
	var started = OS.get_ticks_usec()
	file.seek(offsets[number])
	var image = Image.new()
	if image.load_jpg_from_buffer(file.get_buffer(offsets[number + 1] - offsets[number])) != OK: return false
	if texture.get_width() == image.get_width(): texture.set_data(image)
	else: texture.create_from_image(image, Texture.FLAG_FILTER)
	load_us = OS.get_ticks_usec() - started
	return true

func advance(delta):
	if not ready: return
	clock += min(delta, 0.1) * rate
	if clock < 1.0: return
	clock -= 1.0
	var spare = older
	older = newer
	newer = spare
	index = (index + 1) % (offsets.size() - 1)
	if not _read(index, newer): ready = false
	slow = slow + 1 if load_us > TOO_SLOW_US else 0
	if slow >= 5:
		ready = false
		print("MENU_FLIPBOOK off: a picture takes %d us" % load_us)

# For films: one picture by its number, without the slow drift from one to the next.
func count(): return offsets.size() - 1
func show(number):
	number = int(clamp(number, 0, count() - 1))
	if number == index: return
	index = number
	_read(number, newer)

func draw(canvas, box):
	if not ready: return
	canvas.draw_texture_rect(older, box, false)
	canvas.draw_texture_rect(newer, box, false, Color(1, 1, 1, clamp(clock, 0.0, 1.0)))
