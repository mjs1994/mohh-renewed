extends SceneTree
# Pictures of Holland Bridge without HUD, weapon or soldiers, for the icons and the Vita's opening screen.
# --out=FOLDER, --shots="x,y,z,tx,ty,tz,fov;..." to look for other views.
const VIEWS = [[-60, 14, 0, 20, 5, 0, 68], [56, 4, 22, 0, 6, 4, 45]] # behind the logos; opening screen
func _init(): call_deferred("run")

func run():
	var out = "res://logs/artwork"
	var views = VIEWS
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--out="): out = arg.substr(6)
		if arg.begins_with("--shots="):
			views = []
			for text in arg.substr(8).split(";"): views.append(Array(text.split_floats(",")))
	Directory.new().make_dir_recursive(out)
	OS.window_size = Vector2(1920, 1088)
	get_root().size = Vector2(1920, 1088)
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
	game.load_map_by_id("2_285")
	game.player.weapon_pivot.visible = false
	for _i in range(4): yield(self, "physics_frame")
	var camera = Camera.new()
	get_root().add_child(camera)
	camera.far = 600
	camera.current = true
	var made = 0
	for n in range(views.size()):
		var v = views[n]
		camera.fov = v[6]
		camera.translation = Vector3(v[0], v[1], v[2])
		camera.look_at(Vector3(v[3], v[4], v[5]), Vector3.UP)
		for _i in range(20): yield(self, "idle_frame")
		yield(VisualServer, "frame_post_draw")
		var picture = get_root().get_texture().get_data()
		picture.flip_y()
		picture.convert(Image.FORMAT_RGB8)
		if picture.save_png("%s/bridge_%02d.png" % [out, n]) == OK: made += 1
	print("ARTWORK_SHOTS ", made, " of ", views.size())
	quit(0 if made == views.size() else 1)
