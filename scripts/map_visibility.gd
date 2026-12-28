extends Node

# Godot 3 native frustum/occlusion culling. No gameplay or per-frame visibility rays.
const SCHEMA = 1
var map_id = ""
var source_root
var data = {}
var entries = []
var occluders = []
var available = false
var configured = false
var native_occlusion = false
var mode = 0
var chunk_count = 0
var original_surfaces = 0
var chunk_surfaces = 0
var world_textures = true
var flat_materials = {}
# Small chunks (props/detail) stop drawing past this distance so the full view
# distance only pays for large structures. 0 disables. Vita default below.
const SMALL_CHUNK_SIZE = 25.0
var cutoff_parts = []
var cutoff_timer = 0.0
var vertex_variant = 0
var original_part_meshes = {}
# Up to 85 m, 60 m while drawing runs late (follow_view): props are what a longer view really costs, large structures hardly add calls.
const PROPS_NEAR = 60.0
const PROPS_FAR = 85.0
var small_chunk_cutoff = PROPS_FAR if OS.get_name() in ["Vita", "PSVita"] else 0.0

func setup(id, root, requested_mode, staged = false):
	map_id = str(id)
	source_root = root
	if "/" in map_id or "\\" in map_id: return false
	var base = "res://assets/map_visibility/" + map_id + "/"
	var file = File.new()
	if file.open(base + "manifest.json", File.READ) != OK: return false
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or not parsed.result is Dictionary: return false
	data = parsed.result
	available = int(data.get("schema", 0)) == SCHEMA and ResourceLoader.exists(base + "chunks.scn")
	if not available: return false
	var settings=get_tree().get_nodes_in_group("combat_effects_settings")
	var textures=settings.empty() or settings[0].world_textures
	if requested_mode==0 and textures: return true
	var state = _configure(staged)
	if state is GDScriptFunctionState: state = yield(state, "completed")
	if not state: return false
	set_mode(requested_mode)
	set_world_textures(textures)
	return true

func _configure(staged = false):
	if configured: return true
	if not available or not is_instance_valid(source_root): return false
	var validated = []
	for item in data.get("sources", []):
		var source = source_root.get_node_or_null(str(item.path))
		if not source is MeshInstance or source.mesh == null: return false
		if source.mesh.get_surface_count() != int(item.surfaces): return false
		for i in range(source.mesh.get_surface_count()):
			if source.mesh.surface_get_array_len(i) != int(item.vertices[i]): return false
			if source.mesh.surface_get_array_index_len(i) != int(item.indices[i]): return false
		var materials = []
		for i in range(source.mesh.get_surface_count()): materials.append(source.get_active_material(i))
		validated.append({"source": source, "mesh": source.mesh, "materials": materials,
			"passthrough": null, "pass_surfaces": [], "parts": [],"solid_surfaces":item.get("solid_surfaces",[])})
	var packed = load("res://assets/map_visibility/" + map_id + "/chunks.scn")
	if not packed is PackedScene: return false
	var root = packed.instance()
	for part in root.get_children():
		var source_index = int(part.get_meta("source_index"))
		if source_index < 0 or source_index >= validated.size():
			root.free()
			return false
		var surfaces = part.get_meta("surfaces")
		if part.mesh == null or surfaces.size() != part.mesh.get_surface_count():
			root.free()
			return false
		for i in surfaces:
			if int(i) < 0 or int(i) >= validated[source_index].materials.size():
				root.free()
				return false
	entries = validated
	var count = 0
	for part in root.get_children():
		var entry = entries[int(part.get_meta("source_index"))]
		var surfaces = part.get_meta("surfaces")
		if bool(part.get_meta("passthrough")):
			entry.passthrough = part.mesh
			entry.pass_surfaces = surfaces
			continue
		var mesh = part.mesh
		part.mesh = null
		root.remove_child(part)
		entry.source.add_child(part)
		part.layers = entry.source.layers
		part.cast_shadow = entry.source.cast_shadow
		part.material_override = entry.source.material_override
		# group_size is the chunk's size in the default partition (finer splits keep the same classification).
		var group_size = float(part.get_meta("group_size")) if part.has_meta("group_size") and float(part.get_meta("group_size")) >= 0.0 else mesh.get_aabb().get_longest_axis_size()
		entry.parts.append({"node": part, "mesh": mesh, "surfaces": surfaces, "small": group_size < SMALL_CHUNK_SIZE})
		chunk_count += 1
		chunk_surfaces += surfaces.size()
		count += 1
		if staged and count % 16 == 0: yield(get_tree(), "idle_frame")
	root.free()
	for entry in entries: original_surfaces += entry.materials.size()
	native_occlusion = ClassDB.class_exists("Occluder") and ClassDB.class_exists("OccluderShapePolygon")
	if native_occlusion:
		for item in data.get("occluders", []):
			var source = source_root.get_node_or_null(str(item.path))
			if not source is Spatial: continue
			var shape = ClassDB.instance("OccluderShapePolygon")
			var points = PoolVector2Array()
			for point in item.points: points.append(Vector2(point[0], point[1]))
			if points.size() < 3: continue
			shape.polygon_points = points
			shape.two_way = true
			var occluder = ClassDB.instance("Occluder")
			occluder.name = "VisibilityOccluder"
			occluder.shape = shape
			var b = item.basis
			var p = item.origin
			occluder.transform = Transform(Basis(Vector3(b[0],b[1],b[2]),Vector3(b[3],b[4],b[5]),Vector3(b[6],b[7],b[8])),Vector3(p[0],p[1],p[2]))
			occluder.visible = false
			source.add_child(occluder)
			occluders.append(occluder)
	configured = true
	set_small_chunk_cutoff(small_chunk_cutoff)
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("VISIBILITY", "%s chunks=%d surfaces=%d/%d occluders=%d native=%s" % [map_id,chunk_count,chunk_surfaces,original_surfaces,occluders.size(),str(native_occlusion)])
	return true

func set_small_chunk_cutoff(meters):
	small_chunk_cutoff = max(0.0, float(meters))
	cutoff_parts = []
	for entry in entries:
		for part in entry.parts:
			if not is_instance_valid(part.node): continue
			part.node.visible = true
			if not part.small or not part.node.is_inside_tree(): continue
			var box = part.mesh.get_aabb()
			cutoff_parts.append({"node": part.node, "center": part.node.global_transform.xform(box.position + box.size * 0.5), "radius": box.size.length() * 0.5})
	set_process(small_chunk_cutoff > 0.0 and not cutoff_parts.empty())
	cutoff_timer = 1.0

# `share`: 0 at the shortest view the automatic distance allows, 1 at the full one.
func follow_view(share):
	if small_chunk_cutoff > 0.0: small_chunk_cutoff = lerp(PROPS_NEAR, PROPS_FAR, clamp(share, 0.0, 1.0))

# GeometryInstance.lod_max_distance has no effect in this Godot 3.5.3 build, so
# small chunks are switched by a throttled script check (~140 chunks at 5 Hz).
func _process(delta):
	cutoff_timer += delta
	if cutoff_timer < 0.2: return
	cutoff_timer = 0.0
	var camera = get_viewport().get_camera()
	if not is_instance_valid(camera) or mode == 0: return
	var eye = camera.global_transform.origin
	for item in cutoff_parts:
		var near = eye.distance_to(item.center) - item.radius < small_chunk_cutoff
		if item.node.visible != near: item.node.visible = near

# Diagnostic/optimisation: every world shader is unshaded and never reads NORMAL or
# TANGENT, so these attributes only add bytes the Vita has to move per vertex.
# 0 = baked format, 1 = no normal/tangent (colour/UV stay compressed),
# 2 = no normal/tangent and no compression.
func set_vertex_variant(value):
	value = int(clamp(value, 0, 2))
	if not configured or value == vertex_variant: return
	for entry in entries:
		for part in entry.parts:
			if not is_instance_valid(part.node): continue
			var id = part.node.get_instance_id()
			if not original_part_meshes.has(id): original_part_meshes[id] = part.mesh
			part.mesh = original_part_meshes[id] if value == 0 else _stripped_mesh(original_part_meshes[id], value)
			if mode > 0:
				part.node.mesh = part.mesh
				for i in range(part.surfaces.size()): part.node.set_surface_material(i, entry.materials[int(part.surfaces[i])])
	vertex_variant = value
	if mode > 0 and not world_textures: _apply_texture_detail()

func _stripped_mesh(source, value):
	var out = ArrayMesh.new()
	var flags = (Mesh.ARRAY_COMPRESS_COLOR | Mesh.ARRAY_COMPRESS_TEX_UV | Mesh.ARRAY_COMPRESS_TEX_UV2) if value == 1 else 0
	for s in range(source.get_surface_count()):
		var arrays = source.surface_get_arrays(s)
		arrays[Mesh.ARRAY_NORMAL] = null
		arrays[Mesh.ARRAY_TANGENT] = null
		out.add_surface_from_arrays(source.surface_get_primitive_type(s), arrays, [], flags)
	out.custom_aabb = source.get_aabb()
	return out

func set_mode(value):
	value = int(clamp(value, 0, 2))
	if value == mode and (value == 0 or configured): return
	if value > 0 and not configured:
		if not _configure(false): return
	if not configured:
		mode = 0
		return
	if mode > 0 and value > 0:
		for occluder in occluders: occluder.visible = value == 2
		mode = value
		return
	for entry in entries:
		if not is_instance_valid(entry.source): continue
		if mode == 0 and world_textures:
			# Fog preparation may replace instance overrides while original geometry is active.
			for i in range(entry.materials.size()): entry.materials[i] = entry.source.get_active_material(i)
		if value == 0:
			for part in entry.parts: part.node.mesh = null
			entry.source.mesh = entry.mesh
			for i in range(entry.materials.size()): entry.source.set_surface_material(i, entry.materials[i])
		else:
			entry.source.mesh = entry.passthrough
			for i in range(entry.pass_surfaces.size()): entry.source.set_surface_material(i, entry.materials[int(entry.pass_surfaces[i])])
			for part in entry.parts:
				part.node.mesh = part.mesh
				for i in range(part.surfaces.size()): part.node.set_surface_material(i, entry.materials[int(part.surfaces[i])])
	for occluder in occluders: occluder.visible = value == 2
	mode = value
	if not world_textures: _apply_texture_detail()

func set_world_textures(value):
	value=bool(value)
	if value==world_textures: return
	if not configured and not _configure(false): return
	world_textures=value
	_apply_texture_detail()

func detail_material(entry,index):
	var material=entry.materials[index]
	if world_textures or not index in entry.solid_surfaces: return material
	if not material is ShaderMaterial or material.shader.resource_path!="res://shaders/source_fog.shader": return material
	var key=material.get_instance_id()
	if not flat_materials.has(key):
		var flat=material.duplicate()
		flat.set_shader_param("use_texture",false)
		flat.set_shader_param("source_color",Color(.55,.59,.51,1))
		flat.set_shader_param("alpha_cutoff",0.0)
		flat_materials[key]=flat
	return flat_materials[key]

func _apply_texture_detail():
	for entry in entries:
		if mode==0:
			for i in range(entry.materials.size()): entry.source.set_surface_material(i,detail_material(entry,i))
		else:
			for i in range(entry.pass_surfaces.size()): entry.source.set_surface_material(i,detail_material(entry,int(entry.pass_surfaces[i])))
			for part in entry.parts:
				for i in range(part.surfaces.size()): part.node.set_surface_material(i,detail_material(entry,int(part.surfaces[i])))
