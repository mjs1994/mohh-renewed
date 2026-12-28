extends Reference

static func damage_at_distance(balance, distance, raw_damage = -1.0):
	var damage = float(balance.get("damage",34)) if raw_damage < 0 else float(raw_damage)
	var falloff = balance.get("damage_falloff",{})
	if not falloff is Dictionary or falloff.empty(): return damage
	var begin = max(0.0,float(falloff.get("start_m",0)))
	var end = max(begin+0.001,float(falloff.get("end_m",begin+1)))
	var minimum = clamp(float(falloff.get("minimum_multiplier",1)),0.0,1.0)
	var fraction = clamp((max(0.0,float(distance))-begin)/(end-begin),0.0,1.0)
	return damage*lerp(1.0,minimum,fraction)

static func pellet_directions(direction, count, spread, shot_seed):
	var forward = direction.normalized()
	if count <= 1:
		return [forward]
	var right = forward.cross(Vector3.UP).normalized()
	if right.length_squared() < 0.01:
		right = Vector3.RIGHT
	var up = right.cross(forward).normalized()
	var random = RandomNumberGenerator.new()
	random.seed = int(shot_seed)
	var rotation = random.randf() * TAU
	var result = [forward]
	for i in range(count - 1):
		var angle = rotation + i * 2.399963
		var radius = sqrt(float(i + 1) / float(count - 1)) * spread
		result.append((forward + right * cos(angle) * radius + up * sin(angle) * radius).normalized())
	return result

# Guns that stand in the Heroes 2 missions; nobody carries them away.
const STANDING = ["mmg_mg42_gun_geo", "mortar_geo", "Artillery_gun_Geo"]
static func standing(id): return str(id) in STANDING
# How far a shot carries in metres: the same alone, on the host and in split screen.
static func reach(id):
	id = str(id)
	if id == "rifle_shotgun_gun_geo": return 45.0
	if standing(id): return 250.0
	# From the watchtower of the submarine pens to the fuel tank its rockets are for: 105 m.
	if explosive(id): return 300.0
	if "scoped" in id.to_lower(): return 400.0
	for kind in [["rifle_", 300.0], ["mg_", 250.0], ["smg_", 140.0]]: if id.begins_with(kind[0]): return kind[1]
	return 100.0
static func explosive(id): return str(id).begins_with("misc_") or str(id) in ["mortar_geo", "Artillery_gun_Geo"]
