extends Control

var game
var selection = 0
var buttons = []

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	var shade = ColorRect.new()
	shade.color = Color(0.025, 0.035, 0.025, 0.92)
	shade.rect_size = Vector2(960, 544)
	add_child(shade)
	var title = Label.new()
	title.text = "PAUSED (DEV MENU / F1)"
	title.rect_position = Vector2(360, 16)
	title.rect_scale = Vector2(2, 2)
	add_child(title)
	for i in range(19):
		var button = Button.new()
		button.rect_position = Vector2(280, 24 + i * 24)
		button.rect_size = Vector2(400, 21)
		button.connect("pressed", self, "activate", [i, 0])
		add_child(button)
		buttons.append(button)
	var address = LineEdit.new()
	address.name = "JoinAddress"
	address.text = "127.0.0.1"
	address.rect_position = Vector2(690, 336)
	address.rect_size = Vector2(150, 24)
	address.placeholder_text = "Host IP"
	add_child(address)
	var help = Label.new()
	var is_switch = OS.get_name() == "Switch"
	help.text = "D-PAD / ARROWS: SELECT / CYCLE     " + ("A: APPLY     B: RESUME" if is_switch else "CROSS / ENTER: APPLY     F1 / START / ESC: RESUME")
	help.rect_position = Vector2(150, 484)
	add_child(help)
	var version = Label.new()
	version.text = "2026-10-30 / ROSTER + CONTROLS     " + OS.get_name()
	version.rect_position = Vector2(300, 510)
	add_child(version)
	visible = false

func refresh():
	if not is_instance_valid(game):
		return
	var p = game.player if is_instance_valid(game.player) else null
	var labels = [
		"Resume Game",
		"Player Options",
		"Map: " + (game.recovered_map.metadata.get("label", "Holland Bridge") if (game.map_active and is_instance_valid(game.recovered_map) and "metadata" in game.recovered_map) else "Holland Bridge"),
		"Return to Spawn",
		"Collision View: On" if (is_instance_valid(game.recovered_map) and game.recovered_map.collision_view) else "Collision View: Off",
		"Diagnostics: On" if (is_instance_valid(game.hud) and is_instance_valid(game.hud.status_label) and game.hud.status_label.visible) else "Diagnostics: Off",
		"Invert Look: On" if (is_instance_valid(p) and p.invert_y) else "Invert Look: Off",
		"Look Sensitivity: " + (p.SENSITIVITY_LABELS[p.sensitivity_index] if is_instance_valid(p) else "Medium"),
		"Aimed Sensitivity: " + (("%.2fx" % p.get_aim_sensitivity_setting()) if (is_instance_valid(p) and "AIM_SENSITIVITY_LABELS" in p) else "Medium"),
		"Scoped Sensitivity: " + (p.SCOPED_SENSITIVITY_LABELS[p.scoped_sensitivity_index] if (is_instance_valid(p) and "SCOPED_SENSITIVITY_LABELS" in p) else "Medium"),
		"Aim Mode: " + ("Toggle" if (is_instance_valid(p) and p.aim_toggle) else "Hold"),
		"Field of View: " + (p.FOV_LABELS[p.fov_index] if is_instance_valid(p) else "Standard"),
		"Host Holland Bridge LAN",
		"Join Holland Bridge LAN",
		"Network: " + (game.network_session.status if is_instance_valid(game.network_session) else "Offline"),
		"Team: " + (game.network_session.get_local_team() if is_instance_valid(game.network_session) else "DM"),
		"Mode: " + (game.game_mode_manager.current_mode.mode_name if is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.current_mode) else "Deathmatch") + (" [Match Locked]" if is_instance_valid(game.network_session) and game.network_session.active else ""),
		"Bots: " + ("31 (16v16)" if is_instance_valid(game.bot_manager) and game.bot_manager.bot_count == 31 else (str(game.bot_manager.bot_count) + " Bots" if is_instance_valid(game.bot_manager) and game.bot_manager.bot_count > 0 else "Off")) + (" [Match Locked]" if is_instance_valid(game.network_session) and game.network_session.active else ""),
		"Quit to Main Menu"
	]
	for i in range(buttons.size()):
		buttons[i].text = labels[i]
	if selection >= 0 and selection < buttons.size():
		buttons[selection].grab_focus()

func open_menu():
	if not preload("res://scripts/developer_tools.gd").enabled(): return false
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = true
	if is_instance_valid(game) and is_instance_valid(game.hud) and game.hud.get_child_count() > 0:
		game.hud.get_child(0).visible = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	visible = true
	selection = 0
	refresh()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("click")

func close_menu():
	visible = false
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = false
	if is_instance_valid(game) and is_instance_valid(game.hud) and game.hud.get_child_count() > 0:
		game.hud.get_child(0).visible = true
	preload("res://scripts/mouse_helper.gd").capture_mouse()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("back")

func _get_btn_confirm():
	return JOY_BUTTON_1 if OS.get_name() == "Switch" else JOY_BUTTON_0

func _get_btn_cancel():
	return JOY_BUTTON_0 if OS.get_name() == "Switch" else JOY_BUTTON_1

func activate(index, direction = 0):
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("select" if direction != 0 else "confirm")
	match index:
		0:
			close_menu()
		1:
			visible = false
			if is_instance_valid(game.options_menu):
				game.options_menu.open_menu()
		2:
			refresh()
		3:
			if is_instance_valid(game.player):
				game.player.reset_to_spawn()
			close_menu()
		4:
			if is_instance_valid(game.recovered_map):
				game.recovered_map.toggle_collision_view()
			refresh()
		5:
			if is_instance_valid(game.hud) and is_instance_valid(game.hud.status_label):
				game.hud.status_label.visible = not game.hud.status_label.visible
			refresh()
		6:
			if is_instance_valid(game.player):
				game.player.invert_y = not game.player.invert_y
				game.player.save_settings()
			refresh()
		7:
			if is_instance_valid(game.player):
				var dir = direction if direction != 0 else 1
				game.player.sensitivity_index = posmod(game.player.sensitivity_index + dir, game.player.SENSITIVITY_VALUES.size())
				game.player.save_settings()
			refresh()
		8:
			if is_instance_valid(game.player):
				var dir = direction if direction != 0 else 1
				game.player.aim_sensitivity_index = posmod(game.player.aim_sensitivity_index + dir, game.player.AIM_SENSITIVITY_VALUES.size())
				game.player.save_settings()
			refresh()
		9:
			if is_instance_valid(game.player):
				var dir = direction if direction != 0 else 1
				game.player.scoped_sensitivity_index = posmod(game.player.scoped_sensitivity_index + dir, game.player.SCOPED_SENSITIVITY_VALUES.size())
				game.player.save_settings()
			refresh()
		10:
			if is_instance_valid(game.player):
				game.player.aim_toggle = not game.player.aim_toggle
				game.player.save_settings()
			refresh()
		11:
			if is_instance_valid(game.player):
				var dir = direction if direction != 0 else 1
				game.player.fov_index = posmod(game.player.fov_index + dir, game.player.FOV_VALUES.size())
				game.player.apply_fov()
				game.player.save_settings()
			refresh()
		12:
			if not game.map_active or game.recovered_map.map_id != "2_285":
				game.load_map_by_id("2_285")
			game.set_map_active(true)
			game.network_session.start_host()
			if game.network_session.active:
				if is_instance_valid(game.practice_bot):
					game.practice_bot.visible = false
					game.practice_bot.collision_layer = 0
				close_menu()
			else:
				refresh()
		13:
			if not game.map_active or game.recovered_map.map_id != "2_285":
				game.load_map_by_id("2_285")
			game.set_map_active(true)
			var addr_node = get_node_or_null("JoinAddress")
			var target_ip = addr_node.text if is_instance_valid(addr_node) else "127.0.0.1"
			game.network_session.join_host(target_ip)
			if game.network_session.active:
				if is_instance_valid(game.practice_bot):
					game.practice_bot.visible = false
					game.practice_bot.collision_layer = 0
				close_menu()
			else:
				refresh()
		14:
			if is_instance_valid(game.network_session):
				game.network_session.leave_session()
			refresh()
		15:
			if is_instance_valid(game.network_session):
				game.network_session.cycle_local_team(direction if direction != 0 else 1)
			refresh()
		16:
			if is_instance_valid(game.network_session) and game.network_session.active:
				return
			var dir = direction if direction != 0 else 1
			if is_instance_valid(game.game_mode_manager):
				game.game_mode_manager.cycle_mode(dir)
			refresh()
		17:
			if is_instance_valid(game.network_session) and game.network_session.active:
				return
			var counts = preload("res://scripts/performance_options.gd").bot_choices([0, 2, 4, 7, 8, 16, 24, 31] if preload("res://scripts/performance_options.gd").max_bots() < 31 else [0, 2, 4, 8, 16, 24, 31])
			var cur_c = game.bot_manager.bot_count if is_instance_valid(game.bot_manager) else 0
			var c_idx = counts.find(cur_c)
			if c_idx == -1: c_idx = 0
			var next_idx = posmod(c_idx + (direction if direction != 0 else 1), counts.size())
			if is_instance_valid(game.bot_manager):
				game.bot_manager.set_bot_count(counts[next_idx])
			refresh()
		18:
			close_menu()
			if is_instance_valid(game.network_session) and game.network_session.active:
				game.network_session.leave_session()
			if is_instance_valid(game.bot_manager):
				game.bot_manager.clear_bots()
			if is_instance_valid(game.options_menu):
				game.options_menu.started = false
			if is_instance_valid(game.main_menu):
				game.main_menu.open_menu()

func _input(event):
	if not visible:
		return
	var addr = get_node_or_null("JoinAddress")
	if is_instance_valid(addr) and addr.has_focus():
		if event is InputEventKey and event.pressed and event.scancode == KEY_ESCAPE:
			addr.release_focus()
			get_tree().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and (event.scancode == KEY_F1 or event.scancode == KEY_ESCAPE):
		close_menu()
		get_tree().set_input_as_handled()
		return
	var direction = 0
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0:
		selection = int(clamp(selection+wheel,0,buttons.size()-1))
		refresh()
		get_tree().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.scancode == KEY_UP:
			direction = -1
		elif event.scancode == KEY_DOWN:
			direction = 1
		elif event.scancode == KEY_LEFT and selection in [2, 6, 7, 8, 9, 10, 11, 15, 16, 17]:
			activate(selection, -1)
		elif event.scancode == KEY_RIGHT and selection in [2, 6, 7, 8, 9, 10, 11, 15, 16, 17]:
			activate(selection, 1)
		elif event.scancode in [KEY_ENTER, KEY_KP_ENTER]:
			activate(selection, 0)
	elif event is InputEventJoypadButton and event.pressed:
		if event.button_index == 12: # D-pad Up
			direction = -1
		elif event.button_index == 13: # D-pad Down
			direction = 1
		elif event.button_index == 14 and selection in [2, 6, 7, 8, 9, 10, 11, 15, 16, 17]: # D-pad Left
			activate(selection, -1)
		elif event.button_index == 15 and selection in [2, 6, 7, 8, 9, 10, 11, 15, 16, 17]: # D-pad Right
			activate(selection, 1)
		elif event.button_index == _get_btn_confirm():
			activate(selection, 0)
		elif event.button_index == _get_btn_cancel() or event.button_index == JOY_BUTTON_3:
			close_menu()
	if direction != 0:
		selection = posmod(selection + direction, buttons.size())
		refresh()
		if is_instance_valid(game) and is_instance_valid(game.audio_manager):
			game.audio_manager.play_ui("navigate")
	if not event is InputEventMouseMotion and not event is InputEventMouseButton:
		get_tree().set_input_as_handled()
