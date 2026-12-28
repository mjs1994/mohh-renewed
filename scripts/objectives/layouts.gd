extends Reference

const MODES = ["infiltration", "demolition", "hold_the_line", "battlelines", "domination"]

static func source_ctf(map_id):
	var file = File.new()
	if file.open("res://assets/mohh1/multiplayer_layouts/catalog.json", File.READ) != OK:
		return {}
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or not parsed.result is Dictionary:
		return {}
	var entry = parsed.result.get("maps", {}).get(str(map_id), {}).get("ctf", null)
	return entry if entry is Dictionary else {}

static func vector(values):
	return Vector3(float(values[0]), float(values[1]), float(values[2]))

# Shared by actual mode setup and freecam previews, so debug markers cannot
# silently diverge from gameplay. Inactive modes are data only, never actors.
static func positions(mode, map_id, center):
	var result = default_positions(mode, map_id, center)
	for entry in result:
		entry[1] = GameplayEdits.objective_position(map_id, mode, entry[0], entry[1])
	return result

# Original places where the level files have them, otherwise open ground along the bots' routes.
static func generated(mode, map_id):
	var places = GameplayEdits.routes_for(map_id).get("objectives", {}).get(mode, {})
	var result = []
	for id in {"infiltration": ["Allies", "Axis"], "demolition": ["A", "B"], "hold_the_line": ["Line"], "battlelines": ["A", "B", "C"], "domination": ["A", "B", "C"]}.get(mode, []):
		if not places.has(id): return []
		result.append([id, vector(places[id])])
	return result

static func default_positions(mode, map_id, center):
	var holland = str(map_id) == "2_285"
	var routes = generated(mode, map_id)
	if mode != "infiltration" and not routes.empty(): return routes
	match mode:
		"infiltration":
			var source = source_ctf(map_id)
			if not source.empty():
				return [["Allies", vector(source.teams.Allies.base.position_godot)], ["Axis", vector(source.teams.Axis.base.position_godot)]]
			if not routes.empty(): return routes
			return [["Allies", Vector3(6, 3.45, -45) if holland else center + Vector3(-25, 0, 0)], ["Axis", Vector3(6, 3.45, 45) if holland else center + Vector3(25, 0, 0)]]
		"demolition":
			return [["A", Vector3(2.5, 3.45, -18) if holland else center + Vector3(-15, 0, -10)], ["B", Vector3(9.5, 3.45, 16) if holland else center + Vector3(15, 0, 10)]]
		"hold_the_line":
			return [["Line", Vector3(6, 3.45, 0) if holland else center]]
		"battlelines":
			return [["A", Vector3(6, 3.45, -32) if holland else center + Vector3(-20, 0, 0)], ["B", Vector3(6, 3.45, 0) if holland else center], ["C", Vector3(6, 3.45, 32) if holland else center + Vector3(20, 0, 0)]]
		"domination":
			return [["A", Vector3(6, 3.45, -35) if holland else center + Vector3(-22, 0, 0)], ["B", Vector3(6, 3.45, 0) if holland else center], ["C", Vector3(6, 3.45, 35) if holland else center + Vector3(22, 0, 0)]]
	return []
