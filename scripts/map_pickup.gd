extends Spatial
const ModelTools = preload("res://scripts/model_tools.gd")
var record = {}
var cooldown = 0.0
var visual
var model_path = ""
var glow
func _ready():
	# Static pickups avoid transform updates on the CPU-limited handheld.
	if OS.get_name() in ["Vita","PSVita"]: set_process(false)
	visual = Spatial.new()
	visual.name = "OriginalPickupVisual"
	add_child(visual)
	if ResourceLoader.exists(model_path):
		var model = load(model_path).instance()
		visual.add_child(model)
		preload("res://scripts/texture_policy.gd").apply(model)
		var bounds = ModelTools.gather_bounds(model)
		if bounds[1]:
			model.translation -= Vector3(bounds[0].position.x + bounds[0].size.x * 0.5, bounds[0].position.y, bounds[0].position.z + bounds[0].size.z * 0.5)
	else:
		push_error("Original pickup model not found: " + model_path)
	visual.translation.y = 0.09
	glow = preload("res://scripts/pickup_glow.gd").new()
	glow.tint = Color(0.25, 1.0, 0.25) if record.type == "health" else (Color(1, 0.85, 0.2) if record.type in ["ammo", "rocket"] else Color.white)
	add_child(glow)
func _process(delta):
	if cooldown <= 0 and is_instance_valid(visual):
		visual.rotation.y += delta * 0.45
