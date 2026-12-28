extends Control
# Retail-style multi-tap keyboard. Network chat still goes through the host.
const GROUPS = ["GHI3", "JKL4", "MNO5", "PQRS6", "TUV7", "WXYZ8", ".,?!9", "*#@_0", "ABC1", "DEF2"]
const MULTITAP_SECONDS = 0.8
var game
var active = false
var draft = ""
var caret = 0
var sector = -1
var direction = Vector2.ZERO
var pending_group = -1
var pending_index = 0
var pending_time = 0.0
var stick_selected = false
var art = []
var font
var small_font
var panel

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	font = load("res://assets/ui/original/moh_11.fnt")
	small_font = load("res://assets/ui/original/communication/moh_8.fnt")
	for i in range(37): art.append(load("res://assets/ui/original/communication/keyboard_%02d.png" % i))
	panel = StyleBoxFlat.new()
	panel.bg_color = Color(0.28,0.28,0.26,0.62)
	panel.border_color = Color(0.4,0.4,0.37,0.68)
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(4)
	visible = false

func open(team_only):
	draft = ""
	caret = 0
	sector = -1
	direction = Vector2.ZERO
	commit()
	active = true
	visible = true
	game.hud.chat_team_only = team_only
	game.hud.chat_active = true
	game.player.clear_typing_gameplay_input()
	game.player.menu_open = true
	update()

func close():
	if not active: return
	active = false
	visible = false
	game.hud.chat_active = false
	game.player.menu_open = false
	commit()

func commit():
	pending_group = -1
	pending_time = 0.0

func insert(value):
	commit()
	if draft.length() >= 120: return
	draft = draft.substr(0,caret)+value+draft.substr(caret)
	caret += value.length()
	update()

func select():
	if sector < 0:
		commit()
		game.hud.send_chat(draft)
		draft = ""
		caret = 0
	else:
		var group = GROUPS[sector]
		if pending_group == sector and pending_time > 0 and caret > 0:
			pending_index = (pending_index+1)%group.length()
			draft = draft.substr(0,caret-1)+group.substr(pending_index,1)+draft.substr(caret)
		elif draft.length() < 120:
			pending_index = 0
			draft = draft.substr(0,caret)+group.substr(0,1)+draft.substr(caret)
			caret += 1
		pending_group = sector
		pending_time = MULTITAP_SECONDS
	update()

func erase():
	commit()
	if caret > 0:
		draft = draft.substr(0,caret-1)+draft.substr(caret)
		caret -= 1
	update()

func move_cursor(amount):
	commit()
	caret = int(clamp(caret+amount,0,draft.length()))
	update()

func select_direction(value):
	direction = value
	sector = int(floor(fposmod(rad2deg(value.angle())+108.0,360.0)/36.0)) if value.length() >= 24 else -1
	update()

func _process(delta):
	if not active: return
	if not game.hud.chat_active or game.game_mode_manager.results.active:
		close()
		return
	pending_time = max(0.0,pending_time-delta)
	var stick = Vector2(Input.get_joy_axis(game.player.pad,2),Input.get_joy_axis(game.player.pad,3))
	if stick.length() > 0.3:
		stick_selected = true
		select_direction(stick*150)
	elif stick_selected:
		select_direction(Vector2.ZERO)
		stick_selected = false

func _input(event):
	if not active: return
	if event is InputEventJoypadButton and event.pressed:
		var button = event.button_index
		if OS.get_name() == "Switch" and button in [0,1]: button = 1-button
		match button:
			0: select()
			1: insert(" ")
			2: erase()
			3: close()
			4: move_cursor(-1)
			5: move_cursor(1)
	elif event is InputEventMouseMotion:
		stick_selected = false
		select_direction((direction+event.relative).clamped(180))
	elif event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT: select()
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.scancode:
			KEY_ESCAPE: close()
			KEY_ENTER, KEY_KP_ENTER: select()
			KEY_BACKSPACE: erase()
			KEY_SPACE: insert(" ")
			KEY_LEFT: move_cursor(-1)
			KEY_RIGHT: move_cursor(1)
			KEY_UP: select_direction(Vector2.UP*150)
			KEY_DOWN: select_direction(Vector2.ZERO)
			_:
				if event.unicode >= 32 and event.unicode < 127: insert(char(event.unicode))
	get_tree().set_input_as_handled()

func text(value, position, color, text_font):
	draw_string(text_font,Vector2(position.x-text_font.get_string_size(value).x/2,position.y),value,color)

func _draw():
	if not active: return
	var scale = min(rect_size.x/480.0,rect_size.y/272.0)
	var origin = (rect_size-Vector2(480,272)*scale)*0.5
	draw_set_transform(origin,0,Vector2.ONE*scale)
	draw_style_box(panel,Rect2(80,69,322,158))
	draw_texture_rect(art[30],Rect2(240,12,90,180),false)
	draw_set_transform(origin+Vector2(480,0)*scale,0,Vector2(-scale,scale))
	draw_texture_rect(art[30],Rect2(240,12,90,180),false)
	draw_set_transform(origin,0,Vector2.ONE*scale)
	var plain = [18,17,16,15,14,13,12,21,20,19]
	var gold = [23,24,25,26,27,28,33,29,31,32]
	for i in range(10):
		var angle = i*TAU/10.0
		var centre = Vector2(240,102)+Vector2.UP.rotated(angle)*(52 if i == sector else 62)
		var texture = art[gold[i] if i == sector else plain[i]]
		draw_texture(texture,centre-texture.get_size()*0.5,Color.white if i == sector else Color(1,1,1,0.55))
	draw_texture(art[35 if sector < 0 else 34],Vector2(205,67))
	draw_string(small_font,Vector2(240,102)+preload("res://scripts/comms_text.gd").offset(small_font,"SEND"),"SEND",Color(0.1,0.1,0.06) if sector < 0 else Color(0.84,0.76,0.35))
	draw_texture_rect(art[8],Rect2(96,191,288,18),false)
	draw_texture_rect(art[36],Rect2(83,191,17,18),false)
	draw_set_transform(origin+Vector2(480,0)*scale,0,Vector2(-scale,scale))
	draw_texture_rect(art[36],Rect2(83,191,17,18),false)
	draw_set_transform(origin,0,Vector2.ONE*scale)
	# Keep the caret visible even when inserting into a long message.
	var first = 0
	while font.get_string_size(draft.substr(first,caret-first)).x > 260 and first < caret:
		first += 1
	var shown = draft.substr(first)
	while font.get_string_size(shown).x > 278: shown = shown.substr(0,shown.length()-1)
	var x = 240-font.get_string_size(shown).x/2
	var vertical = preload("res://scripts/comms_text.gd").offset(font,shown).y
	draw_string(font,Vector2(x,200+vertical),shown,Color(0.91,0.84,0.43))
	var cursor_x = x+font.get_string_size(draft.substr(first,max(0,caret-first))).x
	draw_texture(art[11],Vector2(cursor_x,196))
	var white = Color(0.94,0.94,0.91)
	for hint in [["CLOSE",Vector2(140,171),2,Vector2(160,163)],["SELECT",Vector2(150,183),1,Vector2(174,175)],["DELETE",Vector2(332,171),3,Vector2(305,163)],["SPACE",Vector2(324,183),4,Vector2(295,175)]]:
		text(hint[0],hint[1],white,small_font)
		if OS.get_name() == "Switch":
			text(["","A","X","Y","B"][hint[2]],hint[3]+Vector2(4,8),white,small_font)
		else: draw_texture_rect(art[hint[2]],Rect2(hint[3],Vector2(9,9)),false)
	draw_texture_rect(art[6],Rect2(178,212,20,11),false)
	draw_texture_rect(art[5],Rect2(202,212,20,11),false)
	text("MOVE CURSOR",Vector2(273,221),white,small_font)
	draw_set_transform(Vector2.ZERO,0,Vector2.ONE)
