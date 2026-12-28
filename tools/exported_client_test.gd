extends SceneTree

var failures = []
func _init(): call_deferred("run")
func check(ok, message):
	if not ok: failures.append(message)

func run():
	var developer = load("res://scripts/developer_tools.gd").enabled()
	var exported = OS.get_cmdline_args().has("--expect-packaged")
	check(not developer if exported else developer, "Developer tools match source/editor versus packaged runtime")
	var game = load("res://scenes/main.tscn").instance()
	get_root().add_child(game)
	if exported:
		check(25 in load("res://scripts/settings_platform.gd").ids(), "Aimed FOV is exposed in desktop options")
		game.player.set_aimed_fov(48)
		game.main_menu.settings_selection=25
		game.main_menu._cycle_setting(1)
		check(game.player.current_ads_fov==45,"Public aimed FOV applies in release builds")
		game.player.load_settings()
		check(game.player.current_ads_fov==45,"Public aimed FOV persists in release builds")
		check(not is_instance_valid(game.dev_menu), "No developer menu is instantiated")
		check(not is_instance_valid(game.aim_debug), "No aim editor is instantiated")
		check(not is_instance_valid(game.freecam), "No noclip camera is instantiated")
		for action in ["collision_view", "dev_freecam", "third_person", "next_animation", "previous_animation"]:
			check(not InputMap.has_action(action), "No debug input binding: " + action)
		game.map_active = true
		for key in [KEY_F1, KEY_F4, KEY_F6, KEY_F7, KEY_F9, KEY_SEMICOLON, KEY_B, KEY_PAGEUP, KEY_PAGEDOWN]:
			var event = InputEventKey.new()
			event.scancode = key
			event.pressed = true
			game._input(event)
			game._unhandled_input(event)
		game.map_active = false
		game.pause_menu.activate(4)
		check(not game.recovered_map.collision_view, "F4 cannot hide scenery")
		check(not game.hit_debug_enabled, "Hit debug remains disabled")
		game.performance_options.toggle_diagnostics()
		check(not game.hud.status_label.visible, "Diagnostics cannot be opened")
		check(not 13 in load("res://scripts/settings_platform.gd").ids() and not 34 in load("res://scripts/settings_platform.gd").ids(), "Developer options are hidden in releases")
		check(26 in load("res://scripts/settings_platform.gd").ids(), "Controller Aim Assist is exposed in release options")
		var assist_before=game.player.aim_assist_enabled
		game.main_menu.settings_selection=26
		game.main_menu._cycle_setting(1)
		check(game.player.aim_assist_enabled!=assist_before,"Public Aim Assist option changes in release")
		game.player.load_settings()
		check(game.player.aim_assist_enabled!=assist_before,"Public Aim Assist choice persists in release")
		game.main_menu._cycle_setting(1)
		game.main_menu.settings_open=true
		game.main_menu.update()
		yield(self,"idle_frame")
		yield(VisualServer,"frame_post_draw")
		var options_image=get_root().get_texture().get_data()
		options_image.flip_y()
		options_image.save_png(OS.get_user_data_dir().plus_file("exported_controller_options.png"))
		game.main_menu.settings_open=false
		for tool_name in ["aim_debug", "dev_menu"]:
			var panel = load("res://scripts/"+tool_name+".gd").new()
			panel.game = game
			panel.visible = false
			panel.call("open_panel" if tool_name == "aim_debug" else "open_menu")
			check(not panel.visible, "Direct developer entry is blocked: " + tool_name)
			panel.free()
	game.queue_free()
	yield(self, "idle_frame")
	print("EXPORTED_CLIENT_TEST ", JSON.print({"failures":failures,"packaged":exported,"debug_runtime":OS.is_debug_build(),"editor_runtime":OS.has_feature("editor")}))
	quit(0 if failures.empty() else 1)
