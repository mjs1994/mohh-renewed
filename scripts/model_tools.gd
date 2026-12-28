extends Reference

static func is_player_option_weapon(weapon):
	return weapon.get("selectable", true) and not str(weapon.get("id", "")) in ["mmg_mg42_gun_geo", "grenade_frag_gun_geo", "grenade_stick_geo", "grenade_mills_geo", "mortar_geo", "Artillery_gun_Geo", "PISTOL_45auto_gun_geo", "pistol_p08_gun_geo"]
const TexturePolicy = preload("res://scripts/texture_policy.gd")

# PC testing only: MOHH_FORCE_VITA_MODELS=1 makes a desktop run take the Vita model path.
static func forced_vita_models():
	return OS.get_environment("MOHH_FORCE_VITA_MODELS") == "1"

# Console-class platforms use lighter third-person guns (tools/make_gun_lods.py): gun_lod.glb is
# ~36% of the triangles (Android/Switch), gun_lod2.glb ~20% (Vita). Bots otherwise carry the
# full first-person mesh.
static func uses_light_models():
	return OS.get_name() in ["Vita", "PSVita", "Android", "iOS", "Switch"] or forced_vita_models()

static func third_person_gun_path(path):
	path = str(path)
	if uses_light_models() and path.ends_with("/gun.glb"):
		if OS.get_name() in ["Vita", "PSVita"] or forced_vita_models():
			var vita_lod = path.get_base_dir() + "/gun_lod2.glb"
			if ResourceLoader.exists(vita_lod): return vita_lod
		var lod = path.get_base_dir() + "/gun_lod.glb"
		if ResourceLoader.exists(lod): return lod
	return path

# 33 of 35 uniforms ship one ~3.4k-index body; tools/make_character_lods.py writes <id>_lod.glb
# (~34% of the triangles, same skeleton/skin/surfaces). The two infantry uniforms already have
# their own LODs and keep their file.
static func third_person_body_path(path):
	path = str(path)
	if uses_light_models() and path.ends_with(".glb") and not path.ends_with("_lod.glb"):
		var lod = path.get_basename() + "_lod.glb"
		if ResourceLoader.exists(lod): return lod
	return path

static func reduce_vita_character_mesh(node, enabled=null):
	if enabled==null: enabled=OS.get_name() in ["Vita","PSVita"] or forced_vita_models()
	if not enabled: return
	# Keep a single reduced mesh BEFORE entering the scene tree. This avoids
	# allocating three CPU-skinned copies and switching their native buffers.
	if node is Skeleton:
		var candidates=[]
		var chosen=null
		var best=-1
		for child in node.get_children():
			if not child is MeshInstance: continue
			var label=child.name.to_lower()
			var level=3 if "lod3" in label else (2 if "lod2" in label else (1 if "lod1" in label else 0))
			if level==0: continue
			candidates.append(child)
			if level>best:
				best=level
				chosen=child
		if candidates.size()>1:
			for child in candidates:
				if child==chosen: continue
				node.remove_child(child)
				child.free()
			chosen.name="OriginalMesh"
	for child in node.get_children(): reduce_vita_character_mesh(child,enabled)

static func gather_bounds(node, parent_transform = Transform()):
	var bounds = AABB()
	var has_mesh = false
	var transform = parent_transform
	if node is Spatial:
		transform = parent_transform * node.transform
	if node is MeshInstance and node.mesh:
		bounds = transform.xform(node.get_aabb())
		has_mesh = true
	for child in node.get_children():
		var result = gather_bounds(child, transform)
		if result[1]:
			bounds = bounds.merge(result[0]) if has_mesh else result[0]
			has_mesh = true
	return [bounds, has_mesh]

# Any platform on forced software skinning (project.godot skinning.mobile) loses
# per-instance materials unless they are set on the rebuilt mesh: Vita, Android and iOS.
static func uses_vita_materials():
	return OS.get_name() in ["Vita", "PSVita", "Android", "iOS"] or forced_vita_models()

static func prepare_materials(node, viewmodel = false, vita_materials = null, merge_surfaces = false):
	if vita_materials == null: vita_materials = uses_vita_materials()
	if node is MeshInstance and node.mesh:
		# Software skinning copies mesh defaults; keep a local mesh and safe defaults.
		# Call before entering the tree so the original lit material is never attached.
		if vita_materials:
			node.mesh = vita_skinning_mesh(node.mesh)
			if viewmodel or merge_surfaces:
				# merge_surfaces may be an actor that names surfaces which must stay separate.
				var protected = merge_surfaces.protected_surfaces(node) if merge_surfaces is Object else []
				node.mesh = merge_identical_surfaces(node.mesh, protected)
			node.software_skinning_transform_normals = false
		elif (viewmodel or merge_surfaces) and uses_light_models():
			# Switch: no Vita material rewrite, but fewer draw calls still help.
			var keep = merge_surfaces.protected_surfaces(node) if merge_surfaces is Object else []
			node.mesh = merge_identical_surfaces(node.mesh, keep)
		node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		for index in range(node.mesh.get_surface_count()):
			var original = node.get_active_material(index)
			if original is SpatialMaterial:
				var material = original.duplicate()
				material.roughness = 0.95
				material.flags_unshaded = true
				material.params_cull_mode = SpatialMaterial.CULL_DISABLED
				var arrays = node.mesh.surface_get_arrays(index)
				if material.albedo_texture == null and arrays.size() > Mesh.ARRAY_COLOR and arrays[Mesh.ARRAY_COLOR] != null:
					material.vertex_color_use_as_albedo = true
				else:
					material.vertex_color_use_as_albedo = false
				if viewmodel:
					material.render_priority = 1
				TexturePolicy.nearest(material)
				var prepared = source_unshaded_material(material) if vita_materials else material
				if vita_materials: node.mesh.surface_set_material(index, prepared)
				node.set_surface_material(index, prepared)
	for child in node.get_children():
		prepare_materials(child, viewmodel, vita_materials, merge_surfaces)

static func vita_skinning_mesh(source):
	# Keep UV/color/normal storage explicit when Godot builds its CPU-skinned copy.
	# Imported packed formats work on static maps but are not needed for small rigs.
	if source.get_blend_shape_count() > 0: return source.duplicate()
	var mesh = ArrayMesh.new()
	mesh.resource_name = source.resource_name
	for i in range(source.get_surface_count()):
		mesh.add_surface_from_arrays(source.surface_get_primitive_type(i), source.surface_get_arrays(i), [], 0)
		mesh.surface_set_material(i, source.surface_get_material(i))
	return mesh

# Every draw call costs the Vita about 0.03 ms plus state changes. The first-person arms
# are 10 surfaces that use only 2 distinct textures; merging surfaces whose material
# is identical (same texture pixels, colour and flags) renders exactly the same image
# with 2 draws. Opaque materials only, so no blend ordering can change.
static func merge_identical_surfaces(source, protected = []):
	var count = source.get_surface_count()
	if count < 2 or source.get_blend_shape_count() > 0: return source
	var groups = {}
	var order = []
	for i in range(count):
		var key = _surface_merge_key(source, i)
		if i in protected or key == "":
			key = "unique_" + str(i)
		if not groups.has(key):
			groups[key] = []
			order.append(key)
		groups[key].append(i)
	if order.size() == count: return source
	var out = ArrayMesh.new()
	out.resource_name = source.resource_name
	var surface_map = {} # old surface index -> new surface index (users that address surfaces by number)
	for key in order:
		var merged = null
		for i in groups[key]:
			var arrays = source.surface_get_arrays(i)
			if merged == null:
				merged = arrays
				continue
			var base = merged[Mesh.ARRAY_VERTEX].size()
			for slot in range(Mesh.ARRAY_MAX):
				if arrays[slot] == null: continue
				var joined = merged[slot]
				if slot == Mesh.ARRAY_INDEX:
					for index in arrays[slot]: joined.append(int(index) + base)
				else:
					joined.append_array(arrays[slot])
				merged[slot] = joined
		var first = groups[key][0]
		for old_index in groups[key]: surface_map[old_index] = out.get_surface_count()
		out.add_surface_from_arrays(source.surface_get_primitive_type(first), merged, [], 0)
		out.surface_set_material(out.get_surface_count() - 1, source.surface_get_material(first))
	out.set_meta("surface_map", surface_map)
	return out

static func _surface_merge_key(mesh, surface):
	var material = mesh.surface_get_material(surface)
	if not material is SpatialMaterial or material.flags_transparent or material.albedo_texture == null: return ""
	var texture_hash = str(hash(material.albedo_texture.get_data().get_data()))
	var arrays_present = ""
	for slot in range(Mesh.ARRAY_MAX):
		arrays_present += "1" if mesh.surface_get_format(surface) & (1 << slot) else "0"
	return "%s|%s|%s|%d|%d|%s|%s|%s" % [texture_hash, str(material.albedo_color), str(material.uv1_scale) + str(material.uv1_offset), material.params_cull_mode, mesh.surface_get_primitive_type(surface), arrays_present, str(material.params_use_alpha_scissor) + str(material.params_alpha_scissor_threshold), str(material.vertex_color_use_as_albedo)]

static func source_unshaded_material(source):
	var material = ShaderMaterial.new()
	material.resource_name = source.resource_name
	material.shader = preload("res://shaders/source_fog.shader")
	material.render_priority = source.render_priority
	material.set_shader_param("source_texture", source.albedo_texture)
	material.set_shader_param("source_color", source.albedo_color)
	material.set_shader_param("use_texture", source.albedo_texture != null)
	material.set_shader_param("use_vertex_color", source.vertex_color_use_as_albedo)
	material.set_shader_param("uv_scale", Vector2(source.uv1_scale.x, source.uv1_scale.y))
	material.set_shader_param("uv_offset", Vector2(source.uv1_offset.x, source.uv1_offset.y))
	material.set_shader_param("alpha_cutoff", source.params_alpha_scissor_threshold if source.params_use_alpha_scissor else 0.0)
	return material

static func centered_instance(path):
	var resource = load(path)
	if not resource is PackedScene:
		push_error("Weapon failed to import: " + path)
		return null
	var root = resource.instance()
	prepare_materials(root)
	var result = gather_bounds(root)
	if result[1]:
		root.translation -= result[0].position + result[0].size * 0.5
	return root

static func apply_actor_fog(node, settings):
	if node is MeshInstance and node.mesh:
		for index in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(index)
			if material is SpatialMaterial:
				var fogged = ShaderMaterial.new()
				fogged.resource_name = material.resource_name
				fogged.shader = preload("res://shaders/source_fog.shader")
				fogged.set_shader_param("source_texture", material.albedo_texture)
				fogged.set_shader_param("source_color", material.albedo_color)
				fogged.set_shader_param("use_texture", material.albedo_texture != null)
				fogged.set_shader_param("use_vertex_color", material.vertex_color_use_as_albedo)
				fogged.set_shader_param("alpha_cutoff", material.params_alpha_scissor_threshold if material.params_use_alpha_scissor else 0.0)
				node.set_surface_material(index, fogged)
				material = fogged
			if material is ShaderMaterial and material.shader == preload("res://shaders/source_fog.shader"):
				set_fog_parameters(material, settings)
	for child in node.get_children(): apply_actor_fog(child, settings)

static func set_fog_parameters(material, settings):
	material.set_shader_param("distance_fog_enabled", not settings.empty())
	material.set_shader_param("distance_fog_color", Color(str(settings.get("color", "92998f"))))
	material.set_shader_param("distance_fog_begin", float(settings.get("begin", 12.0)))
	material.set_shader_param("distance_fog_end", float(settings.get("end", 125.0)))
	material.set_shader_param("distance_fog_curve", float(settings.get("curve", 0.85)))
