extends Control

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const TexturePolicy = preload("res://scripts/texture_policy.gd")

var game
var menu_background
var carousel_font
var side_font
var settings_font
var settings_background
var skirmish_setup = null
var campaign_setup = null
var backdrop_video
var flipbook
var video_enabled = not OS.get_name() in ["Vita", "PSVita", "Switch"] and not "--dedicated" in OS.get_cmdline_args()
var menu_logo
var panel_texture
var entrance_time = 0.0
var idle_time = 0.0
var carousel_motion = 1.0
var carousel_direction = 0
const CAROUSEL_Y = 478.0

# Heroes 2 shows three entries and moves the mark between them; only at an edge does the row itself move. Heroes keeps the mark in the middle.
var first_shown = 5

func shift_selection(direction):
	selection = posmod(selection + int(direction), MENU_ITEMS.size())
	_show_selection(int(direction))
	carousel_direction = int(direction)
	carousel_motion = 0.0
	idle_time = 0.0

func _show_selection(direction = 1):
	if posmod(selection - first_shown, MENU_ITEMS.size()) > 2: first_shown = posmod(selection - (2 if direction > 0 else 0), MENU_ITEMS.size())

# Both games' backdrops: this menu shows that of the chosen display style, the campaign's pages that of their game.
const BACKDROPS = ["res://assets/ui/original/frontend/menu_backdrop", "res://assets/ui/original/frontend/menu_backdrop_h2"]
var backdrop_style = 0

func style(): return int(clamp(game.performance_options.hud_style, 0, 1)) if is_instance_valid(game) and is_instance_valid(game.performance_options) else 0

func use_backdrop(which):
	if which == backdrop_style: return
	backdrop_style = which
	menu_background = load("res://assets/ui/original/frontend/bg1.png" if which == 0 else BACKDROPS[1] + ".png")
	if is_instance_valid(backdrop_video):
		backdrop_video.stop()
		backdrop_video.stream = load(BACKDROPS[which] + ".ogv")
	if flipbook != null:
		flipbook = preload("res://scripts/menu_flipbook.gd").new()
		if not flipbook.open(BACKDROPS[which] + ".bin"): flipbook = null

func draw_backdrop(canvas):
	var all = preload("res://scripts/display_layout.gd").background_rect(canvas)
	if menu_background: canvas.draw_texture_rect(menu_background, all, false)
	else: canvas.draw_rect(all, Color(0.035, 0.04, 0.03))
	if flipbook != null: flipbook.draw(canvas, all)
	if video_enabled and is_instance_valid(backdrop_video) and backdrop_video.get_video_texture(): canvas.draw_texture_rect(backdrop_video.get_video_texture(), all, false)

func _backdrop_wanted():
	if visible: return not settings_open
	return is_instance_valid(campaign_setup) and campaign_setup.visible and campaign_setup.shows_backdrop()

func _on_movie_finished():
	if video_enabled and _backdrop_wanted(): backdrop_video.play()

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.menu.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if is_instance_valid(backdrop_video):
		if video_enabled and _backdrop_wanted():
			if not backdrop_video.is_playing(): backdrop_video.play()
		elif backdrop_video.is_playing(): backdrop_video.stop()
	if flipbook != null and _backdrop_wanted() and (visible or campaign_setup.moving_backdrop()): flipbook.advance(delta)
	if not visible: return
	_offer_update()
	use_backdrop(style())
	entrance_time += delta
	idle_time += delta
	carousel_motion = min(1.0, carousel_motion + delta / 0.28)
	update()

func open_campaign_setup(start = ""):
	if not is_instance_valid(campaign_setup):
		campaign_setup = Control.new()
		campaign_setup.set_script(preload("res://scripts/campaign_menu.gd"))
		campaign_setup.game = game
		get_parent().add_child(campaign_setup)
	campaign_setup.open_menu(start)

# Seen together with others: it opens in this player's own list of films too.
func film_seen(name): preload("res://scripts/campaign_progress.gd").new(game.saved("campaign.json")).saw(name)

func open_skirmish_setup():
	if not is_instance_valid(skirmish_setup):
		skirmish_setup = Control.new()
		skirmish_setup.set_script(preload("res://scripts/skirmish_menu.gd"))
		skirmish_setup.game = game
		get_parent().add_child(skirmish_setup)
	skirmish_setup.open_menu()
var selection = 0
var title_font
var body_font
var icon_font
var settings_open = false
var settings_selection = 0
var old_mouse_mode = Input.MOUSE_MODE_VISIBLE

# In the originals' order round the carousel: Skirmish is left of Campaign, Multiplayer right of it.
var MENU_ITEMS = ["CAMPAIGN", "MULTIPLAYER"] + (["SPLIT SCREEN"] if preload("res://scripts/split_screen.gd").offered() else []) + [
	"SERVICE RECORD",
	"OPTIONS",
	"QUIT GAME",
	"SKIRMISH"
]
func item(name): return MENU_ITEMS.find(name)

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

func _get_btn_confirm():
	return JOY_BUTTON_1 if OS.get_name() == "Switch" else JOY_BUTTON_0

func _get_btn_cancel():
	return JOY_BUTTON_0 if OS.get_name() == "Switch" else JOY_BUTTON_1

func _ready():
	rect_min_size = Vector2(960, 544)
	rect_size = Vector2(960, 544)
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	title_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_18.fnt")
	body_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_14.fnt")
	if not body_font:
		body_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/mainhud.fnt")
	icon_font = load("res://assets/ui/original/auxgraph.fnt")
	carousel_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_menu_16.fnt")
	side_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_11.fnt")
	settings_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/mainhud.fnt")
	settings_background = load("res://assets/ui/original/frontend/bg2.png")
	menu_background = load("res://assets/ui/original/frontend/bg1.png")
	menu_logo = load("res://assets/ui/original/frontend/menu_logo.png")
	panel_texture = load("res://assets/ui/original/frontend/menu_panel_10.png")
	if not "--dedicated" in OS.get_cmdline_args() and not OS.get_name() in ["Vita", "PSVita", "Switch"] and OS.get_environment("MOHH_FORCE_FLIPBOOK") != "1" and ClassDB.class_exists("VideoPlayer") and ResourceLoader.exists("res://assets/ui/original/frontend/menu_backdrop.ogv"):
		backdrop_video = ClassDB.instance("VideoPlayer")
		backdrop_video.stream = load("res://assets/ui/original/frontend/menu_backdrop.ogv")
		backdrop_video.visible = false
		backdrop_video.volume_db = -80.0
		add_child(backdrop_video)
		backdrop_video.connect("finished", self, "_on_movie_finished")
	elif OS.get_name() in ["Vita", "PSVita", "Switch"] or OS.get_environment("MOHH_FORCE_FLIPBOOK") == "1":
		flipbook = preload("res://scripts/menu_flipbook.gd").new()
		if not flipbook.open(): flipbook = null
	use_backdrop(style())
	TexturePolicy.nearest(carousel_font)
	TexturePolicy.nearest(menu_background)

	if title_font:
		TexturePolicy.nearest(title_font)
	if body_font:
		TexturePolicy.nearest(body_font)
	if icon_font:
		TexturePolicy.nearest(icon_font)

	visible = false
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("MAIN_MENU", "_ready initialized. tf=%s bf=%s icon=%s size=%s" % [title_font != null, body_font != null, icon_font != null, str(rect_size)])

func open_menu():
	entrance_time = 0.0
	idle_time = 0.0
	carousel_motion = 1.0
	if is_instance_valid(game) and is_instance_valid(game.freecam):
		game.freecam.reset_for_menu()
	settings_open = false
	settings_selection = 0
	use_backdrop(style())
	_show_selection()
	old_mouse_mode = Input.get_mouse_mode()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = true
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.get_child(0).visible = false
	visible = true
	rect_size = Vector2(960, 544)
	update()
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("MAIN_MENU", "open_menu() called. visible=%s rect_size=%s" % [visible, str(rect_size)])
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("start")

func close_menu():
	visible = false
	if is_instance_valid(backdrop_video): backdrop_video.stop()
	settings_open = false
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = false
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.get_child(0).visible = true
	preload("res://scripts/mouse_helper.gd").capture_mouse()

# Said once a run, on the main menu, as soon as it is known that there is a newer version (online.gd asks at start).
var update_popup = false
const UPDATE_OK = Rect2(400, 296, 160, 44)

func _offer_update():
	if update_popup or settings_open or Engine.has_meta("update_popup_shown") or not Engine.has_meta("newer_version"): return
	Engine.set_meta("update_popup_shown", true)
	update_popup = true
	update()

func _draw_update_popup():
	var Prompts = preload("res://scripts/menu_prompts.gd")
	var font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt")
	var white = Color(0.94, 0.94, 0.91)
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0, 0, 0, 0.7))
	var box = Rect2(210, 180, 540, 184)
	draw_rect(box, Color(0.06, 0.055, 0.045, 0.98))
	draw_rect(box, Color(0.65, 0.65, 0.59, 0.8), false, 1.5)
	Prompts.draw_at(self, font, "%s is available, please update!" % Engine.get_meta("newer_version"), Vector2(480, 240), 2.0, white)
	draw_rect(UPDATE_OK, Color(0.56, 0.55, 0.50, 0.75))
	draw_rect(UPDATE_OK, white, false, 1.5)
	Prompts.draw_at(self, font, "OK", UPDATE_OK.position + UPDATE_OK.size / 2, 1.8, white)

# Nothing behind it can be used until it is closed.
func _input_update_popup(event):
	var close = event.is_action_pressed("ui_accept") or event.is_action_pressed("ui_cancel") or event is InputEventJoypadButton and event.pressed and event.button_index in [_get_btn_confirm(), _get_btn_cancel()]
	if preload("res://scripts/menu_prompts.gd").clicked(event): close = UPDATE_OK.has_point(event.position)
	if close:
		update_popup = false
		_play_ui("confirm")
		update()
	get_tree().set_input_as_handled()

var quit_confirm = null

func _request_quit():
	# Touch devices (and any platform with the dialog available) confirm before closing the game.
	if not preload("res://scripts/menu_prompts.gd").touch_device():
		get_tree().quit()
		return
	if quit_confirm != null: return
	quit_confirm = preload("res://scripts/touch_confirm.gd").new()
	if is_instance_valid(game) and is_instance_valid(game.pause_menu) and game.pause_menu.title_font: quit_confirm.title_font = game.pause_menu.title_font
	quit_confirm.connect("answered", self, "_quit_answered")
	add_child(quit_confirm)

func _quit_answered(yes):
	if is_instance_valid(quit_confirm): quit_confirm.queue_free()
	quit_confirm = null
	if yes: get_tree().quit()
	update()

func _input(event):
	if quit_confirm != null: return
	if is_instance_valid(game) and is_instance_valid(game.loading_screen) and game.loading_screen.is_active:
		get_tree().set_input_as_handled()
		return
	event = preload("res://scripts/display_layout.gd").local_mouse_event(self,event)
	if not visible:
		return
	if update_popup:
		_input_update_popup(event)
		return

	if event is InputEventKey or event is InputEventJoypadButton:
		if has_node("/root/DebugLogger"):
			get_node("/root/DebugLogger").log_event("MENU_INPUT", "Event: %s" % event.as_text())

	if settings_open:
		_handle_settings_input(event)
		return

	if event is InputEventMouseMotion:
		var hovered = _item_at_pos(event.position) if style() == 1 and preload("res://scripts/menu_prompts.gd").mouse_ui(self) and event.position.x > 60 and event.position.x < 900 else -1
		if hovered >= 0 and hovered != selection:
			selection = hovered
			_play_ui("navigate")
		return
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0:
		shift_selection(wheel)
		_play_ui("navigate")
		update()
		get_tree().set_input_as_handled()
		return

	if preload("res://scripts/menu_prompts.gd").pressed(event,"ui_right") or preload("res://scripts/menu_prompts.gd").pressed(event,"ui_down") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_DOWN):
		shift_selection(1)
		_play_ui("navigate")
		update()
		get_tree().set_input_as_handled()
	elif preload("res://scripts/menu_prompts.gd").pressed(event,"ui_left") or preload("res://scripts/menu_prompts.gd").pressed(event,"ui_up") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_UP):
		shift_selection(-1)
		_play_ui("navigate")
		update()
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_accept") or (event is InputEventJoypadButton and event.pressed and event.button_index == _get_btn_confirm()):
		_activate_item(selection)
		_play_ui("confirm")
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel") or (event is InputEventJoypadButton and event.pressed and (event.button_index == _get_btn_cancel() or event.button_index == JOY_BUTTON_3)):
		if selection != item("QUIT GAME"):
			selection = item("QUIT GAME")
			_show_selection()
			update()
		else:
			_request_quit()
		_play_ui("back")
		get_tree().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		var item_idx = _item_at_pos(event.position)
		if item_idx >= 0:
			var arrow = (-1 if event.position.x < 60 else (1 if event.position.x > 900 else 0)) if style() == 1 else 0
			if arrow != 0: shift_selection(arrow)
			elif item_idx == selection or style() == 1:
				_activate_item(item_idx)
			else:
				shift_selection(1 if item_idx == posmod(selection + 1, MENU_ITEMS.size()) else -1)
			_play_ui("confirm")
			update()
			get_tree().set_input_as_handled()

func _item_at_pos(pos):
	if style() == 1: return posmod(first_shown + (0 if pos.x < 350 else (1 if pos.x < 600 else 2)), MENU_ITEMS.size()) if pos.y >= CAROUSEL_Y and pos.y <= 540 else -1
	if pos.y < CAROUSEL_Y or pos.y > CAROUSEL_Y + 42:
		return -1
	if pos.x < 288:
		return posmod(selection - 1, MENU_ITEMS.size())
	if pos.x > 672:
		return posmod(selection + 1, MENU_ITEMS.size())
	return selection

func _activate_item(idx):
	selection = idx
	_show_selection()
	match MENU_ITEMS[idx]:
		"CAMPAIGN":
			visible = false
			if is_instance_valid(game) and is_instance_valid(game.options_menu): open_campaign_setup("game")
		"SPLIT SCREEN":
			visible = false
			if is_instance_valid(game) and is_instance_valid(game.options_menu): open_campaign_setup("split")
		"SERVICE RECORD":
			visible = false
			if is_instance_valid(game) and is_instance_valid(game.options_menu): open_campaign_setup("record")
		"SKIRMISH":
			visible = false
			if is_instance_valid(game) and is_instance_valid(game.options_menu):
				open_skirmish_setup()
		"MULTIPLAYER":
			visible = false
			if is_instance_valid(backdrop_video): backdrop_video.stop()
			if is_instance_valid(game) and is_instance_valid(game.lobby_menu):
				game.lobby_menu.open_menu()
		"OPTIONS":
			settings_open = true
			settings_selection = -1
			preload("res://scripts/settings_platform.gd").opened()
			update()
		"QUIT GAME":
			_request_quit()

func _handle_settings_input(event):
	var button = preload("res://scripts/menu_prompts.gd").button_at(["RESET DEFAULTS", "BACK"], event.position, self) if preload("res://scripts/menu_prompts.gd").clicked(event) else ""
	if button == "RESET DEFAULTS": preload("res://scripts/settings_platform.gd").reset_defaults(game)
	elif button == "BACK" or (preload("res://scripts/menu_prompts.gd").clicked(event) and preload("res://scripts/settings_platform.gd").row_at(event.position, settings_selection, self) == -1): settings_open = false
	elif not preload("res://scripts/settings_platform.gd").pointer(self, event): button = null
	if button != null:
		if not event is InputEventMouseMotion: _play_ui("select" if settings_open else "back")
		update()
		get_tree().set_input_as_handled()
		return
	if preload("res://scripts/settings_platform.gd").reset_requested(event):
		preload("res://scripts/settings_platform.gd").reset_defaults(game)
		update()
		get_tree().set_input_as_handled()
		return
	var p = game.player if is_instance_valid(game) else null
	if preload("res://scripts/menu_prompts.gd").pressed(event,"ui_down") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_DOWN):
		settings_selection = preload("res://scripts/settings_platform.gd").move(settings_selection,1)
		_play_ui("navigate")
		update()
		get_tree().set_input_as_handled()
	elif preload("res://scripts/menu_prompts.gd").pressed(event,"ui_up") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_UP):
		settings_selection = preload("res://scripts/settings_platform.gd").move(settings_selection,-1)
		_play_ui("navigate")
		update()
		get_tree().set_input_as_handled()
	elif preload("res://scripts/menu_prompts.gd").pressed(event,"ui_left") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_LEFT):
		_cycle_setting(-1)
		_play_ui("select")
		update()
		get_tree().set_input_as_handled()
	elif preload("res://scripts/menu_prompts.gd").pressed(event,"ui_right") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_RIGHT):
		_cycle_setting(1)
		_play_ui("select")
		update()
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_accept") or (event is InputEventJoypadButton and event.pressed and event.button_index == _get_btn_confirm()):
		if settings_selection == -1:
			settings_open = false
			update()
		else:
			_cycle_setting(1)
		_play_ui("confirm")
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel") or (event is InputEventJoypadButton and event.pressed and (event.button_index == _get_btn_cancel() or event.button_index == JOY_BUTTON_3)):
		settings_open = false
		_play_ui("back")
		update()
		get_tree().set_input_as_handled()

func _cycle_setting(dir):
	if preload("res://scripts/settings_platform.gd").cycle_aimed_fov(game,settings_selection,dir):
		update()
		return
	if preload("res://scripts/settings_platform.gd").cycle_controller(game,settings_selection,dir):
		update()
		return
	if settings_selection >= 8:
		game.performance_options.cycle_option(settings_selection, dir)
		return
	var p = game.player if is_instance_valid(game) else null
	match settings_selection:
		0:
			if is_instance_valid(p):
				p.invert_y = not p.invert_y
				_save_settings()
		1:
			if is_instance_valid(p):
				p.sensitivity_index = posmod(p.sensitivity_index + dir, p.SENSITIVITY_VALUES.size() if "SENSITIVITY_VALUES" in p else 6)
				_save_settings()
		2:
			if is_instance_valid(p):
				p.aim_sensitivity_index = posmod(p.aim_sensitivity_index + dir, p.AIM_SENSITIVITY_VALUES.size() if "AIM_SENSITIVITY_VALUES" in p else 6)
				_save_settings()
		3:
			if is_instance_valid(p):
				p.scoped_sensitivity_index = posmod(p.scoped_sensitivity_index + dir, p.SCOPED_SENSITIVITY_VALUES.size() if "SCOPED_SENSITIVITY_VALUES" in p else 6)
				_save_settings()
		4:
			if is_instance_valid(p):
				p.aim_toggle = not p.aim_toggle
				_save_settings()
		5:
			if is_instance_valid(p):
				p.fov_index = posmod(p.fov_index + dir, p.FOV_VALUES.size())
				p.apply_fov()
				_save_settings()

func _save_settings():
	var p = game.player if is_instance_valid(game) else null
	var config = ConfigFile.new()
	config.load(game.saved("settings.cfg"))
	if is_instance_valid(p):
		config.set_value("controls", "invert_y", p.invert_y)
		config.set_value("controls", "sensitivity_index", p.sensitivity_index)
		config.set_value("controls", "aim_sensitivity_index", p.aim_sensitivity_index)
		config.set_value("controls", "aim_sensitivity_custom", p.aim_sensitivity_custom)
		config.set_value("controls", "scoped_sensitivity_index", p.scoped_sensitivity_index)
		config.set_value("controls", "aim_toggle", p.aim_toggle)
		config.set_value("display", "fov_index", p.fov_index)
		config.set_value("display", "debug_ads_fov", p.debug_ads_fov)
		config.set_value("display", "aimed_fov", clamp(p.current_ads_fov,p.AIMED_FOV_MIN,p.AIMED_FOV_MAX))
	config.save(game.saved("settings.cfg"))

func _play_ui(cue):
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui(cue)

func _draw():
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_draw()
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_draw()
	_runtime_profiler.add_time("script.menu.draw", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_draw():
	if not visible:
		return
	draw_backdrop(self)
	if settings_open:
		draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0.04, 0.025, 0.01, 0.65))
		_draw_settings_panel(title_font, body_font)
		return
	draw_front(self, style())
	if update_popup: _draw_update_popup()

# The picture and the row of entries; also behind the campaign's first cards.
func draw_front(canvas, which):
	if which == 1:
		_draw_heroes2(canvas)
		return
	if menu_logo:
		canvas.draw_texture_rect(menu_logo, Rect2(235, 36, 490, 160), false, Color(1, 1, 1, clamp(entrance_time * 2.5, 0.0, 1.0)))
	_draw_carousel(canvas)

const LABELS_2 = {"SERVICE RECORD": "RECORDS", "QUIT GAME": "QUIT"}
var pen

func _draw_heroes2(canvas):
	if pen == null: pen = preload("res://scripts/menu_pen.gd").new()
	pen.begin(canvas, "h2")
	pen.draw("front", 0, 0)
	for slot in range(3):
		var entry = posmod(first_shown + slot, MENU_ITEMS.size())
		var label = LABELS_2.get(MENU_ITEMS[entry], MENU_ITEMS[entry])
		var middle = [115.0, 237.0, 364.0][slot]
		if entry == selection:
			var wide = max(0.62, (pen.wide("stencil_16", label) + 24.0) / 172.0)
			pen.draw("brush", middle - 86.0 * wide, 235, Color.white, wide, 1.0)
			pen.words("stencil_16", label, middle, 245, pen.RED, 0.0, 2)
		else: pen.words("stencil_12", label, middle, 246, Color.white, 0.0, 2)
	pen.draw("arrow", 9, 243.5)
	pen.draw("arrow", 451, 243.5, Color.white, -1.0)
	pen.finish()

func _draw_carousel(canvas):
	var entry = clamp(entrance_time / 0.65, 0.0, 1.0)
	var eased_entry = 1.0 - pow(1.0 - entry, 3.0)
	var y = CAROUSEL_Y + (1.0 - eased_entry) * 65.0
	var bar = Rect2(0, y, 960, 42)
	canvas.draw_rect(bar, Color(0.015, 0.015, 0.012, 0.55))
	for line_y in [y, y + 42]:
		canvas.draw_line(Vector2(0, line_y), Vector2(960, line_y), Color(0.70, 0.70, 0.67, 0.6 * entry))
	var selected_box = Rect2(288, y, 384, 42)
	if panel_texture:
		canvas.draw_texture_rect(panel_texture, selected_box, false, Color(1, 1, 1, (0.65 + 0.15 * sin(idle_time * 2.4)) * entry))
	else: canvas.draw_rect(selected_box, Color(0.60, 0.60, 0.57, 0.25 * entry))
	var glide = carousel_direction * pow(1.0 - carousel_motion, 3.0)
	for slot in range(-2, 3):
		var offset = slot + glide
		if abs(offset) > 1.8: continue
		var shown = posmod(selection + slot, MENU_ITEMS.size())
		var center = 480.0 + offset * 320.0
		var size = lerp(2.0, 1.20, min(1.0, abs(offset)))
		var alpha = entry * clamp(1.8 - abs(offset), 0.0, 1.0)
		var text = MENU_ITEMS[shown]
		var letters = carousel_font if abs(offset) < 0.5 else side_font
		if letters == side_font: size = 2.0 * size / 1.2
		var width = letters.get_string_size(text).x * size
		canvas.draw_set_transform(Vector2(center - width / 2.0, y + 21.0), 0, Vector2.ONE * size)
		var color=Color(0.94,0.94,0.91)
		color.a=alpha
		canvas.draw_string(letters, Vector2(0, 9.5 if letters == carousel_font else 6.5), text, color)
		canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	for corner in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
		var tip = selected_box.position + selected_box.size * corner
		var inward = Vector2(1, 1) - corner * 2
		canvas.draw_line(tip, tip + Vector2(8 * inward.x, 0), Color(0.94, 0.94, 0.91, entry), 2.0)
		canvas.draw_line(tip, tip + Vector2(0, 8 * inward.y), Color(0.94, 0.94, 0.91, entry), 2.0)
	for x in [16, 944]:
		var direction = 1 if x == 16 else -1
		var bob = sin(idle_time * 3.0) * 1.5
		canvas.draw_polyline(PoolVector2Array([Vector2(x + 8 * direction + bob, y + 13), Vector2(x + bob, y + 21), Vector2(x + 8 * direction + bob, y + 29), Vector2(x + 8 * direction + bob, y + 13)]), Color(0.8, 0.8, 0.76, entry))

func _draw_label_vcentered(f: Font, pos_x: float, box: Rect2, text: String, color: Color):
	var box_center_y = box.position.y + box.size.y / 2.0
	var offset = 23.5 if f == title_font else (27.0 if f == icon_font else 9.5)
	draw_string(f, Vector2(pos_x, box_center_y + offset), text, color)

func _draw_settings_panel(tf, _bf):
	draw_texture_rect(settings_background, preload("res://scripts/display_layout.gd").background_rect(self), false)
	draw_string(tf, Vector2(28, 48), "OPTIONS", Color(0.96, 0.94, 0.88))
	preload("res://scripts/settings_platform.gd").prompts(self,settings_font,icon_font,false)
	var p = game.player
	var values = ["On" if p.invert_y else "Off", p.SENSITIVITY_LABELS[p.sensitivity_index],
		("%.2fx" % p.get_aim_sensitivity_setting()), p.SCOPED_SENSITIVITY_LABELS[p.scoped_sensitivity_index],
		"Toggle" if p.aim_toggle else "Hold", p.FOV_LABELS[p.fov_index],
		"", ""]
	values += game.performance_options.option_values()
	var sliders = {1: float(p.sensitivity_index + 1) / p.SENSITIVITY_VALUES.size(),
		2: float(p.aim_sensitivity_index + 1) / p.AIM_SENSITIVITY_VALUES.size(),
		3: float(p.scoped_sensitivity_index + 1) / p.SCOPED_SENSITIVITY_VALUES.size()}
	preload("res://scripts/settings_platform.gd").draw(self, settings_font, SETTINGS_ITEMS, values, settings_selection, false, sliders)

func brackets(rect):
	for corner in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
		var pos = rect.position + rect.size * corner
		var direction = Vector2(1, 1) - corner * 2
		draw_line(pos, pos + Vector2(8 * direction.x, 0), Color(0.94, 0.94, 0.91))
		draw_line(pos, pos + Vector2(0, 8 * direction.y), Color(0.94, 0.94, 0.91))
