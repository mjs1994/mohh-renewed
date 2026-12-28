extends Reference

const SCHEMA = 1
static func read(map_id):
	if not GameplayEdits.valid_map(map_id): return {}
	var file = File.new()
	var path = "res://assets/map_runtime/" + str(map_id) + "/runtime.bin"
	if not file.file_exists(path) or file.open_compressed(path, File.READ, File.COMPRESSION_FASTLZ) != OK: return {}
	var data = file.get_var(false)
	file.close()
	if not data is Dictionary or int(data.get("schema",0)) != SCHEMA or str(data.get("map_id","")) != str(map_id): return {}
	return data

static func navigation_signature(map):
	var authored = GameplayEdits.data_for(map.map_id).get("navigation",null)
	var routes = GameplayEdits.routes_path(map.map_id) if authored == null else ""
	if routes != "": return "routes " + File.new().get_md5(routes)
	return to_json([authored,map.get_authentic_spawns("all"),map.get_authentic_waypoints()]).md5_text()
