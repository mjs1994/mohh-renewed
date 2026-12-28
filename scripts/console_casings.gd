extends Spatial
# Vita/Switch: the desktop's ejected brass without a rigid body per shot. Same shell, launch and gravity; one ray finds the
# floor under the ejection port and the shell bounces on that. Shells are pooled, so firing never creates nodes.
const LIMIT = 8
const LIFE = 1.2
var cases = []
var nodes = []
var native = preload("res://scripts/native_helpers.gd").get_native()

func _ready():
	add_to_group("console_casings")
	var cylinder = CylinderMesh.new()
	cylinder.top_radius = 0.003
	cylinder.bottom_radius = 0.0045
	cylinder.height = 0.016
	cylinder.radial_segments = 8
	cylinder.rings = 1
	var brass = SpatialMaterial.new()
	brass.flags_unshaded = true
	brass.albedo_color = Color(0.72, 0.48, 0.16)
	for _i in range(LIMIT):
		var node = MeshInstance.new()
		node.mesh = cylinder
		node.material_override = brass
		node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		node.visible = false
		add_child(node)
		nodes.append(node)
	set_process(false)

func eject(origin, velocity, spin, life = LIFE):
	if cases.size() >= LIMIT: nodes.append(cases.pop_front().node)
	var node = nodes.pop_front()
	var hit = get_world().direct_space_state.intersect_ray(origin, origin + Vector3.DOWN * 4.0, [], 1 | 2)
	node.global_transform = Transform(Basis(), origin)
	node.visible = true
	cases.append({"node": node, "position": origin, "velocity": velocity, "spin": spin, "life": min(life, LIFE),
		"floor": hit.position.y + 0.005 if not hit.empty() else -INF})
	set_process(true)

func clear():
	for case in cases:
		case.node.visible = false
		nodes.append(case.node)
	cases.clear()
	set_process(false)

func _process(delta):
	if native != null:
		native.step_cases(cases, nodes, delta)
		if cases.empty(): set_process(false)
		return
	var live = []
	for case in cases:
		case.life -= delta
		if case.life <= 0.0:
			case.node.visible = false
			nodes.append(case.node)
			continue
		case.velocity.y -= 9.8 * delta
		case.position += case.velocity * delta
		if case.position.y < case.floor:
			case.position.y = case.floor
			case.velocity = Vector3(case.velocity.x * 0.5, -case.velocity.y * 0.35, case.velocity.z * 0.5)
			case.spin *= 0.5
		var turn = case.spin * delta
		var angle = turn.length()
		var basis = case.node.global_transform.basis
		if angle > 0.0001: basis = Basis(turn / angle, angle) * basis
		case.node.global_transform = Transform(basis.orthonormalized(), case.position)
		live.append(case)
	cases = live
	if cases.empty(): set_process(false)
