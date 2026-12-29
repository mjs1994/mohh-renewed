extends Control

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

var game
var selection = 0
var map_index = 0
var mode_index = 0
var enemy_index = 3
var time_index = 0
var pending_launch = false
var hardcore = false
var title_font
var body_font
var menu_background
var icon_font
var projector
var medal_strip
const ENEMIES = [0, 1, 3, 7, 15, 23, 31] # Total players: 1, 2, 4, 8, 16, 24, 32.
const TIMES = [300, 600, 900, 1200, 1800] # as the original

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	title_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_18.fnt")
	body_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt")
	menu_background = load("res://assets/ui/original/frontend/bg1.png")
	icon_font = load("res://assets/ui/original/auxgraph.fnt")
	preload("res://scripts/texture_policy.gd").nearest(menu_background)
	medal_strip = load("res://assets/ui/original/netcore/ScrSkirmishSettings_ScrSkirmishSettings_5.png")
	projector = preload("res://scripts/skirmish_projector.gd").new()
	projector.show_behind_parent = false
	add_child(projector)
	visible = false

func open_menu():
	selection = 0
	pending_launch = false
	game.main_menu.visible = false
	game.options_menu.visible = false
	game.player.menu_open = true
	game.hud.get_child(0).visible = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	visible = true
	projector.show_map(game.available_maps[map_index], true)
	_refresh()

func _refresh():
	projector.show_map(game.available_maps[map_index])
	update()

func cycle_option(direction):
	match selection:
		1: map_index = posmod(map_index + direction, game.open_map_count)
		2: enemy_index = posmod(enemy_index + direction, preload("res://scripts/performance_options.gd").bot_choices(ENEMIES).size())
		3: time_index = posmod(time_index + direction, TIMES.size())
		4: mode_index = posmod(mode_index + direction, game.game_mode_manager.MODE_ORDER.size())
		5: hardcore = not hardcore
	_refresh()

func activate():
	if selection != 0:
		cycle_option(1)
		return
	visible = false
	pending_launch = true
	game.options_menu.started = false
	game.options_menu.open_menu()
	game.options_menu.selected_map = map_index
	game.options_menu.refresh()

func apply_match(staged = false):
	if not pending_launch:
		return
	pending_launch = false
	if staged:
		game.player.menu_open = true
		game.loading_screen.continue_loading(game.get_map_label(game.recovered_map.map_id), "DEPLOYING PLAYERS...", game.recovered_map.map_id, 0.85) # bot_manager.gd reports 0.85 to 1
		yield(get_tree(), "idle_frame")
	game.skirmish_active = true
	game.hud.reset_match_ui()
	game.pickup_manager.reload()
	var manager = game.game_mode_manager
	game.set_match_rules(hardcore, false)
	manager.set_mode(manager.MODE_ORDER[mode_index])
	manager.current_mode.time_limit = TIMES[time_index]
	manager.current_mode.time_remaining = TIMES[time_index]
	game.network_session.scores.clear()
	game.network_session.ensure_score(1)
	game.network_session.scores[1].team = "Allies" if manager.current_mode.team_based else "DM"
	game.player.enforce_faction()
	game.bot_manager.clear_bots()
	var filling = _runtime_profiler.run_task(game.bot_manager, "reconcile_fill", [int(min(ENEMIES[enemy_index], preload("res://scripts/performance_options.gd").max_bots())) + 1, ["Allies"], manager.current_mode.team_based, staged], "match.bot_fill")
	if filling is GDScriptFunctionState: yield(filling, "completed")
	var respawning = _runtime_profiler.run_task(manager.current_mode, "respawn_all_players", [staged], "match.spawn_all")
	if respawning is GDScriptFunctionState: yield(respawning, "completed")
	if staged:
		game.loading_screen.hide_loading()
		game.player.menu_open = false

# The controller's list shows four rows at a time; with a mouse all six are in reach.
# A finger has no scroll bar to tell it there is more: it gets every row, as a mouse does.
func _all_rows():
	var prompts = preload("res://scripts/menu_prompts.gd")
	return prompts.mouse_ui(self) or prompts.touch_device()

func _row_box(i):
	if _all_rows(): return Rect2(500, 324 + i * 30, 432, 30)
	return Rect2(500, 324 + (i - max(0, selection - 3)) * 36, 432, 36)

func _row_at(point):
	for i in range(6):
		if _row_box(i).has_point(point) and Rect2(500, 324, 432, 180).has_point(point) and (_all_rows() or point.y < 468): return i
	return -1

func _leave():
	visible = false
	game.main_menu.open_menu()

func _input(event):
	if not visible:
		return
	if event is InputEventMouse: event = preload("res://scripts/display_layout.gd").local_mouse_event(self, event)
	if event is InputEventMouseMotion:
		var hovered = _row_at(event.position) if preload("res://scripts/menu_prompts.gd").mouse_ui(self) else -1
		if hovered >= 0 and hovered != selection:
			selection = hovered
			game.audio_manager.play_ui("navigate")
		update()
		return
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0:
		selection = int(clamp(selection+wheel,0,5))
		update()
		get_tree().set_input_as_handled()
		return
	if preload("res://scripts/menu_prompts.gd").pressed(event,"ui_up"):
		selection = posmod(selection - 1, 6)
	elif preload("res://scripts/menu_prompts.gd").pressed(event,"ui_down"):
		selection = posmod(selection + 1, 6)
	elif preload("res://scripts/menu_prompts.gd").pressed(event,"ui_left"):
		cycle_option(-1)
	elif preload("res://scripts/menu_prompts.gd").pressed(event,"ui_right"):
		cycle_option(1)
	elif (event is InputEventJoypadButton and event.pressed and event.button_index == (JOY_BUTTON_1 if OS.get_name() == "Switch" else JOY_BUTTON_0)) or (event is InputEventKey and event.is_action_pressed("ui_accept")):
		activate()
	elif (event is InputEventJoypadButton and event.pressed and event.button_index in [(JOY_BUTTON_0 if OS.get_name() == "Switch" else JOY_BUTTON_1), JOY_BUTTON_3]) or (event is InputEventKey and event.is_action_pressed("ui_cancel")):
		_leave()
	elif event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		var clicked = _row_at(event.position)
		if preload("res://scripts/menu_prompts.gd").button_at(["BACK"], event.position, self) == "BACK": _leave()
		elif clicked >= 0:
			selection = clicked
			if clicked > 0 and event.position.x >= 640 and event.position.x < 700: cycle_option(-1)
			else: activate()
	else:
		return
	game.audio_manager.play_ui("navigate")
	update()
	get_tree().set_input_as_handled()

func _draw():
	if menu_background:
		draw_texture_rect(menu_background, preload("res://scripts/display_layout.gd").background_rect(self), false)
	else:
		draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0.035, 0.04, 0.025))
	draw_string(title_font, Vector2(24, 44), "SKIRMISH", Color.white)
	preload("res://scripts/menu_prompts.gd").right(self,body_font,icon_font,"BACK","C",25 if selection != 0 else 48,1.5)
	if selection == 0: preload("res://scripts/menu_prompts.gd").right(self,body_font,icon_font,"SELECT","A",25,1.5)
	preload("res://scripts/menu_prompts.gd").buttons(self,["BACK"])

	draw_rect(Rect2(502, 124, 420, 172), Color(0, 0, 0, 0.62))
	_center_text(title_font, "Best Records", Rect2(502, 133, 420, 32))
	for y in [124, 295]: draw_line(Vector2(502, y), Vector2(922, y), Color(0.55, 0.42, 0.12, 0.55))
	draw_texture_rect(medal_strip,Rect2(576,158,270,90),false)
	var records = preload("res://scripts/skirmish_records.gd").scores(game.available_maps[map_index])
	for i in range(3):
		_center_text(title_font, str(records[i]), Rect2(564 + i * 106, 258, 64, 28), Color(0.62, 0.62, 0.60))
	var names = game.game_mode_manager.MODE_ORDER
	var mode_name = game.game_mode_manager.MODE_NAMES[names[mode_index]]
	var rows = [["Continue", ""], ["Map", game.get_map_label(game.available_maps[map_index])],
		["Enemies", str(ENEMIES[enemy_index])], ["Time Limit", "%d:00" % (TIMES[time_index] / 60)], ["Game Mode", mode_name], ["Hardcore", "On" if hardcore else "Off"]]
	var all_rows = _all_rows()
	var first = 0 if all_rows else max(0, selection - 3)
	for slot in range(6 if all_rows else 4):
		var i = first + slot
		if i >= rows.size(): break
		var box = _row_box(i)
		draw_line(box.position, box.position + Vector2(432, 0), Color(0.5,0.52,0.48,0.5))
		if selection == i:
			draw_rect(box, Color(0.65,0.66,0.62,0.4))
			preload("res://scripts/pause_options_style.gd").small_brackets(self, box)
		var y = box.position.y + (24 if all_rows else 27)
		if i == 0:
			preload("res://scripts/pause_options_style.gd").label(self,"Continue",Vector2(716,y),preload("res://scripts/menu_selection.gd").text(selection==i),true)
		else:
			preload("res://scripts/pause_options_style.gd").label(self,rows[i][0],Vector2(516,y),preload("res://scripts/menu_selection.gd").text(selection==i))
			var value = rows[i][1].replace(" [MOH:H1]", "").replace(" [MOH:H2]", "")
			# The arrows stand on the selected row only, as in the original, and never closer than 14 to the words.
			var text_width = body_font.get_string_size(value).x
			var label_end = 516.0 + body_font.get_string_size(rows[i][0]).x * 2.0
			var arrow = max(646.0, label_end + 14.0)
			var room = 896.0 - (arrow + 26.0)
			var factor = min(2.0, room / max(1.0, text_width))
			draw_set_transform(Vector2(arrow + 26.0 + room / 2.0,y),0,Vector2.ONE*factor)
			draw_string(body_font,Vector2(-text_width/2,0),value,preload("res://scripts/menu_selection.gd").text(selection==i))
			draw_set_transform(Vector2.ZERO,0,Vector2.ONE)
			if selection == i:
				var cy = box.position.y + box.size.y / 2
				draw_colored_polygon(PoolVector2Array([Vector2(arrow,cy),Vector2(arrow+12,cy-6),Vector2(arrow+12,cy+6)]),preload("res://scripts/menu_selection.gd").text(true))
				draw_colored_polygon(PoolVector2Array([Vector2(922,cy),Vector2(910,cy-6),Vector2(910,cy+6)]),preload("res://scripts/menu_selection.gd").text(true))
	var bottom = 504 if all_rows else 468
	draw_line(Vector2(500,bottom),Vector2(932,bottom),Color(0.5,0.52,0.48,0.5))

func _center_text(font, text, box, color = Color.white):
	draw_string(font, Vector2(box.position.x + (box.size.x - font.get_string_size(text).x) / 2, box.position.y + 23), text, color)
