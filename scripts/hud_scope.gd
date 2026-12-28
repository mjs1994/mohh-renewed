extends Control
var hud
const SCOPES = {
	"rifle_enfieldScoped_gun_geo": preload("res://assets/ui/original/scopes/over_f176b5f3.png"),
	"rifle_gewehrScoped_gun_geo": preload("res://assets/ui/original/scopes/over_9ca8a74f.png"),
	"misc_panzerschrek_gun_geo": preload("res://assets/ui/original/scopes/over_88f041d3.png")
}
func _ready():
	for texture in SCOPES.values():
		preload("res://scripts/texture_policy.gd").nearest(texture)
func _draw():
	if not is_instance_valid(hud) or not hud.is_scoped_aiming or not is_instance_valid(hud.player):
		return
	var id = hud.player.weapons[hud.player.current_weapon].id
	if SCOPES.has(id):
		# Cover only the area OUTSIDE the original scope art. Its transparent
		# sight opening must show the world, never a black backing rectangle.
		for bar in surround_rects(get_viewport_rect().size): draw_rect(bar,Color.black)
		draw_texture_rect(SCOPES[id], Rect2(Vector2.ZERO, preload("res://scripts/display_layout.gd").DESIGN), false)

static func surround_rects(size):
	var design=Vector2(960,544)
	var offset=(size-design)*.5
	var bars=[]
	if offset.x>0:
		bars += [Rect2(-offset.x,-offset.y,offset.x,size.y),Rect2(design.x,-offset.y,offset.x,size.y)]
	if offset.y>0:
		bars += [Rect2(0,-offset.y,design.x,offset.y),Rect2(0,design.y,design.x,offset.y)]
	return bars
