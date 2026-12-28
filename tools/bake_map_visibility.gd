extends SceneTree

const CELL_Y = 8.0
const MAX_OCCLUDERS = 64
var cell_size = 32.0
var split_multiplier = 1.0 # --split-multiplier=X: finer culling chunks (budget x X); classification stays that of the default partition
var map_id = ""
var candidates = []
var alpha_cache = {}
var scenery
var recovered
var bake_root
var sources = []
var total_triangles = 0
var total_chunks = 0
var skipped = []

func _init(): call_deferred("run")
func run():
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--map-id="): map_id = arg.split("=", false, 1)[1]
		if arg.begins_with("--cell-size="): cell_size = float(arg.split("=", false, 1)[1])
		if arg.begins_with("--split-multiplier="): split_multiplier = max(1.0, float(arg.split("=", false, 1)[1]))
	if map_id.empty() or cell_size < 8.0:
		quit(1)
		return
	print("VIS_PHASE begin ", map_id)
	get_root().get_node("RuntimeProfiler").set_enabled(false)
	recovered = load("res://scripts/recovered_map.gd").new()
	recovered.allow_map_visibility = false
	recovered.map_id = map_id
	get_root().add_child(recovered)
	print("VIS_PHASE load")
	var loaded = recovered.load_map(false)
	print("VIS_PHASE loaded state ", loaded)
	if loaded is GDScriptFunctionState: loaded = yield(loaded, "completed")
	if not loaded or not is_instance_valid(recovered.scenery):
		quit(1)
		return
	scenery = recovered.scenery
	bake_root = Spatial.new()
	bake_root.name = "VisibilityGeometry"
	var stack = [scenery]
	while not stack.empty():
		var node = stack.pop_back()
		if node.name in ["OriginalSky", "SkyBackdrop", "ProceduralSky", "SceneryBody"]: continue
		if node is MeshInstance and node.mesh: bake_mesh(node)
		for child in node.get_children(): stack.append(child)
	print("VIS_PHASE occluders candidates=", candidates.size())
	var selected = select_occluders()
	var base = "res://assets/map_visibility/" + map_id + "/"
	Directory.new().make_dir_recursive(base)
	var scene = PackedScene.new()
	var error = scene.pack(bake_root)
	if error == OK: error = ResourceSaver.save(base + "chunks.scn", scene, ResourceSaver.FLAG_COMPRESS)
	if error != OK:
		quit(1)
		return
	var manifest = {"schema": 1, "map_id": map_id, "cell_size": cell_size, "cell_height": CELL_Y, "partition": "bounded_surface_bvh", "extra_draw_ratio": 0.25,
		"sources": sources, "chunks": total_chunks, "triangles": total_triangles,
		"occluders": selected, "skipped": skipped, "dependencies": {}}
	var file = File.new()
	if file.open(base + "manifest.json", File.WRITE) != OK:
		quit(1)
		return
	file.store_string(JSON.print(manifest, "  "))
	file.close()
	print("VIS_BAKED ", map_id, " sources=", sources.size(), " chunks=", total_chunks, " triangles=", total_triangles, " occluders=", selected.size())
	bake_root.free()
	quit()

func is_blended(material):
	if material is SpatialMaterial:
		return (material.flags_transparent and not material.params_use_alpha_scissor) or material.params_billboard_mode != SpatialMaterial.BILLBOARD_DISABLED
	if material is ShaderMaterial:
		var code = material.shader.code if material.shader else ""
		return "ALPHA =" in code or "ALPHA=" in code or not material.shader.resource_path in ["res://shaders/source_fog.shader", "res://shaders/source_cutout.shader"]
	return true

func opaque_occluder(material, arrays):
	if material == null or material in recovered.water_materials or is_blended(material): return false
	var texture = null
	var vertex_color = false
	var opacity = 1.0
	var cutoff = 0.0
	if material is SpatialMaterial:
		if material.flags_no_depth_test: return false
		texture = material.albedo_texture
		vertex_color = material.vertex_color_use_as_albedo
		opacity = material.albedo_color.a
		cutoff = material.params_alpha_scissor_threshold if material.params_use_alpha_scissor else 0.0
		if material.flags_transparent: cutoff = max(cutoff, 0.998)
	elif material is ShaderMaterial and material.shader.resource_path == "res://shaders/source_fog.shader":
		cutoff = float(material.get_shader_param("alpha_cutoff"))
		opacity = material.get_shader_param("source_color").a
		texture = material.get_shader_param("source_texture") if material.get_shader_param("use_texture") else null
		vertex_color = bool(material.get_shader_param("use_vertex_color"))
	else: return false
	if vertex_color and arrays[Mesh.ARRAY_COLOR] != null:
		var minimum = 1.0
		for color in arrays[Mesh.ARRAY_COLOR]: minimum = min(minimum, color.a)
		opacity *= minimum
	if texture != null:
		var id = texture.get_instance_id()
		if not alpha_cache.has(id):
			var image = texture.get_data()
			if image.is_compressed(): image.decompress()
			image.convert(Image.FORMAT_RGBA8)
			var bytes = image.get_data()
			var minimum = 255
			for i in range(3, bytes.size(), 4):
				minimum = min(minimum, int(bytes[i]))
				if minimum == 0: break
			alpha_cache[id] = minimum / 255.0
		opacity *= float(alpha_cache[id])
	# Imported maps mark every material as scissored. Fully solid textures still
	# occlude; real alpha holes are rejected by the measured minimum opacity.
	return opacity > cutoff + 0.0001

func bake_mesh(node):
	print("VIS_PHASE mesh ", node.name)
	var mesh = node.mesh
	var path = str(scenery.get_path_to(node))
	if not mesh is ArrayMesh:
		skipped.append({"path": path, "reason": "procedural mesh"})
		return
	if mesh.get_blend_shape_count() > 0 or node.skin != null:
		skipped.append({"path": path, "reason": "animated mesh"})
		return
	var to_map = scenery.global_transform.affine_inverse() * node.global_transform
	var cells = {}
	var pass_surfaces = []
	var solid_surfaces = []
	var arrays_by_surface = []
	var vertex_counts = []
	var index_counts = []
	for surface in range(mesh.get_surface_count()):
		var arrays = mesh.surface_get_arrays(surface)
		arrays_by_surface.append(arrays)
		vertex_counts.append(mesh.surface_get_array_len(surface))
		index_counts.append(mesh.surface_get_array_index_len(surface))
		var material = node.get_active_material(surface)
		if mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES or is_blended(material):
			pass_surfaces.append(surface)
			continue
		if arrays[Mesh.ARRAY_BONES] != null and arrays[Mesh.ARRAY_BONES].size() > 0:
			skipped.append({"path": path, "reason": "bone attributes"})
			return
		var vertices = arrays[Mesh.ARRAY_VERTEX]
		var indices = arrays[Mesh.ARRAY_INDEX]
		var count = indices.size() if indices != null and indices.size() > 0 else vertices.size()
		var opaque = opaque_occluder(material, arrays)
		if opaque: solid_surfaces.append(surface)
		for start in range(0, count, 3):
			var ids = [int(indices[start]),int(indices[start+1]),int(indices[start+2])] if indices != null and indices.size() > 0 else [start,start+1,start+2]
			var a = vertices[ids[0]]
			var b = vertices[ids[1]]
			var c = vertices[ids[2]]
			var center = to_map.xform((a+b+c)/3.0)
			var key = Vector3(floor(center.x/cell_size),floor(center.y/CELL_Y),floor(center.z/cell_size))
			if not cells.has(key): cells[key] = {}
			var group = cells[key]
			if not group.has(surface): group[surface] = []
			for id in ids: group[surface].append(id)
			if opaque:
				var normal = (to_map.xform(b)-to_map.xform(a)).cross(to_map.xform(c)-to_map.xform(a))
				var area = normal.length()*0.5
				if area >= 2.0 and abs(normal.normalized().y) < 0.7:
					candidates.append({"path": path, "surface": surface, "points": [a,b,c], "area": area, "center": center, "used": false})
	var by_surface = {}
	for group in cells.values():
		for surface in group:
			if not by_surface.has(surface): by_surface[surface] = []
			by_surface[surface].append_array(group[surface])
	var leaves = []
	for surface in by_surface:
		leaves.append({"surface":surface,"indices":by_surface[surface],"evaluated":false})
	var default_budget = min(32,max(1,int(mesh.get_surface_count()*0.25)))
	var extra_budget = default_budget
	# Meshes with few surfaces but lots of geometry get almost no default splits, so the
	# finer partition also has a floor.
	if split_multiplier > 1.0: extra_budget = min(96,max(int(ceil(default_budget*split_multiplier)),60))
	# The greedy split order is deterministic, so the first default_budget splits equal
	# the default partition. Chunks record the size of their default-partition ancestor
	# ("group_size") so runtime distance classification is unchanged by finer splits.
	for step in range(extra_budget):
		if step == default_budget: stamp_group_sizes(leaves,arrays_by_surface,to_map)
		var best = null
		var best_score = 32.0
		for leaf in leaves:
			if not leaf.evaluated:
				leaf.split = split_leaf(leaf,arrays_by_surface[leaf.surface][Mesh.ARRAY_VERTEX],to_map)
				leaf.evaluated = true
			if not leaf.split.empty() and leaf.split.score > best_score:
				best = leaf
				best_score = leaf.split.score
		if best == null: break
		leaves.erase(best)
		leaves.append(best.split.left)
		leaves.append(best.split.right)
	if extra_budget <= default_budget or leaves.size() > 0: stamp_missing_group_sizes(leaves,arrays_by_surface,to_map)
	if leaves.empty() or (leaves.size() == 1 and mesh.get_surface_count() == 1): return
	var source_index = sources.size()
	sources.append({"path": path, "surfaces": mesh.get_surface_count(), "vertices": vertex_counts, "indices": index_counts,"solid_surfaces":solid_surfaces})
	for leaf in leaves:
		var chunk = ArrayMesh.new()
		var surface = int(leaf.surface)
		var arrays = remap_arrays(arrays_by_surface[surface],leaf.indices)
		chunk.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays,[],mesh.surface_get_format(surface) & Mesh.ARRAY_COMPRESS_DEFAULT)
		total_triangles += leaf.indices.size()/3
		add_part(chunk,source_index,[surface],false,float(leaf.get("group_size",-1.0)))
		total_chunks += 1
	if not pass_surfaces.empty():
		var passthrough = ArrayMesh.new()
		for surface in pass_surfaces:
			passthrough.add_surface_from_arrays(mesh.surface_get_primitive_type(surface), arrays_by_surface[surface], [], mesh.surface_get_format(surface) & Mesh.ARRAY_COMPRESS_DEFAULT)
		passthrough.custom_aabb = mesh.get_aabb()
		add_part(passthrough, source_index, pass_surfaces, true)

func bounds_of(indices, vertices, transform):
	var bounds = AABB(transform.xform(vertices[int(indices[0])]),Vector3.ZERO)
	for id in indices: bounds = bounds.expand(transform.xform(vertices[int(id)]))
	return bounds

func bounds_area(bounds):
	var size = bounds.size
	return max(0.01,2.0*(size.x*size.y+size.x*size.z+size.y*size.z))

func split_leaf(leaf, vertices, transform):
	if leaf.indices.size() < 600: return {}
	var bounds = bounds_of(leaf.indices,vertices,transform)
	var axis = bounds.get_longest_axis_index()
	if bounds.size[axis] <= cell_size: return {}
	var plane = bounds.position[axis]+bounds.size[axis]*0.5
	var left = []
	var right = []
	for start in range(0,leaf.indices.size(),3):
		var ids = [leaf.indices[start],leaf.indices[start+1],leaf.indices[start+2]]
		var center = transform.xform((vertices[int(ids[0])]+vertices[int(ids[1])]+vertices[int(ids[2])])/3.0)
		if center[axis] < plane: left.append_array(ids)
		else: right.append_array(ids)
	if left.empty() or right.empty(): return {}
	var expected = (bounds_area(bounds_of(left,vertices,transform))*left.size()+bounds_area(bounds_of(right,vertices,transform))*right.size())/bounds_area(bounds)
	var result = {"score":leaf.indices.size()-expected,"left":{"surface":leaf.surface,"indices":left,"evaluated":false},"right":{"surface":leaf.surface,"indices":right,"evaluated":false}}
	if leaf.has("group_size"):
		result.left["group_size"] = leaf.group_size
		result.right["group_size"] = leaf.group_size
	return result

func remap_arrays(source, old_indices):
	var unique = []
	var remap = {}
	var indices = PoolIntArray()
	for id in old_indices:
		if not remap.has(id):
			remap[id] = unique.size()
			unique.append(id)
		indices.append(int(remap[id]))
	var result = []
	result.resize(Mesh.ARRAY_MAX)
	for slot in range(Mesh.ARRAY_INDEX):
		if source[slot] == null or source[slot].size() == 0: continue
		var values = source[slot]
		var stride = 4 if slot in [Mesh.ARRAY_TANGENT,Mesh.ARRAY_BONES,Mesh.ARRAY_WEIGHTS] else 1
		values.resize(unique.size()*stride)
		for i in range(unique.size()):
			for component in range(stride): values[i*stride+component] = source[slot][int(unique[i])*stride+component]
		result[slot] = values
	result[Mesh.ARRAY_INDEX] = indices
	return result

func stamp_group_sizes(leaves, arrays_by_surface, transform):
	for leaf in leaves:
		var bounds = bounds_of(leaf.indices,arrays_by_surface[leaf.surface][Mesh.ARRAY_VERTEX],transform)
		leaf["group_size"] = max(bounds.size.x,max(bounds.size.y,bounds.size.z))

func stamp_missing_group_sizes(leaves, arrays_by_surface, transform):
	var missing = []
	for leaf in leaves:
		if not leaf.has("group_size"): missing.append(leaf)
	stamp_group_sizes(missing,arrays_by_surface,transform)

func add_part(mesh, source_index, surfaces, passthrough, group_size = -1.0):
	var node = MeshInstance.new()
	node.name = "VisibilityPart_%04d" % bake_root.get_child_count()
	node.mesh = mesh
	node.set_meta("source_index", source_index)
	node.set_meta("surfaces", surfaces)
	node.set_meta("passthrough", passthrough)
	node.set_meta("group_size", group_size)
	bake_root.add_child(node)
	node.owner = bake_root

func edge_key(a, b):
	var sa = str(a.snapped(Vector3(0.0001,0.0001,0.0001)))
	var sb = str(b.snapped(Vector3(0.0001,0.0001,0.0001)))
	return sa + ":" + sb if sa < sb else sb + ":" + sa

func polygon_data(points):
	var origin = points[0]
	var x = (points[1]-origin).normalized()
	var z = (points[1]-origin).cross(points[2]-origin).normalized()
	var y = z.cross(x).normalized()
	var flat = PoolVector2Array()
	for p in points:
		if abs((p-origin).dot(z)) > 0.001: return {}
		flat.append(Vector2((p-origin).dot(x),(p-origin).dot(y)))
	var hull = Geometry.convex_hull_2d(flat)
	if hull.size() > 1 and hull[0].distance_squared_to(hull[hull.size()-1]) < 0.000001: hull.resize(hull.size()-1)
	if hull.size() < 3 or hull.size() > 4: return {}
	var area = 0.0
	for i in range(hull.size()): area += hull[i].cross(hull[(i+1)%hull.size()])
	return {"origin": origin, "x": x, "y": y, "z": z, "hull": hull, "area": abs(area)*0.5}

func larger_first(a,b): return a.area > b.area
func select_occluders():
	var edges = {}
	var merged = []
	for triangle in candidates:
		for edge in range(3):
			var key = triangle.path + ":" + str(triangle.surface) + ":" + edge_key(triangle.points[edge],triangle.points[(edge+1)%3])
			if edges.has(key):
				var other = edges[key]
				if other.used: continue
				var points = []
				for p in other.points + triangle.points:
					if not p in points: points.append(p)
				if points.size() != 4: continue
				var polygon = polygon_data(points)
				if polygon.empty(): continue
				var sum_area = (other.points[1]-other.points[0]).cross(other.points[2]-other.points[0]).length()*0.5 + (triangle.points[1]-triangle.points[0]).cross(triangle.points[2]-triangle.points[0]).length()*0.5
				if abs(polygon.area-sum_area) > max(0.0001,sum_area*0.0001): continue
				other.used = true
				triangle.used = true
				merged.append({"path": triangle.path,"points": points,"area": triangle.area+other.area,"center":(triangle.center+other.center)*0.5})
				break
			else: edges[key] = triangle
	for triangle in candidates:
		if not triangle.used: merged.append(triangle)
	merged.sort_custom(self,"larger_first")
	var selected = []
	var cells = {}
	for item in merged:
		var cell = Vector3(floor(item.center.x/cell_size),floor(item.center.y/16.0),floor(item.center.z/cell_size))
		if int(cells.get(cell,0)) >= 2: continue
		var polygon = polygon_data(item.points)
		if polygon.empty(): continue
		var center = Vector2.ZERO
		for point in polygon.hull: center += point
		center /= polygon.hull.size()
		var points = []
		for point in polygon.hull:
			point = center + (point-center)*0.995
			points.append([point.x,point.y])
		var x = polygon.x
		var y = polygon.y
		var z = polygon.z
		var o = polygon.origin
		selected.append({"path":item.path,"origin":[o.x,o.y,o.z],"basis":[x.x,x.y,x.z,y.x,y.y,y.z,z.x,z.y,z.z],"points":points,"world_area":item.area})
		cells[cell] = int(cells.get(cell,0))+1
		if selected.size() >= MAX_OCCLUDERS: break
	return selected
