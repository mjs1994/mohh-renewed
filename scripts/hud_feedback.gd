extends Control

var hit_time = 0.0
var kill_time = 0.0
var damage_time = 0.0
var hits = [] # [where from (0 = ahead, clockwise), seconds left]: every side one was hit from shows at once
const HIT_SECONDS = 0.8
const Style = preload("res://scripts/hud_style.gd")
var style = Style.HEROES1
var hit_fan = load("res://assets/ui/hud/hit_indicator.png")
var helmet = [load("res://assets/ui/original/icons/icon_headshot.png"), Style.art("icon_headshot")]
var headshot_time = 0.0
var font

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	font = load("res://assets/ui/original/moh_18.fnt")

func show_hitmarker(lethal=false):
	hit_time = max(hit_time, 0.68 if lethal else 0.18)
	if lethal: kill_time=0.68
	update()

func show_damage_direction(attacker_position, player):
	var world_direction = attacker_position - player.camera.global_transform.origin
	var local_direction = player.global_transform.basis.xform_inv(world_direction)
	var angle = atan2(local_direction.x, -local_direction.z)
	for hit in hits.duplicate():
		if abs(wrapf(hit[0] - angle, -PI, PI)) < 0.35: hits.erase(hit)
	if hits.size() >= 6: hits.pop_front()
	hits.append([angle, HIT_SECONDS])
	damage_time = 0.8
	update()

func show_headshot():
	headshot_time = 1.5
	show_hitmarker()

func show_damage_flash():
	damage_time = 0.8
	update()

func _process(delta):
	var was_visible = hit_time > 0.0 or damage_time > 0.0 or headshot_time > 0.0
	hit_time = max(0.0, hit_time - delta)
	kill_time = max(0.0,kill_time-delta)
	damage_time = max(0.0, damage_time - delta)
	headshot_time = max(0.0, headshot_time - delta)
	if damage_time <= 0.0: hits.clear()
	for hit in hits.duplicate():
		hit[1] -= delta
		if hit[1] <= 0.0: hits.erase(hit)
	if was_visible:
		update()

func _draw():
	var center = rect_size * 0.5
	if hit_time > 0.0:
		var alpha = clamp(hit_time / 0.18, 0.0, 1.0)
		var color = Color(1.0,0.12,0.08,alpha) if kill_time>0.0 else Color(0.98, 0.96, 0.88, alpha)
		for sx in [-1.0, 1.0]:
			for sy in [-1.0, 1.0]:
				draw_line(center + Vector2(sx * 5, sy * 5), center + Vector2(sx * 12, sy * 12), color, 1.5, true)
	if damage_time > 0.0 and style == Style.HEROES1:
		draw_rect(Rect2(Vector2.ZERO, rect_size), Color(0.58, 0.035, 0.018, clamp(damage_time / HIT_SECONDS, 0.0, 1.0) * 0.20))
		# The original's red fan, 54 of its pixels from the middle, on the side the hit came from.
		for hit in hits:
			draw_set_transform(center, hit[0], Vector2.ONE)
			draw_texture_rect(hit_fan, Rect2(-83, -218, 166, 114), false, Color(1, 1, 1, clamp(hit[1] / HIT_SECONDS, 0.0, 1.0)))
		draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	if headshot_time > 0.0:
		var place = Style.PLACES[style].headshot
		draw_texture_rect(helmet[style], Rect2(place.position - rect_position, place.size), false, Color(1, 1, 1, clamp(headshot_time * 2.0, 0.0, 1.0)))
