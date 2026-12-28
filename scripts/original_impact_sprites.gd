extends Spatial
const TEXTURES = {
	"wood":"res://assets/effects/original/Sld__f01a26b2.png",
	"sandbag":"res://assets/effects/original/Gas__61e536ef.png",
	"water":"res://assets/effects/original/Sld__05c98817.png"
}
var records = []
var limit = 48 # tracer_manager.gd lowers it on consoles
var batches = {}
var drawn = false
var native = preload("res://scripts/native_helpers.gd").get_native()
func _ready():
	for kind in TEXTURES:
		var geometry = ImmediateGeometry.new()
		geometry.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		var material = ShaderMaterial.new()
		material.shader = preload("res://assets/effects/shaders/original_effect_smoke.shader")
		var texture = load(TEXTURES[kind])
		texture.flags |= Texture.FLAG_FILTER
		material.set_shader_param("sprite_texture",texture)
		geometry.material_override = material
		add_child(geometry)
		batches[kind] = geometry
func add_impact(position,normal,kind):
	for i in range(3 if kind == "water" else 2):
		while records.size() >= limit: records.pop_front()
		var life = 0.42 if kind == "wood" else 0.55
		var velocity = normal*rand_range(0.3,0.8)+Vector3(rand_range(-0.2,0.2),0.5 if kind == "water" else 0.15,rand_range(-0.2,0.2))
		records.append({"kind":kind,"position":position+normal*0.035,"velocity":velocity,"life":life,"duration":life,"angle":randf()*TAU})
func clear():
	records.clear()
	for geometry in batches.values(): geometry.clear()
func _process(delta):
	if records.empty() and not drawn: return
	drawn = false
	if native != null:
		drawn = native.step_sprites(batches, records, delta, get_viewport().get_camera(), global_transform.affine_inverse())
		return
	var live = []
	for record in records:
		record.life -= delta
		record.position += record.velocity*delta
		if record.life > 0: live.append(record)
	records = live
	for geometry in batches.values(): geometry.clear()
	var camera = get_viewport().get_camera()
	if records.empty() or not is_instance_valid(camera): return
	var view = camera.global_transform.affine_inverse()
	var basis = camera.global_transform.basis
	var inverse = global_transform.affine_inverse()
	var open = {}
	drawn = true
	for record in records:
		if -view.xform(record.position).z < 0.2: continue
		var age = 1.0-record.life/record.duration
		var size = (0.20 if record.kind == "wood" else 0.32 if record.kind == "water" else 0.24)*(1.0+age*1.3)
		var color = Color(0.70,0.53,0.32,1-age) if record.kind == "wood" else Color(0.70,0.63,0.48,(1-age)*0.75) if record.kind == "sandbag" else Color(0.85,0.92,1.0,1-age)
		var right = basis.x*size
		var up = basis.y*size*(1.8 if record.kind == "water" else 1.0)
		var p = record.position
		var points = [p-right-up,p+right-up,p+right+up,p-right+up]
		var uv = [Vector2(0,1),Vector2(1,1),Vector2(1,0),Vector2(0,0)]
		var geometry = batches[record.kind]
		if not open.has(record.kind): # an unused batch costs no draw call
			open[record.kind] = true
			geometry.begin(Mesh.PRIMITIVE_TRIANGLES)
		geometry.set_color(color)
		for i in [0,1,2,0,2,3]:
			geometry.set_uv(uv[i])
			geometry.add_vertex(inverse.xform(points[i]))
	for kind in open: batches[kind].end()
