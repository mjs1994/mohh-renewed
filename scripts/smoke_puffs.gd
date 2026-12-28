extends Spatial

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

# Bounded GLES2 billboards. Shape/timing is a reference-based approximation;
# this does not claim recovery of the original particle simulation.
var puffs = []
var emitters = []
var emission_timer = 0.0
var geometry
var native = preload("res://scripts/native_helpers.gd").get_native()
const LIMIT = 128
var lightweight_smoke = OS.get_name() in ["Vita", "PSVita"]
var tick_elapsed = 0.0
var geometry_updates = 0
const VITA_LIMIT = 24
const VITA_AMBIENT_LIMIT = 12
# Vita background smoke is a static mesh per emitter animated by shaders/gpu_smoke.shader: the full plume with no script cost.
var gpu_smoke = lightweight_smoke
const GPU_PUFFS = 33 # one every 0.24 s, each living 8 s, as in the scripted plume
const QUAD_UVS = [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
const QUAD_INDICES = [0, 1, 2, 0, 2, 3]

func _ready():
	geometry = ImmediateGeometry.new()
	var material = ShaderMaterial.new()
	material.shader = preload("res://shaders/impact_smoke.shader")
	geometry.material_override = material
	geometry.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(geometry)
	if gpu_smoke and not emitters.empty(): _build_gpu_plumes()
	if not emitters.empty():
		add_to_group("ambient_smoke")
		var settings=get_tree().get_nodes_in_group("combat_effects_settings")
		if not settings.empty() and not settings[0].ambient_smoke:
			visible=false
			set_process(false)

func _build_gpu_plumes():
	var material = gpu_material()
	for point in emitters:
		var plume = gpu_plume(material)
		add_child(plume)
		plume.set_as_toplevel(true)
		plume.global_transform = Transform(Basis(), point)

static func gpu_plume(material):
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	var vertices = PoolVector3Array()
	var colors = PoolColorArray()
	var uvs = PoolVector2Array()
	var indices = PoolIntArray()
	for i in range(GPU_PUFFS):
		# r, g, b: place, size and angle; a: when in the 8 s cycle it is emitted.
		var seeds = Color(randf(), randf(), randf(), float(i) / GPU_PUFFS)
		for corner in QUAD_UVS:
			vertices.append(Vector3.ZERO)
			colors.append(seeds)
			uvs.append(corner)
		for index in QUAD_INDICES: indices.append(i * 4 + index)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var plume = MeshInstance.new()
	plume.mesh = ArrayMesh.new()
	plume.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	plume.mesh.custom_aabb = AABB(Vector3(-12, -4, -12), Vector3(27, 28, 24)) # 12 m rise plus the grown puffs
	plume.material_override = material
	plume.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	return plume

static func gpu_material():
	# impact_smoke.shader's puff shape.
	var image = Image.new()
	image.create(64, 64, false, Image.FORMAT_RGBA8)
	image.lock()
	for y in range(64):
		for x in range(64):
			var u = (x + 0.5) / 64.0
			var p = Vector2(u * 2.0 - 1.0, (y + 0.5) / 32.0 - 1.0)
			var edge = 0.88 + 0.08 * sin(atan2(p.y, p.x) * 5.0 + u * 8.0)
			var t = clamp((p.length() - 0.15) / (edge - 0.15), 0.0, 1.0)
			image.set_pixel(x, y, Color(1, 1, 1, 1.0 - t * t * (3.0 - 2.0 * t)))
	image.unlock()
	var texture = ImageTexture.new()
	texture.create_from_image(image, Texture.FLAG_FILTER)
	var material = ShaderMaterial.new()
	material.shader = preload("res://shaders/gpu_smoke.shader")
	material.set_shader_param("shape", texture)
	return material

func puff(position, velocity, size, life, color):
	if puffs.size() >= (VITA_LIMIT if lightweight_smoke else LIMIT):
		puffs.pop_front()
	var angle = randf() * TAU
	puffs.append({"position": position, "velocity": velocity, "size": size,
		"life": life, "duration": life, "color": color, "angle": angle, "rotation_cos": cos(angle), "rotation_sin": sin(angle)})

func impact(position, normal, kind):
	var color = Color(0.66, 0.64, 0.58, 0.36)
	if kind == "wood": color = Color(0.54, 0.43, 0.28, 0.19)
	if kind == "dirt": color = Color(0.43, 0.36, 0.24, 0.28)
	if kind == "flesh": color = Color(0.59, 0.58, 0.53, 0.52)
	for i in range(3 if kind == "flesh" else 2):
		puff(position + normal * 0.04, normal * rand_range(0.12, 0.4) + Vector3.UP * 0.12,
			rand_range(0.10, 0.18) if kind == "flesh" else rand_range(0.07, 0.12), rand_range(0.28, 0.48) if kind == "flesh" else rand_range(0.20, 0.36), color)

func clear():
	puffs.clear()
	if is_instance_valid(geometry): geometry.clear()

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.smoke.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if puffs.empty() and emitters.empty(): return # clear() has already emptied the geometry
	if gpu_smoke and not emitters.empty():
		set_process(false)
		return
	# Slow background smoke updates at 10 Hz on the Vita; hit smoke lives 0.2-0.5 s and needs every frame.
	if lightweight_smoke and not emitters.empty():
		tick_elapsed+=delta
		if tick_elapsed<0.1: return
		delta=tick_elapsed
		tick_elapsed=0.0
	if not is_visible_in_tree():
		clear()
		return
	if not emitters.empty():
		emission_timer -= delta
		if emission_timer <= 0:
			emission_timer = 0.75 if lightweight_smoke else 0.24
			for point in emitters:
				if lightweight_smoke and puffs.size() >= VITA_AMBIENT_LIMIT: break
				puff(point + Vector3(rand_range(-0.6, 0.6), 0, rand_range(-0.6, 0.6)),
					Vector3(0.30, 1.5, 0), rand_range(1.6, 2.2), 3.0 if lightweight_smoke else 8.0, Color(0.10, 0.105, 0.10, 0.62))
	if native != null:
		native.step_puffs(geometry, puffs, delta, get_viewport().get_camera(), global_transform.affine_inverse())
		geometry_updates += 1
		return
	var live = []
	for p in puffs:
		p.life -= delta
		p.position += p.velocity * delta
		if p.life > 0: live.append(p)
	puffs = live
	geometry.clear()
	geometry_updates+=1
	var camera = get_viewport().get_camera()
	if puffs.empty() or not is_instance_valid(camera): return
	var camera_position = camera.global_transform.origin
	var camera_basis = camera.global_transform.basis
	var inverse = global_transform.affine_inverse()
	for p in puffs:
		p["sort_distance_squared"] = p.position.distance_squared_to(camera_position)
	# Back-to-front ordering keeps overlapping soft billboards stable.
	puffs.sort_custom(self, "farther_first")
	geometry.begin(Mesh.PRIMITIVE_TRIANGLES)
	for p in puffs:
		var age = 1.0 - p.life / p.duration
		var size = p.size * (1.0 + age * 2.5)
		var right = (camera_basis.x * p.rotation_cos + camera_basis.y * p.rotation_sin) * size
		var up = (camera_basis.y * p.rotation_cos - camera_basis.x * p.rotation_sin) * size
		var color = p.color
		color.a *= min(age * 12.0, 1.0) * (1.0 - age)
		geometry.set_color(color)
		# Transform the centre and axes once, rather than all six submitted
		# vertices. Affine transforms distribute over these offsets.
		var local_position=inverse.xform(p.position)
		var local_right=inverse.basis.xform(right)
		var local_up=inverse.basis.xform(up)
		var corners = [local_position-local_right-local_up, local_position+local_right-local_up, local_position+local_right+local_up, local_position-local_right+local_up]
		for i in QUAD_INDICES:
			geometry.set_uv(QUAD_UVS[i])
			geometry.add_vertex(corners[i])
	geometry.end()

func farther_first(a, b):
	return a.sort_distance_squared > b.sort_distance_squared
