extends Control

var freecam = null
var geometry = null
var points = []
var timer = 0.0
var revision = -1
var map_id = ""

func _ready():
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	geometry = ImmediateGeometry.new()
	geometry.set_as_toplevel(true)
	var material = SpatialMaterial.new()
	material.flags_unshaded = true
	material.flags_no_depth_test = true
	material.vertex_color_use_as_albedo = true
	geometry.material_override = material
	add_child(geometry)

func reset():
	points.clear()
	revision = -1
	geometry.clear()
	geometry.visible = false
	update()

func color(point):
	if not point.enabled:
		return Color(0.6, 0.6, 0.6)
	if not point.resolved.ok:
		return Color(1, 0.3, 0.2)
	if point.team == "allies":
		return Color(0.3, 0.7, 1)
	if point.team == "axis":
		return Color(1, 0.65, 0.2)
	return Color(0.5, 1, 0.5)

func _process(delta):
	var enabled = is_instance_valid(freecam) and freecam.is_active and freecam.show_spawns and freecam.overlay.visible
	visible = enabled
	geometry.visible = enabled
	if not enabled:
		return
	var map = freecam.game.recovered_map
	var editor = freecam.point_editor
	timer -= delta
	if timer <= 0 or map_id != str(map.map_id) or revision != GameplayEdits.revision(map.map_id) or (editor.editing and editor.edit_kind == "spawns"):
		timer = 0.5
		map_id = str(map.map_id)
		revision = GameplayEdits.revision(map.map_id)
		points = editor.spawn_draft.duplicate(true) if editor.editing and editor.edit_kind == "spawns" else map.get_spawn_records()
		var excluded = freecam.game.bot_manager.navigation_exclusions()
		for point in points:
			var p = point.position
			point["resolved"] = map.resolve_spawn_position(Vector3(p[0], p[1], p[2]), excluded)
	geometry.clear()
	geometry.begin(Mesh.PRIMITIVE_LINES)
	for point in points:
		geometry.set_color(color(point))
		var raw = Vector3(point.position[0], point.position[1], point.position[2])
		var p = point.resolved.position
		geometry.add_vertex(raw)
		geometry.add_vertex(p)
		for axis in [Vector3.RIGHT, Vector3.FORWARD]:
			geometry.add_vertex(raw - axis * 0.4)
			geometry.add_vertex(raw + axis * 0.4)
		geometry.add_vertex(p - Vector3(0, 0.85, 0))
		geometry.add_vertex(p + Vector3(0, 0.85, 0))
		var forward = Basis(Vector3.UP, deg2rad(float(point.yaw))).xform(Vector3.FORWARD)
		var side = forward.cross(Vector3.UP)
		var tip = p + forward * 2
		geometry.add_vertex(p)
		geometry.add_vertex(tip)
		for side_sign in [-1, 1]:
			geometry.add_vertex(tip)
			geometry.add_vertex(tip - forward * 0.5 + side * side_sign * 0.3)
	geometry.end()
	update()

func _draw():
	if not visible:
		return
	var font = get_font("")
	var editor = freecam.point_editor
	for i in range(points.size()):
		var point = points[i]
		if editor.editing and (editor.selected.empty() or editor.selected.get("kind") != "spawns" or editor.selected.id != point.id):
			continue
		var p = point.resolved.position + Vector3(0, 1.1, 0)
		if freecam.is_position_behind(p) or freecam.global_transform.origin.distance_to(p) > 90:
			continue
		var screen = freecam.unproject_position(p)
		var text = "SPAWN %d %s | %s | %.1f deg" % [i + 1, point.get("source_id", point.id), point.team, point.yaw]
		text += " [disabled]" if not point.enabled else (" [" + point.resolved.message + "]" if not point.resolved.ok else "")
		var size = font.get_string_size(text)
		var rect = Rect2(screen - Vector2(size.x * 0.5 + 4, 22), size + Vector2(8, 6))
		draw_rect(rect, Color(0.02, 0.025, 0.03, 0.9))
		draw_rect(rect, color(point), false)
		draw_string(font, rect.position + Vector2(4, 16), text, color(point))
