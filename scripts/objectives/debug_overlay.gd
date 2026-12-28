extends Control

const Layouts = preload("res://scripts/objectives/layouts.gd")
var freecam = null
var geometry = null
var markers = []
var cached_key = ""
var previews = []
var source_flags = {}
var visual_root = null
var visual_previews = {}
var hidden_live = []

func _ready():
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	geometry = ImmediateGeometry.new()
	geometry.set_as_toplevel(true)
	var material = SpatialMaterial.new()
	material.flags_unshaded = true
	material.flags_no_depth_test = true
	material.vertex_color_use_as_albedo = true
	material.render_priority = 4
	geometry.material_override = material
	add_child(geometry)
	visual_root = Spatial.new()
	visual_root.name = "ObjectiveVisualPreviews"
	visual_root.set_as_toplevel(true)
	add_child(visual_root)

func reset():
	_clear_visuals()
	_restore_live_visuals()
	markers.clear()
	previews.clear()
	cached_key = ""
	if is_instance_valid(geometry):
		geometry.clear()
	update()

func collect_markers():
	var game = freecam.game
	if not is_instance_valid(game) or not is_instance_valid(game.recovered_map):
		return []
	var map = game.recovered_map
	var key = str(map.map_id) + str(map.spawn) + str(GameplayEdits.revision(map.map_id))
	if key != cached_key:
		cached_key = key
		previews.clear()
		source_flags = Layouts.source_ctf(map.map_id)
		for mode in Layouts.MODES:
			for entry in Layouts.positions(mode, map.map_id, map.spawn):
				var radius = 3.8 if mode == "demolition" else (2.7 if mode == "infiltration" else (8.5 if mode == "hold_the_line" else 5.5))
				previews.append({"mode": mode, "id": entry[0], "position": entry[1], "radius": radius})
	var manager = game.get("game_mode_manager")
	var active_mode = manager.current_mode if is_instance_valid(manager) else null
	var result = []
	for preview in previews:
		var marker = preview.duplicate()
		marker["active"] = is_instance_valid(active_mode) and active_mode.mode_id == marker.mode
		marker["source"] = marker.mode == "infiltration" and not source_flags.empty() and not GameplayEdits.has_objective(map.map_id, marker.mode, marker.id)
		if marker.active:
			for actor in active_mode.objectives:
				if not is_instance_valid(actor) or actor.is_queued_for_deletion():
					continue
				var id = actor.get("team") if marker.mode == "infiltration" else (actor.get("site_id") if marker.mode == "demolition" else actor.get("point_id"))
				if str(id) == marker.id:
					marker.position = actor.global_transform.origin
					if marker.mode == "infiltration" and is_instance_valid(actor.flag_node):
						marker["flag_position"] = actor.flag_node.global_transform.origin
		if marker.mode == "infiltration" and not marker.has("flag_position"):
			marker["flag_position"] = marker.position + Layouts.vector(source_flags.teams[marker.id].spawn.position_godot) - Layouts.vector(source_flags.teams[marker.id].base.position_godot) if not source_flags.empty() else marker.position
		var editor = freecam.point_editor
		if is_instance_valid(editor) and editor.editing and editor.edit_kind == "objectives":
			var pending = editor.draft.objectives.get(marker.mode, {}).get(marker.id, null)
			if pending != null:
				marker.position = Layouts.vector(pending)
			if marker.mode == "infiltration":
				var offset = Layouts.vector(source_flags.teams[marker.id].spawn.position_godot) - Layouts.vector(source_flags.teams[marker.id].base.position_godot) if not source_flags.empty() else Vector3.ZERO
				marker.flag_position = marker.position + offset
		result.append(marker)
	return result

func marker_color(marker):
	match marker.mode:
		"infiltration":
			return Color(0.35, 0.77, 0.37) if marker.id == "Allies" else Color(1, 0.3, 0.3)
		"demolition":
			return Color(1, 0.65, 0.1)
		"domination":
			return Color(0.8, 0.4, 1)
		"battlelines":
			return Color(0.25, 1, 0.65)
	return Color(1, 0.95, 0.4)

func _process(_delta):
	var enabled = is_instance_valid(freecam) and freecam.is_active and freecam.show_objectives and freecam.overlay.visible
	visible = enabled
	geometry.visible = enabled
	if not enabled:
		_clear_visuals()
		_restore_live_visuals()
		return
	markers = collect_markers()
	var editor = freecam.point_editor
	if is_instance_valid(editor) and editor.editing and editor.edit_kind == "objectives" and editor.objective_filter.selected > 0:
		var filtered = []
		for marker in markers:
			if marker.mode == Layouts.MODES[editor.objective_filter.selected - 1]:
				filtered.append(marker)
		markers = filtered
	_update_visuals(markers)
	geometry.clear()
	geometry.begin(Mesh.PRIMITIVE_LINES)
	for marker in markers:
		var p = marker.position + Vector3(0, 0.08, 0)
		geometry.set_color(marker_color(marker))
		geometry.add_vertex(p)
		geometry.add_vertex(p + Vector3(0, 4, 0))
		for axis in [Vector3.RIGHT, Vector3.FORWARD]:
			geometry.add_vertex(p - axis * 0.6)
			geometry.add_vertex(p + axis * 0.6)
		for segment in range(32):
			var a = TAU * segment / 32.0
			var b = TAU * (segment + 1) / 32.0
			geometry.add_vertex(p + Vector3(cos(a), 0, sin(a)) * marker.radius)
			geometry.add_vertex(p + Vector3(cos(b), 0, sin(b)) * marker.radius)
		if marker.has("flag_position"):
			var flag = marker.flag_position
			geometry.add_vertex(p)
			geometry.add_vertex(flag + Vector3(0, 2.5, 0))
			for segment in range(24):
				var a = TAU * segment / 24.0
				var b = TAU * (segment + 1) / 24.0
				geometry.add_vertex(flag + Vector3(cos(a), 0, sin(a)) * 2.2)
				geometry.add_vertex(flag + Vector3(cos(b), 0, sin(b)) * 2.2)
	geometry.end()
	update()

func _draw():
	if not visible or not is_instance_valid(freecam):
		return
	var font = get_font("")
	var editing = is_instance_valid(freecam.point_editor) and freecam.point_editor.editing
	var occupied = []
	for marker in markers:
		var label_height = 3.2 if marker.mode == "infiltration" else (1.8 if marker.mode == "demolition" else 4.5)
		var position = marker.position + Vector3(0, label_height, 0)
		if freecam.is_position_behind(position):
			continue
		var screen = freecam.unproject_position(position)
		if not get_viewport_rect().grow(80).has_point(screen):
			continue
		var kind = "FLAG" if marker.mode == "infiltration" else ("BOMB" if marker.mode == "demolition" else marker.mode.to_upper())
		kind = kind.replace("_", " ")
		var label = "%s %s | %s | %s" % [kind, marker.id, "ACTIVE" if marker.active else "preview", "source" if marker.source else "custom"]
		if editing:
			label = "%s %s%s" % [kind, marker.id, " [active]" if marker.active else ""]
		var coords = "(%.2f, %.2f, %.2f)  r:%.1fm" % [marker.position.x, marker.position.y, marker.position.z, marker.radius]
		var width = max(font.get_string_size(label).x, font.get_string_size(coords).x) + 12
		var box = Rect2(screen - Vector2(width / 2, 46), Vector2(width, 42))
		if editing:
			width = font.get_string_size(label).x + 12
			box = Rect2(screen - Vector2(width / 2, 25), Vector2(width, 23))
		var viewport_size = get_viewport_rect().size
		if editing:
			viewport_size.x -= 300
		box.position.x = clamp(box.position.x, 8, max(8, viewport_size.x - width - 8))
		box.position.y = max(90, box.position.y)
		for _attempt in range(64):
			var overlap = false
			for other in occupied:
				if box.intersects(other):
					box.position.y = other.end.y + 3
					overlap = true
					break
			if box.end.y > viewport_size.y - 8:
				box.position.y = 90
				box.position.x = box.position.x + width + 8
				if box.end.x > viewport_size.x - 8:
					box.position.x = 8
				overlap = true
			if not overlap:
				break
		occupied.append(box)
		draw_line(screen, Vector2(box.position.x + width / 2, box.end.y), marker_color(marker), 1)
		draw_rect(box, Color(0.02, 0.025, 0.03, 0.9))
		draw_rect(box, marker_color(marker), false)
		draw_string(font, box.position + Vector2(6, 16), label, marker_color(marker))
		if not editing:
			draw_string(font, box.position + Vector2(6, 33), coords, Color.white)

func _clear_visuals():
	for actor in visual_previews.values():
		visual_root.remove_child(actor)
		actor.queue_free()
	visual_previews.clear()
func _restore_live_visuals():
	for saved in hidden_live:
		var actor = saved[0].get_ref()
		if is_instance_valid(actor):
			actor.visible = saved[1]
	hidden_live.clear()
func _live_actor(marker):
	var mode = freecam.game.game_mode_manager.current_mode
	if not is_instance_valid(mode) or mode.mode_id != marker.mode:
		return null
	for actor in mode.objectives:
		if not is_instance_valid(actor) or actor.is_queued_for_deletion():
			continue
		var id = actor.team if marker.mode == "infiltration" else (actor.site_id if marker.mode == "demolition" else actor.point_id)
		if str(id) == str(marker.id):
			return actor
	return null
func _hide_live_visuals():
	if not hidden_live.empty():
		return
	var mode = freecam.game.game_mode_manager.current_mode
	if is_instance_valid(mode):
		for actor in mode.objectives:
			if is_instance_valid(actor):
				hidden_live.append([weakref(actor), actor.visible])
				actor.visible = false
func _disable_preview_lights(node):
	if node is Light:
		node.visible = false
	for child in node.get_children():
		_disable_preview_lights(child)
func _update_visuals(entries):
	var editor = freecam.point_editor
	var editing = is_instance_valid(editor) and editor.editing and editor.edit_kind == "objectives"
	if editing:
		_hide_live_visuals()
	else:
		_restore_live_visuals()
	var keep = {}
	for marker in entries:
		if marker.active and not editing:
			continue # The live objective already supplies the gameplay mesh.
		var key = marker.mode + "/" + str(marker.id)
		keep[key] = true
		var actor = visual_previews.get(key)
		if not is_instance_valid(actor):
			if marker.mode == "infiltration":
				actor = preload("res://scripts/objectives/flag_base.gd").new()
				actor.team = marker.id
			elif marker.mode == "demolition":
				actor = preload("res://scripts/objectives/bomb_site.gd").new()
				actor.site_id = marker.id
			else:
				actor = preload("res://scripts/objectives/capture_point.gd").new()
				actor.point_id = marker.id
				actor.capture_radius = marker.radius
			actor.preview_only = true
			actor.translation = marker.position
			visual_root.add_child(actor)
			actor.set_process(false)
			actor.set_physics_process(false)
			visual_previews[key] = actor
		actor.translation = marker.position
		if marker.mode == "infiltration":
			actor.flag_node.translation = marker.get("flag_position", marker.position) - marker.position
			var live = _live_actor(marker)
			if is_instance_valid(live):
				actor.flag_node.rotation.y = live.flag_home_yaw
			elif not source_flags.empty():
				var matrix = source_flags.teams[marker.id].spawn.transform_3x4_original
				actor.flag_node.rotation.y = atan2(float(matrix[1][0]), float(matrix[0][0]))
		elif marker.mode == "demolition":
			# Show the pack where it sits when planted, without arming a fuse.
			actor.bomb_mesh.visible = true
		else:
			var live = _live_actor(marker)
			actor.current_team = live.current_team if is_instance_valid(live) else ("Axis" if marker.mode == "hold_the_line" else "Neutral")
			actor.progress = live.progress if is_instance_valid(live) else (1.0 if marker.mode == "hold_the_line" else 0.0)
			actor._update_colors()
		_disable_preview_lights(actor)
	for key in visual_previews.keys():
		if not keep.has(key):
			visual_root.remove_child(visual_previews[key])
			visual_previews[key].queue_free()
			visual_previews.erase(key)
