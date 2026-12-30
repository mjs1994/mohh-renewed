extends Control

const TexturePolicy = preload("res://scripts/texture_policy.gd")

const TABS = [
	"PLAYER OPTIONS",
	"RESUME",
	"OPTIONS",
	"QUIT"
]

const SETTINGS_ITEMS = [
	"Invert Look",
	"Look Sensitivity",
	"Aimed Sensitivity",
	"Scoped Sensitivity",
	"Aim Mode",
	"Field of View",
	"",
	"",
	"FPS Counter",
	"Rain Density",
	"Rain Clipping",
	"View Distance",
	"",
	"Profiler",
	"",
	"Physics Rate",
	"Map Visibility",
	"Move Deadzone",
	"Look Deadzone",
	"Distant AI",
	"",
	"Fullscreen"
]

var game
var paused_modes = []

func _pause_offline_world():
	if multiplayer.has_network_peer() or not paused_modes.empty():
		return
	paused_modes.append([game, game.pause_mode])
	game.pause_mode = Node.PAUSE_MODE_PROCESS
	for child in game.get_children():
		paused_modes.append([child, child.pause_mode])
		child.pause_mode = Node.PAUSE_MODE_PROCESS if child is Control or child is CanvasLayer else Node.PAUSE_MODE_STOP
	get_tree().paused = true

func _resume_world():
	if paused_modes.empty():
		return
	get_tree().paused = false
	for entry in paused_modes:
		if is_instance_valid(entry[0]):
			entry[0].pause_mode = entry[1]
	paused_modes.clear()
var selection = 0
var current_tab = 1 # Default to RESUME (Scoreboard)
var submenu_open = false

func _return_to_scoreboard():
	submenu_open = false
	quit_confirming = false
	game.player.update_weapon_guard()
	editing_option = false
	editing_player_option = false
	update()

func _activate_selected_tab():
	if current_tab == 1:
		close_menu()
		return
	submenu_open = true
	if current_tab == 0:
		player_options_selection = -1
		_load_player_choice()
	elif current_tab == 2:
		settings_selection = -1
		preload("res://scripts/settings_platform.gd").opened()
	else:
		quit_confirming = true
		quit_selection = 1
	game.player.update_weapon_guard()
	update()
var buttons = []

var scores = []
var local_peer_id = 1
var map_name = "Holland Bridge Rain"
var mode_name = "Deathmatch"

# Options Tab State
var settings_selection = 0
var editing_option = false

# Player Options Tab State
var player_options_selection = 0
var editing_player_option = false
var selected_uniform = 0
var selected_weapon = 0
var pause_uniforms = []
var pause_weapons = []
var portrait_texture = null
var weapon_texture = null

# Quit Tab State
var quit_selection = 1 # Default to 1 (NO) for safety
var quit_confirming = false

var font
var dm_font
var title_font
var body_font
var icon_font
var status_refresh = 0.0

func _process(delta):
	if visible:
		if picture_wait > 0.0:
			picture_wait -= delta
			if picture_wait <= 0.0:
				_update_preview_textures()
				update()
		if tab_motion < 1.0:
			tab_motion = min(1.0, tab_motion + delta / 0.28)
			update()
		status_refresh -= delta
		if status_refresh <= 0.0:
			status_refresh = 0.1
			update()

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_STOP

	font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/mainhud.fnt")
	dm_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_menu_16.fnt")
	TexturePolicy.nearest(dm_font)
	title_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_18.fnt")
	body_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_14.fnt")
	if not body_font:
		body_font = font
	icon_font = load("res://assets/ui/original/auxgraph.fnt")

	if font:
		TexturePolicy.nearest(font)
	if title_font:
		TexturePolicy.nearest(title_font)
	if body_font:
		TexturePolicy.nearest(body_font)
	if icon_font:
		TexturePolicy.nearest(icon_font)

	# 20 legacy buttons preserved for automated smoke test compatibility
	for i in range(20):
		var btn = Button.new()
		btn.visible = false
		add_child(btn)
		buttons.append(btn)

	var address = LineEdit.new()
	address.name = "JoinAddress"
	address.text = "127.0.0.1"
	address.visible = false
	add_child(address)

	visible = false

func _get_btn_confirm():
	return JOY_BUTTON_1 if OS.get_name() == "Switch" else JOY_BUTTON_0

func _get_btn_cancel():
	return JOY_BUTTON_0 if OS.get_name() == "Switch" else JOY_BUTTON_1

func open_menu():
	_pause_offline_world()
	if is_instance_valid(game) and is_instance_valid(game.options_menu):
		game.options_menu.visible = false
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = true
		game.player.weapon_pivot.visible = not game.player.third_person and not game.player.is_dead and not game.player.is_scoped_aiming()
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.get_child(0).visible = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	visible = true
	current_tab = 1 # Start on RESUME tab (Scoreboard)
	submenu_open = false
	selection = 0
	editing_option = false
	editing_player_option = false
	settings_selection = 0
	player_options_selection = 0
	quit_selection = 1
	quit_confirming = false
	refresh()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("click")

func close_menu():
	_resume_world()
	visible = false
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = false
		game.player.weapon_pivot.visible = not game.player.third_person and not game.player.is_dead
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.get_child(0).visible = true
	preload("res://scripts/mouse_helper.gd").capture_mouse()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("back")

func refresh():
	if not is_instance_valid(game):
		return
	var net = game.network_session
	var has_net = is_instance_valid(net)
	local_peer_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	if has_net:
		net.ensure_score(local_peer_id)

	if has_net and net.scores.size() > 0:
		scores = []
		for pid in net.scores.keys():
			if int(pid) == 0 or not net.scores[pid].get("connected", true):
				continue
			var item = net.scores[pid].duplicate(true)
			item["peer_id"] = int(pid)
			scores.append(item)
	else:
		scores = []
		var p_name = net.get_callsign() if has_net else "Player"
		var my_score = {
			"peer_id": local_peer_id,
			"name": p_name,
			"kills": 0,
			"deaths": 0,
			"score": 0,
			"team": net.get_local_team() if has_net else "Allies",
			"connected": true
		}
		scores.append(my_score)

	if is_instance_valid(game.recovered_map) and "metadata" in game.recovered_map and game.recovered_map.metadata != null:
		map_name = game.recovered_map.metadata.get("label", "Holland Bridge")
	elif game.has_method("get_map_label") and game.get("available_maps") and game.get("current_map_idx") != null:
		map_name = game.get_map_label(game.available_maps[game.current_map_idx])
	else:
		map_name = "Holland Bridge"

	if is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.current_mode):
		mode_name = game.game_mode_manager.current_mode.mode_name
	else:
		mode_name = "Deathmatch"

	# Initialize Player Options data from game.player
	_load_player_choice()

	# Synchronize legacy buttons for test compatibility
	var p = game.player
	var labels = [
		"Resume Game",
		"Player Options",
		"Map: " + map_name,
		"Return to Spawn",
		"Collision View: On" if (is_instance_valid(game.recovered_map) and game.recovered_map.collision_view) else "Collision View: Off",
		"",
		"Invert Look: On" if (is_instance_valid(p) and p.invert_y) else "Invert Look: Off",
		"Look Sensitivity: " + (p.SENSITIVITY_LABELS[p.sensitivity_index] if is_instance_valid(p) else "Medium"),
		"Aimed Sensitivity: " + (("%.2fx" % p.get_aim_sensitivity_setting()) if (is_instance_valid(p) and "AIM_SENSITIVITY_LABELS" in p) else "Medium"),
		"Scoped Sensitivity: " + (p.SCOPED_SENSITIVITY_LABELS[p.scoped_sensitivity_index] if (is_instance_valid(p) and "SCOPED_SENSITIVITY_LABELS" in p) else "Medium"),
		"Aim Mode: " + ("Toggle" if (is_instance_valid(p) and p.aim_toggle) else "Hold"),
		"Field of View: " + (p.FOV_LABELS[p.fov_index] if is_instance_valid(p) else "Standard"),
		"Host Holland Bridge LAN",
		"Join Holland Bridge LAN",
		"Network: " + (net.status if has_net else "Offline"),
		"Team: " + (net.get_local_team() if has_net else "DM"),
		"Mode: " + mode_name + (" [Match Locked]" if (has_net and net.active) else ""),
		"Players: " + str(game.bot_manager.bot_count + 1 if is_instance_valid(game.bot_manager) else 1) + (" [Match Locked]" if (has_net and net.active) else ""),
		"Quit to Main Menu",
		""
	]
	for i in range(buttons.size()):
		if i < labels.size():
			buttons[i].text = labels[i]

	update()

var picture_wait = 0.0 # the pictures are loaded once the choice rests

func _update_preview_textures():
	picture_wait = 0.0
	if pause_uniforms.size() > selected_uniform:
		var port_path = "res://assets/ui/renders/uniforms/%s.png" % pause_uniforms[selected_uniform].id
		if not ResourceLoader.exists(port_path):
			port_path = pause_uniforms[selected_uniform].get("portrait", "res://assets/ui/original/ufrm0.png")
		if ResourceLoader.exists(port_path):
			portrait_texture = load(port_path)
		else:
			portrait_texture = null
	else:
		portrait_texture = null

	if pause_weapons.size() > selected_weapon:
		var wid = pause_weapons[selected_weapon].id
		var r_path = "res://assets/ui/renders/weapons/" + wid + ".png"
		if ResourceLoader.exists(r_path):
			weapon_texture = load(r_path)
		elif pause_weapons[selected_weapon].has("icon") and ResourceLoader.exists(pause_weapons[selected_weapon].icon):
			weapon_texture = load(pause_weapons[selected_weapon].icon)
		else:
			weapon_texture = null
	else:
		weapon_texture = null

func _cycle_player_option(dir):
	if player_options_selection == 0:
		if pause_uniforms.size() > 0:
			selected_uniform = game.player.next_uniform(selected_uniform, dir, game.player.required_team())
			picture_wait = 0.25
			_play_ui("select")
	elif player_options_selection == 1:
		if pause_weapons.size() > 0:
			selected_weapon = _next_valid_weapon(selected_weapon, dir)
			picture_wait = 0.25
			_play_ui("select")
	update()

# Done: only now is anything stored or loaded. Back leaves everything as it was.
func _confirm_player_options():
	if is_instance_valid(game.player):
		if game.player.is_dead or game.player.health <= 0:
			game.player.apply_loadout(selected_uniform, selected_weapon)
		else: # takes effect with the next life
			if selected_uniform != game.player.uniform_index or game.player.pending_uniform_index >= 0: game.player.pending_uniform_index = selected_uniform
			if selected_weapon != game.player.selected_spawn_weapon(): game.player.pending_weapon_index = selected_weapon
	_save_player_options()
	_return_to_scoreboard()

func _load_player_choice():
	if not is_instance_valid(game.player): return
	pause_uniforms = game.player.uniforms
	pause_weapons = game.weapons
	selected_uniform = game.player.pending_uniform_index if game.player.pending_uniform_index >= 0 else game.player.uniform_index
	selected_uniform = game.player.uniform_for_team(selected_uniform, game.player.required_team())
	selected_weapon = game.player.selected_spawn_weapon()
	if not preload("res://scripts/model_tools.gd").is_player_option_weapon(pause_weapons[selected_weapon]):
		selected_weapon = _next_valid_weapon(selected_weapon, 1)
	_update_preview_textures()

func _next_valid_weapon(current_idx: int, dir: int) -> int:
	var total = pause_weapons.size()
	if total == 0:
		return 0
	var next_idx = posmod(current_idx + dir, total)
	for _i in range(total):
		var w = pause_weapons[next_idx]
		if preload("res://scripts/model_tools.gd").is_player_option_weapon(w):
			return next_idx
		next_idx = posmod(next_idx + dir, total)
	return current_idx

func _save_player_options():
	var config = ConfigFile.new()
	config.load(game.saved("settings.cfg"))
	if pause_uniforms.size() > selected_uniform:
		var worn = str(pause_uniforms[selected_uniform].get("id", ""))
		config.set_value("player", "uniform", worn)
		config.set_value("player", "uniform_" + game.player.uniform_team(worn), worn)
	if pause_weapons.size() > selected_weapon:
		config.set_value("player", "weapon", pause_weapons[selected_weapon].get("id", ""))
	config.save(game.saved("settings.cfg"))

func activate(index, direction = 0):
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("select" if direction != 0 else "confirm")
	match index:
		0:
			close_menu()
		1:
			if _mission() != null: return
			current_tab = 0 # PLAYER OPTIONS
			submenu_open = true
			refresh()
		2:
			refresh()
		3:
			if is_instance_valid(game.player):
				game.player.reset_to_spawn()
			close_menu()
		4:
			if preload("res://scripts/developer_tools.gd").enabled() and is_instance_valid(game.recovered_map):
				game.recovered_map.toggle_collision_view()
			refresh()
		5:
			pass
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
			game.network_session.join_host(get_node("JoinAddress").text)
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
			var counts = preload("res://scripts/performance_options.gd").bot_choices([0, 1, 3, 7, 15, 23, 31])
			var cur_c = game.bot_manager.bot_count if is_instance_valid(game.bot_manager) else 0
			var c_idx = counts.find(cur_c)
			var next_idx = posmod(c_idx + (direction if direction != 0 else 1), counts.size())
			if c_idx == -1:
				if direction >= 0:
					next_idx = 0
					for i in range(counts.size()):
						if counts[i] > cur_c:
							next_idx = i
							break
				else:
					next_idx = counts.size() - 1
					for i in range(counts.size() - 1, -1, -1):
						if counts[i] < cur_c:
							next_idx = i
							break
			if is_instance_valid(game.bot_manager):
				game.bot_manager.set_bot_count(counts[next_idx])
			refresh()
		18:
			_perform_quit()

func _perform_quit():
	var net = game.network_session
	if net.active and multiplayer.is_network_server():
		if net.transfer.busy() or net.transfer.begin(): return
	game.return_to_main_menu()

func _cycle_setting(dir):
	if preload("res://scripts/settings_platform.gd").cycle_aimed_fov(game,settings_selection,dir):
		_play_ui("select")
		refresh()
		return
	if preload("res://scripts/settings_platform.gd").cycle_controller(game,settings_selection,dir):
		update()
		return
	if settings_selection >= 8:
		game.performance_options.cycle_option(settings_selection, dir)
		_play_ui("select")
		refresh()
		return
	var p = game.player if is_instance_valid(game) else null
	match settings_selection:
		0:
			if is_instance_valid(p):
				p.invert_y = not p.invert_y
				p.save_settings()
		1:
			if is_instance_valid(p):
				p.sensitivity_index = posmod(p.sensitivity_index + dir, p.SENSITIVITY_VALUES.size())
				p.save_settings()
		2:
			if is_instance_valid(p) and "AIM_SENSITIVITY_VALUES" in p:
				p.aim_sensitivity_index = posmod(p.aim_sensitivity_index + dir, p.AIM_SENSITIVITY_VALUES.size())
				p.save_settings()
		3:
			if is_instance_valid(p) and "SCOPED_SENSITIVITY_VALUES" in p:
				p.scoped_sensitivity_index = posmod(p.scoped_sensitivity_index + dir, p.SCOPED_SENSITIVITY_VALUES.size())
				p.save_settings()
		4:
			if is_instance_valid(p):
				p.aim_toggle = not p.aim_toggle
				p.save_settings()
		5:
			if is_instance_valid(p):
				p.fov_index = posmod(p.fov_index + dir, p.FOV_VALUES.size())
				p.apply_fov()
				p.save_settings()

	_play_ui("select")
	refresh()

func _play_ui(cue):
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui(cue)

func _input(event):
	event = preload("res://scripts/display_layout.gd").local_mouse_event(self,event)
	if not visible:
		return

	if event.is_action_pressed("pause"):
		if submenu_open:
			_return_to_scoreboard()
		else:
			close_menu()
		get_tree().set_input_as_handled()
		return

	if event is InputEventMouseMotion:
		_hover(event)
		return
	if preload("res://scripts/menu_prompts.gd").clicked(event):
		var button = preload("res://scripts/menu_prompts.gd").button_at(_buttons(), event.position, self)
		var spot = pen.at(event.position) if _slots() and not submenu_open else null
		if spot != null and spot[1] in ["accept", "cancel"]:
			if spot[1] == "cancel": close_menu()
			else: _activate_selected_tab()
			get_tree().set_input_as_handled()
			return
		if button != "" and (submenu_open or not _slots()):
			_press_button(button)
			get_tree().set_input_as_handled()
			return

	if not submenu_open:
		_handle_scoreboard_input(event)
		return

	# Handle TAB 0: PLAYER OPTIONS
	if current_tab == 0:
		_handle_player_options_input(event)
		return

	# Handle TAB 2: OPTIONS (Settings)
	if current_tab == 2:
		_handle_options_input(event)
		return

	# Handle TAB 3: QUIT Confirmation
	if current_tab == 3:
		_handle_quit_input(event)
		return

	# Handle TAB 1: RESUME (Scoreboard)
	_handle_scoreboard_input(event)

func _buttons():
	if not submenu_open or current_tab == 1: return ["BACK"]
	return [["RANDOMIZE", "BACK"], [], ["RESET DEFAULTS", "BACK"], []][current_tab]

func _press_button(button):
	if button == "RANDOMIZE":
		player_options_selection = -1
		_randomize_player()
	elif button == "RESET DEFAULTS":
		preload("res://scripts/settings_platform.gd").reset_defaults(game)
		editing_option = false
		_play_ui("select")
	elif submenu_open:
		_return_to_scoreboard()
		_play_ui("back")
	else: close_menu()
	update()

# In a campaign mission this menu is the original's page with the objectives, in the look of the mission's own game.
const CampaignPages = {"h1": preload("res://scripts/campaign_pages_h1.gd"), "h2": preload("res://scripts/campaign_pages_h2.gd")}
var pen = preload("res://scripts/menu_pen.gd").new()

func _mission():
	if not is_instance_valid(game) or not is_instance_valid(game.game_mode_manager) or game.game_mode_manager.current_mode_id != "campaign": return null
	var mode = game.game_mode_manager.current_mode
	return null if mode == null or mode.mission.empty() else mode

# Heroes 2's bar and cards: in its missions, and in multiplayer on its maps.
func _h2_look():
	if _mission() != null: return _mission().h2
	return is_instance_valid(game) and is_instance_valid(game.performance_options) and game.performance_options.match_style() == 1
func _slots(): return _mission() != null or _h2_look() # the bar shows the neighbours of the chosen entry, not all of them

func _draw_mission(mode):
	var which = str(mode.mission.game)
	pen.begin(self, which)
	if which == "h1": pen.cover(Color(0.055, 0.04, 0.03, 0.72))
	else:
		pen.cover(Color(0.13, 0.12, 0.07, 0.74))
		for x in range(-1, 3): for y in range(2): pen.draw("scratches", x * 256, y * 256, Color(1, 1, 1, 0.35))
	CampaignPages[which].pause(self, pen, mode)
	if which == "h1" or preload("res://scripts/menu_prompts.gd").mouse_ui(self) or preload("res://scripts/menu_prompts.gd").touch_prompts():
		if not submenu_open: pen.prompts([["SELECT", "accept"], ["BACK", "cancel"]], 0.0 if which == "h1" else 265.0)
	pen.finish()

func _draw_bar_h2():
	var hot = pen.hot
	pen.begin(self, "h2")
	pen.hot = hot
	for slot in range(3):
		var label = TABS[_tab(slot - 1)]
		var middle = [120.0, 242.0, 371.0][slot]
		if slot == 1:
			var wide = max(0.62, (pen.wide("stencil_16", label) + 24.0) / 172.0)
			pen.draw("brush", middle - 86.0 * wide, 231, Color.white, wide, 1.0)
			pen.words("stencil_16", label, middle, 241, pen.RED, 0.0, 2)
		else: pen.words("stencil_12", label, middle, 243, Color.white, 0.0, 2)
	pen.draw("arrow", 30, 240)
	pen.draw("arrow", 430, 240, Color.white, -1.0)
	pen.finish()

func _hover(event):
	if preload("res://scripts/menu_prompts.gd").mouse_ui(self):
		var point = event.position
		if not submenu_open:
			var tab = preload("res://scripts/menu_prompts.gd").tab_at(point, 476, TABS.size()) if not _slots() else -1
			if tab >= 0 and tab != current_tab:
				current_tab = tab
				_play_ui("navigate")
		elif current_tab == 0 and Rect2(44, 184, 552, 108).has_point(point): player_options_selection = int((point.y - 184) / 36) - 1
		elif current_tab == 2: preload("res://scripts/settings_platform.gd").pointer(self, event)
		elif current_tab == 3 and _h2_look():
			var spot = pen.at(point)
			if spot != null and spot[1] == "row": quit_selection = spot[2]
		elif current_tab == 3 and Rect2(284, 290, 392, 72).has_point(point): quit_selection = int((point.y - 290) / 36)
	update()

func _randomize_player():
	var previous = player_options_selection
	for option in [0, 1]:
		if previous == -1 or previous == option:
			player_options_selection = option
			_cycle_player_option(randi() % 12 + 1)
	player_options_selection = previous

func _handle_player_options_input(event):
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0:
		if Rect2(44,220,552,36).has_point(event.position): player_options_selection = 0
		elif Rect2(44,256,552,36).has_point(event.position): player_options_selection = 1
		if player_options_selection >= 0: _cycle_player_option(wheel)
		get_tree().set_input_as_handled()
		return
	if (event is InputEventKey and event.pressed and event.scancode == KEY_F) or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_2):
		_randomize_player()
		update()
		get_tree().set_input_as_handled()
		return
	if event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_3:
		_return_to_scoreboard()
		editing_player_option = false
		update()
		get_tree().set_input_as_handled()
		return
	if editing_player_option:
		if event is InputEventKey and event.pressed and not event.echo:
			if preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_LEFT, KEY_A]:
				_cycle_player_option(-1)
				get_tree().set_input_as_handled()
				return
			elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_RIGHT, KEY_D]:
				_cycle_player_option(1)
				get_tree().set_input_as_handled()
				return
			elif event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_ESCAPE]:
				editing_player_option = false
				_play_ui("back")
				update()
				get_tree().set_input_as_handled()
				return
		elif event is InputEventJoypadButton and event.pressed:
			if event.button_index == JOY_DPAD_LEFT:
				_cycle_player_option(-1)
				get_tree().set_input_as_handled()
				return
			elif event.button_index == JOY_DPAD_RIGHT:
				_cycle_player_option(1)
				get_tree().set_input_as_handled()
				return
			elif event.button_index in [_get_btn_confirm(), _get_btn_cancel(), JOY_BUTTON_3]:
				editing_player_option = false
				_play_ui("back")
				update()
				get_tree().set_input_as_handled()
				return

	# Not in active option editing: Left/Right rotates cylinder, Up/Down changes selection
	if event is InputEventKey and event.pressed and not event.echo:
		if preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_UP, KEY_W]:
			player_options_selection = posmod(player_options_selection, 3) - 1
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_DOWN, KEY_S]:
			player_options_selection = posmod(player_options_selection + 2, 3) - 1
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_LEFT, KEY_A]:
			_cycle_player_option(-1)
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_RIGHT, KEY_D]:
			_cycle_player_option(1)
			get_tree().set_input_as_handled()
			return
		elif event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			if player_options_selection == -1:
				_confirm_player_options()
				update()
			else:
				_cycle_player_option(1)
			get_tree().set_input_as_handled()
			return
	elif event is InputEventJoypadButton and event.pressed:
		if event.button_index == JOY_DPAD_UP:
			player_options_selection = posmod(player_options_selection, 3) - 1
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_DOWN:
			player_options_selection = posmod(player_options_selection + 2, 3) - 1
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_LEFT:
			_cycle_player_option(-1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_RIGHT:
			_cycle_player_option(1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == _get_btn_confirm():
			if player_options_selection == -1:
				_confirm_player_options()
				update()
			else:
				_cycle_player_option(1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index in [_get_btn_cancel(), JOY_BUTTON_3]:
			_return_to_scoreboard() # Return to RESUME
			_play_ui("back")
			update()
			get_tree().set_input_as_handled()
			return
	elif event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		if _check_bottom_bar_click(event.position):
			return
		if Rect2(44, 184, 552, 36).has_point(event.position):
			_confirm_player_options()
			update()
			return
		# Check click on left options rows (Row 0: 180..218, Row 1: 218..256)
		var row0 = Rect2(44, 220, 552, 36)
		var row1 = Rect2(44, 256, 552, 36)
		if row0.has_point(event.position):
			player_options_selection = 0
			_cycle_player_option(-1 if event.position.x >= 266 and event.position.x < 420 else 1)
			get_tree().set_input_as_handled()
			return
		elif row1.has_point(event.position):
			player_options_selection = 1
			_cycle_player_option(-1 if event.position.x >= 266 and event.position.x < 420 else 1)
			get_tree().set_input_as_handled()
			return

func _handle_options_input(event):
	if event is InputEventMouse:
		editing_option = false
		if preload("res://scripts/menu_prompts.gd").clicked(event) and preload("res://scripts/settings_platform.gd").row_at(event.position, settings_selection, self) == -1:
			_return_to_scoreboard()
			update()
		else: preload("res://scripts/settings_platform.gd").pointer(self, event)
		get_tree().set_input_as_handled()
		return
	if preload("res://scripts/settings_platform.gd").reset_requested(event):
		preload("res://scripts/settings_platform.gd").reset_defaults(game)
		editing_option = false
		update()
		get_tree().set_input_as_handled()
		return
	if editing_option:
		if event is InputEventKey and event.pressed and not event.echo:
			if preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_LEFT, KEY_A]:
				_cycle_setting(-1)
				get_tree().set_input_as_handled()
				return
			elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_RIGHT, KEY_D]:
				_cycle_setting(1)
				get_tree().set_input_as_handled()
				return
			elif event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE, KEY_ESCAPE]:
				editing_option = false
				_play_ui("back")
				update()
				get_tree().set_input_as_handled()
				return
		elif event is InputEventJoypadButton and event.pressed:
			if event.button_index == JOY_DPAD_LEFT:
				_cycle_setting(-1)
				get_tree().set_input_as_handled()
				return
			elif event.button_index == JOY_DPAD_RIGHT:
				_cycle_setting(1)
				get_tree().set_input_as_handled()
				return
			elif event.button_index in [_get_btn_confirm(), _get_btn_cancel(), JOY_BUTTON_3]:
				editing_option = false
				_play_ui("back")
				update()
				get_tree().set_input_as_handled()
				return

	if event is InputEventKey and event.pressed and not event.echo:
		if preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_UP, KEY_W]:
			settings_selection = preload("res://scripts/settings_platform.gd").move(settings_selection,-1)
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_DOWN, KEY_S]:
			settings_selection = preload("res://scripts/settings_platform.gd").move(settings_selection,1)
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_LEFT, KEY_A]:
			_cycle_setting(-1)
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_RIGHT, KEY_D]:
			_cycle_setting(1)
			get_tree().set_input_as_handled()
			return
		elif event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			if settings_selection == -1:
				_return_to_scoreboard()
				update()
			elif settings_selection in [0, 4, 6, 7, 8, 10, 12, 13, 14, 15, 40, 41, 42, 43]:
				_cycle_setting(1)
			else:
				editing_option = true
				_cycle_setting(1)
			get_tree().set_input_as_handled()
			return
	elif event is InputEventJoypadButton and event.pressed:
		if event.button_index == JOY_DPAD_UP:
			settings_selection = preload("res://scripts/settings_platform.gd").move(settings_selection,-1)
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_DOWN:
			settings_selection = preload("res://scripts/settings_platform.gd").move(settings_selection,1)
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_LEFT:
			_cycle_setting(-1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_RIGHT:
			_cycle_setting(1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == _get_btn_confirm():
			if settings_selection == -1:
				_return_to_scoreboard()
				update()
			elif settings_selection in [0, 4, 6, 7, 8, 10, 12, 13, 14, 15, 40, 41, 42, 43]:
				_cycle_setting(1)
			else:
				editing_option = true
				_cycle_setting(1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index in [_get_btn_cancel(), JOY_BUTTON_3]:
			_return_to_scoreboard() # Return to RESUME
			_play_ui("back")
			update()
			get_tree().set_input_as_handled()
			return

func _handle_quit_input(event):
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0 and quit_confirming:
		quit_selection = posmod(quit_selection + wheel, 2)
		_play_ui("navigate")
		update()
		get_tree().set_input_as_handled()
		return
	if not quit_confirming:
		var confirm = (event is InputEventKey and event.pressed and event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]) or (event is InputEventJoypadButton and event.pressed and event.button_index == _get_btn_confirm())
		if confirm:
			quit_confirming = true
			quit_selection = 1
			update()
			get_tree().set_input_as_handled()
		else:
			_handle_scoreboard_input(event)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_UP, KEY_W, KEY_DOWN, KEY_S]:
			quit_selection = 1 - quit_selection
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_LEFT, KEY_A]:
			quit_selection = 1 - quit_selection
			update()
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_RIGHT, KEY_D]:
			quit_selection = 1 - quit_selection
			update()
			get_tree().set_input_as_handled()
			return
		elif event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			if quit_selection == 0:
				_perform_quit()
			else:
				_return_to_scoreboard() # NO -> return to match
				_play_ui("confirm")
				update()
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_ESCAPE:
			_return_to_scoreboard()
			_play_ui("back")
			update()
			get_tree().set_input_as_handled()
			return
	elif event is InputEventJoypadButton and event.pressed:
		if event.button_index in [JOY_DPAD_UP, JOY_DPAD_DOWN]:
			quit_selection = 1 - quit_selection
			_play_ui("navigate")
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_LEFT:
			quit_selection = 1 - quit_selection
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_RIGHT:
			quit_selection = 1 - quit_selection
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == _get_btn_confirm():
			if quit_selection == 0:
				_perform_quit()
			else:
				_return_to_scoreboard() # NO -> return to match
				_play_ui("confirm")
				update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index in [_get_btn_cancel(), JOY_BUTTON_3]:
			_return_to_scoreboard()
			_play_ui("back")
			update()
			get_tree().set_input_as_handled()
			return
	elif event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		if _check_bottom_bar_click(event.position):
			return
		var yes_box = Rect2(284, 290, 392, 36)
		var no_box = Rect2(284, 326, 392, 36)
		if _h2_look():
			for spot in pen.hot:
				if spot[1] != "row": continue
				if spot[2] == 0: yes_box = Rect2(spot[0].position * 2.0, spot[0].size * 2.0)
				else: no_box = Rect2(spot[0].position * 2.0, spot[0].size * 2.0)
		if yes_box.has_point(event.position):
			_perform_quit()
			get_tree().set_input_as_handled()
			return
		elif no_box.has_point(event.position):
			_return_to_scoreboard()
			_play_ui("confirm")
			update()
			get_tree().set_input_as_handled()
			return

func _handle_scoreboard_input(event):
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0:
		_rotate_cylinder(wheel)
		get_tree().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_LEFT, KEY_A]:
			_rotate_cylinder(-1)
			get_tree().set_input_as_handled()
			return
		elif preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_RIGHT, KEY_D]:
			_rotate_cylinder(1)
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_UP:
			game.hud.scoreboard.page -= 1
			update()
			get_tree().set_input_as_handled()
			return
		elif event.scancode == KEY_DOWN:
			game.hud.scoreboard.page += 1
			update()
			get_tree().set_input_as_handled()
			return
		elif event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			_activate_selected_tab()
			get_tree().set_input_as_handled()
			return
	elif event is InputEventJoypadButton and event.pressed:
		if event.button_index == JOY_DPAD_LEFT:
			_rotate_cylinder(-1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == JOY_DPAD_RIGHT:
			_rotate_cylinder(1)
			get_tree().set_input_as_handled()
			return
		elif event.button_index == 12: # D-pad Up
			game.hud.scoreboard.page -= 1
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == 13: # D-pad Down
			game.hud.scoreboard.page += 1
			update()
			get_tree().set_input_as_handled()
			return
		elif event.button_index == _get_btn_confirm():
			_activate_selected_tab()
			get_tree().set_input_as_handled()
			return
		elif event.button_index in [_get_btn_cancel(), JOY_BUTTON_3]:
			close_menu()
			get_tree().set_input_as_handled()
			return
	elif event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		if _check_bottom_bar_click(event.position):
			return

var tab_motion = 1.0
var tab_dir = 0

# A mission has its own soldier and gun, so its menu has no Player Options, like the original's.
func _tab(steps):
	if _mission() == null: return posmod(current_tab + steps, 4)
	return 1 + posmod(current_tab - 1 + steps, 3)

func _rotate_cylinder(dir: int):
	tab_dir = dir
	tab_motion = 0.0
	submenu_open = false
	quit_confirming = false
	current_tab = _tab(dir)
	editing_option = false
	editing_player_option = false
	_play_ui("navigate")
	refresh()

func _check_bottom_bar_click(pos: Vector2) -> bool:
	if submenu_open:
		return false
	if preload("res://scripts/menu_prompts.gd").mouse_ui(self) and not _slots():
		var tab = preload("res://scripts/menu_prompts.gd").tab_at(pos, 476, TABS.size())
		if tab < 0: return false
		current_tab = tab
		_activate_selected_tab()
		_play_ui("confirm")
		return true
	var left_box = Rect2(0, 476, 306, 42)
	var mid_box = Rect2(306, 476, 348, 42)
	var right_box = Rect2(654, 476, 306, 42)
	if left_box.has_point(pos):
		_rotate_cylinder(-1)
		return true
	elif right_box.has_point(pos):
		_rotate_cylinder(1)
		return true
	elif mid_box.has_point(pos):
		_activate_selected_tab()
		return true
	return false

func _draw_label_vcentered(f: Font, pos_x: float, box: Rect2, text: String, color: Color):
	var box_center_y = box.position.y + box.size.y / 2.0
	var baseline_y = box_center_y + (23.5 if f == title_font else (22.0 if f == font else 9.5))
	draw_string(f, Vector2(pos_x, baseline_y), text, color)

func _draw_label_centered_in_box(f: Font, box: Rect2, text: String, color: Color):
	var sz = f.get_string_size(text)
	var pos_x = box.position.x + (box.size.x - sz.x) / 2.0
	_draw_label_vcentered(f, pos_x, box, text, color)

func _draw():
	if not visible:
		return

	var tf = title_font if title_font else font
	var bf = body_font if body_font else font
	if not submenu_open:
		_draw_scoreboard_content(tf, bf)
		_draw_bottom_bar(tf)
		return

	match current_tab:
		0:
			_draw_player_options_content(tf, bf)
		1:
			_draw_scoreboard_content(tf, bf)
		2:
			_draw_options_content(tf, bf)
		3:
			if quit_confirming:
				_draw_quit_content(tf, bf)
			else:
				_draw_scoreboard_content(tf, bf)


func _draw_top_right_prompts():
	preload("res://scripts/menu_prompts.gd").buttons(self,_buttons())
	preload("res://scripts/menu_prompts.gd").right(self,font,icon_font,"SELECT","A",25)
	preload("res://scripts/menu_prompts.gd").right(self,font,icon_font,"BACK","C",48)

func _draw_player_options_content(tf, _bf):
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0.10, 0.045, 0.018, 0.54))
	draw_string(tf, Vector2(28, 48), "PLAYER OPTIONS", Color(0.96, 0.94, 0.88))
	var white = Color(0.94, 0.94, 0.91)
	preload("res://scripts/menu_prompts.gd").buttons(self,_buttons())
	preload("res://scripts/menu_prompts.gd").right(self,font,icon_font,"RANDOMIZE","D",25)
	preload("res://scripts/menu_prompts.gd").right(self,font,icon_font,"BACK","C",48)
	var done = Rect2(44, 184, 552, 36)
	draw_rect(done, Color(0.03, 0.055, 0.075, 0.65))
	var labels = ["Done", "Uniform", "Weapon"]
	var u_name = pause_uniforms[selected_uniform].name if pause_uniforms.size() > selected_uniform else "Default"
	var w_name = pause_weapons[selected_weapon].name if pause_weapons.size() > selected_weapon else "Default"
	for i in range(3):
		var box = Rect2(44, 184 + i * 36, 552, 36)
		draw_line(box.position, box.position + Vector2(552, 0), Color(0.58, 0.58, 0.54, 0.55))
		if player_options_selection == i - 1:
			draw_rect(box, Color(0.65, 0.64, 0.60, 0.40))
			brackets(box)
			if i > 0:
				var cy = box.position.y + 18
				draw_colored_polygon(PoolVector2Array([Vector2(280, cy), Vector2(292, cy - 6), Vector2(292, cy + 6)]), white)
				draw_colored_polygon(PoolVector2Array([Vector2(588, cy), Vector2(576, cy - 6), Vector2(576, cy + 6)]), white)
		_draw_player_text(labels[i], Rect2(60, box.position.y, 520 if i == 0 else 200, 36), i == 0,preload("res://scripts/menu_selection.gd").text(player_options_selection==i-1))
		if i > 0:
			_draw_player_text(u_name if i == 1 else w_name, Rect2(298, box.position.y, 268, 36), true,preload("res://scripts/menu_selection.gd").text(player_options_selection==i-1))
	draw_line(Vector2(44, 292), Vector2(596, 292), Color(0.58, 0.58, 0.54, 0.55))
	var portrait = Rect2(630, 98, 306, 290)
	var weapon = Rect2(630, 388, 306, 74)
	draw_rect(portrait, Color(0, 0, 0, 0.28))
	draw_rect(weapon, Color(0.65, 0.64, 0.60, 0.40) if player_options_selection == 1 else Color(0, 0, 0, 0.28))
	if portrait_texture:
		draw_texture_rect(portrait_texture, portrait, false)
	if weapon_texture:
		draw_texture_rect(weapon_texture, weapon, false)
	for y in [98, 388, 462]:
		draw_line(Vector2(630, y), Vector2(936, y), Color(0.58, 0.58, 0.54, 0.65))
	if player_options_selection >= 0:
		brackets(portrait if player_options_selection == 0 else weapon)

func _draw_player_text(text, box, centered, color=Color(0.94,0.94,0.91)):
	var scale_factor = min(2.0, box.size.x / max(1.0, font.get_string_size(text).x))
	var width = font.get_string_size(text).x * scale_factor
	var x = box.position.x + ((box.size.x - width) / 2.0 if centered else 0.0)
	draw_set_transform(Vector2(x, box.position.y + box.size.y / 2.0), 0.0, Vector2(scale_factor, scale_factor))
	draw_string(font, Vector2(0, 22.5), text, color)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_scoreboard_content(tf, _bf):
	if _mission() != null:
		_draw_mission(_mission())
		return
	if _h2_look():
		var Scores = preload("res://scripts/scoreboard_h2.gd")
		pen.begin(self, "h2")
		Scores.ground(pen)
		scores.sort_custom(game.hud.scoreboard, "_sort_score")
		Scores.draw(self, pen, map_name + ": " + mode_name, scores, game.game_mode_manager.current_mode, local_peer_id, game.hud.scoreboard.page)
		if (preload("res://scripts/menu_prompts.gd").mouse_ui(self) or preload("res://scripts/menu_prompts.gd").touch_prompts()) and not submenu_open: pen.prompts([["SELECT", "accept"], ["BACK", "cancel"]], 265.0)
		pen.finish()
		return
	# Authentic scoreboard background
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0.10, 0.045, 0.018, 0.54), true)

	var full_title = map_name + ": " + mode_name
	var t_pos = Vector2(28, 48)
	draw_string(tf, t_pos + Vector2(1, 1), full_title, Color(0.04, 0.04, 0.04, 0.95))
	draw_string(tf, t_pos, full_title, Color(0.96, 0.94, 0.88, 1.0))

	_draw_top_right_prompts()

	var allied = []
	var axis = []
	var dm = []

	for s in scores:
		if not game.game_mode_manager.current_mode.team_based:
			dm.append(s)
			continue
		var team = str(s.get("team", "DM")).to_lower()
		if team == "allies":
			allied.append(s)
		elif team == "axis":
			axis.append(s)
		else:
			dm.append(s)

	if game.game_mode_manager.current_mode.team_based:
		_draw_team_table(Rect2(54, 118, 420, 335), allied, "Allies", Color(0.08, 0.32, 0.10, 0.40), Color(0.35, 0.77, 0.37, 1.0))
		_draw_team_table(Rect2(486, 118, 420, 335), axis, "Axis", Color(0.32, 0.045, 0.035, 0.40), Color(0.95, 0.08, 0.055, 1.0))
	else:
		_draw_dm_table(Rect2(185, 118, 610, 335), dm)

func _draw_options_content(tf, _bf):
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0.10, 0.045, 0.018, 0.54))
	draw_string(tf, Vector2(28, 48), "OPTIONS", Color(0.96, 0.94, 0.88))
	preload("res://scripts/settings_platform.gd").prompts(self,font,icon_font,editing_option)
	var p = game.player
	var values = ["On" if p.invert_y else "Off", p.SENSITIVITY_LABELS[p.sensitivity_index],
		("%.2fx" % p.get_aim_sensitivity_setting()), p.SCOPED_SENSITIVITY_LABELS[p.scoped_sensitivity_index],
		"Toggle" if p.aim_toggle else "Hold", p.FOV_LABELS[p.fov_index],
		"", ""]
	values += game.performance_options.option_values()
	var sliders = {1: float(p.sensitivity_index + 1) / p.SENSITIVITY_VALUES.size(),
		2: float(p.aim_sensitivity_index + 1) / p.AIM_SENSITIVITY_VALUES.size(),
		3: float(p.scoped_sensitivity_index + 1) / p.SCOPED_SENSITIVITY_VALUES.size()}
	preload("res://scripts/settings_platform.gd").draw(self, font, SETTINGS_ITEMS, values, settings_selection, editing_option, sliders)

func _draw_quit_content(tf, _bf):
	_draw_scoreboard_content(tf,_bf)
	_draw_bottom_bar(tf)
	if _h2_look():
		pen.begin(self, "h2")
		CampaignPages.h2.card(pen, "QUIT", [["Yes", ""], ["No", ""]], quit_selection, "Are you sure you wish to quit the game?", 68, true)
		pen.finish()
		return
	draw_rect(Rect2(0,0,960,544), Color(0,0,0,0.48))
	var modal = Rect2(160,168,640,196)
	draw_rect(modal,Color(0.08,0.08,0.07,0.94))
	draw_rect(modal,Color(0.65,0.65,0.59,0.8),false)
	draw_rect(Rect2(162,170,636,42),Color(0.5,0.5,0.45,0.3))
	draw_string(tf,Vector2(480-tf.get_string_size("QUIT").x/2,214),"QUIT",Color(0.96,0.94,0.88))
	var white = Color(0.94,0.94,0.91)
	var prompt = "Are you sure you wish to quit the game?"
	preload("res://scripts/pause_options_style.gd").label(self,prompt,Vector2(480,246),white,true)
	for i in range(2):
		var box = Rect2(284,290+i*36,392,36)
		draw_line(Vector2(162,box.position.y), Vector2(798,box.position.y), Color(0.56,0.54,0.50,0.6))
		if quit_selection == i:
			draw_rect(box, Color(0.70,0.69,0.65,0.38))
			preload("res://scripts/pause_options_style.gd").small_brackets(self,box)
		var label = "Yes" if i == 0 else "No"
		preload("res://scripts/pause_options_style.gd").label(self,label,Vector2(480,box.position.y+27),preload("res://scripts/menu_selection.gd").text(quit_selection==i),true)

func _draw_bottom_bar(tf):
	if _h2_look():
		_draw_bar_h2()
		return
	var bar_y = 476
	draw_rect(Rect2(0, bar_y, 960, 42), Color(0.055, 0.027, 0.016, 0.42), true)
	draw_rect(Rect2(0, bar_y, 960, 2), Color(0.72, 0.72, 0.68, 0.8), true)

	var prev_tab = _tab(-1)
	var next_tab = _tab(1)

	var left_text = TABS[prev_tab]
	var mid_text = TABS[current_tab]
	var right_text = TABS[next_tab]

	var left_box = Rect2(40, 476, 260, 42)
	var mid_box = Rect2(306, 476, 348, 42)
	var right_box = Rect2(660, 476, 260, 42)
	draw_line(Vector2(0, 518), Vector2(960, 518), Color(0.72, 0.72, 0.68, 0.7))

	if preload("res://scripts/menu_prompts.gd").mouse_ui(self) and not _slots():
		preload("res://scripts/menu_prompts.gd").tab_row(self, dm_font, TABS, current_tab, bar_y)
		return
	for x in [16, 946]:
		var sign_x = 1 if x == 16 else -1
		draw_polyline(PoolVector2Array([Vector2(x + 8 * sign_x, 490), Vector2(x, 498), Vector2(x + 8 * sign_x, 506), Vector2(x + 8 * sign_x, 490)]), Color(0.75, 0.74, 0.70), 1.0)

	# Highlight + brackets stay put; the labels glide past them like the main menu carousel.
	draw_rect(mid_box, Color(0.35, 0.38, 0.35, 0.40), true)
	_draw_brackets(mid_box, Color(1.0, 1.0, 1.0, 0.95), 8.0, 2.0)
	var glide = tab_dir * pow(1.0 - tab_motion, 3.0)
	var inactive = preload("res://scripts/menu_selection.gd").INACTIVE
	for slot in range(-2, 3):
		var offset = slot + glide
		if abs(offset) > 1.8: continue
		var tab_text = TABS[_tab(slot)]
		var label_scale = lerp(2.0, 1.0, min(1.0, abs(offset)))
		var label_color = Color(0.96, 0.95, 0.92).linear_interpolate(inactive, min(1.0, abs(offset)))
		label_color.a *= clamp(1.8 - abs(offset), 0.0, 1.0)
		var label_width = dm_font.get_string_size(tab_text).x * label_scale
		draw_set_transform(Vector2(480.0 + offset * 310.0 - label_width / 2.0, 497.0), 0.0, Vector2.ONE * label_scale)
		draw_string(dm_font, Vector2(0, 9.5), tab_text, label_color)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

func _draw_team_table(rect, entries, label, _bg_color, _accent):
	entries.sort_custom(game.hud.scoreboard, "_sort_score")
	preload("res://scripts/scoreboard_style.gd").draw_team(self, dm_font, entries, label, local_peer_id, game.hud.scoreboard.page, rect.position.x)

func _draw_dm_table(_rect, entries):
	entries.sort_custom(game.hud.scoreboard, "_sort_score")
	preload("res://scripts/scoreboard_style.gd").draw_dm(self, dm_font, entries, local_peer_id, game.hud.scoreboard.page)

func _row_baseline(top, height):
	return top + height * 0.5 + 22.0

func brackets(rect):
	var white = Color(0.94, 0.95, 0.91)
	var arm = 12.0
	var points = [
		rect.position,
		Vector2(rect.position.x + rect.size.x, rect.position.y),
		Vector2(rect.position.x, rect.position.y + rect.size.y),
		rect.position + rect.size
	]
	for p in points:
		var dx = arm if p.x == rect.position.x else -arm
		var dy = arm if p.y == rect.position.y else -arm
		draw_line(p, p + Vector2(dx, 0), white, 2)
		draw_line(p, p + Vector2(0, dy), white, 2)

func _draw_brackets(rect, col, arm = 8.0, width = 2.0):
	draw_line(rect.position, rect.position + Vector2(arm, 0), col, width)
	draw_line(rect.position, rect.position + Vector2(0, arm), col, width)
	var tr = Vector2(rect.end.x, rect.position.y)
	draw_line(tr, tr - Vector2(arm, 0), col, width)
	draw_line(tr, tr + Vector2(0, arm), col, width)
	var bl = Vector2(rect.position.x, rect.end.y)
	draw_line(bl, bl + Vector2(arm, 0), col, width)
	draw_line(bl, bl - Vector2(0, arm), col, width)
	draw_line(rect.end, rect.end - Vector2(arm, 0), col, width)
	draw_line(rect.end, rect.end - Vector2(0, arm), col, width)
