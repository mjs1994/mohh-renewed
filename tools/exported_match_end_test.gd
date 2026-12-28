extends SceneTree
var failures=[]
func _init(): call_deferred("run")
func check(ok,message):
	if not ok: failures.append(message)
func run():
	var game=load("res://scenes/main.tscn").instance()
	get_root().add_child(game)
	game.main_menu.close_menu()
	game.options_menu.close_menu()
	game.game_mode_manager.set_process(false)
	game.player.automated=true
	game.player.set_physics_process(false)
	var net=game.network_session
	check(net.start_host(24769),"LAN host starts")
	if not net.active:
		print("EXPORTED_MATCH_END ",JSON.print({"failures":failures,"error":net.status}))
		quit(1)
		return
	for cycle in range(3):
		game.lobby_menu.visible=false
		net.match_running=true
		game.game_mode_manager.set_mode("dm")
		var mode=game.game_mode_manager.current_mode
		mode.state=mode.MatchState.ACTIVE
		game.player.menu_open=false
		mode.on_time_expired()
		var results=game.game_mode_manager.results
		check(results.active and is_instance_valid(results.camera),"Match end creates results camera")
		yield(create_timer(0.1),"timeout")
		results._process(results.CAMERA_HOLD)
		yield(VisualServer,"frame_post_draw")
		check(results.active and results.visible,"Results scoreboard renders before continuing")
		if cycle==0:
			var image=get_root().get_texture().get_data()
			image.flip_y()
			image.save_png(OS.get_user_data_dir().plus_file("match_end_results.png"))
		results._process(results.SCOREBOARD_TIME+0.1)
		check(not results.active and game.lobby_menu.visible and net.active,"Results return to connected lobby")
		game.player.menu_open=false
		game.game_mode_manager.communication.cooldown=0
		check(game.game_mode_manager.communication.open_wheel(),"Communication wheel opens without a developer camera")
		game.game_mode_manager.communication.close_wheel(false)
		yield(self,"idle_frame")
	# Results Quit must also safely leave Steam/LAN and return to the main menu.
	net.match_running=true
	game.game_mode_manager.set_mode("dm")
	game.game_mode_manager.current_mode.on_time_expired()
	game.game_mode_manager.results.finish(true)
	check(game.main_menu.visible and not net.active,"Results Quit returns to main menu")
	game.queue_free()
	yield(self,"idle_frame")
	print("EXPORTED_MATCH_END ",JSON.print({"failures":failures}))
	quit(0 if failures.empty() else 1)
