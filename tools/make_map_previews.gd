extends SceneTree
# The pictures of the maps for the menus: the clearest of six open views from spawns. --only=2_181,h2_1_101
func _init(): call_deferred("run")

func run():
	var only = []
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--only="): only = arg.substr(7).split(",")
	get_root().size = Vector2(960, 544)
	var game = load("res://scenes/main.tscn").instance()
	get_root().add_child(game)
	game.main_menu.close_menu()
	game.options_menu.close_menu()
	game.player.automated = true
	game.player.set_physics_process(false)
	game.hud.visible = false
	game.bot_manager.set_bot_count(0)
	game.performance_options.show_fps = false
	game.performance_options.fps_label.hide()
	var made = 0
	for id in only:
		game.load_map_by_id(id)
		game.player.weapon_pivot.visible = false
		var map = game.recovered_map
		for _i in range(2): yield(self, "physics_frame")
		var records = map.get_spawn_records()
		var picture = null
		var brightest = -1.0
		for spot in range(int(min(6, records.size()))): # spread over the map; the clearest picture stays
			var p = records[spot * records.size() / int(min(6, records.size()))].position
			var resolved = map.resolve_spawn_position(Vector3(p[0], p[1], p[2]))
			var camera = Camera.new()
			get_root().add_child(camera)
			camera.fov = 75
			camera.far = 400
			camera.translation = resolved.position + Vector3(0, 0.75, 0)
			camera.look_at(camera.translation + _open_side(map, camera.translation, game.player) * 20, Vector3.UP)
			camera.current = true
			for _i in range(8): yield(self, "idle_frame")
			yield(VisualServer, "frame_post_draw")
			var shot = get_root().get_texture().get_data()
			shot.flip_y()
			var score = _clearness(shot)
			if score > brightest:
				brightest = score
				picture = shot
			camera.free()
		picture.crop(960, 540)
		if id.begins_with("h2_"): picture.resize(320, 180, Image.INTERPOLATE_LANCZOS)
		else: picture.resize(640, 360, Image.INTERPOLATE_LANCZOS)
		if picture.save_png("res://assets/maps/%s/preview.png" % id) == OK: made += 1
		print("PREVIEW ", id)
	print("MAP_PREVIEWS ", made, " of ", only.size())
	quit(0 if made == only.size() else 1)

# The most open direction, by the map's collision.
func _open_side(map, from, player):
	var best_score = -1.0
	var best = Vector3.FORWARD
	for step in range(16):
		var direction = Vector3(sin(step * TAU / 16.0), 0, cos(step * TAU / 16.0))
		var score = 0.0
		for side in [-0.45, 0.0, 0.45]:
			var ray = direction.rotated(Vector3.UP, side)
			var hit = map.get_world().direct_space_state.intersect_ray(from, from + ray * 35, [player], 1 | 2)
			score += 35.0 if hit.empty() else from.distance_to(hit.position)
		if score > best_score:
			best_score = score
			best = direction
	return best

# How much the brightness differs over the picture: dark walls and plain skies score low.
func _clearness(image):
	var small = image.duplicate()
	small.resize(48, 27, Image.INTERPOLATE_BILINEAR)
	small.lock()
	var total = 0.0
	var squares = 0.0
	for y in range(27):
		for x in range(48):
			var v = small.get_pixel(x, y).v
			total += v
			squares += v * v
	small.unlock()
	var mean = total / 1296.0
	return sqrt(max(0.0, squares / 1296.0 - mean * mean))
