extends SceneTree
func _init(): call_deferred("run")
func run():
	var map_id = ""
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--map-id="): map_id = arg.split("=",false,1)[1]
	if not get_root().get_node("GameplayEdits").valid_map(map_id):
		quit(1)
		return
	get_root().get_node("RuntimeProfiler").set_enabled(false)
	var world = load("res://tools/runtime_bake_world.gd").new()
	get_root().add_child(world)
	var map = load("res://scripts/recovered_map.gd").new()
	world.recovered_map = map
	map.map_id = map_id
	map.allow_map_visibility = false
	map.allow_runtime_cache = false
	world.add_child(map)
	if not map.load_map():
		quit(1)
		return
	for i in range(3): yield(self,"physics_frame")
	var manager = load("res://scripts/bot_manager.gd").new()
	world.add_child(manager)
	manager.initialize(world)
	manager.allow_navigation_cache = false
	manager.build_navigation_graph()
	if not manager.nav_graph_ready:
		quit(1)
		return
	var river = {}
	if map_id in ["2_285","2_286"]:
		var body = map.get_node("OriginalCollision")
		var collision = body.get_node("GeneratedFromEditableMesh")
		river = {"faces":load("res://scripts/collision_builder.gd").collect(body),"removed":map.water_collision_faces_removed,"original_triangles":body.triangle_count}
	var builder = load("res://scripts/collision_builder.gd")
	var scenery = {}
	for body in map.scenery.get_node("SceneryBody").get_children():
		scenery[str(body.name)] = builder.collect(body)
	var collision = {}
	if river.empty():
		var file_in = File.new()
		if file_in.open("res://assets/maps/" + map_id + "/collision.bin", File.READ) == OK:
			file_in.seek(12)
			collision = {"faces":builder.collect(map.get_node("OriginalCollision")),"removed":map.water_collision_faces_removed,"triangles":file_in.get_32()}
			file_in.close()
	var data = {"schema":1,"map_id":map_id,"river":river,"collision":collision,"scenery":scenery,"navigation":manager.navigation_cache_snapshot()}
	var base = "res://assets/map_runtime/" + map_id
	Directory.new().make_dir_recursive(base)
	var file = File.new()
	if file.open_compressed(base + "/runtime.bin",File.WRITE,File.COMPRESSION_FASTLZ) != OK:
		quit(1)
		return
	file.store_var(data,false)
	file.close()
	print("RUNTIME_BAKED ",map_id," points=",manager.nav_points.size()," edges=",data.navigation.edges.size()," river_removed=",map.water_collision_faces_removed)
	world.free()
	quit()
