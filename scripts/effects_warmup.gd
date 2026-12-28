extends Spatial
# Draws every loadout weapon and combat-effect material once while the loading screen is up. The Vita compiles a shader the first time something
# uses it (seconds each); doing that on the first shot froze the game and, with the old runtime's small compiler heap, crashed it.
# If a run dies in here, the next run starts with combat effects off, and the run after that tries again.
const PENDING = "user://effects.pending"
const KEPT = {} # Godot frees a shader when its last material goes; these keep the warmed ones for good
const Policy = preload("res://scripts/console_policy.gd")
var frames = 0
var attempts = 0
var player

static func previous_run_died():
	var dir = Directory.new()
	if not dir.file_exists(PENDING): return false
	dir.remove(PENDING)
	return true

func begin(owner, tracers):
	name = "EffectsWarmup"
	player = owner
	var camera = player.camera
	if Policy.client_only():
		var file = File.new()
		if file.open(PENDING, File.WRITE) == OK: file.close()
	player.set_viewmodel_warmup(true)
	get_viewport().disable_3d = false # main.gd keeps 3D off during loading, except while this node exists
	VisualServer.connect("frame_post_draw", self, "_drawn")
	global_transform = camera.global_transform
	var at = camera.global_transform.xform(Vector3(0, 0, -2.0))
	# Spawn protection glow of the player's own weapon: visible in the first frame after loading.
	var glow = MeshInstance.new()
	glow.mesh = QuadMesh.new()
	glow.material_override = player._get_player_flash_pass_mat()
	add_child(glow)
	glow.global_transform = Transform(global_transform.basis.scaled(Vector3.ONE * 0.05), at)
	_skinned(at, preload("res://scripts/character_actor.gd")._hidden_shader())
	_skinned(at, preload("res://shaders/character_flash.shader"))
	if not tracers.effects_enabled: return
	_weather(at, tracers.get_parent())
	# Tiny and behind the loading screen; what matters is that each material reaches the renderer in this map's fog and light.
	for kind in tracers.explosion_sprites.batches: _quad(at, 0.05, tracers.explosion_sprites.batches[kind].material_override)
	for kind in tracers.impact_sprites.batches: _quad(at, 0.05, tracers.impact_sprites.batches[kind].material_override)
	for material in [tracers.material, tracers.decal_material, tracers.smoke.geometry.material_override]: _quad(at, 0.05, material)
	for keep_scale in [false, true]:
		var flash = preload("res://scripts/muzzle_flash.gd").new()
		add_child(flash)
		flash.global_transform.origin = at
		flash.set_process(false)
		KEPT[keep_scale] = flash.warm_up(keep_scale)
	if is_instance_valid(tracers.casings):
		var shell = MeshInstance.new()
		shell.mesh = tracers.casings.nodes[0].mesh
		shell.material_override = tracers.casings.nodes[0].material_override
		add_child(shell)
		shell.global_transform.origin = at

# The Vita's rain and background smoke. Otherwise smoke would compile when the player first turns towards it.
func _weather(at, game):
	if not is_instance_valid(game) or not is_instance_valid(game.get("recovered_map")) or not is_instance_valid(game.get("weather")): return
	var source = game.recovered_map.get_node_or_null("SourceSmoke")
	if source == null or not source.gpu_smoke: return
	var rain = MeshInstance.new()
	rain.mesh = game.weather.build_gpu_rain_mesh(1)
	rain.material_override = ShaderMaterial.new()
	rain.material_override.shader = preload("res://shaders/gpu_rain.shader")
	rain.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(rain)
	rain.set_as_toplevel(true)
	rain.global_transform = Transform()
	KEPT["rain"] = rain.material_override
	KEPT["smoke"] = source.gpu_material()
	var plume = source.gpu_plume(KEPT["smoke"])
	add_child(plume)
	plume.set_as_toplevel(true)
	plume.global_transform = Transform(Basis(), at)

# Bodies are skinned, which is a shader variant of its own.
func _skinned(at, shader):
	var skeleton = Skeleton.new()
	skeleton.add_bone("root")
	add_child(skeleton)
	skeleton.global_transform.origin = at
	var arrays = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PoolVector3Array([Vector3(0, 0, 0), Vector3(0.05, 0, 0), Vector3(0, 0.05, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PoolVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PoolVector2Array([Vector2(), Vector2(), Vector2()])
	arrays[Mesh.ARRAY_BONES] = PoolIntArray([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	arrays[Mesh.ARRAY_WEIGHTS] = PoolRealArray([1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
	var body = MeshInstance.new()
	body.mesh = ArrayMesh.new()
	body.mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], 0) # uncompressed, like the bodies
	body.material_override = ShaderMaterial.new()
	body.material_override.shader = shader
	KEPT[shader] = body.material_override
	skeleton.add_child(body)
	body.skeleton = NodePath("..")

func _quad(at, size, material):
	var node = ImmediateGeometry.new()
	node.material_override = material
	node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	node.global_transform = Transform(global_transform.basis, at)
	node.begin(Mesh.PRIMITIVE_TRIANGLES)
	node.set_color(Color(1, 1, 1, 0.5))
	for corner in [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 0), Vector2(1, 1), Vector2(0, 1)]:
		node.set_uv(corner)
		node.add_vertex(Vector3((corner.x - 0.5) * size, (corner.y - 0.5) * size, 0))
	node.end()

func _drawn():
	# Only frames that really showed the player's view count, but never wait for one forever: the marker must not outlive a healthy run.
	attempts += 1
	if is_instance_valid(player) and player.is_visible_in_tree() and get_viewport().get_camera() == player.camera and not get_viewport().disable_3d: frames += 1
	if frames < 3 and attempts < 10: return
	VisualServer.disconnect("frame_post_draw", self, "_drawn")
	if is_instance_valid(player): player.set_viewmodel_warmup(false)
	Directory.new().remove(PENDING)
	queue_free()
