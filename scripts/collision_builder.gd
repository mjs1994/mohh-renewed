extends Reference

# Bound native BVH installs so the main thread can present loading animation.
const MAX_TRIANGLES = 2048
static func install(parent, faces, base_name, staged = false, tree = null, profiler = null, surface = ""):
	# The source lists triangles by material, so each shape spanned the map and every ray searched most of them.
	var native = preload("res://scripts/native_helpers.gd").get_native()
	if native != null: faces = native.group_triangles(faces, MAX_TRIANGLES)
	var offset = 0
	var part = 0
	while offset < faces.size():
		var count = min(MAX_TRIANGLES * 3,faces.size()-offset)
		var batch = PoolVector3Array()
		batch.resize(count)
		for i in range(count): batch[i] = faces[offset+i]
		var shape = ConcavePolygonShape.new()
		var start = OS.get_ticks_usec()
		shape.set_faces(batch)
		var collider = CollisionShape.new()
		collider.name = base_name if part == 0 else base_name + "_%03d" % part
		collider.shape = shape
		if surface != "": collider.set_meta("impact_surface",surface)
		parent.add_child(collider)
		if is_instance_valid(profiler) and profiler.enabled:
			profiler.add_time("load.physics_shape_install",OS.get_ticks_usec()-start)
		offset += count
		part += 1
		if staged and tree != null:
			yield(tree,"idle_frame")
			yield(VisualServer,"frame_post_draw")
	return part

static func collect(parent):
	var faces = PoolVector3Array()
	for child in parent.get_children():
		if child is CollisionShape and child.shape is ConcavePolygonShape:
			faces.append_array(child.shape.get_faces())
	return faces
