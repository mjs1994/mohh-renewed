extends Spatial

# Fixed texture batches, allocated only by the Full-effects manager. Original
# artwork/definition links are recovered; emitter timing/scale remain tuned.
const TEXTURES = {
	"blast":"res://assets/effects/original/Gas__959add4f.png",
	"fire":"res://assets/effects/original/fire_27559cd6.png",
	"smoke":"res://assets/effects/original/Subt_4b2af7c3.png",
	"plume":"res://assets/effects/original/fx_p_ced86925.png",
	"shock":"res://assets/effects/original/shoc_e6c82895.png",
	"debris":"res://assets/effects/original/bric_cbcd1d8a.png",
	"ground":"res://assets/effects/original/clip_5893d118.png"
}
var batches = {}
var open = {} # batches begun this frame
var quad_count = 0
var flash_count = 0
var smoke_count = 0
var inverse = Transform()
var native = preload("res://scripts/native_helpers.gd").get_native()

func _ready():
	for kind in TEXTURES:
		var geometry = ImmediateGeometry.new()
		geometry.name = kind
		geometry.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		# Full desktop effects may lie beyond the scenery draw distance. Keep
		# CPU frustum culling from discarding them before the shader clips depth.
		geometry.extra_cull_margin = 16384.0
		var material = ShaderMaterial.new()
		material.shader = preload("res://assets/effects/shaders/original_effect_add.shader") if kind in ["blast","fire","shock"] else preload("res://assets/effects/shaders/original_effect_smoke.shader")
		var texture = load(TEXTURES[kind])
		texture.flags |= Texture.FLAG_FILTER
		material.set_shader_param("sprite_texture",texture)
		geometry.material_override = material
		add_child(geometry)
		batches[kind] = geometry

func clear():
	for geometry in batches.values(): geometry.clear()
	quad_count = 0
	flash_count = 0
	smoke_count = 0

func draw_events(events, debris, camera):
	if native != null:
		# Chips from bullet hits share the debris list; without an explosion there is nothing to draw here.
		if events.empty() and quad_count == 0 and not _has_debris(debris): return
		open.clear()
		var counts = native.draw_events(batches, open, events, debris, camera, global_transform.affine_inverse())
		quad_count = counts[0]
		flash_count = counts[1]
		smoke_count = counts[2]
		return
	clear()
	if not is_instance_valid(camera) or (events.empty() and debris.empty()): return
	inverse = global_transform.affine_inverse()
	var basis = camera.global_transform.basis
	var view = camera.global_transform.affine_inverse()
	open.clear()
	# Oldest first; overlapping events remain bounded to six.
	for event in events:
		if -view.xform(event.position).z < 0.35: continue
		var age = event.duration-event.life
		var rocket = event.get("rocket",false)
		if age < 0.28:
			var fade = 1.0-clamp((age-0.08)/0.20,0,1)
			var width = lerp(3.8,6.4,clamp(age/0.20,0,1)) if rocket else lerp(2.4,3.6,clamp(age/0.20,0,1))
			_quad("blast",event.position+Vector3.UP*0.35,width,Color(1.5,1.4,1.15,fade),basis)
			flash_count += 1
		if not rocket and age < 0.85:
			var height = 2.0+clamp(age/0.24,0,1)*4.0
			var alpha = clamp((0.85-age)/0.35,0,1)
			var ground_basis = basis
			ground_basis.y = Vector3.UP
			_quad("ground",event.position+Vector3.UP*height*0.48,3.1,Color(0.95,0.90,0.80,alpha),ground_basis,Rect2(0,0,1,1),0,height)
		if rocket and age < 0.38:
			_quad("fire",event.position+Vector3.UP*(0.45+age),3.5+age*4,Color(1.1,1.0,0.9,1.0-age/0.38),basis)
		if age < 0.38:
			_quad("shock",event.position,1.0+age*18,Color(0.85,0.80,0.62,(1.0-age/0.38)*0.60),basis)
		# Broad, rising original smoke sprites outlive the initial flame.
		var opacity = clamp((age-0.08)/0.16,0,1)*clamp((1.65-age)/0.65,0,1)*0.72
		for i in range(6):
			var a = i*TAU/6
			var offset = Vector3(cos(a),0.25+float(i%3)*0.2,sin(a))*(0.3+age*0.9)+Vector3.UP*age*(0.65 if rocket else 1.7)
			_quad("plume" if rocket else "smoke",event.position+offset,1.8+age*1.5,Color(0.48,0.45,0.40,opacity),basis)
			smoke_count += 1
	for fragment in debris:
		if fragment.surface != "debris" or -view.xform(fragment.position).z < 0.35: continue
		var tile = int(fragment.get("tile",0))
		_quad("debris",fragment.position,0.16,Color(0.75,0.70,0.62,clamp(fragment.life/0.20,0,1)),basis,Rect2(Vector2(tile%4,tile/4)*0.25,Vector2.ONE*0.25),fragment.life*5.0)
	for kind in open: batches[kind].end()

func _has_debris(debris):
	for fragment in debris:
		if fragment.surface == "debris": return true
	return false

func _quad(kind, position, width, color, basis, region = Rect2(0,0,1,1), angle = 0.0, height = -1.0):
	var right = (basis.x*cos(angle)+basis.y*sin(angle))*width*0.5
	var up = (basis.y*cos(angle)-basis.x*sin(angle))*(width if height < 0 else height)*0.5
	var points = [position-right-up,position+right-up,position+right+up,position-right+up]
	var uvs = [Vector2(0,1),Vector2(1,1),Vector2(1,0),Vector2(0,0)]
	var geometry = batches[kind]
	if not open.has(kind): # an unused batch costs no draw call
		open[kind] = true
		geometry.begin(Mesh.PRIMITIVE_TRIANGLES)
	geometry.set_color(color)
	for i in [0,1,2,0,2,3]:
		geometry.set_uv(region.position+uvs[i]*region.size)
		geometry.add_vertex(inverse.xform(points[i]))
	quad_count += 1
