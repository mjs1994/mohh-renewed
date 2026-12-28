extends Reference
# The originals' turning loading mark: Heroes 1 has the medal (Allied face, Axis face), Heroes 2 the OSS shield.
# Each sheet holds one turn as 24 pictures of 40x40, eight to a row.
const HEROES_1 = preload("res://assets/ui/original/loading/medal_h1.png")
const HEROES_2 = preload("res://assets/ui/original/loading/medal_h2.png")
const FRAMES = 24
const TURN = TAU * 30.0 / FRAMES # radians a second: the originals show thirty pictures a second

# Draws it with its middle at `middle`. 80 is twice the originals' 40, as the screen is twice the PSP's.
static func draw(on, middle, phase, heroes_2 = false, size = 80.0):
	var frame = int(fposmod(phase, TAU) / TAU * FRAMES + 0.001) % FRAMES
	on.draw_texture_rect_region(HEROES_2 if heroes_2 else HEROES_1, Rect2(middle - Vector2(size, size) * 0.5, Vector2(size, size)), Rect2(frame % 8 * 40, frame / 8 * 40, 40, 40))
