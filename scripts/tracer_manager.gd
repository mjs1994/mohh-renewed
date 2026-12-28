extends Spatial

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

var effects_enabled = true
# Particle budget: 1 = desktop. Consoles use the same effects with fewer simultaneous pieces (see performance_options.effects_scale).
var effects_scale = 1.0
var casings # consoles only, see console_casings.gd
var water_top = {}
var ig
var material
var tracers = []
var sparks = []
var explosions = []
var flesh_sparks = []
var decal_material: ShaderMaterial
var decal_geometry
var decals_dirty = false
var max_decals = 20
var ig_dirty = false
var active_decals = []
var native = preload("res://scripts/native_helpers.gd").get_native()
var smoke
var explosion_sprites
var impact_sprites
const TRACER_SPEED = 240.0
const DECAL_UVS = [Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)]
const TRACER_HOLD = 0.035
const CHIP_COLORS = {"metal": Color(1.0, 0.82, 0.46), "wood": Color(0.58, 0.44, 0.28), "dirt": Color(0.40, 0.32, 0.20)}
const CHIP_DEFAULT = Color(0.68, 0.67, 0.60)

func _ready():
	add_to_group("combat_visuals")
	var settings = get_tree().get_nodes_in_group("combat_effects_settings")
	if not settings.empty(): effects_enabled = bool(settings[0].combat_effects)
	name = "TracerManager"
	smoke = preload("res://scripts/smoke_puffs.gd").new()
	add_child(smoke)
	explosion_sprites = load("res://scripts/original_explosion_sprites.gd").new()
	add_child(explosion_sprites)
	impact_sprites = load("res://scripts/original_impact_sprites.gd").new()
	add_child(impact_sprites)
	ig = ImmediateGeometry.new()
	material = SpatialMaterial.new()
	material.flags_unshaded = true
	material.flags_transparent = true
	material.vertex_color_use_as_albedo = true
	material.params_cull_mode = SpatialMaterial.CULL_DISABLED
	material.params_line_width = 2.0
	ig.material_override = material
	add_child(ig)

	decal_material = ShaderMaterial.new()
	decal_material.shader = preload("res://shaders/bullet_hole.shader")
	var tex = load("res://assets/ui/hud/Bull_c83e75f6.png")
	if tex:
		tex.flags |= Texture.FLAG_FILTER
		decal_material.set_shader_param("hole_texture", tex)
	# All bullet holes are one draw instead of one each.
	decal_geometry = ImmediateGeometry.new()
	decal_geometry.name = "Decals"
	decal_geometry.material_override = decal_material
	decal_geometry.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(decal_geometry)
	if preload("res://scripts/console_policy.gd").client_only():
		casings = preload("res://scripts/console_casings.gd").new()
		add_child(casings)

func _limit(count):
	return int(max(1, ceil(count * effects_scale)))

# Highest water surface of the map: shots that stay above it need no per-triangle water test.
func _water_height(map):
	if not water_top.has(map.map_id):
		var top = -INF
		for region in map.water_regions: top = max(top, region[0].y + max(0.0, max(region[5], region[6])))
		water_top.clear()
		water_top[map.map_id] = top
	return water_top[map.map_id]

func warm_up(player):
	if not is_instance_valid(player.camera): return null
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.recovered_map): _water_height(game.recovered_map)
	var warmup = preload("res://scripts/effects_warmup.gd").new()
	add_child(warmup)
	warmup.begin(player, self)
	return warmup

func add_tracer(start_pos, end_pos, weapon_id = ""):
	# The close-range launcher reference does not establish a bullet-like trail.
	if preload("res://scripts/weapon_ballistics.gd").explosive(weapon_id): return
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_incoming_round(start_pos, end_pos)
	if not effects_enabled: return
	if is_instance_valid(game) and game.map_active and is_instance_valid(game.recovered_map) and min(start_pos.y, end_pos.y) <= _water_height(game.recovered_map):
		var crossing = preload("res://scripts/impact_surface.gd").water_crossing(game.recovered_map,start_pos,end_pos)
		if crossing != null: add_impact(crossing,Vector3.UP,"water")
	ig_dirty = true
	if start_pos.distance_to(end_pos) < 0.05:
		return
	if tracers.size() >= _limit(96):
		tracers.pop_front()
	var duration = TRACER_HOLD + (start_pos.distance_to(end_pos) + 12.0) / TRACER_SPEED
	tracers.append({
		"start": start_pos,
		"end": end_pos,
		"life": duration,
		"duration": duration
	})

func add_impact(position, normal = Vector3.UP, surface = "concrete", incoming = Vector3.ZERO, weapon_id = ""):
	if preload("res://scripts/weapon_ballistics.gd").explosive(weapon_id):
		add_explosion(position + normal * 0.08,true)
		return
	if surface != "water": add_bullet_hole(position, normal)
	if surface == "metal" and incoming.length_squared() > 0.01 and abs(normal.dot(incoming.normalized())) < 0.35:
		var game = get_parent()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.play_bullet_impact("ricochet", position)
	if not effects_enabled: return
	if surface in ["wood","sandbag","water"]:
		impact_sprites.limit = _limit(48)
		impact_sprites.add_impact(position,normal,surface)
		if surface != "wood": return
	else:
		smoke.impact(position, normal, surface)
	for _i in range(4 if surface == "metal" else 3):
		var tangent = normal.cross(Vector3.UP).normalized()
		if tangent.length_squared() < 0.01:
			tangent = normal.cross(Vector3.RIGHT).normalized()
		var side = tangent.rotated(normal, randf() * TAU)
		ig_dirty = true
		if sparks.size() >= _limit(160): sparks.pop_front()
		var life = rand_range(0.08, 0.16) if surface == "metal" else rand_range(0.20, 0.38)
		sparks.append({"position": position, "velocity": normal * rand_range(0.7, 2.0) + side * rand_range(0.5, 1.8), "life": life, "duration": life, "surface": surface})

func add_flesh_impact(position, normal = Vector3.UP):
	if not effects_enabled: return
	smoke.impact(position, normal, "flesh")

func add_explosion(position, rocket = false):
	if not effects_enabled: return
	if explosions.size() >= _limit(6): explosions.pop_front()
	explosions.append({"position":position,"life":1.65,"duration":1.65,"rocket":rocket})
	for _i in range(_limit(16)):
		if sparks.size() >= _limit(160): sparks.pop_front()
		var velocity = Vector3(rand_range(-2.7,2.7),rand_range(1.0,4.0),rand_range(-2.7,2.7))
		var life = rand_range(0.35,0.75)
		sparks.append({"position":position,"velocity":velocity,"life":life,"duration":life,"surface":"debris","tile":randi()%16})
	ig_dirty = true

func add_bullet_hole(position, normal = Vector3.UP):
	if not effects_enabled: return
	if active_decals.size() >= max_decals: active_decals.pop_front()
	var z_axis = normal.normalized()
	var x_axis = (Vector3.UP.cross(z_axis)).normalized()
	if x_axis.length_squared() < 0.01:
		x_axis = (Vector3.RIGHT.cross(z_axis)).normalized()
	var y_axis = z_axis.cross(x_axis).normalized()
	var b = Basis(x_axis, y_axis, z_axis).rotated(z_axis, randf() * TAU)
	active_decals.append({"transform": Transform(b, position + normal * 0.005), "size": 0.19 * rand_range(0.85, 1.25)})
	decals_dirty = true

func _rebuild_decals():
	decals_dirty = false
	if native != null:
		native.draw_decals(decal_geometry, active_decals, global_transform.affine_inverse())
		return
	decal_geometry.clear()
	if active_decals.empty(): return
	var inverse = global_transform.affine_inverse()
	decal_geometry.begin(Mesh.PRIMITIVE_TRIANGLES)
	for decal in active_decals:
		var center = inverse.xform(decal.transform.origin)
		var right = inverse.basis.xform(decal.transform.basis.x) * decal.size * 0.5
		var up = inverse.basis.xform(decal.transform.basis.y) * decal.size * 0.5
		var corners = [center - right - up, center + right - up, center + right + up, center - right + up]
		for i in [0, 1, 2, 0, 2, 3]:
			decal_geometry.set_uv(DECAL_UVS[i])
			decal_geometry.add_vertex(corners[i])
	decal_geometry.end()

func clear_effects():
	clear_decals()

func clear_decals():
	active_decals.clear()
	_rebuild_decals()
	if is_instance_valid(casings): casings.clear()
	tracers.clear()
	sparks.clear()
	explosions.clear()
	smoke.clear()
	explosion_sprites.clear()
	impact_sprites.clear()
	ig.clear()
	ig_dirty = false

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.tracers.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if decals_dirty: _rebuild_decals()
	if tracers.empty() and sparks.empty() and explosions.empty() and not ig_dirty: return
	if native != null:
		_native_process(delta)
		return
	var active_sparks = []
	for spark in sparks:
		spark.velocity.y -= 5.0 * delta
		spark.position += spark.velocity * delta
		spark.life -= delta
		if spark.life > 0.0:
			active_sparks.append(spark)
	sparks = active_sparks
	var active_tracers = []
	for t in tracers:
		t.life -= delta
		if t.life > 0.0:
			active_tracers.append(t)
	tracers = active_tracers
	var live_explosions = []
	for explosion in explosions:
		explosion.life -= delta
		if explosion.life > 0: live_explosions.append(explosion)
	explosions = live_explosions

	if tracers.empty() and sparks.empty() and explosions.empty():
		if ig_dirty:
			ig.clear()
			explosion_sprites.clear()
			ig_dirty = false
		return

	ig_dirty = true
	ig.clear()
	ig.begin(Mesh.PRIMITIVE_TRIANGLES)
	var camera = get_viewport().get_camera()
	if not is_instance_valid(camera):
		ig.end()
		return
	var camera_transform = camera.global_transform
	var inverse_camera = camera_transform.affine_inverse()
	var units_per_pixel = 2.0 * tan(deg2rad(camera.fov)/2.0) / max(1.0, get_viewport().size.y)
	explosion_sprites.draw_events(explosions,sparks,camera)
	for t in tracers:
		var segment = tracer_segment(t)
		# Clip centres before constructing the ribbon: a triangle crossing the
		# eye plane otherwise becomes a huge golden wedge on a close pass.
		var start_depth = -inverse_camera.xform(segment[0]).z
		var end_depth = -inverse_camera.xform(segment[1]).z
		var near_depth = 0.35
		if start_depth < near_depth and end_depth < near_depth: continue
		if start_depth < near_depth:
			segment[0] = segment[0].linear_interpolate(segment[1], (near_depth-start_depth)/(end_depth-start_depth))
			start_depth = near_depth
		if end_depth < near_depth:
			segment[1] = segment[0].linear_interpolate(segment[1], (near_depth-start_depth)/(end_depth-start_depth))
			end_depth = near_depth
		var direction = (t.end - t.start).normalized()
		var view = camera_transform.origin - (segment[0] + segment[1]) * 0.5
		var side = direction.cross(view).normalized()
		if side.length_squared() < 0.000001:
			side = direction.cross(Vector3.UP).normalized()
		for pass_index in range(2):
			var width = 0.030 if pass_index == 0 else 0.010
			var alpha = 0.32 if pass_index == 0 else 0.95
			var pixel_limit = 2.5 if pass_index == 0 else 0.8
			var offset = side * min(width, pixel_limit * units_per_pixel * start_depth)
			var head_offset = side * min(width * 0.3, pixel_limit * units_per_pixel * end_depth)
			ig.set_color(Color(1.0, 0.68, 0.28, 0.0))
			ig.add_vertex(segment[0] - offset)
			ig.set_color(Color(1.0, 0.9, 0.65, alpha))
			ig.add_vertex(segment[1] - head_offset)
			ig.add_vertex(segment[1] + head_offset)
			ig.set_color(Color(1.0, 0.68, 0.28, 0.0))
			ig.add_vertex(segment[0] - offset)
			ig.set_color(Color(1.0, 0.9, 0.65, alpha))
			ig.add_vertex(segment[1] + head_offset)
			ig.set_color(Color(1.0, 0.68, 0.28, 0.0))
			ig.add_vertex(segment[0] + offset)
	var right_axis = camera_transform.basis.x
	var up_axis = camera_transform.basis.y
	for spark in sparks:
		var kind = spark.surface
		if kind == "debris": continue
		var color = CHIP_COLORS.get(kind, CHIP_DEFAULT)
		color.a = spark.life / spark.duration
		ig.set_color(color)
		var at = spark.position
		if kind == "metal":
			var spark_side = spark.velocity.cross(Vector3.UP).normalized() * 0.010
			ig.add_vertex(at - spark_side)
			ig.add_vertex(at + spark_side)
			ig.add_vertex(at - spark.velocity.normalized() * 0.14)
		else:
			# Visible tumbling flat chips, rather than re-coloured spark streaks.
			var angle = spark.life * 17.0
			var c = cos(angle)
			var s = sin(angle)
			var right = (right_axis * c + up_axis * s) * (0.012 if kind == "wood" else 0.022)
			var up = (up_axis * c - right_axis * s) * (0.055 if kind == "wood" else 0.025)
			ig.add_vertex(at - right - up)
			ig.add_vertex(at + right - up)
			ig.add_vertex(at + up)

	ig.end()

func _native_process(delta):
	var camera = get_viewport().get_camera()
	var units_per_pixel = 2.0 * tan(deg2rad(camera.fov)/2.0) / max(1.0, get_viewport().size.y) if is_instance_valid(camera) else 0.0
	native.step_tracers(ig, tracers, sparks, explosions, delta, camera, units_per_pixel)
	ig_dirty = not (tracers.empty() and sparks.empty() and explosions.empty())
	if not ig_dirty: explosion_sprites.clear()
	elif is_instance_valid(camera): explosion_sprites.draw_events(explosions, sparks, camera)

func tracer_segment(tracer):
	var distance = tracer.start.distance_to(tracer.end)
	var direction = (tracer.end - tracer.start).normalized()
	var length = min(12.0, max(0.5, distance * 0.7))
	var travel = max(0.0, tracer.duration - tracer.life - TRACER_HOLD) * TRACER_SPEED
	var head = min(distance, travel + length)
	var tail = clamp(travel, 0.0, distance)
	return [tracer.start + direction * tail, tracer.start + direction * head]
