extends Spatial

# Short flame sprite and light pulse at the original JO_fire attachment.
# Size and brightness follow frames of the original on an emulated PSP: a small flame about a tenth of the screen wide, gone after two frames.

# Same flash on every platform. Its shaders are compiled during loading (scripts/effects_warmup.gd), never on the first shot.
const SHARED = {} # one generated glow texture for all weapons
var effects_enabled = true
var light: OmniLight
var glow: MeshInstance
var streak: MeshInstance
var sheet_smg
var sheet_rifle
var flash_timer = 0.0
var flash_energy = 2.0
var active_duration = 0.060
var first_person = false # the gun in the player's own hands
var default_texture
var launcher_texture
const FLASH_DURATION = 0.060
# Width of the flame in metres, and the most its picture may cover of the screen height (the visible flame fills about half of it).
const WIDTHS = {"pistol": 0.15, "smg": 0.27, "rifle": 0.31, "launcher": 0.9}
const SCREEN_SHARES = {"pistol": 0.26, "smg": 0.37, "rifle": 0.40, "launcher": 0.33}

func _ready():
	add_to_group("combat_visuals")
	var settings = get_tree().get_nodes_in_group("combat_effects_settings")
	if not settings.empty(): effects_enabled = bool(settings[0].combat_effects)
	name = "MuzzleFlash"
	# On Vita, skip the OmniLight to avoid per-light TBDR re-lit geometry passes
	if not OS.get_name() in ["Vita", "PSVita", "Switch"]:
		light = OmniLight.new()
		light.light_color = Color(1.0, 0.78, 0.42)
		light.light_energy = 2.0
		light.omni_range = 3.0
		light.omni_attenuation = 1.3
		light.visible = false
		add_child(light)
	glow = MeshInstance.new()
	var shape = QuadMesh.new()
	shape.size = Vector2(0.38, 0.32)
	glow.mesh = shape
	var material = SpatialMaterial.new()
	material.flags_unshaded = true
	material.flags_transparent = true
	material.params_billboard_mode = SpatialMaterial.BILLBOARD_ENABLED
	material.params_blend_mode = SpatialMaterial.BLEND_MODE_ADD
	if not SHARED.has("glow"): SHARED["glow"] = _glow_texture()
	default_texture = SHARED["glow"]
	material.albedo_texture = default_texture
	launcher_texture = load("res://assets/effects/original/Gas__959add4f.png")
	launcher_texture.flags |= Texture.FLAG_FILTER
	glow.material_override = material
	glow.visible = false
	add_child(glow)
	# Original flash flipbook: 4 flame frames per sheet (Thompson/MP40 style and rifle style), one chosen per shot.
	sheet_smg = load("res://assets/effects/original/flash_sheet_smg.png")
	sheet_rifle = load("res://assets/effects/original/flash_sheet_rifle.png")
	if sheet_smg != null and sheet_rifle != null:
		sheet_smg.flags |= Texture.FLAG_FILTER
		sheet_rifle.flags |= Texture.FLAG_FILTER
		streak = MeshInstance.new()
		var quad = QuadMesh.new()
		quad.size = Vector2(0.32, 0.45)
		streak.mesh = quad
		var smat = SpatialMaterial.new()
		smat.flags_unshaded = true
		smat.flags_transparent = true
		smat.params_billboard_mode = SpatialMaterial.BILLBOARD_ENABLED
		smat.params_blend_mode = SpatialMaterial.BLEND_MODE_ADD
		smat.albedo_texture = sheet_smg
		smat.uv1_scale = Vector3(0.25, 1.0, 1.0)
		streak.material_override = smat
		streak.visible = false
		add_child(streak)
	visible = true

func _glow_texture():
	var pixels = Image.new()
	pixels.create(32, 32, false, Image.FORMAT_RGBA8)
	pixels.lock()
	for y in range(32):
		for x in range(32):
			var radius = Vector2(x - 15.5, y - 15.5).length() / 15.5
			var angle = atan2(y - 15.5, x - 15.5)
			var edge = 0.62 + 0.22 * sin(angle * 5.0 + 0.8) + 0.1 * cos(angle * 3.0)
			var flame = pow(max(0.0, 1.0 - radius / edge), 1.6)
			var core = pow(max(0.0, 1.0 - radius / 0.3), 1.3)
			var alpha = clamp(flame * 1.5 + core, 0.0, 1.0)
			pixels.set_pixel(x, y, Color(1.0, lerp(0.45, 0.98, core), lerp(0.1, 0.8, core), alpha))
	pixels.unlock()
	var texture = ImageTexture.new()
	texture.create_from_image(pixels, ImageTexture.FLAG_FILTER)
	texture.resource_name = "MuzzleGlowSmooth"
	return texture

# Shows both sprites with the given billboard setting; used once per setting while the map loads.
func warm_up(keep_scale):
	var materials = []
	for sprite in [glow, streak]:
		if not is_instance_valid(sprite): continue
		sprite.material_override.params_billboard_keep_scale = keep_scale
		sprite.scale = Vector3.ONE * 0.1
		sprite.visible = true
		materials.append(sprite.material_override)
	return materials

func clear_effects():
	flash_timer = 0.0
	if is_instance_valid(glow): glow.visible = false
	if is_instance_valid(streak): streak.visible = false
	if is_instance_valid(light): light.visible = false

# Writing a material or mesh value costs as much when it is the value already there, and most shots repeat the last one.
func _put(target, property, value):
	if target.get(property) != value: target.set(property, value)

func flash(scale_factor = 1.0):
	if not effects_enabled: return
	var launcher = scale_factor >= 2.0
	active_duration = 0.14 if launcher else FLASH_DURATION
	flash_timer = active_duration
	set_process(true)
	var pistol = scale_factor <= 0.35
	var kind = "launcher" if launcher else ("pistol" if pistol else ("smg" if is_equal_approx(scale_factor, 0.8) else "rifle"))
	_put(glow.material_override, "albedo_texture", launcher_texture if launcher else default_texture)
	# The glow only warms the flame; at full strength the two together burn out to a white ball.
	_put(glow.material_override, "albedo_color", Color(1, 1, 1, 1.0 if launcher else 0.35))
	flash_energy = 0.0 if pistol else 1.2 * min(scale_factor, 1.5)
	if is_instance_valid(light):
		light.visible = not pistol
		light.light_energy = flash_energy
		light.omni_range = 0.65 if pistol else 3.0 * min(scale_factor, 1.3)
	# Bone and import scales differ per gun, so set the real size in the world and bound what it covers on screen.
	var world_width = WIDTHS[kind] * (1.0 if first_person or launcher else 1.2)
	var camera = get_viewport().get_camera()
	if is_instance_valid(camera):
		var depth = max(0.01, -camera.global_transform.affine_inverse().xform(global_transform.origin).z)
		world_width = min(world_width, SCREEN_SHARES[kind] * 2.0 * tan(deg2rad(camera.fov) / 2.0) * depth)
	var inherited = global_transform.basis.get_scale()
	var unit = 1.0 / max(0.0001, max(abs(inherited.x), max(abs(inherited.y), abs(inherited.z))))
	glow.visible = true
	_put(glow.material_override, "params_billboard_keep_scale", true)
	glow.scale = Vector3.ONE * world_width / glow.mesh.size.x * unit * (1.0 if launcher else 0.8)
	if is_instance_valid(streak):
		streak.visible = not launcher
		var smat = streak.material_override
		_put(smat, "params_billboard_keep_scale", true)
		_put(smat, "albedo_texture", sheet_rifle if kind == "rifle" else sheet_smg)
		smat.uv1_offset = Vector3(float(randi() % 4) * 0.25, 0.0, 0.0)
		streak.scale = Vector3.ONE * world_width / streak.mesh.size.x * unit * rand_range(0.85, 1.1)

func _process(delta):
	if flash_timer <= 0.0:
		set_process(false) # flash() starts it again; every gun in the match has one of these
		return
	flash_timer = max(0.0, flash_timer - delta)
	if flash_timer <= 0.0:
		if is_instance_valid(light):
			light.visible = false
		glow.visible = false
		if is_instance_valid(streak): streak.visible = false
	else:
		glow.scale *= pow(max(0.01, flash_timer / active_duration), delta * 10.0)
		if is_instance_valid(light):
			light.light_energy = flash_energy * flash_timer / active_duration
