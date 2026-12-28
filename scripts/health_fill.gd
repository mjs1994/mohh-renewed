extends Control
# Heroes 1: the health bar with the sprint bar in its frame. Heroes 2: the upright sprint bar; health is shown by the red edges
# (hud_wounds.gd) and comes back (health_regen.gd, and the campaign's own).
const Style = preload("res://scripts/hud_style.gd")
var style = Style.HEROES1
var health_ratio = 1.0
var stamina
var pulse_time = 0.0
var recessed = preload("res://assets/ui/hud/heal_76833cb6.png")
var frame = preload("res://assets/ui/hud/heal_b48f659f.png")
var fill_texture = preload("res://assets/ui/hud/heat_956ca8c4.png")
var medkit = load("res://assets/ui/hud/medkit.png")
var sprint_frame = Style.art("sprint_frame")
var sprint_fill = Style.art("sprint_fill")

func health_color():
	if health_ratio > 2.0/3.0: return Color(0.12, 0.38, 0.10)
	if health_ratio > 1.0/3.0: return Color(0.67, 0.47, 0.12)
	return Color(0.58, 0.065, 0.045)

var pulse_redraw = 0.0
var redraw_interval = 1.0 / 15.0 if OS.get_name() in ["Vita", "PSVita", "Switch"] else 0.0

func _process(delta):
	pulse_time += delta
	if health_ratio > 1.0/3.0 or style == Style.HEROES2: return
	pulse_redraw += delta
	if pulse_redraw < redraw_interval: return
	pulse_redraw = 0.0
	update()

func _draw():
	if style == Style.HEROES2:
		draw_texture_rect(sprint_frame, Rect2(0, 0, 14, 80), false)
		var left = 72.0 * clamp(stamina.stamina_ratio, 0.0, 1.0) if is_instance_valid(stamina) else 72.0
		if left > 0: draw_texture_rect(sprint_fill, Rect2(4, 76 - left, 6, left), false)
		return
	# Original recessed divisions sit BEHIND the continuous coloured fill.
	draw_texture_rect(recessed, Rect2(20, 8, 140, 32), false)
	var width = 132.0 * clamp(health_ratio, 0.0, 1.0)
	if width > 0:
		var tint = health_color()
		if health_ratio <= 1.0/3.0:
			tint.a = 0.20 + 0.80 * (0.5 + 0.5 * sin(pulse_time * 10.0))
		for row in range(16):
			var inset = 0.0
			if health_ratio >= 0.999:
				var edge_distance = max(0.0, 6.0 - min(float(row), 15.0-float(row)))
				inset = 6.0 - sqrt(max(0.0, 36.0-edge_distance*edge_distance))
			draw_texture_rect_region(fill_texture, Rect2(22, 10+row, max(0.0,width-inset), 1), Rect2(0, row*12.0/16.0, 4, 12.0/16.0), tint)
	if is_instance_valid(stamina) and stamina.visible:
		stamina.draw_bar(self, Rect2(20, 28, 132, 6))
	draw_texture_rect(frame, Rect2(20, 8, 140, 32), false)
	draw_texture_rect(medkit, Rect2(0, 0, 42, 46), false)
