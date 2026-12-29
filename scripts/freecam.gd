extends Camera

# Freecam developer tool for map inspection, noclip flight, and camera testing.
# Exclusively active in developer/debug builds (preload("res://scripts/developer_tools.gd").enabled()).

var is_active = false
var game = null
var player = null
var hud = null

var base_speed = 14.0
var fast_multiplier = 3.0
var slow_multiplier = 0.25
var sensitivity = 0.002

var yaw = 0.0
var pitch = 0.0
var velocity = Vector3.ZERO
var show_lod_overlay = false
var show_paths = false
var show_objectives = false
var show_spawns = false
var show_pickups = false
var pickup_overlay = null
var spawn_overlay = null
var objective_overlay = null
var point_editor = null
var path_debug_geom: ImmediateGeometry = null
var path_surface_geom: ImmediateGeometry = null
var path_label_drawer: Control = null

var overlay: CanvasLayer
var overlay_panel: ColorRect
var title_label: Label
var info_label: Label
var help_label: Label

func _ready():
	if not preload("res://scripts/developer_tools.gd").enabled():
		set_process(false)
		set_physics_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)
		return
	
	name = "DevFreecam"
	far = 1000.0
	near = 0.05
	fov = 75.0
	current = false
	
	_setup_overlay()
	if is_instance_valid(overlay):
		overlay.visible = false

func _setup_overlay():
	overlay = CanvasLayer.new()
	overlay.layer = 15
	add_child(overlay)
	
	overlay_panel = ColorRect.new()
	overlay_panel.color = Color(0.015, 0.025, 0.02, 0.88)
	overlay_panel.rect_position = Vector2(10, 10)
	overlay_panel.rect_size = Vector2(940, 72)
	overlay_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(overlay_panel)
	
	title_label = Label.new()
	title_label.text = "FREECAM [DEVELOPER BUILD]"
	title_label.modulate = Color(0.95, 0.85, 0.25, 1.0)
	title_label.rect_position = Vector2(20, 14)
	title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(title_label)
	
	info_label = Label.new()
	info_label.rect_position = Vector2(20, 34)
	info_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(info_label)
	
	help_label = Label.new()
	help_label.text = "WASD fly | Space/C up/down | Shift fast | Ctrl slow | Wheel speed | T teleport | L LOD | P routes | O objectives | F3 spawns | F4 pickups | F2 edit | ; exit"
	help_label.modulate = Color(0.75, 0.85, 0.95, 0.9)
	help_label.rect_position = Vector2(20, 56)
	help_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(help_label)
	
	path_label_drawer = Control.new()
	path_label_drawer.name = "PathLabelDrawer"
	path_label_drawer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	path_label_drawer.anchor_right = 1.0
	path_label_drawer.anchor_bottom = 1.0
	path_label_drawer.rect_position = Vector2.ZERO
	overlay.add_child(path_label_drawer)
	path_label_drawer.connect("draw", self, "_on_draw_path_labels")
	objective_overlay = Control.new()
	objective_overlay.set_script(preload("res://scripts/objectives/debug_overlay.gd"))
	objective_overlay.freecam = self
	overlay.add_child(objective_overlay)
	spawn_overlay = Control.new()
	spawn_overlay.set_script(preload("res://scripts/spawn_debug_overlay.gd"))
	spawn_overlay.freecam = self
	overlay.add_child(spawn_overlay)
	pickup_overlay = preload("res://scripts/pickup_debug_overlay.gd").new()
	pickup_overlay.freecam = self
	overlay.add_child(pickup_overlay)
	point_editor = Control.new()
	point_editor.set_script(preload("res://scripts/freecam_editor.gd"))
	point_editor.freecam = self
	overlay.add_child(point_editor)

func toggle_active():
	if not preload("res://scripts/developer_tools.gd").enabled():
		return
	if is_active:
		deactivate()
	else:
		activate()

func activate():
	if not preload("res://scripts/developer_tools.gd").enabled():
		return
	is_active = true
	
	if is_instance_valid(player) and is_instance_valid(player.camera):
		global_transform = player.camera.global_transform
		yaw = player.rotation.y
		pitch = player.pitch
	else:
		yaw = rotation.y
		pitch = rotation.x
	
	current = true
	
	if is_instance_valid(player):
		player.set_process(false)
		player.set_physics_process(false)
		if is_instance_valid(player.body_actor):
			player.body_actor.visible = true
		if is_instance_valid(player.weapon_pivot):
			player.weapon_pivot.visible = false
	
	if is_instance_valid(hud) and hud.get_child_count() > 0:
		hud.get_child(0).visible = false
	
	_update_overlay_visibility()
	if is_instance_valid(path_label_drawer):
		path_label_drawer.update()
	velocity = Vector3.ZERO
	preload("res://scripts/mouse_helper.gd").capture_mouse()

func deactivate():
	if is_instance_valid(point_editor) and not point_editor.finish():
		return
	is_active = false
	current = false
	show_paths = false
	show_objectives = false
	show_spawns = false
	show_pickups = false
	if is_instance_valid(path_debug_geom):
		path_debug_geom.visible = false
		path_debug_geom.clear()
	if is_instance_valid(path_surface_geom):
		path_surface_geom.visible = false
		path_surface_geom.clear()
	
	if is_instance_valid(player):
		player.set_process(true)
		player.set_physics_process(true)
		if is_instance_valid(player.camera):
			player.camera.current = true
		if is_instance_valid(player.body_actor):
			player.body_actor.visible = player.third_person
		if is_instance_valid(player.weapon_pivot):
			player.update_weapon_guard()
	
	if is_instance_valid(hud) and hud.get_child_count() > 0:
		hud.get_child(0).visible = true
	
	if show_lod_overlay:
		show_lod_overlay = false
		var tree = get_tree()
		if tree:
			tree.call_group("character_actors", "set_debug_lod_overlay", false)
	_update_overlay_visibility()
	if is_instance_valid(path_label_drawer):
		path_label_drawer.update()
	velocity = Vector3.ZERO

func reset_for_menu():
	# Leave the player processing again and discard inspection state between matches.
	deactivate()
	show_paths = false
	show_objectives = false
	show_spawns = false
	show_pickups = false
	if is_instance_valid(pickup_overlay):
		pickup_overlay.reset()
	if is_instance_valid(spawn_overlay):
		spawn_overlay.reset()
	if is_instance_valid(objective_overlay):
		objective_overlay.reset()
	show_lod_overlay = false
	yaw = 0.0
	pitch = 0.0
	rotation = Vector3.ZERO
	velocity = Vector3.ZERO
	base_speed = 14.0
	if is_instance_valid(path_debug_geom):
		path_debug_geom.clear()
	if is_instance_valid(path_surface_geom):
		path_surface_geom.clear()
	_update_overlay_visibility()
	if is_instance_valid(path_label_drawer):
		path_label_drawer.update()

func teleport_player_here():
	if is_instance_valid(player):
		player.translation = global_transform.origin
		player.previous_position = player.translation
		player.current_position = player.translation
		player.rotation.y = yaw
		player.pitch = pitch

func _unhandled_input(event):
	if not preload("res://scripts/developer_tools.gd").enabled() or not is_active:
		return
	
	if is_instance_valid(game):
		if (game.options_menu and game.options_menu.visible) or (game.pause_menu and game.pause_menu.visible):
			return
	if is_instance_valid(point_editor):
		if point_editor.handle_input(event):
			get_tree().set_input_as_handled()
			return
		if event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_F2:
			point_editor.begin()
			get_tree().set_input_as_handled()
			return
	
	# Mouse look
	if event is InputEventMouseMotion and (Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED or not preload("res://scripts/mouse_helper.gd").is_capture_allowed()):
		yaw -= event.relative.x * sensitivity
		pitch = clamp(pitch - event.relative.y * sensitivity, deg2rad(-89.0), deg2rad(89.0))
		rotation = Vector3.ZERO
		rotate_y(yaw)
		rotate_object_local(Vector3.RIGHT, pitch)
		get_tree().set_input_as_handled()
		return
	
	# Mouse capture on click & wheel zoom
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == BUTTON_LEFT and Input.get_mouse_mode() != Input.MOUSE_MODE_CAPTURED:
			preload("res://scripts/mouse_helper.gd").capture_mouse()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == BUTTON_WHEEL_UP:
			base_speed = clamp(base_speed * 1.20, 1.0, 150.0)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == BUTTON_WHEEL_DOWN:
			base_speed = clamp(base_speed * 0.83, 1.0, 150.0)
			get_tree().set_input_as_handled()
			return
	
	# Developer convenience: T to teleport player to freecam position, L to toggle LOD overlay
	if event is InputEventKey and event.pressed and not event.echo:
		if event.scancode == KEY_T:
			teleport_player_here()
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_L:
			toggle_lod_overlay()
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_P:
			toggle_path_overlay()
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_O:
			set_inspection_view("" if show_objectives else "objectives")
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_F4:
			set_inspection_view("" if show_pickups else "pickups")
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_F3:
			set_inspection_view("" if show_spawns else "spawns")
			get_tree().set_input_as_handled()
			return

func toggle_lod_overlay():
	show_lod_overlay = not show_lod_overlay
	var tree = get_tree()
	if tree:
		tree.call_group("character_actors", "set_debug_lod_overlay", show_lod_overlay)

func toggle_path_overlay():
	if not preload("res://scripts/developer_tools.gd").enabled() or not is_active:
		return
	set_inspection_view("" if show_paths else "navigation")

func set_inspection_view(view):
	if is_instance_valid(point_editor) and point_editor.editing:
		if view == "" and not point_editor.finish():
			return
		if view in ["navigation", "objectives", "spawns", "pickups"] and point_editor.edit_kind != view:
			point_editor._category_changed(["navigation", "objectives", "spawns", "pickups"].find(view))
			return
	show_paths = view == "navigation"
	show_objectives = view == "objectives"
	show_spawns = view == "spawns"
	show_pickups = view == "pickups"
	if is_instance_valid(pickup_overlay) and not show_pickups:
		pickup_overlay.visible = false
		pickup_overlay.geometry.visible = false
	if is_instance_valid(path_debug_geom):
		path_debug_geom.visible = show_paths
	if is_instance_valid(path_surface_geom):
		path_surface_geom.visible = show_paths
	if not show_paths:
		if is_instance_valid(path_debug_geom):
			path_debug_geom.clear()
		if is_instance_valid(path_surface_geom):
			path_surface_geom.clear()
	if is_instance_valid(objective_overlay) and not show_objectives:
		objective_overlay.visible = false
		objective_overlay.geometry.visible = false
	if is_instance_valid(spawn_overlay) and not show_spawns:
		spawn_overlay.visible = false
		spawn_overlay.geometry.visible = false
	_update_overlay_visibility()
	if is_instance_valid(path_label_drawer):
		path_label_drawer.update()

func _update_overlay_visibility():
	if not is_instance_valid(overlay):
		return
	if is_instance_valid(game) and ((game.options_menu and game.options_menu.visible) or (game.pause_menu and game.pause_menu.visible)):
		overlay.visible = false
		return
	overlay.visible = preload("res://scripts/developer_tools.gd").enabled() and is_active
	if is_instance_valid(overlay_panel):
		overlay_panel.visible = is_active
	if is_instance_valid(title_label):
		title_label.visible = is_active
	if is_instance_valid(info_label):
		info_label.visible = is_active
	if is_instance_valid(help_label):
		help_label.visible = is_active

func _setup_path_debug():
	if path_debug_geom != null:
		return
	# 1. Wire lines, outlines, and crosshairs
	path_debug_geom = ImmediateGeometry.new()
	path_debug_geom.set_as_toplevel(true)
	var mat = SpatialMaterial.new()
	mat.flags_unshaded = true
	mat.vertex_color_use_as_albedo = true
	mat.flags_no_depth_test = true
	mat.render_priority = 3
	path_debug_geom.material_override = mat

	# 2. Unreal Engine-style translucent walkable navmesh surface
	path_surface_geom = ImmediateGeometry.new()
	path_surface_geom.set_as_toplevel(true)
	var surf_mat = SpatialMaterial.new()
	surf_mat.flags_unshaded = true
	surf_mat.vertex_color_use_as_albedo = true
	surf_mat.flags_transparent = true
	surf_mat.params_cull_mode = SpatialMaterial.CULL_DISABLED
	surf_mat.render_priority = 2
	path_surface_geom.material_override = surf_mat

	if is_instance_valid(game):
		game.add_child(path_surface_geom)
		game.add_child(path_debug_geom)
	else:
		add_child(path_surface_geom)
		add_child(path_debug_geom)

func _update_path_debug():
	if not preload("res://scripts/developer_tools.gd").enabled() or not is_active or not show_paths or show_objectives or show_spawns:
		if is_instance_valid(path_debug_geom):
			path_debug_geom.visible = false
			path_debug_geom.clear()
		if is_instance_valid(path_surface_geom):
			path_surface_geom.visible = false
			path_surface_geom.clear()
		return
	if path_debug_geom == null:
		_setup_path_debug()
	path_debug_geom.visible = true
	path_surface_geom.visible = true
	path_debug_geom.clear()
	if is_instance_valid(path_surface_geom):
		path_surface_geom.clear()
	if not is_instance_valid(game) or not is_instance_valid(game.get("bot_manager")):
		return
	var bm = game.bot_manager
	if not bm.nav_graph_ready:
		return

	var astar = bm.nav_astar
	var pts = bm.nav_points
	var lift = Vector3(0, 0.08, 0)

	# 1. Unreal Engine-Style NavMesh Walkable Surface: Translucent Green Quads & Node Discs
	if is_instance_valid(path_surface_geom):
		path_surface_geom.begin(Mesh.PRIMITIVE_TRIANGLES)
		var ue_green = Color(0.12, 0.88, 0.28, 0.38) # Signature Unreal Navmesh green
		var ue_stuck_red = Color(0.92, 0.18, 0.18, 0.55)

		# 1a. Draw walkable corridor ribbons along every connected edge
		path_surface_geom.set_color(ue_green)
		for i in range(pts.size()):
			var p1 = pts[i] + lift
			var conns = astar.get_point_connections(i)
			for j in conns:
				if j > i and j < pts.size():
					var p2 = pts[j] + lift
					var d = (p2 - p1)
					d.y = 0.0
					if d.length_squared() >= 0.001:
						var dir_norm = d.normalized()
						var side = dir_norm.cross(Vector3.UP).normalized() * 0.65 # 1.3m corridor ribbon
						var a = p1 - side
						var b = p1 + side
						var c = p2 + side
						var e = p2 - side

						path_surface_geom.add_vertex(a)
						path_surface_geom.add_vertex(b)
						path_surface_geom.add_vertex(c)

						path_surface_geom.add_vertex(a)
						path_surface_geom.add_vertex(c)
						path_surface_geom.add_vertex(e)

		# 1b. Draw circular walkable pads at each node
		var pad_radius = 0.55
		var segments = 8
		for i in range(pts.size()):
			var p = pts[i] + lift
			var conns = astar.get_point_connections(i)
			path_surface_geom.set_color(ue_stuck_red if conns.empty() else ue_green)
			for k in range(segments):
				var a1 = float(k) / float(segments) * TAU
				var a2 = float(k + 1) / float(segments) * TAU
				var v1 = p + Vector3(cos(a1) * pad_radius, 0, sin(a1) * pad_radius)
				var v2 = p + Vector3(cos(a2) * pad_radius, 0, sin(a2) * pad_radius)
				path_surface_geom.add_vertex(p)
				path_surface_geom.add_vertex(v1)
				path_surface_geom.add_vertex(v2)

		path_surface_geom.end()

	# 2. Outlines, Connections, and Target Points (PRIMITIVE_LINES)
	path_debug_geom.begin(Mesh.PRIMITIVE_LINES)

	# 2a. Crisp border outlines along walkable corridors
	path_debug_geom.set_color(Color(0.2, 1.0, 0.45, 0.80))
	for i in range(pts.size()):
		var p1 = pts[i] + lift
		var conns = astar.get_point_connections(i)
		for j in conns:
			if j > i and j < pts.size():
				var p2 = pts[j] + lift
				var d = (p2 - p1)
				d.y = 0.0
				if d.length_squared() >= 0.001:
					var side = d.normalized().cross(Vector3.UP).normalized() * 0.65
					path_debug_geom.add_vertex(p1 - side)
					path_debug_geom.add_vertex(p2 - side)
					path_debug_geom.add_vertex(p1 + side)
					path_debug_geom.add_vertex(p2 + side)
				path_debug_geom.add_vertex(p1)
				path_debug_geom.add_vertex(p2)

	# 2b. 3D Cross markers at nodes
	for i in range(pts.size()):
		var p = pts[i] + lift
		var conns = astar.get_point_connections(i)
		var c = Color(1.0, 0.25, 0.2, 0.95) if conns.empty() else Color(1.0, 0.85, 0.15, 0.9)
		path_debug_geom.set_color(c)
		path_debug_geom.add_vertex(p + Vector3(-0.30, 0, 0))
		path_debug_geom.add_vertex(p + Vector3(0.30, 0, 0))
		path_debug_geom.add_vertex(p + Vector3(0, 0, -0.30))
		path_debug_geom.add_vertex(p + Vector3(0, 0, 0.30))
		path_debug_geom.add_vertex(p)
		path_debug_geom.add_vertex(p + Vector3(0, 0.5, 0))

	# 3. Draw active bots paths and targets
	for bot in bm.get_active_bots():
		if not is_instance_valid(bot) or bot.is_dead:
			continue
		var b_team = bot.get("team")
		if b_team == null:
			b_team = bot.get("bot_team")
		var is_allies = (b_team == "Allies")
		var bot_col = Color(0.2, 0.85, 1.0, 1.0) if is_allies else Color(1.0, 0.5, 0.15, 1.0)
		var bot_pos = bot.global_transform.origin + Vector3(0, 0.35, 0)

		path_debug_geom.set_color(bot_col)
		var path_pts = bot.current_path
		if path_pts.size() > 0 and bot.path_idx < path_pts.size():
			var prev = bot_pos
			for k in range(bot.path_idx, path_pts.size()):
				var next_pt = path_pts[k] + Vector3(0, 0.35, 0)
				path_debug_geom.add_vertex(prev)
				path_debug_geom.add_vertex(next_pt)
				prev = next_pt

		if bot.current_goal != Vector3.ZERO:
			var g = bot.current_goal + Vector3(0, 0.15, 0)
			path_debug_geom.set_color(bot_col)
			if path_pts.empty():
				path_debug_geom.set_color(Color(1, 0.15, 0.15))
			path_debug_geom.add_vertex(g + Vector3(-0.4, 0, 0))
			path_debug_geom.add_vertex(g + Vector3(0, 0, 0.4))
			path_debug_geom.add_vertex(g + Vector3(0, 0, 0.4))
			path_debug_geom.add_vertex(g + Vector3(0.4, 0, 0))
			path_debug_geom.add_vertex(g + Vector3(0.4, 0, 0))
			path_debug_geom.add_vertex(g + Vector3(0, 0, -0.4))
			path_debug_geom.add_vertex(g + Vector3(0, 0, -0.4))
			path_debug_geom.add_vertex(g + Vector3(-0.4, 0, 0))
			path_debug_geom.add_vertex(g)
			path_debug_geom.add_vertex(g + Vector3(0, 1.8, 0))

		if is_instance_valid(bot.current_target) and not bot.current_target.is_dead:
			path_debug_geom.set_color(Color(1.0, 0.15, 0.15, 1.0))
			path_debug_geom.add_vertex(bot.global_transform.origin + Vector3(0, 1.3, 0))
			path_debug_geom.add_vertex(bot.current_target.global_transform.origin + Vector3(0, 1.3, 0))

	path_debug_geom.end()

func _on_draw_path_labels():
	if not show_paths or show_objectives or show_spawns:
		return
	if not is_instance_valid(game) or not is_instance_valid(game.get("bot_manager")):
		return
	var bm = game.bot_manager
	if not bm.nav_graph_ready:
		return
	var cam: Camera = self if is_active else (player.camera if (is_instance_valid(player) and is_instance_valid(player.camera)) else get_viewport().get_camera())
	if not is_instance_valid(cam):
		return
	
	var font = path_label_drawer.get_font("")
	if font == null:
		return

	var vp = get_viewport()
	var vp_size = vp.get_visible_rect().size if vp else Vector2(1280, 720)
	var pts = bm.nav_points
	var astar = bm.nav_astar
	var cam_pos = cam.global_transform.origin

	# 1. Draw Waypoint Badges
	for i in range(pts.size()):
		if is_instance_valid(point_editor) and point_editor.editing:
			if point_editor.selected.empty() or point_editor.selected.kind != "navigation" or int(point_editor.selected.index) != i:
				continue
		var p = pts[i]
		if cam.is_position_behind(p):
			continue
		var dist = cam_pos.distance_to(p)
		if dist > 90.0:
			continue
		
		var screen_pos = cam.unproject_position(p + Vector3(0, 0.40, 0))
		if screen_pos.x < -60 or screen_pos.x > vp_size.x + 60 or screen_pos.y < -60 or screen_pos.y > vp_size.y + 60:
			continue

		var conns = astar.get_point_connections(i)
		var is_disconnected = conns.empty()
		
		var txt = "#%d" % i
		if is_disconnected:
			txt += " [STUCK/0]"
		else:
			txt += " (c:%d)" % conns.size()

		var text_sz = font.get_string_size(txt)
		var pad = Vector2(4, 2)
		var rect = Rect2(screen_pos - Vector2(text_sz.x * 0.5 + pad.x, text_sz.y + pad.y), text_sz + pad * 2.0)

		var bg_col: Color
		var border_col: Color
		var fg_col = Color.white
		if is_disconnected:
			bg_col = Color(0.85, 0.12, 0.12, 0.90)
			border_col = Color(1.0, 0.8, 0.8, 1.0)
		elif i < 16:
			bg_col = Color(0.12, 0.42, 0.85, 0.85)
			border_col = Color(0.6, 0.8, 1.0, 0.9)
		elif i < 52:
			bg_col = Color(0.72, 0.55, 0.08, 0.85)
			border_col = Color(1.0, 0.9, 0.4, 0.9)
		else:
			bg_col = Color(0.10, 0.52, 0.25, 0.85)
			border_col = Color(0.5, 1.0, 0.6, 0.9)

		path_label_drawer.draw_rect(rect, bg_col, true)
		path_label_drawer.draw_rect(rect, border_col, false, 1.0)
		var baseline_y = rect.position.y + (font.get_ascent() if font.has_method("get_ascent") else (text_sz.y * 0.85))
		path_label_drawer.draw_string(font, Vector2(rect.position.x + pad.x, baseline_y), txt, fg_col)

	# 2. Draw Active Bot Badges
	for bot in bm.get_active_bots():
		if not is_instance_valid(bot) or bot.is_dead:
			continue
		var b_pos = bot.global_transform.origin + Vector3(0, 1.95, 0)
		if cam.is_position_behind(b_pos):
			continue
		var dist = cam_pos.distance_to(b_pos)
		if dist > 80.0:
			continue
		var screen_pos = cam.unproject_position(b_pos)
		if screen_pos.x < -60 or screen_pos.x > vp_size.x + 60 or screen_pos.y < -60 or screen_pos.y > vp_size.y + 60:
			continue

		var b_team = bot.get("team")
		if b_team == null:
			b_team = bot.get("bot_team")
		var is_allies = (b_team == "Allies")
		var bot_badge_txt = "%s (%s HP:%d)" % [bot.bot_name, "AL" if is_allies else "AX", bot.health]
		if bot.current_goal != Vector3.ZERO:
			var goal_id = astar.get_closest_point(bot.current_goal)
			bot_badge_txt += " -> #%d" % goal_id
			if bot.current_path.empty():
				bot_badge_txt += " [NO ROUTE]"

		var text_sz = font.get_string_size(bot_badge_txt)
		var pad = Vector2(4, 2)
		var rect = Rect2(screen_pos - Vector2(text_sz.x * 0.5 + pad.x, text_sz.y + pad.y), text_sz + pad * 2.0)
		var bg_col = Color(0.1, 0.5, 0.8, 0.9) if is_allies else Color(0.85, 0.4, 0.1, 0.9)
		path_label_drawer.draw_rect(rect, bg_col, true)
		path_label_drawer.draw_rect(rect, Color.white, false, 1.0)
		var baseline_y = rect.position.y + (font.get_ascent() if font.has_method("get_ascent") else (text_sz.y * 0.85))
		path_label_drawer.draw_string(font, Vector2(rect.position.x + pad.x, baseline_y), bot_badge_txt, Color.white)

func _process(delta):
	if is_instance_valid(game) and is_instance_valid(game.player) and game.player.menu_open:
		velocity = Vector3.ZERO
		return
	if not preload("res://scripts/developer_tools.gd").enabled():
		return
	
	if show_paths:
		_update_path_debug()
		if is_instance_valid(path_label_drawer):
			path_label_drawer.update()
	elif is_instance_valid(path_label_drawer):
		path_label_drawer.update()

	if not is_active:
		return

	_update_overlay_visibility()
	
	# Gamepad look
	if is_instance_valid(point_editor) and point_editor.editing and not point_editor.fly_held:
		return
	var stick_look = Vector2(
		Input.get_joy_axis(0, 2),
		Input.get_joy_axis(0, 3)
	)
	var deadzone = 0.2
	if abs(stick_look.x) > deadzone or abs(stick_look.y) > deadzone:
		var lx = sign(stick_look.x) * (abs(stick_look.x) - deadzone) / (1.0 - deadzone)
		var ly = sign(stick_look.y) * (abs(stick_look.y) - deadzone) / (1.0 - deadzone)
		yaw -= lx * delta * 2.2
		pitch = clamp(pitch - ly * delta * 2.0, deg2rad(-89.0), deg2rad(89.0))
		rotation = Vector3.ZERO
		rotate_y(yaw)
		rotate_object_local(Vector3.RIGHT, pitch)
	
	# Movement input
	var move_forward = 0.0
	var move_strafe = 0.0
	var move_vertical = 0.0
	
	if Input.is_physical_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move_forward += 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move_forward -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		move_strafe += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		move_strafe -= 1.0
	if Input.is_key_pressed(KEY_SPACE) or Input.is_physical_key_pressed(KEY_E):
		move_vertical += 1.0
	if Input.is_physical_key_pressed(KEY_C) or Input.is_physical_key_pressed(KEY_Q):
		move_vertical -= 1.0
	
	# Gamepad movement
	var stick_move_x = Input.get_joy_axis(0, 0)
	var stick_move_y = Input.get_joy_axis(0, 1)
	if abs(stick_move_x) > deadzone:
		move_strafe += sign(stick_move_x) * (abs(stick_move_x) - deadzone) / (1.0 - deadzone)
	if abs(stick_move_y) > deadzone:
		move_forward -= sign(stick_move_y) * (abs(stick_move_y) - deadzone) / (1.0 - deadzone)
	if Input.is_joy_button_pressed(0, 0): # Bottom face / Cross: ascend
		move_vertical += 1.0
	if Input.is_joy_button_pressed(0, 1): # Right face / Circle: descend
		move_vertical -= 1.0
	
	var current_speed = base_speed
	if Input.is_key_pressed(KEY_SHIFT) or Input.is_joy_button_pressed(0, 12): # Shift / D-pad Up
		current_speed *= fast_multiplier
	elif Input.is_key_pressed(KEY_CONTROL) or Input.is_key_pressed(KEY_ALT):
		current_speed *= slow_multiplier
	
	var forward_dir = -global_transform.basis.z
	var right_dir = global_transform.basis.x
	var up_dir = Vector3.UP
	
	var input_vector = (forward_dir * move_forward + right_dir * move_strafe).normalized() * min(Vector2(move_forward, move_strafe).length(), 1.0)
	var target_velocity = (input_vector + up_dir * clamp(move_vertical, -1.0, 1.0)) * current_speed
	
	velocity = velocity.linear_interpolate(target_velocity, 1.0 - exp(-delta * 12.0))
	global_transform.origin += velocity * delta
	
	# Update diagnostics overlay
	var pos = global_transform.origin
	var map_label = "Field Lab"
	var map_id = "range"
	var tri_count = 0
	if is_instance_valid(game) and is_instance_valid(game.recovered_map):
		map_id = game.recovered_map.map_id
		map_label = game.get_map_label(map_id) if game.has_method("get_map_label") else map_id
		tri_count = game.recovered_map.triangle_count
	
	_update_path_debug()

	if is_instance_valid(info_label):
		var lod_str = "ON" if show_lod_overlay else "OFF"
		var path_str = "ON" if show_paths else "OFF"
		info_label.text = "Cam Pos: (%.2f, %.2f, %.2f) | Facing: Yaw %.1f°, Pitch %.1f° | Speed: %.1f m/s | Map: %s (%s) | Collision Tris: %d | LODs: %s | Paths: %s" % [
			pos.x, pos.y, pos.z, rad2deg(yaw), rad2deg(pitch), current_speed, map_label, map_id, tri_count, lod_str, path_str
		]
