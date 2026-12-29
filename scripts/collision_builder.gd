extends Reference

# Bound native BVH installs so the main thread can present loading animation.
const MAX_TRIANGLES = 2048
const LoadSlice = preload("res://scripts/load_slice.gd")
static func install(parent, faces, base_name, staged = false, tree = null, profiler = null, surface = ""):
	# The source lists triangles by material, so each shape spanned the map and every ray searched most of them.
	var native = preload("res://scripts/native_helpers.gd").get_native()
	if native != null: faces = native.group_triangles(faces, MAX_TRIANGLES)
	var offset = 0
	var part = 0
	var since = OS.get_ticks_msec()
	var waited = 0
	var began = since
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
		# A frame after every shape cost a Vita seconds: most shapes take milliseconds to build.
		if staged and tree != null and OS.get_ticks_msec() - since >= LoadSlice.ms():
			var paused = OS.get_ticks_msec()
			yield(tree,"idle_frame")
			yield(VisualServer,"frame_post_draw")
			since = OS.get_ticks_msec()
			waited += since - paused
	if staged and parent.is_inside_tree() and parent.has_node("/root/DebugLogger"):
		parent.get_node("/root/DebugLogger").log_event("LOAD_SHAPES", "%s %d shapes, %d ms of which %d ms waiting for frames" % [base_name, part, OS.get_ticks_msec() - began, waited])
	return part

static func collect(parent):
	var faces = PoolVector3Array()
	for child in parent.get_children():
		if child is CollisionShape and child.shape is ConcavePolygonShape:
			faces.append_array(child.shape.get_faces())
	return faces
