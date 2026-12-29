extends Spatial
const LoadSlice = preload("res://scripts/load_slice.gd")

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

var allow_runtime_cache = true
var runtime_cache_data = {}
var river_cache_applied = false
var allow_map_visibility = true
var visibility_controller
var is_map_loaded = false
var loading_map = false
var staged_resources = {}
var spawn = Vector3.ZERO setget set_spawn, get_spawn
var vertex_count = 0 setget set_vertex_count, get_vertex_count
var triangle_count = 0 setget set_triangle_count, get_triangle_count
var metadata = {}
var collision_visuals = []
var scenery setget set_scenery, get_scenery
var collision_view = false
var map_id = "2_285"
var water_materials = []
var water_offset = Vector2.ZERO
var water_faces = []
var water_regions = []
var water_region_cells = {}
var water_region_large = []
const WATER_CELL_SIZE = 16.0
var maximum_water_height = -1000000.0
var water_collision_faces_removed = 0
const WATER_TAGS = {
	"2_285": ["QItL"], "2_286": ["3lkN"],
	"2_381": ["2IRo"], "2_383": ["2IRo"],
	"2_181": ["emNp"], "h2_2_181": ["HE~U"],
	"h2_1_101": ["prCe"], "h2_1_102": ["prCe"], "h2_1_103": ["prCe"], "h2_1_701": ["03RU"]
}
# Maps with deep water: whoever falls in is lost. There was no jumping in Heroes 2, so its harbours have a floor on the water;
# what lies at or under this height is left out of the collision. (The river of Belgium River is frozen: people walk on it.)
const DEEP_WATER = {"2_181": 15.625, "h2_2_181": -5.609375, "h2_1_101": -5.609375, "h2_1_102": -5.609375, "h2_1_103": -5.609375}
# The landing beach: one wades ashore, and only the open sea is deep.
const SURF = {"h2_1_701": 18.0}
var authentic_spawns = {"allies": [], "axis": [], "all": []}
var authentic_waypoints = []
var spawn_records = []
var spawn_revision = -1
var authored_spawns = false
var distance_fog_materials = []

func get_scenery():
	if not is_map_loaded and not loading_map:
		load_map()
	return scenery

func set_scenery(val):
	scenery = val

func get_vertex_count():
	if not is_map_loaded and not loading_map:
		load_map()
	return vertex_count

func set_vertex_count(val):
	vertex_count = val

func get_triangle_count():
	if not is_map_loaded and not loading_map:
		load_map()
	return triangle_count

func set_triangle_count(val):
	triangle_count = val

func get_spawn():
	if not is_map_loaded and not loading_map:
		load_map()
	return spawn

func set_spawn(val):
	spawn = val

func _map_resource(path, fresh = false):
	if staged_resources.has(path): return staged_resources[path]
	return ResourceLoader.load(path, "", fresh)

func _map_instance(path, fresh = false):
	return _instance_resource(_map_resource(path, fresh))

func _instance_resource(packed):
	var started = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
	var instance = packed.instance()
	if started > 0: _runtime_profiler.add_time("load.scene_instance", OS.get_ticks_usec() - started)
	return instance

func load_map(staged = false):
	loading_map = true
	runtime_cache_data = preload("res://scripts/map_runtime_cache.gd").read(map_id) if allow_runtime_cache else {}
	river_cache_applied = false
	var file = File.new()
	if file.open("res://assets/maps/" + map_id + "/map.json", File.READ) != OK:
		loading_map = false
		return false
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK:
		loading_map = false
		return false
	metadata = parsed.result
	var p = metadata.spawn
	spawn = Vector3(p[0], p[1], p[2])
	
	reload_spawn_data()

	if (map_id in ["2_285", "2_286"]) and ResourceLoader.exists("res://scenes/holland_bridge.tscn"):
		var editable = _map_instance("res://scenes/holland_bridge.tscn")
		var orig_col = editable.get_node("OriginalCollision")
		editable.remove_child(orig_col)
		orig_col.staged_build = staged
		var river = runtime_cache_data.get("river", {})
		if river.get("faces") is PoolVector3Array and river.faces.size() > 0 and river.faces.size() % 6 == 0 and int(river.get("original_triangles",0)) > 0:
			orig_col.prebuilt_faces = river.faces
			orig_col.prebuilt_triangle_count = int(river.original_triangles)
			river_cache_applied = true
		add_child(orig_col)
		LoadSlice.mark(self, "map scene made")
		if staged:
			var collision_build = _runtime_profiler.run_task(orig_col, "build_staged", [], "map.editable_collision_build")
			if collision_build is GDScriptFunctionState: yield(collision_build, "completed")
		LoadSlice.mark(self, "editable collision")
		triangle_count = orig_col.triangle_count
		vertex_count = int(metadata.vertices)
		collision_visuals = [orig_col.get_node("CollisionSource")]
		if map_id == "2_285":
			scenery = editable.get_node("Scenery")
			editable.remove_child(scenery)
			add_child(scenery)
			var profiler_policy_0 = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
			var policy_state = preload("res://scripts/texture_policy.gd").apply(scenery, staged, get_tree())
			if policy_state is GDScriptFunctionState: yield(policy_state,"completed")
			if profiler_policy_0 > 0: _runtime_profiler.add_time("load.texture_policy", OS.get_ticks_usec() - profiler_policy_0)
		else:
			var scenery_path = "res://assets/maps/" + map_id + "/scenery.glb"
			if ResourceLoader.exists(scenery_path):
				var packed = _map_resource(scenery_path, true)
				if packed is PackedScene:
					scenery = _instance_resource(packed)
					add_child(scenery)
					var profiler_policy_1 = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
					var policy_state = preload("res://scripts/texture_policy.gd").apply(scenery, staged, get_tree())
					if policy_state is GDScriptFunctionState: yield(policy_state,"completed")
					if profiler_policy_1 > 0: _runtime_profiler.add_time("load.texture_policy", OS.get_ticks_usec() - profiler_policy_1)
		LoadSlice.mark(self, "scenery and textures")
		editable.free()
		is_map_loaded = true
		var features = _runtime_profiler.run_task(self, "_setup_map_features", [staged], "map.features")
		if features is GDScriptFunctionState: yield(features, "completed")
		_build_scenery_collision()
		loading_map = false
		return true
	if file.open("res://assets/maps/" + map_id + "/collision.bin", File.READ) != OK:
		loading_map = false
		return false
	if file.get_buffer(4).get_string_from_ascii() != "MHCM" or file.get_32() != 1:
		file.close()
		loading_map = false
		return false
	vertex_count = file.get_32()
	triangle_count = file.get_32()
	if vertex_count != int(metadata.vertices) or triangle_count != int(metadata.triangles) or file.get_len() != 16 + vertex_count * 12 + triangle_count * 8:
		file.close()
		loading_map = false
		return false
	var has_scenery = ResourceLoader.exists("res://assets/maps/" + map_id + "/scenery.glb")
	# The bake holds the finished list (tools/bake_map_runtime.gd), so it need not be decoded triangle by triangle.
	var cached = runtime_cache_data.get("collision", {})
	if has_scenery and cached.get("faces") is PoolVector3Array and int(cached.get("triangles", 0)) == triangle_count:
		file.close()
		water_collision_faces_removed = int(cached.removed)
		var baked_body = StaticBody.new()
		baked_body.name = "OriginalCollision"
		add_child(baked_body)
		var baked = preload("res://scripts/collision_builder.gd").install(baked_body,cached.faces,"CollisionShape",staged,get_tree(),_runtime_profiler)
		if baked is GDScriptFunctionState: yield(baked,"completed")
		var made = _setup_recovered_scenery(staged)
		if made is GDScriptFunctionState: yield(made,"completed")
		is_map_loaded = true
		loading_map = false
		return true
	var vertices = PoolVector3Array()
	vertices.resize(vertex_count)
	var decode_budget = OS.get_ticks_msec()
	for index in range(vertex_count):
		if staged and index % 1024 == 0 and OS.get_ticks_msec() - decode_budget >= LoadSlice.ms():
			yield(get_tree(), "idle_frame")
			decode_budget = OS.get_ticks_msec()
		vertices[index] = Vector3(file.get_float(), file.get_float(), file.get_float())
	var groups = {}
	var faces = []
	var deep = DEEP_WATER.get(map_id, null)
	water_collision_faces_removed = 0
	for _index in range(triangle_count):
		if staged and _index % 1024 == 0 and OS.get_ticks_msec() - decode_budget >= LoadSlice.ms():
			yield(get_tree(), "idle_frame")
			decode_budget = OS.get_ticks_msec()
		var a = file.get_16()
		var b = file.get_16()
		var c = file.get_16()
		var mat = file.get_16()
		if max(a, max(b, c)) >= vertex_count:
			file.close()
			loading_map = false
			return false
		if deep != null and max(vertices[a].y, max(vertices[b].y, vertices[c].y)) <= deep + 0.2:
			water_collision_faces_removed += 1
			continue
		if not groups.has(mat):
			groups[mat] = []
		var group = groups[mat]
		group.append(vertices[a])
		group.append(vertices[b])
		group.append(vertices[c])
		groups[mat] = group
		# Two-sided physics is necessary for collision surfaces whose source winding
		# was intended for the original engine's collision query implementation.
		for point in [a, b, c, c, b, a]:
			faces.append(vertices[point])
	file.close()
	var body = StaticBody.new()
	body.name = "OriginalCollision"
	add_child(body)
	var installed = preload("res://scripts/collision_builder.gd").install(body,PoolVector3Array(faces),"CollisionShape",staged,get_tree(),_runtime_profiler)
	if installed is GDScriptFunctionState: yield(installed,"completed")
	var scenery_path = "res://assets/maps/" + map_id + "/scenery.glb"
	if not has_scenery:
		for mat in groups:
			var tool = SurfaceTool.new()
			tool.begin(Mesh.PRIMITIVE_TRIANGLES)
			for v in groups[mat]:
				tool.add_vertex(v)
			# Flags are unshaded: do not call tool.generate_normals(), which is very expensive on Vita CPU
			var instance = MeshInstance.new()
			instance.name = "CollisionMaterial_%d" % mat
			instance.mesh = tool.commit()
			var material = SpatialMaterial.new()
			material.albedo_color = Color.from_hsv(fmod(mat * 0.137, 1.0), 0.13, 0.49 + (mat % 4) * 0.07)
			material.params_cull_mode = SpatialMaterial.CULL_DISABLED
			material.flags_unshaded = true
			material.roughness = 1.0
			instance.material_override = material
			instance.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
			add_child(instance)
			collision_visuals.append(instance)
	else:
		var made = _setup_recovered_scenery(staged)
		if made is GDScriptFunctionState: yield(made,"completed")
	is_map_loaded = true
	loading_map = false
	return true

func _setup_recovered_scenery(staged):
	var packed = _map_resource("res://assets/maps/" + map_id + "/scenery.glb", true)
	if packed is PackedScene:
		scenery = _instance_resource(packed)
		add_child(scenery)
		var profiler_policy_2 = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
		var policy_state = preload("res://scripts/texture_policy.gd").apply(scenery, staged, get_tree())
		if policy_state is GDScriptFunctionState: yield(policy_state,"completed")
		if profiler_policy_2 > 0: _runtime_profiler.add_time("load.texture_policy", OS.get_ticks_usec() - profiler_policy_2)
		var features = _runtime_profiler.run_task(self, "_setup_map_features", [staged], "map.features")
		if features is GDScriptFunctionState: yield(features, "completed")

func _setup_map_features(staged = false):
	water_materials.clear()
	if is_instance_valid(scenery):
		if map_id in ["2_285", "2_286"]:
			_remove_unresolved_holland_fragments(scenery)
		var foliage_path = "res://assets/maps/" + map_id + "/recovered_foliage.glb"
		if not scenery.has_node("RecoveredFoliage") and ResourceLoader.exists(foliage_path):
			var recovered = _map_instance(foliage_path)
			recovered.name = "RecoveredFoliage"
			scenery.add_child(recovered)
			var profiler_policy_3 = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
			var policy_state = preload("res://scripts/texture_policy.gd").apply(recovered, staged, get_tree())
			if policy_state is GDScriptFunctionState: yield(policy_state,"completed")
			if profiler_policy_3 > 0: _runtime_profiler.add_time("load.texture_policy", OS.get_ticks_usec() - profiler_policy_3)
		var details_path = "res://assets/maps/" + map_id + "/recovered_details.glb"
		if not scenery.has_node("RecoveredDetails") and ResourceLoader.exists(details_path):
			var details = _map_instance(details_path)
			details.name = "RecoveredDetails"
			scenery.add_child(details)
			var details_state = preload("res://scripts/texture_policy.gd").apply(details, staged, get_tree())
			if details_state is GDScriptFunctionState: yield(details_state,"completed")
		if map_id == "2_285":
			_restore_holland_leaf_cutouts(scenery)
			var wire_path = "res://assets/maps/2_285/recovered_wire.glb"
			if not scenery.has_node("RecoveredWire") and ResourceLoader.exists(wire_path):
				var wire = _map_instance(wire_path, true)
				wire.name = "RecoveredWire"
				scenery.add_child(wire)
				var profiler_policy_4 = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
				var policy_state = preload("res://scripts/texture_policy.gd").apply(wire, staged, get_tree())
				if policy_state is GDScriptFunctionState: yield(policy_state,"completed")
				if profiler_policy_4 > 0: _runtime_profiler.add_time("load.texture_policy", OS.get_ticks_usec() - profiler_policy_4)
			var gate_path = "res://assets/maps/2_285/recovered_gate.glb"
			if not scenery.has_node("RecoveredGate") and ResourceLoader.exists(gate_path):
				var gate = _map_instance(gate_path)
				gate.name = "RecoveredGate"
				scenery.add_child(gate)
				var profiler_policy_5 = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
				var policy_state = preload("res://scripts/texture_policy.gd").apply(gate, staged, get_tree())
				if policy_state is GDScriptFunctionState: yield(policy_state,"completed")
				if profiler_policy_5 > 0: _runtime_profiler.add_time("load.texture_policy", OS.get_ticks_usec() - profiler_policy_5)
		if staged: yield(get_tree(), "idle_frame")
		LoadSlice.mark(self, "scenery textures, foliage, details")
		find_water_materials(scenery)
		if map_id.begins_with("h2_"):
			_bias_h2_overlays(scenery)
		if map_id in ["h2_2_381", "h2_1_301", "h2_1_302"]:
			_setup_sewers_water()
		if map_id == "h2_2_281":
			_stabilize_city_clock(scenery)
		if staged: yield(get_tree(), "idle_frame")
		water_faces = []
		_collect_water_faces(scenery, Transform(), water_faces)
		_prepare_water_regions()
		if map_id in ["2_285", "2_286"]:
			var river_build = _runtime_profiler.run_task(self, "_remove_river_surface_collision", [staged], "map.river_collision_filter")
			if river_build is GDScriptFunctionState: yield(river_build, "completed")
		if map_id == "h2_2_581":
			_stabilize_monastery_paths(scenery)
		LoadSlice.mark(self, "water and river")
		var collision_build = _runtime_profiler.run_task(self, "_setup_scenery_collision", [staged], "map.scenery_collision_build")
		if collision_build is GDScriptFunctionState: yield(collision_build, "completed")
		if staged: yield(get_tree(), "idle_frame")
		LoadSlice.mark(self, "scenery collision")
		_setup_sky()
		if staged: yield(get_tree(), "idle_frame")
		_setup_foliage()
		_setup_source_smoke()
		var visibility_setup = setup_map_visibility(staged)
		if visibility_setup is GDScriptFunctionState: yield(visibility_setup, "completed")
		LoadSlice.mark(self, "sky, smoke, chunks")

func setup_map_visibility(staged = false):
	if not allow_map_visibility or not is_instance_valid(scenery): return false
	var options = get_parent().get("performance_options") if is_instance_valid(get_parent()) else null
	var desired = options.visibility_mode if is_instance_valid(options) else (1 if OS.get_name() in ["Vita", "PSVita"] else 0)
	visibility_controller = preload("res://scripts/map_visibility.gd").new()
	visibility_controller.name = "MapVisibility"
	add_child(visibility_controller)
	var state = visibility_controller.setup(map_id, scenery, desired, staged)
	if state is GDScriptFunctionState: state = yield(state, "completed")
	return state

func set_visibility_mode(value):
	if not allow_map_visibility or not is_map_loaded or loading_map: return
	if not is_instance_valid(visibility_controller): return
	visibility_controller.set_mode(value)

func _setup_source_smoke():
	if map_id != "2_285" or has_node("SourceSmoke"):
		return
	var file = File.new()
	if file.open("res://assets/maps/2_285/effects_source.json", File.READ) != OK:
		return
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or not parsed.result is Dictionary:
		return
	var smoke = preload("res://scripts/smoke_puffs.gd").new()
	smoke.name = "SourceSmoke"
	for entry in parsed.result.get("smoke", []):
		var point = entry.position
		smoke.emitters.append(Vector3(float(point[0]), float(point[1]), float(point[2])))
	add_child(smoke)

var fog_end_base = 125.0
# Auto view distance: fade fully into the fog exactly where geometry is cut off.
func set_fog_cap(distance):
	for material in distance_fog_materials:
		material.set_shader_param("distance_fog_end", min(fog_end_base, max(20.0, float(distance))))

func set_distance_fog(settings):
	if not is_instance_valid(scenery): return
	fog_end_base = float(settings.get("end", 125.0))
	if distance_fog_materials.empty() and not settings.empty():
		var saved_mode = visibility_controller.mode if is_instance_valid(visibility_controller) else 0
		if saved_mode > 0: visibility_controller.set_mode(0)
		_prepare_distance_fog(scenery)
		if saved_mode > 0: visibility_controller.set_mode(saved_mode)
	for material in distance_fog_materials:
		material.set_shader_param("distance_fog_enabled", not settings.empty())
		material.set_shader_param("distance_fog_color", Color(str(settings.get("color", "92998f"))))
		material.set_shader_param("distance_fog_begin", float(settings.get("begin", 12.0)))
		material.set_shader_param("distance_fog_end", float(settings.get("end", 125.0)))
		material.set_shader_param("distance_fog_curve", float(settings.get("curve", 0.85)))

func _prepare_distance_fog(node):
	if node.name in ["OriginalSky", "SkyBackdrop", "ProceduralSky", "SceneryBody"]: return
	if node is MeshInstance and node.mesh:
		for index in range(node.mesh.get_surface_count()):
			var original = node.get_active_material(index)
			if original is SpatialMaterial:
				var material = ShaderMaterial.new()
				material.resource_name = original.resource_name
				material.shader = preload("res://shaders/source_fog.shader")
				material.set_shader_param("source_texture", original.albedo_texture)
				material.set_shader_param("use_texture", original.albedo_texture != null)
				material.set_shader_param("source_color", original.albedo_color)
				material.set_shader_param("use_vertex_color", original.vertex_color_use_as_albedo)
				material.set_shader_param("alpha_cutoff", original.params_alpha_scissor_threshold if original.params_use_alpha_scissor else 0.0)
				node.set_surface_material(index, material)
				var water_index = water_materials.find(original)
				if water_index >= 0: water_materials[water_index] = material
				distance_fog_materials.append(material)
			elif original is ShaderMaterial and original.shader.resource_path in ["res://shaders/source_alpha.shader", "res://shaders/source_cutout.shader"]:
				var material = original.duplicate()
				node.set_surface_material(index, material)
				# Keep water animation's runtime material reference current.
				var water_index = water_materials.find(original)
				if water_index >= 0: water_materials[water_index] = material
				distance_fog_materials.append(material)
	for child in node.get_children(): _prepare_distance_fog(child)

func _stabilize_monastery_paths(node):
	# Coplanar dirt/cobbles/grass must composite in a consistent layer order, not
	# switch as the camera crosses a merged material's sorting centre.
	# Render-only offsets leave source collision and gameplay floors intact.
	var layers = {"Mat_prk4": [1, 0.004], "Mat_Ix7Y": [2, 0.008], "Mat_LKIx": [3, 0.012]}
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(surface)
			if material is SpatialMaterial and material.resource_name in ["Mat_Ix7Y", "Mat_prk4", "Mat_LKIx"]:
				var raised = ShaderMaterial.new()
				raised.shader = preload("res://shaders/source_alpha.shader")
				raised.resource_name = material.resource_name + "__GE_BLEND_16"
				raised.set_shader_param("source_texture", material.albedo_texture)
				raised.set_shader_param("alpha_cutoff", 16.5 / 255.0)
				node.set_surface_material(surface, raised)
				material = raised
			if material is ShaderMaterial:
				var tag = material.resource_name.split("__GE_BLEND_")[0]
				if layers.has(tag):
					material.render_priority = int(layers[tag][0])
					material.set_shader_param("surface_lift", layers[tag][1])
	for child in node.get_children():
		_stabilize_monastery_paths(child)

func _remove_unresolved_holland_fragments(node):
	# The source importer included an unbound model at the origin: 159 small
	# white triangles on Rain, rather than textured world scenery. Work on an
	# instance mesh so neither imported assets nor edited collision are changed.
	if node is MeshInstance and node.mesh is ArrayMesh:
		var unwanted = []
		for surface in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(surface)
			if material and material.resource_name in ["UNRESOLVED", "VertexColor"]:
				var vertices = node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
				var near_origin = true
				for vertex in vertices:
					if node.global_transform.xform(vertex).length() > 2.0:
						near_origin = false
						break
				if near_origin:
					unwanted.append(surface)
		if not unwanted.empty():
			var kept_materials = []
			for surface in range(node.mesh.get_surface_count()):
				if not surface in unwanted:
					kept_materials.append(node.get_active_material(surface))
			node.mesh = node.mesh.duplicate()
			unwanted.invert()
			for surface in unwanted:
				node.mesh.surface_remove(surface)
			for surface in range(kept_materials.size()):
				node.set_surface_material(surface, kept_materials[surface])
	for child in node.get_children():
		_remove_unresolved_holland_fragments(child)

func _bias_h2_overlays(node):
	if node is MeshInstance and node.mesh:
		for i in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(i)
			# H2 source streams use GE filter 0x101 (linear min/mag).
			# Nearest filtering exaggerates moving leaf-edge shimmer.
			var texture = material.albedo_texture if material is SpatialMaterial else (material.get_shader_param("source_texture") if material is ShaderMaterial else null)
			if texture is Texture:
				texture.flags = texture.flags | Texture.FLAG_FILTER
			if material is ShaderMaterial and "__GE_BLEND_" in material.resource_name:
				material.set_shader_param("camera_bias", 0.004)
	for child in node.get_children():
		_bias_h2_overlays(child)

func _stabilize_city_clock(node):
	if node is MeshInstance and node.mesh:
		for i in range(node.mesh.get_surface_count()):
			var original = node.get_active_material(i)
			if original and original.resource_name.begins_with("Mat_ymCx"):
				var texture = original.albedo_texture if original is SpatialMaterial else original.get_shader_param("source_texture")
				var material = ShaderMaterial.new()
				material.shader = preload("res://shaders/source_cutout.shader")
				material.resource_name = "Mat_ymCx__GE_CUTOUT_16"
				material.set_shader_param("source_texture", texture)
				node.set_surface_material(i, material)
	for child in node.get_children():
		_stabilize_city_clock(child)

func _setup_sewers_water():
	if scenery.has_node("SewersWater"):
		var existing_material = scenery.get_node("SewersWater").material_override
		if not existing_material in water_materials:
			water_materials.append(existing_material)
		return
	var water = MeshInstance.new()
	water.name = "SewersWater"
	var plane = PlaneMesh.new()
	var low = metadata.bounds[0]
	var high = metadata.bounds[1]
	plane.size = Vector2(high[0] - low[0] + 80, high[2] - low[2] + 80)
	water.mesh = plane
	water.translation = Vector3((low[0] + high[0]) * 0.5, low[1] - 0.75, (low[2] + high[2]) * 0.5)
	var material = SpatialMaterial.new()
	material.resource_name = "SewersWater"
	material.flags_unshaded = true
	material.albedo_texture = load("res://assets/maps/h2_2_381/water.png")
	material.albedo_texture.flags = material.albedo_texture.flags | Texture.FLAG_REPEAT | Texture.FLAG_FILTER
	material.uv1_scale = Vector3(plane.size.x / 4.0, plane.size.y / 4.0, 1)
	material.params_cull_mode = SpatialMaterial.CULL_DISABLED
	water.material_override = material
	water.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	scenery.add_child(water)
	water_materials.append(material)

func _restore_holland_leaf_cutouts(node):
	# Baked CPT state: alpha test 0xff1006 = (alpha & 255) > 16.
	# The generic GLB exporter used 0.4, deleting low-alpha ivy/leaves.
	# Half-step reproduces the integer comparison with normalized samples.
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			var original = node.get_active_material(surface)
			if original is SpatialMaterial and original.resource_name in ["745A", "KBR7", "MD9h", "oey1", "Rbsv", "Bk~w", "geaP", "kBXr"]:
				var material = original.duplicate()
				material.params_use_alpha_scissor = true
				material.params_alpha_scissor_threshold = 16.5 / 255.0
				node.set_surface_material(surface, material)
	for child in node.get_children():
		_restore_holland_leaf_cutouts(child)

func _setup_foliage():
	var existing = get_node_or_null("FoliageManager")
	# Never infer plants from collision height or inject randomized substitutes.
	# Maps render only source-backed scenery and recovered vegetation assets.
	if is_instance_valid(existing):
		existing.queue_free()

func _has_recovered_foliage(node):
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(surface)
			if material is SpatialMaterial and material.resource_name in ["KBR7", "MD9h"]:
				return true
	for child in node.get_children():
		if _has_recovered_foliage(child):
			return true
	return false

func _setup_scenery_collision(staged = false):
	if not is_instance_valid(scenery):
		return
	var existing = scenery.get_node_or_null("SceneryBody")
	if existing:
		return
	var body = Spatial.new()
	body.name = "SceneryBody"

	var surface_faces = runtime_cache_data.get("scenery", {})
	if surface_faces.empty():
		var collected = _collect_scenery_faces(scenery, Transform(), [], surface_faces, staged)
		if collected is GDScriptFunctionState: yield(collected, "completed")
	scenery.add_child(body)
	for kind in surface_faces:
		var material_body = StaticBody.new()
		material_body.name = kind
		material_body.collision_layer = 2
		material_body.collision_mask = 0
		material_body.set_meta("impact_surface",kind)
		body.add_child(material_body)
		var installed = preload("res://scripts/collision_builder.gd").install(material_body,PoolVector3Array(surface_faces[kind]),"SceneryShape_" + kind,staged,get_tree(),_runtime_profiler,kind)
		if installed is GDScriptFunctionState: yield(installed,"completed")

func _collect_scenery_faces(node, current_xform, faces, surface_faces = null, staged = false):
	if node.name in ["OriginalSky", "SkyBackdrop", "ProceduralSky", "SceneryBody", "FoliageManager", "RecoveredFoliage", "RecoveredDetails", "RecoveredWire", "RecoveredGate", "SewersWater"]:
		return
	var next_xform = current_xform * node.transform if node is Spatial else current_xform
	var collect_budget = OS.get_ticks_msec()
	if node is MeshInstance and node.mesh:
		for i in range(node.mesh.get_surface_count()):
			if staged and OS.get_ticks_msec() - collect_budget >= LoadSlice.ms():
				yield(get_tree(), "idle_frame")
				collect_budget = OS.get_ticks_msec()
			var mat = node.get_active_material(i)
			if mat in water_materials:
				continue # Water does not take bullet hole decals or stop bullets
			if preload("res://scripts/impact_surface.gd").is_foliage(mat,map_id):
				continue # Reviewed leaf/grass cards render but never stop bullets.
			var arrays = node.mesh.surface_get_arrays(i)
			var verts = arrays[Mesh.ARRAY_VERTEX]
			var indices = arrays[Mesh.ARRAY_INDEX]
			var kind = preload("res://scripts/impact_surface.gd").material_type(mat, map_id)
			if surface_faces != null and not surface_faces.has(kind):
				surface_faces[kind] = []
			if indices != null and indices.size() > 0:
				for idx in indices:
					var vertex = next_xform.xform(verts[idx])
					faces.append(vertex)
					if surface_faces != null:
						surface_faces[kind].append(vertex)
			elif verts != null and verts.size() > 0:
				for v in verts:
					var vertex = next_xform.xform(v)
					faces.append(vertex)
					if surface_faces != null:
						surface_faces[kind].append(vertex)
	for c in node.get_children():
		var collected = _collect_scenery_faces(c, next_xform, faces, surface_faces, staged)
		if collected is GDScriptFunctionState: yield(collected, "completed")

	return true

func _setup_sky():
	if not is_instance_valid(scenery):
		return
	var existing_sky = scenery.get_node_or_null("OriginalSky")
	var requested_profile = metadata.get("sky_profile", {})
	var requested_path = str(requested_profile.get("mesh", "")) if requested_profile is Dictionary else ""
	if existing_sky and metadata.has("sky_source_verified") and str(existing_sky.get_meta("source_sky_path", "")) != requested_path:
		scenery.remove_child(existing_sky)
		existing_sky.free()
		existing_sky = null
	if not existing_sky:
		var profile = metadata.get("sky_profile", {})
		var sky_path = str(profile.get("mesh", "")) if profile is Dictionary else ""
		if not sky_path.empty() and ResourceLoader.exists(sky_path):
			# Sky imports are regenerated during reference fixes. A cached
			# PackedScene can retain old mesh/material layouts after reimport.
			var packed_sky = _map_resource(sky_path, true)
			if packed_sky is PackedScene:
				existing_sky = _instance_resource(packed_sky)
				existing_sky.name = "OriginalSky"
				existing_sky.set_meta("source_sky_path", sky_path)
				scenery.add_child(existing_sky)
	if existing_sky:
		_configure_sky_rendering(existing_sky)
		_clamp_sky_edges(existing_sky)
		if map_id == "2_283": _restore_lower_sky_cap(existing_sky)
		_merge_sky_draws(existing_sky)
		var profile = metadata.get("sky_profile", {})
		if profile is Dictionary and not str(profile.get("panorama", "")).empty():
			# Airfield's ~oel is an equirectangular panorama, not a texture authored
			# for the Bridge shell's face UVs. Keep the recovered mesh in the scene
			# data, but render the panorama on a camera-centered sphere so its UVs
			# wrap continuously and cannot create a false overhead hole.
			existing_sky.visible = false
			_setup_sky_backdrop(profile)
	var has_panorama = requested_profile is Dictionary and not str(requested_profile.get("panorama", "")).empty()
	var backdrop = scenery.get_node_or_null("SkyBackdrop")
	if backdrop and not has_panorama:
		scenery.remove_child(backdrop)
		backdrop.queue_free()
	if is_instance_valid(existing_sky): existing_sky.visible = not has_panorama

func _setup_sky_backdrop(profile):
	var texture_path = str(profile.get("panorama", ""))
	if texture_path.empty() or not ResourceLoader.exists(texture_path):
		return
	if scenery.get_node_or_null("SkyBackdrop"):
		return
	var texture = load(texture_path)
	if not texture is Texture:
		return
	var backdrop = MeshInstance.new()
	backdrop.name = "SkyBackdrop"
	var sphere = SphereMesh.new()
	sphere.radius = 500.0
	sphere.height = 1000.0
	sphere.radial_segments = 96
	sphere.rings = 48
	backdrop.mesh = sphere
	var material = SpatialMaterial.new()
	material.albedo_texture = texture
	# Keep the source panorama's clear zenith strip at the sphere pole. Offsetting
	# V pushed the cloud band onto the pole and made it pinch to a radial point
	# when looking straight up (visible in the Airfield screenshot).
	material.uv1_offset = Vector3.ZERO
	material.flags_unshaded = true
	material.params_cull_mode = SpatialMaterial.CULL_DISABLED
	backdrop.material_override = material
	backdrop.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	scenery.add_child(backdrop)

# The sky arrives as one draw per tile, up to 50, mostly the same texture again, and
# drawing calls are what costs the Vita. Neighbours in draw order with the same source
# material become one surface; the order between layers stays.
func _merge_sky_draws(node):
	for child in node.get_children():
		_merge_sky_draws(child)
	if not node is MeshInstance or node.mesh == null or node.mesh.get_surface_count() < 2 or node.has_meta("sky_merged"): return
	var runs = []
	var last = null
	for surface in range(node.mesh.get_surface_count()):
		var material = node.get_active_material(surface)
		var label = material.resource_name.split("__SkyOrder_")[0] if material != null else ""
		# A tile that has to repeat cannot share a surface with one that must not.
		if label != "" and material is SpatialMaterial and material.albedo_texture: label += str(material.albedo_texture.flags)
		if label == "" or label != last: runs.append([])
		runs[-1].append(surface)
		last = label
	if runs.size() == node.mesh.get_surface_count(): return
	var merged = ArrayMesh.new()
	var materials = []
	for run in runs:
		var tool = SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		for surface in run:
			var arrays = node.mesh.surface_get_arrays(surface)
			var vertices = arrays[Mesh.ARRAY_VERTEX]
			var colors = arrays[Mesh.ARRAY_COLOR]
			var uvs = arrays[Mesh.ARRAY_TEX_UV]
			var indices = arrays[Mesh.ARRAY_INDEX]
			var indexed = indices != null and indices.size() > 0
			for k in range(indices.size() if indexed else vertices.size()):
				var i = indices[k] if indexed else k
				if colors != null: tool.add_color(colors[i])
				if uvs != null: tool.add_uv(uvs[i])
				tool.add_vertex(vertices[i])
		tool.commit(merged)
		materials.append(node.get_active_material(run[0]))
	node.mesh = merged
	for surface in range(materials.size()):
		node.set_surface_material(surface, materials[surface])
	node.set_meta("sky_merged", true)

# 2_283 has two cloud layers, each with a cap overhead. The export put both caps in
# the first draw, so the upper one covered the lower and left a lighter octagon. The
# lower (shaded) cap is drawn again where the lower layer starts, order 17.
func _restore_lower_sky_cap(node):
	if node.has_node("LowerCap"): return
	if not (node is MeshInstance and node.mesh):
		for child in node.get_children(): _restore_lower_sky_cap(child)
		return
	var material = node.get_active_material(0)
	if material == null or not material.resource_name.ends_with("__SkyOrder_0"): return
	var arrays = node.mesh.surface_get_arrays(0)
	var colors = arrays[Mesh.ARRAY_COLOR]
	var indices = arrays[Mesh.ARRAY_INDEX]
	if colors == null: return
	var count = indices.size() if indices != null and indices.size() > 0 else colors.size()
	var tool = SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	for t in range(0, count - 2, 3):
		var corners = []
		for k in range(3): corners.append(indices[t + k] if indices != null and indices.size() > 0 else t + k)
		if colors[corners[0]].r > 0.9 or colors[corners[1]].r > 0.9 or colors[corners[2]].r > 0.9: continue
		for i in corners:
			tool.add_color(colors[i])
			tool.add_uv(arrays[Mesh.ARRAY_TEX_UV][i])
			tool.add_vertex(arrays[Mesh.ARRAY_VERTEX][i])
	var cap = MeshInstance.new()
	cap.name = "LowerCap"
	cap.mesh = tool.commit()
	cap.material_override = material.duplicate()
	cap.material_override.render_priority = -120 + 17
	cap.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	node.add_child(cap)

# A sky tile drawn once across its face must not repeat: filtering at the edge would
# pull in the opposite edge and leave a line. Tiled layers (stars) keep repeating.
func _clamp_sky_edges(node):
	var tiled = {}
	_collect_sky_textures(node, tiled)
	for texture in tiled:
		if not tiled[texture]:
			texture.flags = texture.flags & ~(Texture.FLAG_REPEAT | Texture.FLAG_MIPMAPS)

func _collect_sky_textures(node, tiled):
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(surface)
			if not material is SpatialMaterial or material.albedo_texture == null: continue
			var outside = false
			var uvs = node.mesh.surface_get_arrays(surface)[Mesh.ARRAY_TEX_UV]
			if uvs != null:
				for uv in uvs:
					if uv.x < -0.02 or uv.x > 1.02 or uv.y < -0.02 or uv.y > 1.02:
						outside = true
						break
			tiled[material.albedo_texture] = outside or tiled.get(material.albedo_texture, false)
	for child in node.get_children():
		_collect_sky_textures(child, tiled)

func _configure_sky_rendering(node):
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			var source_material = node.get_active_material(surface)
			if source_material is SpatialMaterial:
				var sky_material = source_material.duplicate()
				# Recovered PSP winding points outward in the imported mesh;
				# draw the inner face only, so inspection outside cannot show
				# another copy of its moon/cloud cards through the reverse face.
				sky_material.params_cull_mode = SpatialMaterial.CULL_FRONT
				sky_material.flags_unshaded = true
				# Verified-sky exports retain the original RTC shader/state grouping.
				# Zero-black glow cards use the distinct source blend state; cloud
				# shaders retain texture/vertex alpha instead of becoming solid cards.
				if "__SkyOrder_" in source_material.resource_name:
					var order = int(source_material.resource_name.split("__SkyOrder_")[1])
					sky_material.render_priority = -120 + min(order, 110)
					sky_material.params_depth_draw_mode = SpatialMaterial.DEPTH_DRAW_DISABLED
					if sky_material.albedo_texture:
						sky_material.albedo_texture.flags |= Texture.FLAG_FILTER
				if "__Glow" in source_material.resource_name:
					sky_material.flags_transparent = true
					sky_material.params_use_alpha_scissor = false
					sky_material.params_blend_mode = SpatialMaterial.BLEND_MODE_ADD
				elif "__Moh_Msh_" in source_material.resource_name:
					sky_material.flags_transparent = true
					sky_material.params_use_alpha_scissor = false
				node.set_surface_material(surface, sky_material)
	for child in node.get_children():
		_configure_sky_rendering(child)

func _apply_sky_tint(node, tint):
	if node is MeshInstance and node.mesh:
		for i in range(node.mesh.get_surface_count()):
			var mat = node.get_active_material(i)
			if mat is SpatialMaterial:
				mat.albedo_color = tint
	for child in node.get_children():
		_apply_sky_tint(child, tint)

func find_water_materials(node):
	var water_tags = WATER_TAGS.get(map_id, [])
	if water_tags.empty():
		return
	if node is MeshInstance and node.mesh:
		for i in range(node.mesh.get_surface_count()):
			var mat = node.get_active_material(i)
			if mat is SpatialMaterial or (mat is ShaderMaterial and "__GE_BLEND_" in mat.resource_name):
				var m_name = mat.resource_name
				var tex = mat.albedo_texture if mat is SpatialMaterial else mat.get_shader_param("source_texture")
				var t_path = tex.resource_path if tex else ""
				var is_water = false
				for tag in water_tags:
					if tag in m_name or tag in t_path:
						is_water = true
						break
				if is_water:
					var unique_mat = mat.duplicate()
					node.set_surface_material(i, unique_mat)
					node.mesh.surface_set_material(i, unique_mat)
					water_materials.append(unique_mat)
	for child in node.get_children():
		find_water_materials(child)

func _collect_water_faces(node, parent_transform, faces):
	if node.name in ["OriginalSky", "SceneryBody"]:
		return
	var current = parent_transform * node.transform if node is Spatial else parent_transform
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			if not node.get_active_material(surface) in water_materials:
				continue
			var arrays = node.mesh.surface_get_arrays(surface)
			var vertices = arrays[Mesh.ARRAY_VERTEX]
			var indices = arrays[Mesh.ARRAY_INDEX]
			if indices != null and indices.size() > 0:
				for index in indices:
					faces.append(current.xform(vertices[index]))
			else:
				for vertex in vertices:
					faces.append(current.xform(vertex))
	for child in node.get_children():
		_collect_water_faces(child, current, faces)

func _prepare_water_regions():
	water_regions.clear()
	water_region_cells.clear()
	water_region_large.clear()
	maximum_water_height = -1000000.0
	for index in range(0, water_faces.size(), 3):
		var a = water_faces[index]
		var b = water_faces[index + 1]
		var c = water_faces[index + 2]
		maximum_water_height = max(maximum_water_height, max(a.y, max(b.y, c.y)))
		var ab = Vector2(b.x - a.x, b.z - a.z)
		var ac = Vector2(c.x - a.x, c.z - a.z)
		var denominator = ab.cross(ac)
		if abs(denominator) < 0.00001:
			continue
		var low = Vector2(min(a.x, min(b.x, c.x)), min(a.z, min(b.z, c.z)))
		var high = Vector2(max(a.x, max(b.x, c.x)), max(a.z, max(b.z, c.z)))
		water_regions.append([a, ab, ac, 1.0 / denominator, Rect2(low, high - low).grow(0.001), b.y - a.y, c.y - a.y])


	# Conservative X/Z bins built once; large triangles use a bounded fallback list.
	for region in water_regions:
		var bounds = region[4]
		var first = Vector2(floor(bounds.position.x / WATER_CELL_SIZE), floor(bounds.position.y / WATER_CELL_SIZE))
		var last = Vector2(floor(bounds.end.x / WATER_CELL_SIZE), floor(bounds.end.y / WATER_CELL_SIZE))
		if (last.x - first.x + 1) * (last.y - first.y + 1) > 256:
			water_region_large.append(region)
			continue
		for x in range(int(first.x), int(last.x) + 1):
			for z in range(int(first.y), int(last.y) + 1):
				var key = Vector2(x, z)
				if not water_region_cells.has(key): water_region_cells[key] = []
				water_region_cells[key].append(region)

func water_height_at(position):
	var point = Vector2(position.x, position.z)
	var key = Vector2(floor(point.x / WATER_CELL_SIZE), floor(point.y / WATER_CELL_SIZE))
	var height = _water_height_in_regions(point, water_region_cells.get(key, []))
	var large_height = _water_height_in_regions(point, water_region_large)
	if large_height != null: height = large_height if height == null else max(height, large_height)
	return height

func _water_height_in_regions(point, regions):
	var height = null
	for region in regions:
		if not region[4].has_point(point):
			continue
		var a = region[0]
		var ap = point - Vector2(a.x, a.z)
		var u = ap.cross(region[2]) * region[3]
		var v = region[1].cross(ap) * region[3]
		if u >= -0.0001 and v >= -0.0001 and u + v <= 1.0001:
			var y = a.y + u * region[5] + v * region[6]
			height = y if height == null else max(height, y)
	return height

# Anyone below this has left the map. "fall_limit" is 15 m under the lowest point; Belgium River's frozen river lies at -15 itself.
func void_height():
	return min(-15.0, float(metadata.get("fall_limit", -30.0)) + 12.0) if is_map_loaded else -15.0

func is_fatal_position(position):
	if not is_map_loaded or not (map_id in ["2_285", "2_286"] or DEEP_WATER.has(map_id) or SURF.has(map_id)):
		return false
	if position.y - 0.9 >= maximum_water_height + 0.1:
		return false
	var water_y = water_height_at(position)
	if water_y == null or position.y - 0.9 >= float(water_y) + 0.1: return false
	return not SURF.has(map_id) or not _near_shore(position, float(water_y), SURF[map_id])

func _near_shore(position, level, width):
	var space = get_world().direct_space_state
	for far in [width, width * 0.5]:
		for turn in range(8):
			var at = Vector3(position.x, level, position.z) + Vector3(far, 0, 0).rotated(Vector3.UP, turn * PI * 0.25)
			var hit = space.intersect_ray(at + Vector3(0, 6, 0), at - Vector3(0, 1, 0), [], 1)
			if not hit.empty() and hit.position.y > level + 0.15: return true
	return false

func _remove_river_surface_collision(staged = false):
	water_collision_faces_removed = 0
	if river_cache_applied:
		water_collision_faces_removed = int(runtime_cache_data.river.get("removed",0))
		return
	var river_budget = OS.get_ticks_msec()
	var body = get_node_or_null("OriginalCollision")
	if body == null or water_faces.empty():
		return
	for child in body.get_children():
		if not child is CollisionShape or not child.shape is ConcavePolygonShape:
			continue
		var original = child.shape.get_faces()
		var kept = PoolVector3Array()
		for index in range(0, original.size(), 3):
			if staged and index % 3072 == 0 and OS.get_ticks_msec() - river_budget >= LoadSlice.ms():
				yield(get_tree(), "idle_frame")
				river_budget = OS.get_ticks_msec()
			var a = original[index]
			var b = original[index + 1]
			var c = original[index + 2]
			if max(a.y, max(b.y, c.y)) > maximum_water_height + 0.2:
				kept.append(a)
				kept.append(b)
				kept.append(c)
				continue
			var normal = (b - a).cross(c - a).normalized()
			var on_water = false
			if abs(normal.y) > 0.5:
				var center = (a + b + c) / 3.0
				# Remove submerged riverbed/water support, while retaining the
				# bridge and dry walkways above the visible surface. Quantized
				# collision can sit centimetres above the scenery water mesh.
				for point in [center, a, b, c]:
					var level = water_height_at(point)
					if level != null and point.y <= float(level) + 0.2:
						on_water = true
						break
			if on_water:
				water_collision_faces_removed += 1
			else:
				kept.append(a)
				kept.append(b)
				kept.append(c)
		if kept.size() != original.size():
			var profiler_shape_us = OS.get_ticks_usec() if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled else 0
			child.shape.set_faces(kept)
			if profiler_shape_us > 0: _runtime_profiler.add_time("load.physics_shape_install", OS.get_ticks_usec() - profiler_shape_us)

var sky_shell = null
var sky_backing = null
var sky_far = -1.0
var sky_check_timer = 0.0

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.map_water_sky.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if not visible:
		return
	var active_camera = get_viewport().get_camera()
	if is_instance_valid(active_camera) and is_instance_valid(scenery):
		var view_origin = active_camera.global_transform.origin
		var view_far = active_camera.far
		# Finding the sky again and rescaling it is only needed twice a second or when the view distance changes.
		sky_check_timer -= delta
		if sky_check_timer <= 0.0 or view_far != sky_far or not is_instance_valid(sky_shell) or not sky_shell.is_inside_tree():
			sky_check_timer = 0.5
			sky_far = view_far
			sky_shell = scenery.get_node_or_null("OriginalSky")
			sky_backing = scenery.get_node_or_null("SkyBackdrop")
			if sky_shell:
				var verified = metadata.get("sky_source_verified", {})
				if verified is Dictionary and float(verified.get("max_radius", 0.0)) > 0.0:
					# A sky has no world parallax. Uniformly fit the original shell
					# inside this camera's far plane without changing its angular art.
					sky_shell.scale = Vector3.ONE * min(1.0, view_far * 0.9 / float(verified.max_radius))
			if sky_backing: sky_backing.scale = Vector3.ONE * min(1.0, view_far * 0.9 / 500.0)
		if is_instance_valid(sky_shell): sky_shell.global_transform.origin = view_origin
		if is_instance_valid(sky_backing): sky_backing.global_transform.origin = view_origin
	if water_materials.empty():
		return
	var flow = Vector2(0.035,0.065)
	# Both Holland weather variants use the same river UV orientation.
	if map_id in ["2_285","2_286"]: flow = -flow
	water_offset.x = fposmod(water_offset.x + delta * flow.x, 1.0)
	water_offset.y = fposmod(water_offset.y + delta * flow.y, 1.0)
	var offset_v3 = Vector3(water_offset.x, water_offset.y, 0)
	for mat in water_materials:
		if mat is ShaderMaterial:
			mat.set_shader_param("uv_offset", water_offset)
		else:
			mat.uv1_offset = offset_v3

func clear_map():
	runtime_cache_data = {}
	river_cache_applied = false
	visibility_controller = null
	loading_map = false
	staged_resources.clear()
	distance_fog_materials.clear()
	is_map_loaded = false
	water_materials.clear()
	water_faces = []
	water_regions.clear()
	water_region_cells.clear()
	water_region_large.clear()
	maximum_water_height = -1000000.0
	water_offset = Vector2.ZERO
	for child in get_children():
		remove_child(child)
		child.queue_free()
	collision_visuals.clear()
	scenery = null
	vertex_count = 0
	triangle_count = 0
	spawn = Vector3.ZERO
	spawn_revision = -1
	spawn_records.clear()
	collision_view = false

func default_spawn_data():
	var file = File.new()
	if file.open("res://assets/maps/" + map_id + "/spawns.json", File.READ) != OK:
		return {}
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	return parsed.result if parsed.error == OK and parsed.result is Dictionary else {}

func reload_spawn_data():
	var defaults = default_spawn_data()
	spawn_records = []
	var saved = GameplayEdits.data_for(map_id).get("spawns", null)
	authored_spawns = saved != null
	if authored_spawns:
		spawn_records = saved.duplicate(true)
	else:
		var source = defaults.get("player_spawns", [])
		var closed = GameplayEdits.routes_for(map_id).get("closed_spawns", [])
		for i in range(source.size()):
			var item = source[i]
			var pos = item.get("pos", [0, 0, 0])
			var enabled = true
			for place in closed: # a marker outside the playable ground
				if Vector3(place[0], place[1], place[2]).distance_to(Vector3(pos[0], pos[1], pos[2])) < 0.05: enabled = false
			if map_id in ["2_285", "2_286"]:
				enabled = not str(item.get("id")) in ["Player21", "Player06"]
				if Vector2(pos[0], pos[2]).distance_to(Vector2(-3.051, 12.633)) < 1.8 or Vector2(pos[0], pos[2]).distance_to(Vector2(-10.413, -84.239)) < 2.0:
					enabled = false
			var team = str(item.get("team_bias", "neutral")).to_lower()
			if not team in ["allies", "axis"]:
				team = "neutral"
			spawn_records.append({"id": "spawn_%03d" % (i + 1), "source_id": str(item.get("id", "")), "position": pos, "yaw": float(item.get("yaw", 0)), "team": team, "enabled": enabled, "team_source": "legacy inferred"})
	authentic_spawns = {"allies": [], "axis": [], "all": []}
	for item in spawn_records:
		if not item.enabled:
			continue
		var p = item.position
		var record = [Vector3(p[0], p[1], p[2]), deg2rad(float(item.yaw))]
		authentic_spawns.all.append(record)
		if item.team == "allies" or (authored_spawns and item.team == "neutral"):
			authentic_spawns.allies.append(record)
		if item.team == "axis" or (authored_spawns and item.team == "neutral"):
			authentic_spawns.axis.append(record)
	authentic_waypoints = []
	for point in defaults.get("squad_waypoints", []):
		var p = point.get("pos", [0, 0, 0])
		authentic_waypoints.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
	spawn_revision = GameplayEdits.revision(map_id)

func get_spawn_records():
	if spawn_revision != GameplayEdits.revision(map_id) or spawn_revision < 0:
		reload_spawn_data()
	return spawn_records.duplicate(true)

func resolve_spawn_position(position, excluded = []):
	if not is_inside_tree():
		return {"ok": false, "message": "Map is not loaded", "position": position}
	var space = get_world().direct_space_state
	var hit = preload("res://scripts/map_floor.gd").find_floor(space, position, excluded)
	if hit.empty():
		return {"ok": false, "message": "No floor below saved elevation", "position": position}
	position.y = hit.position.y + 0.95
	if is_fatal_position(position):
		return {"ok": false, "message": "River water is lethal", "position": position}
	var capsule = CapsuleShape.new()
	capsule.radius = 0.36
	capsule.height = 1.0
	var query = PhysicsShapeQueryParameters.new()
	query.set_shape(capsule)
	query.transform = Transform(Basis(Vector3.RIGHT, PI * 0.5), position)
	query.collision_mask = 1
	query.exclude = excluded
	if not space.intersect_shape(query, 1).empty():
		return {"ok": false, "message": "Body/headroom obstructed", "position": position}
	return {"ok": true, "message": "Clear", "position": position}

func get_authentic_spawns(team = ""):
	if not is_map_loaded and not loading_map:
		load_map()
	if spawn_revision != GameplayEdits.revision(map_id):
		reload_spawn_data()
	var t = str(team).to_lower()
	if authored_spawns and t in ["allies", "axis"]:
		return authentic_spawns[t]
	if t == "allies" and authentic_spawns["allies"].size() > 0:
		return authentic_spawns["allies"]
	elif t == "axis" and authentic_spawns["axis"].size() > 0:
		return authentic_spawns["axis"]
	elif authentic_spawns["all"].size() > 0:
		return authentic_spawns["all"]
	return []

func get_authentic_waypoints():
	if not is_map_loaded and not loading_map:
		load_map()
	if authentic_waypoints.size() > 0:
		return authentic_waypoints
	var all_spawns = authentic_spawns.get("all", [])
	var res = []
	for s in all_spawns:
		res.append(s[0])
	return res

func toggle_collision_view():
	collision_view = not collision_view
	for instance in collision_visuals:
		instance.visible = collision_view
	if is_instance_valid(scenery):
		scenery.visible = not collision_view

func set_active(active):
	visible = active
	if has_node("OriginalCollision"):
		$OriginalCollision.collision_layer = 1 if active else 0
	if is_instance_valid(scenery) and scenery.has_node("SceneryBody"):
		var root = scenery.get_node("SceneryBody")
		if root is CollisionObject: root.collision_layer = 2 if active else 0
		for body in root.get_children():
			if body is CollisionObject: body.collision_layer = 2 if active else 0

func _build_scenery_collision():
	return _setup_scenery_collision()

func has_scenery_collision() -> bool:
	return is_instance_valid(scenery) and scenery.has_node("SceneryBody")

func get_safe_spawn_point(team: String = "", requester = null) -> Array:
	if not is_map_loaded and not loading_map:
		load_map()
	var auth_spawns = get_authentic_spawns(team)
	if auth_spawns.empty():
		var fallback_yaw = float(metadata.get("spawn_yaw", 0.0))
		return [spawn, fallback_yaw]

	var space = get_world().direct_space_state if is_inside_tree() else null

	var living_positions = []
	var game = get_parent()
	if is_instance_valid(game):
		if is_instance_valid(game.player) and not game.player.is_dead and game.player != requester:
			living_positions.append(game.player.global_transform.origin)
		if is_instance_valid(game.get("bot_manager")):
			for b in game.bot_manager.get_active_bots():
				if is_instance_valid(b) and not b.is_dead and b != requester:
					living_positions.append(b.global_transform.origin)
		if is_instance_valid(game.get("network_session")):
			for remote_player in game.network_session.remote_players.values():
				if is_instance_valid(remote_player) and remote_player != requester and remote_player.health > 0:
					living_positions.append(remote_player.global_transform.origin)

	var candidates = []
	var spawn_excluded = [requester] if is_instance_valid(requester) else []
	if is_instance_valid(game) and is_instance_valid(game.get("bot_manager")):
		spawn_excluded += game.bot_manager.navigation_exclusions()
	for sp in auth_spawns:
		var pos = Vector3(sp[0].x, sp[0].y, sp[0].z)
		var yaw = float(sp[1])
		if space:
			var resolved = resolve_spawn_position(pos, spawn_excluded)
			if not resolved.ok:
				continue
			pos = resolved.position

		var min_dist = 9999.0
		for act_pos in living_positions:
			var d = pos.distance_to(act_pos)
			if d < min_dist:
				min_dist = d

		candidates.append({"pos": pos, "yaw": yaw, "min_dist": min_dist})

	if candidates.empty():
		# Do not use an unvalidated source point after rejecting every candidate.
		return [spawn, float(metadata.get("spawn_yaw", 0.0))]

	var safe_pool = []
	for c in candidates:
		if c.min_dist >= 8.0:
			safe_pool.append(c)

	var chosen = null
	if not safe_pool.empty():
		chosen = safe_pool[randi() % safe_pool.size()]
	else:
		var best_c = candidates[0]
		for c in candidates:
			if c.min_dist > best_c.min_dist:
				best_c = c
		chosen = best_c

	var jitter = Vector3(rand_range(-0.35, 0.35), 0, rand_range(-0.35, 0.35))
	var final_pos = chosen.pos + jitter
	if space:
		var resolved = resolve_spawn_position(final_pos, spawn_excluded)
		if resolved.ok:
			final_pos = resolved.position
		else:
			final_pos = chosen.pos

	# More players than authored spawn points must not stack capsules. Search
	# validated nearby ground when the best source point is already occupied.
	if not _spawn_has_spacing(final_pos, living_positions):
		for radius in [1.5, 3.0, 4.5, 6.0]:
			for step in range(12):
				var angle = float(step) * TAU / 12.0
				var nearby = chosen.pos + Vector3(cos(angle), 0, sin(angle)) * radius
				if space:
					var resolved_nearby = resolve_spawn_position(nearby, spawn_excluded)
					if not resolved_nearby.ok: continue
					nearby = resolved_nearby.position
				if _spawn_has_spacing(nearby, living_positions):
					return [nearby, chosen.yaw, true]
	return [final_pos, chosen.yaw, _spawn_has_spacing(final_pos, living_positions)]

func _spawn_has_spacing(position, living_positions):
	for other in living_positions:
		if position.distance_squared_to(other) < 1.44: return false
	return true
