tool
extends StaticBody

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

export(bool) var show_source_mesh = false setget set_show_source
var triangle_count = 0
var staged_build = false
# Precomputed final collision; never modifies the editable source mesh.
var prebuilt_faces = null
var prebuilt_triangle_count = 0

func set_show_source(value):
	show_source_mesh = value
	if has_node("CollisionSource"):
		$CollisionSource.visible = value and Engine.editor_hint

func collect(node, parent_transform, faces: PoolVector3Array) -> PoolVector3Array:
	var current = parent_transform * node.transform if node is Spatial else parent_transform
	if node is MeshInstance and node.mesh:
		var source = node.mesh.get_faces()
		var n = source.size()
		if n > 0:
			var base = faces.size()
			faces.resize(base + n * 2)
			for i in range(0, n, 3):
				var v0 = current.xform(source[i])
				var v1 = current.xform(source[i + 1])
				var v2 = current.xform(source[i + 2])
				var dest = base + i * 2
				faces.set(dest, v0)
				faces.set(dest + 1, v1)
				faces.set(dest + 2, v2)
				faces.set(dest + 3, v2)
				faces.set(dest + 4, v1)
				faces.set(dest + 5, v0)
	for child in node.get_children():
		faces = collect(child, current, faces)
	return faces

func _ready():
	if staged_build: return
	if prebuilt_faces != null:
		_finish_collision(prebuilt_faces)
		triangle_count = prebuilt_triangle_count
		return
	var faces = PoolVector3Array()
	faces = collect($CollisionSource, Transform(), faces)
	_finish_collision(faces)

func build_staged():
	if prebuilt_faces != null:
		var cached = _finish_collision(prebuilt_faces,true)
		if cached is GDScriptFunctionState: yield(cached,"completed")
		triangle_count = prebuilt_triangle_count
		return
	var faces = PoolVector3Array()
	var budget_start = OS.get_ticks_msec()
	var stack = [[$CollisionSource, Transform()]]
	while not stack.empty():
		var entry = stack.pop_back()
		var source_node = entry[0]
		var transform = entry[1] * source_node.transform if source_node is Spatial else entry[1]
		if source_node is MeshInstance and source_node.mesh:
			var source = source_node.mesh.get_faces()
			var base = faces.size()
			faces.resize(base + source.size() * 2)
			for i in range(0, source.size(), 3):
				var v0 = transform.xform(source[i])
				var v1 = transform.xform(source[i + 1])
				var v2 = transform.xform(source[i + 2])
				var dest = base + i * 2
				faces.set(dest, v0)
				faces.set(dest + 1, v1)
				faces.set(dest + 2, v2)
				faces.set(dest + 3, v2)
				faces.set(dest + 4, v1)
				faces.set(dest + 5, v0)
				if i % 3072 == 0 and OS.get_ticks_msec() - budget_start >= 4:
					yield(get_tree(), "idle_frame")
					budget_start = OS.get_ticks_msec()
		for child in source_node.get_children(): stack.append([child, transform])
	var state = _finish_collision(faces,true)
	if state is GDScriptFunctionState: yield(state,"completed")

func _finish_collision(faces, staged = false):
	triangle_count = int(faces.size() / 6)
	var state = preload("res://scripts/collision_builder.gd").install(self,faces,"GeneratedFromEditableMesh",staged,get_tree(),_runtime_profiler)
	if state is GDScriptFunctionState: yield(state,"completed")
	set_show_source(show_source_mesh)
