extends Spatial

var preview_only = false

# Interactive capture point zone used for Battlelines, Domination, and Hold the Line.
# Like the original it is only its flag: no circle on the ground.

signal point_captured(point_id, new_owner)
signal point_neutralized(point_id, old_owner)

const TexturePolicy = preload("res://scripts/texture_policy.gd")

export var point_id = "A"
export var capture_radius = 5.5
export var capture_rate = 0.10 # one soldier needs ten seconds, as measured in the original
var capturing_team = "" # who last worked on it, for the control meter
export var current_team = "Neutral" # "Neutral", "Allies", "Axis"
export var progress = 0.0 # 0.0 to 1.0
export var contested = false

var game = null
var banner_mesh = null
var pole_mesh = null
var light = null
var team_flags = {}
var label_3d = null

const COLOR_NEUTRAL = Color(0.85, 0.85, 0.80, 0.8)
const COLOR_ALLIES = Color(0.20, 0.85, 0.30, 0.9)
const COLOR_AXIS = Color(0.92, 0.20, 0.15, 0.9)

func _ready():
	name = "CapturePoint_" + point_id
	if not preview_only:
		add_to_group("capture_points")
	_build_visuals()

func _build_visuals():
	pole_mesh = Spatial.new()
	add_child(pole_mesh)
	for team in ["Allies", "Axis", "Neutral"]:
		var path = "res://assets/objectives/original_flags/" + ("axis_small.glb" if team == "Axis" else "allied_small.glb")
		var flag = load(path).instance()
		# Match the recovered CTF pole's ~2.65m height while retaining this
		# objective's original small-flag artwork and ownership variants.
		flag.scale = Vector3.ONE * 2.25
		pole_mesh.add_child(flag)
		preload("res://scripts/model_tools.gd").prepare_materials(flag)
		team_flags[team] = flag
		if team == "Neutral":
			var stack = [flag]
			while not stack.empty():
				var node = stack.pop_back()
				if node is MeshInstance:
					var material = SpatialMaterial.new()
					material.albedo_color = Color(0.75, 0.75, 0.70)
					material.params_cull_mode = SpatialMaterial.CULL_DISABLED
					node.material_override = material
				for child in node.get_children(): stack.append(child)
	banner_mesh = pole_mesh
	_update_colors()

	# OmniLight for nighttime / dusk illumination
	light = OmniLight.new()
	light.light_color = COLOR_NEUTRAL
	light.light_energy = 1.2
	light.omni_range = 8.0
	light.translation = Vector3(0, 2.5, 0)
	add_child(light)

func get_team_color(team):
	match team:
		"Allies": return COLOR_ALLIES
		"Axis": return COLOR_AXIS
		_: return COLOR_NEUTRAL

func update_capture(allies_count, axis_count, delta):
	contested = (allies_count > 0 and axis_count > 0)
	if contested or (allies_count == 0 and axis_count == 0):
		_update_colors()
		return
	
	capturing_team = "Allies" if allies_count > axis_count else "Axis"
	var capture_power = abs(allies_count - axis_count)
	var step = delta * capture_rate * (1.0 + (capture_power - 1) * 0.4)
	
	if current_team == capturing_team:
		# Securing owned point to 100%
		progress = min(1.0, progress + step)
	elif current_team == "Neutral":
		# Capturing from neutral
		progress += step
		if progress >= 1.0:
			progress = 1.0
			current_team = capturing_team
			emit_signal("point_captured", point_id, current_team)
	else:
		# Neutralizing enemy point
		progress -= step
		if progress <= 0.0:
			var old_owner = current_team
			progress = 0.0
			current_team = "Neutral"
			emit_signal("point_neutralized", point_id, old_owner)
	
	_update_colors()

func set_ownership(team, prog = 1.0):
	current_team = team
	progress = prog
	_update_colors()

func _update_colors():
	var col = get_team_color(current_team)
	if contested:
		col = Color(1.0, 0.85, 0.2, 0.9) # Gold pulse when contested
	for team in team_flags.keys():
		team_flags[team].visible = team == current_team
	if is_instance_valid(light):
		light.light_color = col

# Check player presence
func count_players_in_zone(players_list):
	var allies = 0
	var axis = 0
	var center = global_transform.origin
	for p in players_list:
		if not is_instance_valid(p) or p.get("health") <= 0:
			continue
		var dist = Vector2(p.global_transform.origin.x - center.x, p.global_transform.origin.z - center.z).length()
		if dist <= capture_radius and abs(p.global_transform.origin.y - center.y) < 3.5:
			var team = str(p.get("team")) if p.get("team") else ("Allies" if p.name == "Player" else "Axis")
			if team == "Allies":
				allies += 1
			elif team == "Axis":
				axis += 1
	return [allies, axis]
