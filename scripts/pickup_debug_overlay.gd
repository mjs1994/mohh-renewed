extends Control
var freecam
var geometry
var points = []
func _ready():
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	geometry = ImmediateGeometry.new()
	geometry.set_as_toplevel(true)
	var mat = SpatialMaterial.new()
	mat.flags_unshaded = true
	mat.flags_no_depth_test = true
	mat.vertex_color_use_as_albedo = true
	geometry.material_override = mat
	add_child(geometry)
func reset():
	points.clear()
	geometry.clear()
	geometry.visible = false
	update()
func color(point):
	if not point.enabled:
		return Color(0.5, 0.5, 0.5)
	return {"health": Color(1, 0.35, 0.3), "ammo": Color(0.9, 0.8, 0.25), "rocket": Color(1, 0.6, 0.2), "grenade": Color(0.4, 1, 0.4)}.get(point.type, Color.white)
func _process(_delta):
	visible = freecam.is_active and freecam.show_pickups and freecam.overlay.visible
	geometry.visible = visible
	if not visible:
		return
	var editor = freecam.point_editor
	var manager = freecam.game.pickup_manager
	points = editor.pickup_draft if editor.editing and editor.edit_kind == "pickups" else manager.records
	geometry.clear()
	geometry.begin(Mesh.PRIMITIVE_LINES)
	for point in points:
		geometry.set_color(color(point))
		var p = Vector3(point.position[0], point.position[1], point.position[2])
		for axis in [Vector3.RIGHT, Vector3.UP, Vector3.FORWARD]:
			geometry.add_vertex(p - axis * 0.3)
			geometry.add_vertex(p + axis * 0.3)
		geometry.add_vertex(p)
		geometry.add_vertex(p + Vector3(0, 0.8, 0))
	geometry.end()
	update()
func _draw():
	if not visible:
		return
	var font = get_font("")
	for point in points:
		var p = Vector3(point.position[0], point.position[1], point.position[2]) + Vector3(0, 0.8, 0)
		if freecam.is_position_behind(p) or freecam.global_transform.origin.distance_to(p) > 90:
			continue
		var editor = freecam.point_editor
		if editor.editing and (editor.selected.empty() or editor.selected.id != point.id):
			continue
		var amount = "one magazine" if point.amount == 0 else str(point.amount)
		var text = "%s | %s +%s | %.0fs%s" % [point.id, point.type.to_upper(), amount, point.respawn, " [disabled]" if not point.enabled else ""]
		var item = freecam.game.pickup_manager.items.get(point.id)
		if is_instance_valid(item) and item.cooldown > 0:
			text += " [returns %.1fs]" % item.cooldown
		var position = freecam.unproject_position(p)
		var rect = Rect2(position - Vector2(font.get_string_size(text).x * 0.5, 18), font.get_string_size(text) + Vector2(8, 6))
		draw_rect(rect, Color(0.02, 0.02, 0.02, 0.9))
		draw_string(font, rect.position + Vector2(4, 16), text, color(point))
