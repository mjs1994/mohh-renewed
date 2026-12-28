extends CanvasLayer
# Draws the world at the PSP's 272 lines while menus and HUD stay sharp. The world gets a small picture of its own that looks
# through the camera in use, and that picture is stretched over the screen, square pixels and all, under everything else.
const LINES = 272
var active = false
var picture
var screen
var attached = RID()

func _init():
	layer = -100

func set_active(value):
	if active == value: return
	active = value
	if active:
		picture = Viewport.new()
		picture.name = "PspWorld"
		picture.render_target_v_flip = true
		picture.usage = Viewport.USAGE_3D
		picture.hdr = false
		picture.handle_input_locally = false
		picture.gui_disable_input = true
		picture.audio_listener_enable_3d = false
		add_child(picture)
		screen = TextureRect.new()
		screen.set_anchors_and_margins_preset(Control.PRESET_WIDE)
		screen.expand = true
		screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
		screen.texture = picture.get_texture()
		screen.texture.flags = 0
		add_child(screen)
	else:
		picture.queue_free()
		screen.queue_free()
		picture = null
		screen = null
	attached = RID()

# Every frame: `wanted` is false while a menu or loading screen covers the world. Returns whether the main view must skip the world.
func refresh(wanted):
	if not active: return false
	var root = get_viewport()
	var shape = root.size
	var size = Vector2(max(1, round(LINES * shape.x / max(1.0, shape.y))), LINES)
	if picture.size != size: picture.size = size
	screen.visible = wanted
	picture.render_target_update_mode = Viewport.UPDATE_ALWAYS if wanted else Viewport.UPDATE_DISABLED
	var camera = root.get_camera()
	var camera_id = camera.get_camera_rid() if is_instance_valid(camera) else RID()
	if camera_id != attached:
		attached = camera_id
		VisualServer.viewport_attach_camera(picture.get_viewport_rid(), camera_id)
	return true
