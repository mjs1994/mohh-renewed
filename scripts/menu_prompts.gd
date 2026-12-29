extends Reference
const Ink = preload("res://scripts/comms_text.gd")

static func draw_at(canvas,font,value,center,scale_factor,color):
	canvas.draw_set_transform(center,0,Vector2.ONE*scale_factor)
	canvas.draw_string(font,Ink.offset(font,value),value,color)
	canvas.draw_set_transform(Vector2.ZERO,0,Vector2.ONE)

static func touch_device():
	return OS.has_feature("Android") or OS.has_feature("iOS") or OS.get_environment("MOHH_FORCE_TOUCH") == "1"
static func touch_prompts():
	return touch_device() and Input.get_connected_joypads().empty()
const Inks = {"idle": Color(0.72,0.72,0.68), "hot": Color(0.96,0.95,0.92)}
const KEYS = {"BACK":"ESC","RANDOMIZE":"F","RESET DEFAULTS":"F5","CONTINUE":"ENTER","QUIT":"ESC"}
const WASD = {"ui_left":KEY_A,"ui_right":KEY_D,"ui_up":KEY_W,"ui_down":KEY_S}
# True while the player is using a mouse and keyboard (scripts/input_device.gd keeps track): menus then show buttons to click instead of controller prompts.
static func mouse_ui(who = null): # who: any node of the asking menu; in split screen every seat has its own answer
	if OS.get_name() in ["Vita","PSVita","Switch"] or touch_device(): return false
	if who is Node and who.is_inside_tree() and who.get_viewport().has_meta("pad"): return not who.get_viewport().get_meta("pad")
	if Engine.has_meta("menu_pad"): return not Engine.get_meta("menu_pad")
	return Input.get_connected_joypads().empty()
# Keys are read by where they sit, not by what is printed on them, so AZERTY plays on ZQSD. For a letter key this gives the
# US letter of its place; other keys (and made-up events without a place) keep their own code.
static func key_at(event):
	if event.physical_scancode != 0 and event.scancode >= KEY_A and event.scancode <= KEY_Z: return event.physical_scancode
	return event.scancode
static func pressed(event,action):
	return event.is_action_pressed(action) or (event is InputEventKey and event.pressed and not event.echo and key_at(event) == WASD.get(action,-1))
static func clicked(event): return event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT

# The row of buttons in the top right corner, last name furthest right.
static func button_boxes(names):
	var boxes = []
	var right_edge = 936
	for i in range(names.size()-1,-1,-1):
		var width = 236 if names[i] == "RESET DEFAULTS" else (190 if names[i] in ["RANDOMIZE","CONTINUE"] else 132)
		boxes.push_front(Rect2(right_edge-width,28,width,34))
		right_edge -= width+12
	return boxes
static func button_at(names,point,who = null):
	if mouse_ui(who):
		var boxes = button_boxes(names)
		for i in range(names.size()):
			if boxes[i].has_point(point): return names[i]
	return ""
static func buttons(canvas,names):
	if not mouse_ui(canvas): return
	var font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt")
	var small = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/communication/moh_8.fnt")
	var boxes = button_boxes(names)
	var over = button_at(names,canvas.get_local_mouse_position(),canvas)
	for i in range(names.size()):
		var box = boxes[i]
		var hot = over == names[i]
		canvas.draw_rect(box,Color(0.56,0.55,0.50,0.75) if hot else Color(0.05,0.055,0.05,0.72))
		canvas.draw_rect(box,Inks.hot if hot else Color(0.65,0.65,0.59,0.8),false,1.5)
		var key = KEYS.get(names[i],"")
		var key_width = Ink.bounds(small,key).size.x*1.5
		draw_at(canvas,small,key,Vector2(box.end.x-10-key_width/2,box.position.y+17),1.5,Inks.hot if hot else Color(0.62,0.62,0.57))
		draw_at(canvas,font,names[i],Vector2(box.position.x+(box.size.x-key_width-10)/2,box.position.y+17),1.5,Inks.hot)

# Every tab side by side, so that each can be pointed at. The controller's carousel only shows the neighbours.
static func tab_row(canvas,font,labels,selected,top,alpha=1.0):
	for i in range(labels.size()):
		var box = Rect2(i*960.0/labels.size(),top,960.0/labels.size(),42)
		if i == selected:
			canvas.draw_rect(box,Color(0.60,0.60,0.57,0.35*alpha))
			for x in [box.position.x,box.end.x]: canvas.draw_line(Vector2(x,top),Vector2(x,top+42),Color(0.94,0.94,0.91,alpha))
		var color = Inks.hot if i == selected else Inks.idle
		color.a = alpha
		var ink = Ink.bounds(font,labels[i])
		var factor = min(1.6 if i == selected else 1.3,(box.size.x-20)/max(1.0,ink.size.x))
		# Heights are centred on a plain capital, or the tail of the Q would lift QUIT above its neighbours.
		canvas.draw_set_transform(box.position+box.size/2,0,Vector2.ONE*factor)
		canvas.draw_string(font,Vector2(-ink.position.x-ink.size.x/2,Ink.offset(font,"H").y),labels[i],color)
		canvas.draw_set_transform(Vector2.ZERO,0,Vector2.ONE)
static func tab_at(point,top,count):
	return int(point.x*count/960) if Rect2(0,top,960,42).has_point(point) else -1

static func touch_button(canvas,font,text,center_y,register_back):
	# Touch devices get a real button instead of a controller glyph prompt.
	var rect = Rect2(800, center_y - 13, 150, 26)
	canvas.draw_rect(rect, Color(0.08, 0.09, 0.08, 0.82))
	canvas.draw_rect(rect, Color(0.94, 0.94, 0.91, 0.9), false, 1.5)
	draw_at(canvas, font, text, Vector2(rect.position.x + rect.size.x / 2, center_y), 1.3, Color(0.94, 0.94, 0.91))
	if register_back:
		var xform = canvas.get_global_transform_with_canvas()
		var a = xform.xform(rect.position)
		var b = xform.xform(rect.position + rect.size)
		Engine.set_meta("touch_back_prompt", {"rect": Rect2(a, b - a), "stamp": OS.get_ticks_msec()})
static func right(canvas,font,icons,text,glyph,center_y,text_scale=1.0,icon_scale=1.0):
	if touch_prompts():
		# Only back/continue/quit become buttons; select/reset/randomize hints are controller-only.
		if glyph == "C" or text in ["CONTINUE", "QUIT", "BACK"]:
			touch_button(canvas, font, text, center_y, glyph == "C" and text == "BACK")
		return
	if mouse_ui(): return
	var color=Color(0.94,0.94,0.91)
	var width=Ink.bounds(font,text).size.x*text_scale
	draw_at(canvas,font,text,Vector2(904-width/2,center_y),text_scale,color)
	draw_at(canvas,icons,glyph,Vector2(923,center_y),icon_scale,color)

static func centered(canvas,font,icons,text,glyph,box,text_scale=1.0,icon_scale=1.0):
	var color=Color(0.94,0.94,0.91)
	var text_width=Ink.bounds(font,text).size.x*text_scale
	var icon_width=Ink.bounds(icons,glyph).size.x*icon_scale if glyph!="" else 16.0
	var start=box.position.x+(box.size.x-text_width-icon_width-10)/2
	var center_y=box.position.y+box.size.y/2
	if glyph!="": draw_at(canvas,icons,glyph,Vector2(start+icon_width/2,center_y),icon_scale,color)
	else:
		for side in [-1,1]:
			var c=Vector2(start+icon_width/2+side*6,center_y)
			canvas.draw_colored_polygon(PoolVector2Array([c+Vector2(side*3,0),c+Vector2(-side*2,-4),c+Vector2(-side*2,4)]),color)
	draw_at(canvas,font,text,Vector2(start+icon_width+10+text_width/2,center_y),text_scale,color)
