extends Control
const COMMANDS = ["Move Out", "Enemy Spotted", "Need Backup", "Cover me!", "Hold Position", "Follow me!", "Yes!", "No!"]
# Keep existing network command IDs stable; the reference wheel has nine sectors.
const EXTRA_COMMANDS = ["Retreat", "Affirmative", "Negative"]
const SECTORS = [4, 9, 0, -2, 2, 1, -3, 8, 10]
const CAPTIONS = ["Hold Position", "Affirmative", "Move Out", "Global Chat", "Need Backup", "Enemy Spotted", "Team Chat", "Retreat", "Negative"]
const SECTOR_BOUNDARIES = [18,54,90,138,180,222,270,306,342]
var game
var active = false
var selection = -1
var direction = Vector2.ZERO
var font
var cooldown = 0.0
var sector = -1
var stick_selected = false
var art = []
var panel_style
var cancel_font
var typing
const CONSOLE_HOLD_MS = 350
var right_pending = false
var right_started_ms = 0

func aiming():
	return game.player.aim_held or game.player.aim_toggled or Input.is_action_pressed("aim"+game.player.keys)

func gameplay_ready():
	return not game.player.typing_input_active() and not game.player.menu_open and not game.game_mode_manager.results.active and not game.hud.chat_active

func handle_console_dpad(event,platform=""):
	if not preload("res://scripts/console_policy.gd").client_only(platform) or not event is InputEventJoypadButton: return false
	if not event.button_index in [JOY_DPAD_LEFT,JOY_DPAD_RIGHT]: return false
	if aiming():
		right_pending=false
		return false # Leave L + D-pad to the player's lean handler.
	if event.button_index==JOY_DPAD_LEFT:
		if event.pressed and gameplay_ready() and game.player.health>0:
			game.player.flick_active_weapon(-1)
			get_tree().set_input_as_handled()
			return true
		return false
	if event.pressed and gameplay_ready():
		right_pending=true
		right_started_ms=OS.get_ticks_msec()
		get_tree().set_input_as_handled()
		return true
	if not event.pressed and right_pending:
		var tap=OS.get_ticks_msec()-right_started_ms<CONSOLE_HOLD_MS
		right_pending=false
		if tap and gameplay_ready() and game.player.health>0: game.player.flick_active_weapon(1)
		get_tree().set_input_as_handled()
		return true
	return false

static func command_list():
	return COMMANDS + EXTRA_COMMANDS

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	font = load("res://assets/ui/original/moh_11.fnt")
	cancel_font = load("res://assets/ui/original/communication/moh_8.fnt")
	for i in range(29):
		art.append(load("res://assets/ui/original/communication/command_%02d.png" % i))
	panel_style = StyleBoxFlat.new()
	panel_style.bg_color = Color(0.28,0.28,0.26,0.62)
	panel_style.border_color = Color(0.40,0.40,0.37,0.68)
	panel_style.set_border_width_all(1)
	panel_style.set_corner_radius_all(4)
	visible = false
	typing = preload("res://scripts/radial_chat.gd").new()
	typing.game = game
	# A sibling stays visible when the command wheel closes.
	get_parent().call_deferred("add_child",typing)

func open_wheel():
	if aiming(): return false
	if cooldown > 0.0 or game.player.typing_input_active() or game.player.menu_open or (is_instance_valid(game.freecam) and game.freecam.is_active) or game.hud.chat_active:
		return false
	active = true
	visible = true
	selection = -1
	sector = -1
	stick_selected = false
	direction = Vector2.ZERO
	game.player.menu_open = true
	update()
	return true

func close_wheel(send = true):
	if not active: return
	active = false
	visible = false
	game.player.menu_open = false
	if send and sector >= 0:
		if selection >= 0:
			game.network_session.request_quick_communication(selection)
			cooldown = 2.0
		elif selection in [-2, -3]:
			typing.open(selection == -3)

func select_direction(value):
	direction = value
	sector = -1
	if value.length() >= 24:
		var angle = fposmod(rad2deg(value.angle())+90.0,360.0)
		sector = 0
		for i in range(8):
			if angle >= SECTOR_BOUNDARIES[i] and angle < SECTOR_BOUNDARIES[i+1]:
				sector = i+1
				break
	selection = SECTORS[sector] if sector >= 0 else -1
	update()

func _process(delta):
	cooldown = max(0.0, cooldown-delta)
	if right_pending:
		if aiming() or not gameplay_ready() or not Input.is_action_pressed("quick_communication"+game.player.keys): right_pending=false
		elif OS.get_ticks_msec()-right_started_ms>=CONSOLE_HOLD_MS:
			right_pending=false
			open_wheel()
	if not active: return
	if game.game_mode_manager.results.active or aiming():
		close_wheel(false)
		return
	var stick = Vector2(Input.get_joy_axis(game.player.pad,2), Input.get_joy_axis(game.player.pad,3))
	if stick.length() > 0.3:
		stick_selected = true
		select_direction(stick*150)
	elif stick_selected:
		select_direction(Vector2.ZERO)
		stick_selected = false

func _input(event):
	if active and event.is_action_pressed("aim"): close_wheel(false)
	if handle_console_dpad(event): return
	if event.is_action_pressed("quick_communication"):
		if open_wheel(): get_tree().set_input_as_handled()
	elif active:
		if event.is_action_released("quick_communication"):
			close_wheel()
		elif event.is_action_pressed("ui_cancel"):
			close_wheel(false)
		elif event is InputEventMouseMotion:
			stick_selected = false
			select_direction((direction+event.relative).clamped(180))
		elif event.is_action_pressed("ui_up"): select_direction(Vector2.UP*150)
		elif event.is_action_pressed("ui_down"): select_direction(Vector2.DOWN*150)
		elif event.is_action_pressed("ui_left"): select_direction(Vector2.LEFT*150)
		elif event.is_action_pressed("ui_right"): select_direction(Vector2.RIGHT*150)
		get_tree().set_input_as_handled()

func _draw():
	if not active: return
	var s = min(rect_size.x/480.0,rect_size.y/272.0)
	var origin = (rect_size-Vector2(480,272)*s)*0.5
	draw_set_transform(origin,0,Vector2.ONE*s)
	# Native 480x272 coordinates measured from the retail recording. The
	# previous reconstruction placed the complete wheel 35 pixels too low.
	draw_style_box(panel_style,Rect2(80,69,322,158))
	draw_texture_rect(art[28],Rect2(240,12,90,180),false)
	draw_set_transform(origin+Vector2(480,0)*s,0,Vector2(-s,s))
	draw_texture_rect(art[28],Rect2(240,12,90,180),false)
	draw_set_transform(origin,0,Vector2.ONE*s)
	for angle in SECTOR_BOUNDARIES:
		var boundary = deg2rad(float(angle)-90.0)
		var edge = Vector2(cos(boundary),sin(boundary))
		var side = Vector2(-edge.y,edge.x)*0.45
		var inner = Vector2(240,102)+edge*30
		var outer = Vector2(240,102)+edge*84
		draw_colored_polygon(PoolVector2Array([inner-side,outer-side,outer+side,inner+side]),Color(0,0,0,0.65))
	var icon_ids = [10,14,8,11,13,7,6,9,12]
	var icon_positions = [Vector2(230,30),Vector2(264,42),Vector2(283,72),Vector2(282,108),Vector2(248,144),Vector2(201,143),Vector2(171,109),Vector2(172,72),Vector2(193,43)]
	for i in range(9):
		if i != sector:
			draw_texture(art[icon_ids[i]],icon_positions[i],Color(1,1,1,0.58))
	if sector >= 0:
		var selected_ids = [16,17,19,20,21,22,23,24,25]
		var selected_positions = [Vector2(212,17),Vector2(250,23),Vector2(263,54),Vector2(258,100),Vector2(238,124),Vector2(179,124),Vector2(152,100),Vector2(152,53),Vector2(172,23)]
		draw_texture(art[selected_ids[sector]],selected_positions[sector])
	draw_texture(art[0 if sector < 0 else 18],Vector2(205,67))
	_text("CANCEL",Vector2(240,102),Color(0.10,0.10,0.06) if sector < 0 else Color(0.84,0.76,0.35),1.0,cancel_font)
	# Original cap/rail art retains the metal edge, screw and inner shadow.
	draw_texture_rect(art[1],Rect2(112,191,14,18),false)
	draw_texture_rect(art[2],Rect2(126,191,226,18),false)
	draw_set_transform(origin+Vector2(480,0)*s,0,Vector2(-s,s))
	draw_texture_rect(art[1],Rect2(112,191,14,18),false)
	draw_set_transform(origin,0,Vector2.ONE*s)
	_text(CAPTIONS[sector] if sector >= 0 else "Cancel",Vector2(240,200),Color(0.91,0.84,0.43),1.0,font)
	draw_set_transform(Vector2.ZERO,0,Vector2.ONE)

func _text(text, position, color, size_factor, text_font):
	var s = min(rect_size.x/480.0,rect_size.y/272.0)
	var origin = (rect_size-Vector2(480,272)*s)*0.5
	draw_set_transform(origin+position*s,0,Vector2.ONE*s*size_factor)
	draw_string(text_font,preload("res://scripts/comms_text.gd").offset(text_font,text),text,color)
	draw_set_transform(origin,0,Vector2.ONE*s)
