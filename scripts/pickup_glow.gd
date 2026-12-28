extends MeshInstance
const SHARED = {}
var tint = Color.white
var radius = 0.48
func _ready():
	name = "PickupGlow"
	# Every dropped gun shows the same glow: one mesh and material per colour and size.
	var key = [tint, radius]
	if not SHARED.has(key):
		var plane = QuadMesh.new()
		plane.size = Vector2.ONE * radius * 2.0
		var material = ShaderMaterial.new()
		material.shader = preload("res://shaders/pickup_glow.shader")
		material.set_shader_param("glow_color", tint)
		SHARED[key] = [plane, material]
	mesh = SHARED[key][0]
	material_override = SHARED[key][1]
	rotation.x = -PI / 2.0
	translation.y = 0.012
	cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
