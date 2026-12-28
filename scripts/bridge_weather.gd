extends Spatial

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

var player
var rain
var is_indoors = false
var drops = []
var roof_check_timer = 0.0
var last_camera_center = Vector3.INF
const DROP_COUNT = 480
const CONSOLE_DROP_COUNT = 72
var rain_count_override = -1
# Consoles draw rain from a static mesh animated by a shader (no per-frame script).
var gpu_rain = OS.get_name() in ["Vita", "PSVita", "Switch"]
# Shader streaks fill the whole box around the camera, part of it below ground: 1.5 times as many give the PC's visible rain in the open.
const GPU_STREAKS_PER_DROP = 1.5
var gpu_node
var gpu_count = -1
var lightweight_rain = OS.get_name() in ["Vita", "PSVita", "Switch"]
const FALL_SPEED = 13.0
const RAIN_VELOCITY = Vector3(3.48, -FALL_SPEED, 0.0) # 15 degrees from vertical.

func _ready():
	rain = ImmediateGeometry.new()
	rain.name = "Rain"
	var material = SpatialMaterial.new()
	material.flags_unshaded = true
	material.flags_transparent = true
	material.vertex_color_use_as_albedo = true
	material.params_cull_mode = SpatialMaterial.CULL_DISABLED
	rain.material_override = material
	rain.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(rain)

func _spawn_drop(camera_position, space, stagger):
	var start = camera_position + Vector3(rand_range(-9, 9), rand_range(9, 13), rand_range(-9, 9))
	# Consoles use one camera roof check, rather than clipping every trajectory.
	if lightweight_rain:
		if stagger: start += RAIN_VELOCITY * rand_range(0.0, 20.0 / FALL_SPEED)
		return {"position": start, "floor": camera_position.y - 12.0}
	# Never emit beneath an overhang, even with the camera standing outside it.
	if not space.intersect_ray(start, start + Vector3(0, 128, 0), [player], 1 | 2).empty():
		return null
	# Trace the whole wind-driven path once, so rain stops at roofs/walls even
	# after drifting sideways. No per-drop physics queries on every frame.
	var end = start + RAIN_VELOCITY * (28.0 / FALL_SPEED)
	var hit = space.intersect_ray(start, end, [player], 1 | 2)
	var floor_y = hit.position.y + 0.04 if not hit.empty() else camera_position.y - 12.0
	if stagger:
		var new_y = rand_range(max(floor_y, camera_position.y - 7.0), start.y)
		start += RAIN_VELOCITY * ((start.y - new_y) / FALL_SPEED)
		if not space.intersect_ray(start, start + Vector3(0, 128, 0), [player], 1 | 2).empty():
			return null
	# Retain a conservative vertical roof floor too: angled trajectories may
	# otherwise seed below a neighbouring overhang during the staggered fill.
	var vertical_hit = space.intersect_ray(Vector3(start.x, camera_position.y + 14.0, start.z), Vector3(start.x, camera_position.y - 12.0, start.z), [player], 1 | 2)
	if not vertical_hit.empty():
		floor_y = max(floor_y, vertical_hit.position.y + 0.04)
	if start.y < floor_y: return null
	return {"position": start, "floor": floor_y}

func _update_gpu_rain(outdoors):
	var count = rain_count_override if rain_count_override >= 0 else CONSOLE_DROP_COUNT
	if not is_instance_valid(gpu_node):
		gpu_node = MeshInstance.new()
		gpu_node.name = "GpuRain"
		gpu_node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		var material = ShaderMaterial.new()
		material.shader = preload("res://shaders/gpu_rain.shader")
		gpu_node.material_override = material
		add_child(gpu_node)
		gpu_node.set_as_toplevel(true)
		gpu_node.global_transform = Transform()
	if count != gpu_count:
		gpu_count = count
		gpu_node.mesh = build_gpu_rain_mesh(int(count * GPU_STREAKS_PER_DROP))
	gpu_node.visible = outdoors and count > 0

static func build_gpu_rain_mesh(count):
	var vertices = PoolVector3Array()
	var colors = PoolColorArray()
	var uvs = PoolVector2Array()
	var indices = PoolIntArray()
	var corners = [Vector2(-1, 0), Vector2(1, 0), Vector2(1, 1), Vector2(-1, 1)]
	for i in range(count):
		var seed_color = Color(randf(), randf(), randf(), 1.0)
		for corner in corners:
			vertices.append(Vector3.ZERO)
			colors.append(seed_color)
			uvs.append(corner)
		var base = i * 4
		for index in [0, 1, 2, 0, 2, 3]: indices.append(base + index)
	var mesh = ArrayMesh.new()
	if count > 0:
		var arrays = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_INDEX] = indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-10000, -10000, -10000), Vector3(20000, 20000, 20000))
	return mesh

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.rain.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if not is_instance_valid(rain):
		return
	if visible and gpu_rain and lightweight_rain and rain_count_override != 0:
		# The shader moves the streaks; only the roof over the camera needs checking.
		roof_check_timer -= delta
		if roof_check_timer > 0.0: return
		var view = get_viewport().get_camera()
		if not is_instance_valid(view): return
		roof_check_timer = 0.12
		var eye = view.global_transform.origin
		is_indoors = not get_world().direct_space_state.intersect_ray(eye, eye + Vector3(0, 128, 0), [player], 1 | 2).empty()
		rain.clear()
		drops.clear()
		_update_gpu_rain(not is_indoors)
		return
	rain.clear()
	if not visible or rain_count_override == 0:
		drops.clear()
		if is_instance_valid(gpu_node): gpu_node.visible = false
		return
	var camera = get_viewport().get_camera()
	if not is_instance_valid(camera):
		return
	var center = camera.global_transform.origin
	rain.global_transform.origin = center + Vector3(0, 7, 0)
	var space = get_world().direct_space_state
	roof_check_timer -= delta
	var recheck_roofs = roof_check_timer <= 0.0 or center.distance_squared_to(last_camera_center) > 1.0
	if recheck_roofs:
		roof_check_timer = 0.12
		last_camera_center = center
	if not lightweight_rain or recheck_roofs:
		is_indoors = not space.intersect_ray(center, center + Vector3(0, 128, 0), [player], 1 | 2).empty()
	if is_instance_valid(gpu_node): gpu_node.visible = false
	if lightweight_rain and is_indoors:
		drops.clear()
		return
	# Per-column roof clipping keeps outdoor rain visible through windows.
	var live = []
	for drop in drops:
		drop.position += RAIN_VELOCITY * delta
		if not lightweight_rain and recheck_roofs and not space.intersect_ray(drop.position, drop.position + Vector3(0, 128, 0), [player], 1 | 2).empty():
			continue
		if drop.position.y > drop.floor and Vector2(drop.position.x - center.x, drop.position.z - center.z).length_squared() < 196.0:
			live.append(drop)
	var initial_fill = drops.empty()
	drops = live
	var drop_count = CONSOLE_DROP_COUNT if lightweight_rain else DROP_COUNT
	if rain_count_override >= 0: drop_count = rain_count_override
	if drops.size() > drop_count: drops.resize(drop_count)
	for i in range(drop_count - drops.size()):
		var drop = _spawn_drop(center, space, initial_fill)
		if drop != null:
			drops.append(drop)
	var side = camera.global_transform.basis.x.normalized() * 0.007
	var inverse = rain.global_transform.affine_inverse()
	var streak_offset = RAIN_VELOCITY.normalized() * 0.42
	var local_side=inverse.basis.xform(side)
	var local_streak=inverse.basis.xform(streak_offset)
	rain.begin(Mesh.PRIMITIVE_TRIANGLES)
	for drop in drops:
		var bottom = drop.position
		var distance_squared = bottom.distance_squared_to(center)
		if distance_squared < 0.64:
			continue
		var alpha = 0.24 if distance_squared >= 7.84 else 0.24 * clamp((sqrt(distance_squared)-0.8)/2.0,0.0,1.0)
		rain.set_color(Color(0.7, 0.75, 0.8, alpha))
		# All streaks share the same axes: one point transform per drop replaces
		# six full affine transforms without changing the submitted geometry.
		var local_bottom=inverse.xform(bottom)
		var local_top=local_bottom-local_streak
		for vertex in [local_bottom-local_side,local_bottom+local_side,local_top+local_side,local_bottom-local_side,local_top+local_side,local_top-local_side]:
			rain.add_vertex(vertex)
	rain.end()
