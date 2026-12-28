extends Node
# Keep the existing menu/HUD design centered while the 3D viewport expands.
const DESIGN = Vector2(960,544)
var game
var menu_layer
static func safe_offset(size): return (size-DESIGN)*0.5
static func background_rect(canvas):
	return Rect2(-safe_offset(canvas.get_viewport_rect().size),canvas.get_viewport_rect().size)
static func local_mouse_event(canvas,event):
	if event is InputEventMouse:
		return event.xformed_by(canvas.get_global_transform_with_canvas().affine_inverse())
	return event
func _ready():
	get_viewport().connect("size_changed",self,"refresh")
	refresh()
func refresh():
	var size=get_viewport().get_visible_rect().size
	var offset=safe_offset(size)
	if has_node("/root/MenuFonts"):
		get_node("/root/MenuFonts").update_sampling(false)
	menu_layer.offset=offset
	var root=game.hud.root
	root.set_anchors_and_margins_preset(Control.PRESET_TOP_LEFT)
	root.rect_position=offset
	root.rect_size=DESIGN
	game.hud.marks.rect_size=DESIGN
	game.hud.apply_touch_layout(offset)
	var feedback=game.hud.feedback
	feedback.set_anchors_and_margins_preset(Control.PRESET_TOP_LEFT)
	feedback.rect_position=-offset
	feedback.rect_size=size
	game.hud.scope_overlay.update()
	game.hud.marks.update()
	game.hud.refresh_cache_size()
	# Results draw in the same 960x544 design space, but live in a separate
	# CanvasLayer from the menus and HUD.
	if is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.results):
		var results=game.game_mode_manager.results
		results.set_anchors_and_margins_preset(Control.PRESET_TOP_LEFT)
		results.rect_position=offset
		results.rect_size=DESIGN
		results.update()
	game.lobby_menu.layout_multiplayer_text()
	for menu in [game.main_menu,game.pause_menu,game.lobby_menu,game.options_menu]: menu.update()
