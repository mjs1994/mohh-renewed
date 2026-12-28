extends Reference
const LoadSlice = preload("res://scripts/load_slice.gd")

const Cutouts = preload("res://scripts/cutout_materials.gd")

static func nearest(resource, visited = null):
	if visited == null:
		visited = {}
	if not resource is Resource or visited.has(resource.get_instance_id()):
		return
	visited[resource.get_instance_id()] = true
	if resource is BitmapFont:
		for index in range(resource.get_texture_count()):
			nearest(resource.get_texture(index), visited)
	if resource is Texture:
		resource.flags = resource.flags & ~(Texture.FLAG_FILTER | Texture.FLAG_ANISOTROPIC_FILTER)
		return
	for property in resource.get_property_list():
		if property.type == TYPE_OBJECT:
			var value = resource.get(property.name)
			if value is Resource:
				nearest(value, visited)

static func apply(node, staged = false, tree = null, visited = null):
	if visited == null: visited = {}
	var budget = OS.get_ticks_msec()
	if node is MeshInstance and node.mesh:
		node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		for index in range(node.mesh.get_surface_count()):
			if staged and tree != null and OS.get_ticks_msec()-budget >= LoadSlice.ms():
				yield(tree,"idle_frame")
				budget = OS.get_ticks_msec()
			var mat = node.get_active_material(index)
			if mat is SpatialMaterial:
				# Use unshaded rendering with original baked vertex lighting (COLOR_0)
				# where available, but disable when the mesh lacks vertex colors to
				# prevent uninitialized attribute corruption/flicker on PowerVR GLES2.
				mat.flags_unshaded = true
				if node.mesh.surface_get_format(index) & Mesh.ARRAY_FORMAT_COLOR:
					mat.vertex_color_use_as_albedo = true
				else:
					mat.vertex_color_use_as_albedo = false
				mat.params_cull_mode = SpatialMaterial.CULL_DISABLED
				if "__GE_BLEND_" in mat.resource_name:
					# Original vertex-alpha terrain layers share the base surface.
					# Draw after solids without competing depth writes.
					mat.flags_transparent = true
					mat.params_depth_draw_mode = SpatialMaterial.DEPTH_DRAW_DISABLED
				nearest(mat,visited)
				# Cut-outs (fences, leaves) get no mipmaps. A smaller level averages the hidden
				# pixels into the solid ones and passes the low cut-off as a solid tinted card.
				if Cutouts.NAMES.has(mat.resource_name) and mat.albedo_texture:
					mat.albedo_texture.flags = mat.albedo_texture.flags & ~Texture.FLAG_MIPMAPS
				if "__GE_BLEND_" in mat.resource_name:
					var blended = ShaderMaterial.new()
					blended.shader = preload("res://shaders/source_alpha.shader")
					blended.resource_name = mat.resource_name
					blended.set_shader_param("source_texture", mat.albedo_texture)
					blended.set_shader_param("alpha_cutoff", (float(mat.resource_name.split("__GE_BLEND_")[1].split("__")[0]) + 0.5) / 255.0)
					if "__LAYER_" in mat.resource_name:
						blended.render_priority = int(mat.resource_name.split("__LAYER_")[1])
					node.set_surface_material(index, blended)
			elif mat:
				nearest(mat,visited)
	if node is TextureRect and node.texture:
		nearest(node.texture,visited)
	for child in node.get_children():
		var state = apply(child,staged,tree,visited)
		if state is GDScriptFunctionState: yield(state,"completed")
