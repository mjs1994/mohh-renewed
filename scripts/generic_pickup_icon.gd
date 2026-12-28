extends Control
# Heroes 1 shows one sign for every weapon, Heroes 2 the weapon itself.
const Style = preload("res://scripts/hud_style.gd")
var style = Style.HEROES1
var weapon_id = "" setget set_weapon
var texture = load("res://assets/ui/hud/csa__c8e5bf7a.png")

var gun

func set_weapon(id):
	if weapon_id == id: return
	weapon_id = id
	update()

func _draw():
	if style == Style.HEROES1:
		draw_texture_rect(texture, Rect2(Vector2.ZERO, rect_size), false)
		return
	gun = Style.gun(weapon_id) # kept: a picture nobody holds is gone before it is drawn
	var size = gun.get_size() * 2.0
	draw_texture_rect(gun, Rect2((rect_size - size) * 0.5, size), false)
