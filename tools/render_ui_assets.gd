extends SceneTree

const ModelTools = preload("res://scripts/model_tools.gd")


var map_ids = ["2_285", "2_286", "2_181", "2_182", "2_183", "2_184", "2_185", "2_281", "2_282", "2_283", "2_381", "2_382", "2_383", "2_384", "2_386"]

func _init():
	call_deferred("run")

func run():
	print("[RenderUI] Starting UI asset render pipeline...")
	get_root().size = Vector2(640, 360)
	var weapons_only = "--weapons-only" in OS.get_cmdline_args()
	
	# 1. Render Map Previews (640x360)
	# Map captures are intentionally separate; this pass only rebuilds player previews.
	
	# 2. Render Weapon Beauty Shots (512x256)
	yield(render_weapons(), "completed")

	# 3. Render Character Portraits (512x512)
	if not weapons_only: yield(render_characters(), "completed")

	print("[RenderUI] All UI renders completed successfully!")
	quit(0)

func setup_world_env(root):
	var we = WorldEnvironment.new()
	var env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.22, 0.27, 0.32)
	env.ambient_light_color = Color(0.85, 0.88, 0.85)
	env.ambient_light_energy = 0.85
	we.environment = env
	root.add_child(we)

	var sun = DirectionalLight.new()
	sun.rotation_degrees = Vector3(-45, -35, 0)
	sun.light_color = Color(1.0, 0.95, 0.88)
	sun.light_energy = 0.85
	root.add_child(sun)

func render_maps():
	print("[RenderUI] Rendering %d map preview screenshots..." % map_ids.size())
	for id in map_ids:
		for child in get_root().get_children():
			child.queue_free()
		for _i in range(2):
			yield(self, "idle_frame")

		setup_world_env(get_root())

		var map_node = Spatial.new()
		map_node.set_script(load("res://scripts/recovered_map.gd"))
		map_node.map_id = id
		get_root().add_child(map_node)
		if not map_node.load_map():
			printerr("[RenderUI] Failed to load map: " + id)
			continue

		var cam = Camera.new()
		cam.current = true
		cam.fov = 68.0
		cam.near = 0.1
		cam.far = 400.0

		var spawn = map_node.spawn
		var yaw = map_node.metadata.get("spawn_yaw", 0.0)
		var forward = Vector3(-sin(yaw), 0, -cos(yaw)).normalized()
		# Place camera slightly elevated and behind spawn, looking across the scenery
		cam.translation = spawn + Vector3(0, 2.5, 0) - forward * 1.5
		var look_target = spawn + forward * 28.0 + Vector3(0, 1.0, 0)
		cam.look_at(look_target, Vector3.UP)
		get_root().add_child(cam)

		for _i in range(5):
			yield(self, "idle_frame")
		yield(VisualServer, "frame_post_draw")

		var img = get_root().get_texture().get_data()
		img.flip_y()
		
		# Save directly to map folder
		var map_preview_path = "res://assets/maps/" + id + "/preview.png"
		var log_preview_path = "res://logs/previews/" + id + ".png"
		img.save_png(map_preview_path)
		img.save_png(log_preview_path)
		print("[RenderUI] Saved preview for map " + id + " -> " + map_preview_path)

func render_weapons():
	var file = File.new()
	if file.open("res://assets/weapons/catalog.json", File.READ) != OK:
		return
	var weapons = JSON.parse(file.get_as_text()).result
	file.close()

	print("[RenderUI] Rendering %d weapon beauty shots..." % weapons.size())
	var only = []
	for arg in OS.get_cmdline_args():
		if str(arg).begins_with("--only="): only = str(arg).substr(7).split(",")
	for w in weapons:
		var id = w.id
		var path = w.path
		if not only.empty() and not id in only: continue
		for child in get_root().get_children():
			child.queue_free()
		for _i in range(2):
			yield(self, "idle_frame")

		var vp = Viewport.new()
		vp.size = Vector2(1024, 256)
		vp.transparent_bg = true
		vp.own_world = true
		vp.render_target_update_mode = Viewport.UPDATE_ALWAYS
		get_root().add_child(vp)

		var world_root = Spatial.new()
		vp.add_child(world_root)

		var model = ModelTools.centered_instance(path)
		if not model:
			continue
		world_root.add_child(model)
		model.rotation_degrees = Vector3(0, 90, 0)
		# The launchers are long, pencil-thin shapes in the narrow 4:1 strip.
		# Enlarge their vertical silhouette for the UI thumbnail only; gameplay
		# models and source geometry keep their original proportions.
		if id in ["misc_M1bazooka_gun_geo", "misc_panzerschrek_gun_geo"]:
			model.scale = Vector3(1.0, 1.45, 1.0)
		if id.begins_with("misc_"): _hide_preview_ammo(model)
		# Rebuild meshes so camera framing uses real vertices (animated launcher meshes carry
		# inflated bounds) and drop loose props that are not part of the gun silhouette.
		_tighten_meshes(model, _icon_cutouts(id))
		var tight = _vertex_bounds(model)
		model.translation -= tight.position + tight.size * 0.5

		var cam = Camera.new()
		cam.projection = Camera.PROJECTION_ORTHOGONAL
		var bounds = _vertex_bounds(model)
		cam.size = max(bounds.size.y, bounds.size.x / 4.0) * 1.12
		cam.translation = bounds.position + bounds.size * 0.5 + Vector3(0, 0, 3.0)
		cam.current = true
		world_root.add_child(cam)

		for _i in range(4):
			yield(self, "idle_frame")
		yield(VisualServer, "frame_post_draw")

		var img = vp.get_texture().get_data()
		img.flip_y()
		if id.begins_with("misc_"):
			# Skeleton rest transforms scale skinned launchers; refit to the visible alpha box.
			var box = _alpha_box(img)
			if box.size.x > 0:
				var per_pixel = cam.size / vp.size.y
				var center = box.position + box.size * 0.5
				cam.translation += Vector3((center.x - vp.size.x * 0.5) * per_pixel, -(center.y - vp.size.y * 0.5) * per_pixel, 0)
				cam.size = max(box.size.y, box.size.x / 4.0) * per_pixel * 1.12
				for _i in range(3):
					yield(self, "idle_frame")
				yield(VisualServer, "frame_post_draw")
				img = vp.get_texture().get_data()
				img.flip_y()
		var out_path = "res://assets/ui/renders/weapons/" + id + ".png"
		img.save_png(out_path)
		print("[RenderUI] Saved weapon render: " + out_path)

func render_characters():
	var file = File.new()
	if file.open("res://assets/characters/catalog.json", File.READ) != OK:
		return
	var characters = JSON.parse(file.get_as_text()).result
	file.close()

	print("[RenderUI] Rendering %d character portraits..." % characters.size())
	for c in characters:
		var id = c.id
		var path = c.path
		for child in get_root().get_children():
			child.queue_free()
		for _i in range(2):
			yield(self, "idle_frame")

		var vp = Viewport.new()
		vp.size = Vector2(612, 580)
		vp.transparent_bg = true
		vp.own_world = true
		vp.render_target_update_mode = Viewport.UPDATE_ALWAYS
		get_root().add_child(vp)

		var world_root = Spatial.new()
		vp.add_child(world_root)

		var model = ModelTools.centered_instance(path)
		if not model:
			continue
		world_root.add_child(model)
		model.rotation_degrees = Vector3(0, 180, 0)
		_relax_arms(model)

		# Front-facing, full-body uniform study. Fit actual transformed bounds.
		var bounds = ModelTools.gather_bounds(model)[0]
		var center = bounds.position + bounds.size * 0.5
		var cam = Camera.new()
		cam.projection = Camera.PROJECTION_ORTHOGONAL
		cam.size = max(bounds.size.y, bounds.size.x / (612.0 / 580.0)) * 1.10
		cam.translation = center + Vector3(0, 0, 4)
		cam.current = true
		world_root.add_child(cam)

		for _i in range(4):
			yield(self, "idle_frame")
		yield(VisualServer, "frame_post_draw")

		var img = vp.get_texture().get_data()
		img.flip_y()
		var out_path = "res://assets/ui/renders/uniforms/" + id + ".png"
		img.save_png(out_path)
		print("[RenderUI] Saved uniform portrait: " + out_path)

func _relax_arms(node):
	if node is Skeleton:
		for name in ["JO_shoulder_L", "JO_shoulder_R"]:
			var index = node.find_bone(name)
			if index < 0: continue
			var pose = node.get_bone_global_pose(index)
			pose.basis = Basis(Vector3(0, 0, 1), -sign(pose.origin.x) * 0.60) * pose.basis
			node.set_bone_global_pose_override(index, pose, 1.0, true)
	for child in node.get_children(): _relax_arms(child)

func _alpha_box(img):
	img.lock()
	var low = Vector2(img.get_width(), img.get_height())
	var high = Vector2(-1, -1)
	for y in range(img.get_height()):
		for x in range(img.get_width()):
			if img.get_pixel(x, y).a > 0.03:
				low = Vector2(min(low.x, x), min(low.y, y))
				high = Vector2(max(high.x, x + 1), max(high.y, y + 1))
	img.unlock()
	return Rect2(low, high - low) if high.x >= 0 else Rect2()

func _icon_cutouts(id):
	# Local-space boxes of loose geometry hidden from icon renders.
	if id == "rifle_enfieldScoped_gun_geo":
		# This model combines the floating stripper-clip cartridges with the rifle
		# mesh, so remove that small rest-pose-only volume in the rendered preview.
		return [AABB(Vector3(-0.010, 0.074, -0.205), Vector3(0.020, 0.13, 0.105))]
	return []

func _vertex_bounds(node, parent_transform = Transform()):
	# Skinned mesh AABBs include bone-range padding; frame the real vertices instead.
	var transform = parent_transform * node.transform if node is Spatial else parent_transform
	var box = null
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			for vertex in node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]:
				var point = transform.xform(vertex)
				box = AABB(point, Vector3.ZERO) if box == null else box.expand(point)
	for child in node.get_children():
		var child_box = _vertex_bounds(child, transform)
		if child_box.size != Vector3.ZERO:
			box = child_box if box == null else box.merge(child_box)
	return box if box != null else AABB()

func _tighten_meshes(node, cutouts):
	if node is MeshInstance and node.mesh:
		var rebuilt = ArrayMesh.new()
		for surface in range(node.mesh.get_surface_count()):
			var arrays = node.mesh.surface_get_arrays(surface)
			var verts = arrays[Mesh.ARRAY_VERTEX]
			var indices = arrays[Mesh.ARRAY_INDEX]
			if indices != null and not cutouts.empty():
				var kept = PoolIntArray()
				for t in range(0, indices.size(), 3):
					var inside = false
					for box in cutouts:
						var touches = false
						for k in range(3):
							if box.has_point(verts[indices[t + k]]): touches = true
						inside = inside or touches
					if not inside:
						kept.append(indices[t]); kept.append(indices[t + 1]); kept.append(indices[t + 2])
				arrays[Mesh.ARRAY_INDEX] = kept
			rebuilt.add_surface_from_arrays(node.mesh.surface_get_primitive_type(surface), arrays)
			rebuilt.surface_set_material(surface, node.mesh.surface_get_material(surface))
			rebuilt.surface_set_name(surface, node.mesh.surface_get_name(surface))
		node.mesh = rebuilt
	for child in node.get_children(): _tighten_meshes(child, cutouts)

func _hide_preview_ammo(node):
	# Launcher reload rockets are separate skinned props, not part of the gun silhouette.
	if node is Skeleton:
		var index = node.find_bone("JO_ammo")
		if index >= 0:
			var pose = node.get_bone_global_pose(index)
			pose.basis = pose.basis.scaled(Vector3.ONE * 0.00001)
			node.set_bone_global_pose_override(index, pose, 1.0, true)
	for child in node.get_children(): _hide_preview_ammo(child)
