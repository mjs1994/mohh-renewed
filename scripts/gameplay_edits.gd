extends Node

signal changed(map_id)
var cache = {}
var revisions = {}
var errors = {}
# Tests use their own user:// directory; production leaves this empty.
var root_override = ""
const SHARED_MAPS = {"2_286": "2_285", "2_184": "2_183", "2_383": "2_381"}

func storage_id(map_id):
	return str(SHARED_MAPS.get(str(map_id), str(map_id)))

func valid_map(map_id):
	var regex = RegEx.new()
	regex.compile("^[A-Za-z0-9_]+$")
	return regex.search(str(map_id)) != null

func save_path(map_id):
	map_id = storage_id(map_id)
	if not valid_map(map_id):
		return ""
	if root_override != "":
		return root_override.plus_file(str(map_id) + ".json")
	if OS.has_feature("editor"):
		return "res://assets/maps/" + str(map_id) + "/gameplay_edits.json"
	return "user://map_edits/" + str(map_id) + ".json"

func valid_vector(value):
	if not value is Array or value.size() != 3:
		return false
	for number in value:
		if not typeof(number) in [TYPE_INT, TYPE_REAL] or not abs(float(number)) < 1000000:
			return false
	return true

func validate(data, map_id):
	if not data is Dictionary or data.get("version") != 1 or str(data.get("map_id")) != str(map_id):
		return "Wrong format, version or map ID"
	var navigation = data.get("navigation", null)
	if navigation != null:
		if not navigation is Array or navigation.size() > 1024:
			return "Navigation must contain at most 1024 points"
		var ids = {}
		for point in navigation:
			if not point is Dictionary or not point.get("id") is String or point.id.empty() or ids.has(point.id) or not valid_vector(point.get("position")):
				return "Invalid or duplicate navigation point"
			ids[point.id] = true
	var spawns = data.get("spawns", null)
	if spawns != null:
		if not spawns is Array or spawns.size() > 1024:
			return "Spawns must contain at most 1024 points"
		var spawn_ids = {}
		for point in spawns:
			if not point is Dictionary or not point.get("id") is String or point.id.empty() or spawn_ids.has(point.id) or not valid_vector(point.get("position")):
				return "Invalid or duplicate spawn point"
			if not point.get("team", "") in ["allies", "axis", "neutral"] or not typeof(point.get("enabled")) == TYPE_BOOL:
				return "Invalid spawn team or enabled state"
			if not typeof(point.get("yaw")) in [TYPE_INT, TYPE_REAL] or not abs(float(point.yaw)) < 1000000:
				return "Invalid spawn facing"
			spawn_ids[point.id] = true
	var pickups = data.get("pickups", null)
	if pickups != null:
		if not pickups is Array or pickups.size() > 512:
			return "Pickups must contain at most 512 records"
		var pickup_ids = {}
		for point in pickups:
			if not point is Dictionary or not point.get("id") is String or point.id.empty() or pickup_ids.has(point.id) or not valid_vector(point.get("position")):
				return "Invalid or duplicate pickup"
			if not point.get("type") in ["health", "ammo", "rocket", "grenade"] or typeof(point.get("enabled")) != TYPE_BOOL:
				return "Invalid pickup type/enabled state"
			if not typeof(point.get("amount")) in [TYPE_INT, TYPE_REAL] or not float(point.amount) >= 0 or not float(point.amount) <= 9999 or (point.type != "ammo" and point.amount < 1):
				return "Invalid pickup amount"
			if not typeof(point.get("respawn")) in [TYPE_INT, TYPE_REAL] or not float(point.respawn) >= 1 or not float(point.respawn) <= 300:
				return "Invalid pickup respawn time"
			pickup_ids[point.id] = true
	var objectives = data.get("objectives", {})
	if not objectives is Dictionary:
		return "Invalid objective collection"
	for mode in objectives:
		if not mode in ["infiltration", "demolition", "hold_the_line", "battlelines", "domination"] or not objectives[mode] is Dictionary:
			return "Unknown objective mode"
		for id in objectives[mode]:
			if not str(id) in ["Allies", "Axis", "A", "B", "C", "Line"] or not valid_vector(objectives[mode][id]):
				return "Invalid objective position"
	return ""

func empty_data(map_id):
	return {"version": 1, "map_id": str(map_id), "navigation": null, "objectives": {}}

func read_data(path, map_id):
	var file = File.new()
	if file.open(path, File.READ) != OK:
		return null
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or validate(parsed.result, map_id) != "":
		return null
	return parsed.result

func data_for(map_id):
	var requested = str(map_id)
	map_id = storage_id(map_id)
	if cache.has(map_id):
		var shared = cache[map_id].duplicate(true)
		shared.map_id = requested
		return shared
	var path = save_path(map_id)
	var file = File.new()
	var data = null
	if file.file_exists(path):
		data = read_data(path, map_id)
		if data == null:
			errors[map_id] = "Cannot read edits: " + path + ". Original file preserved."
	elif file.file_exists(path + ".bak"):
		data = read_data(path + ".bak", map_id)
	elif root_override == "":
		var bundled = "res://assets/maps/" + map_id + "/gameplay_edits.json"
		if file.file_exists(bundled):
			data = read_data(bundled, map_id)
			if data == null:
				errors[map_id] = "Invalid bundled map edits: " + bundled
	cache[map_id] = empty_data(map_id) if data == null else data
	if errors.has(map_id):
		errors[requested] = errors[map_id]
	var result = cache[map_id].duplicate(true)
	result.map_id = requested
	return result

# Walk points, checked links and objective places made by tools/generate_bot_routes.gd. The user's own edits come first.
var ignore_routes = false # the generator starts from the bare map
func routes_path(map_id):
	if ignore_routes: return ""
	var path = "res://assets/maps/" + str(map_id) + "/bot_routes.json"
	return path if valid_map(map_id) and File.new().file_exists(path) else ""

func routes_for(map_id):
	var path = routes_path(map_id)
	var file = File.new()
	if path == "" or file.open(path, File.READ) != OK: return {}
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or not parsed.result is Dictionary or parsed.result.get("version") != 1 or str(parsed.result.get("map_id")) != str(map_id): return {}
	return parsed.result

func revision(map_id):
	return int(revisions.get(storage_id(map_id), 0))

func commit(map_id, data):
	map_id = str(map_id)
	var error = validate(data, map_id)
	if error != "":
		return {"ok": false, "message": error}
	data = data.duplicate(true)
	map_id = storage_id(map_id)
	data.map_id = map_id
	if errors.has(map_id):
		return {"ok": false, "message": errors[map_id]}
	var path = save_path(map_id)
	if path == "":
		return {"ok": false, "message": "Invalid map ID"}
	var dir = Directory.new()
	var parent = path.get_base_dir()
	if not dir.dir_exists(parent) and dir.make_dir_recursive(parent) != OK:
		return {"ok": false, "message": "Cannot create save directory: " + parent}
	var temporary = path + ".tmp"
	var file = File.new()
	var opened = file.open(temporary, File.WRITE)
	if opened != OK:
		return {"ok": false, "message": "Cannot write: " + temporary}
	file.store_string(JSON.print(data, "  ") + "\n")
	file.flush()
	file.close()
	if read_data(temporary, map_id) == null:
		return {"ok": false, "message": "Save verification failed; previous file preserved"}
	if file.file_exists(path):
		if file.file_exists(path + ".bak") and dir.remove(path + ".bak") != OK:
			return {"ok": false, "message": "Cannot replace edit backup"}
		if dir.rename(path, path + ".bak") != OK:
			return {"ok": false, "message": "Cannot back up current edits"}
	if dir.rename(temporary, path) != OK:
		if file.file_exists(path + ".bak"):
			dir.rename(path + ".bak", path)
		return {"ok": false, "message": "Cannot finish save; previous file restored"}
	cache[map_id] = data.duplicate(true)
	revisions[map_id] = revision(map_id) + 1
	emit_signal("changed", map_id)
	for alias in SHARED_MAPS:
		if SHARED_MAPS[alias] == map_id:
			emit_signal("changed", alias)
	return {"ok": true, "message": "Saved", "path": path}

func objective_position(map_id, mode, id, fallback):
	var value = data_for(map_id).objectives.get(mode, {}).get(str(id), null)
	return Vector3(value[0], value[1], value[2]) if value != null else fallback

func has_objective(map_id, mode, id):
	return data_for(map_id).objectives.get(mode, {}).has(str(id))
