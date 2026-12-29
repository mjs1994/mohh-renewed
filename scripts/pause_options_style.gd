extends Reference
const OPTIONS_FONT = preload("res://assets/ui/original/options/moh_10.fnt")
const HINT_FONT = preload("res://assets/ui/original/communication/moh_8.fnt")

# One plain sentence per setting, keyed by settings_platform.gd row id (-1 is Done). The box holds three lines.
const HELP = {
	-1: "Saves your changes and takes you back to the previous screen.",
	0: "Flips the vertical look controls, so that pushing up looks down and pushing down looks up.",
	1: "Sets how quickly your view turns when you are not aiming.",
	2: "Sets how quickly your view turns while you are aiming down the sights.",
	3: "Sets how quickly your view turns while you are looking through a scope.",
	4: "Chooses whether you hold the aim button to keep aiming or press it once to start and again to stop.",
	5: "Sets how wide your view is, with higher numbers showing more of the world around you.",
	8: "Shows the current frame rate in the corner of the screen, both in the menus and during matches.",
	9: "Sets how heavily it rains on wet maps, or turns the rain off altogether.",
	10: "Stops rain from falling through roofs and walls, at the cost of a little performance.",
	11: "Sets how far into the distance the map is drawn, with shorter distances running faster on some maps.",
	13: "Saves performance timings to a log file while you play, which helps to track down slow spots afterwards.",
	15: "Sets how many times a second movement and physics are worked out, with lower numbers running faster but feeling less responsive.",
	16: "Skips scenery that you cannot see, either in sections or by checking what is hidden behind buildings, so that the game runs faster.",
	17: "Sets how far you have to push the movement stick before you start to move, which stops a worn stick from drifting.",
	18: "Sets how far you have to push the look stick before your view starts to turn, which stops a worn stick from drifting.",
	19: "Lets patrolling soldiers more than 40 metres away make decisions less often, so that the game runs faster.",
	21: "Switches between full screen and a window, which you can also do at any time by pressing F11.",
	22: "Sets how quickly the controller turns your view when you are not aiming, without affecting the mouse.",
	23: "Sets how quickly the controller turns your view while you are aiming down the sights.",
	24: "Sets how quickly the controller turns your view while you are looking through a scope.",
	25: "Sets how far you zoom in when aiming down the sights, with lower numbers bringing targets closer.",
	26: "Slows your aim near enemies and gently pulls it towards them as you start aiming with a controller.",
	27: "Sets how sharp the picture is, with lower percentages running faster but making everything look blockier.",
	28: "Sets how often the other soldiers' animations update, with lower numbers running faster but looking choppier.",
	29: "Shows the decorative smoke that rises from chimneys, without affecting the smoke from weapons and explosions.",
	30: "Turns down several visual and gameplay settings at once for extra speed, then restores your own choices when you switch it off.",
	31: "Shows your weapon and hands on screen, which you can turn off for a little extra speed without changing how you shoot.",
	32: "Shows detailed textures on walls and ground, which you can swap for plain colours so that the game runs faster.",
	33: "Skips drawing soldiers who are behind you or too far away to see, so that the game runs faster.",
	34: "Tests each way of hiding unseen scenery for about 78 seconds in an offline match, then saves the results and restores your setting.",
	35: "Shows the names of nearby players above their heads, without affecting the radar or the scoreboard.",
	36: "Limits how many frames are drawn each second, with Unlimited also turning off VSync, which may cause tearing.",
	39: "Fires for you while an enemy is under the crosshair and reloads an empty gun. Grenades and rockets keep the button.",
	38: "Draws the world in the PSP's own low resolution for a more authentic look, while menus and the display stay sharp.",
	37: "Makes the picture look as though it is on a PSP screen or an old CRT television, or leaves it clean when switched off.",
}

static func label(canvas,value,position,color,centred = false,small = false):
	var text_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/communication/moh_8.fnt" if small else "res://assets/ui/original/options/moh_10.fnt")
	var scale = 1.5 if small else 2.0
	canvas.draw_set_transform(position,0,Vector2.ONE*scale)
	canvas.draw_string(text_font,Vector2(-text_font.get_string_size(value).x/2 if centred else 0,0),value,color)
	canvas.draw_set_transform(Vector2.ZERO,0,Vector2.ONE)

static func small_brackets(canvas,box):
	for corner in [box.position,Vector2(box.end.x,box.position.y),box.end,Vector2(box.position.x,box.end.y)]:
		var dx = 1 if corner.x == box.position.x else -1
		var dy = 1 if corner.y == box.position.y else -1
		canvas.draw_line(corner,corner+Vector2(dx*5,0),Color(0.94,0.94,0.91))
		canvas.draw_line(corner,corner+Vector2(0,dy*5),Color(0.94,0.94,0.91))

static func degrees(canvas,value,centre,baseline,color):
	var options_font=preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt")
	var number = value.trim_suffix("o")
	var width = options_font.get_string_size(number).x*2
	var small_width = options_font.get_string_size("o").x*1.2
	var left = centre-(width+small_width+2)*0.5
	label(canvas,number,Vector2(left,baseline),color)
	canvas.draw_set_transform(Vector2(left+width+2,baseline-10),0,Vector2(1.2,1.2))
	canvas.draw_string(options_font,Vector2.ZERO,"o",color)
	canvas.draw_set_transform(Vector2.ZERO,0,Vector2.ONE)

static func draw(canvas, _font, labels, values, selected, editing, sliders, canonical_selected = -2, start = -1):
	var white = Color(0.94, 0.94, 0.91)
	if start < 0: start = int(clamp(selected - 2, 0, max(0, labels.size() - 5)))
	var done = Rect2(50, 138, 888, 32)
	canvas.draw_rect(done, Color(0.03, 0.055, 0.075, 0.7))
	if selected == -1:
		canvas.draw_rect(done, Color(0.48, 0.53, 0.57, 0.28))
		small_brackets(canvas,done)
	canvas.draw_line(done.position, Vector2(938, 138), Color(0.65, 0.72, 0.76, 0.8))
	canvas.draw_line(Vector2(50, 170), Vector2(938, 170), Color(0.65, 0.72, 0.76, 0.8))
	label(canvas,"Done",Vector2(502,163),preload("res://scripts/menu_selection.gd").text(selected==-1),true)
	for row in range(5):
		var i = start + row
		if i >= labels.size():
			break
		var box = Rect2(50, 174 + row * 36, 888, 36)
		canvas.draw_rect(box,Color(0.02,0.02,0.02,0.25))
		canvas.draw_line(box.position, Vector2(938, box.position.y), Color(0.56, 0.54, 0.50, 0.45))
		if i == selected:
			canvas.draw_rect(box, Color(0.70, 0.69, 0.65, 0.38 if not editing else 0.52))
			small_brackets(canvas,box)
			var cy = box.position.y + 18
			canvas.draw_colored_polygon(PoolVector2Array([Vector2(684, cy), Vector2(696, cy - 6), Vector2(696, cy + 6)]), white)
			canvas.draw_colored_polygon(PoolVector2Array([Vector2(928, cy), Vector2(916, cy - 6), Vector2(916, cy + 6)]), white)
		var row_color=preload("res://scripts/menu_selection.gd").text(i==selected)
		var baseline = box.position.y + 27
		label(canvas,labels[i],Vector2(64,baseline),row_color)
		if sliders.has(i):
			canvas.draw_rect(Rect2(708, box.position.y + 11, 190, 14), Color(0.35, 0.37, 0.32, 0.6))
			canvas.draw_rect(Rect2(710, box.position.y + 13, 186 * sliders[i], 10), Color(0.35, 0.45, 0.30, 0.85))
		else:
			if labels[i] in ["Field of View","Aimed FOV"]: degrees(canvas,values[i],808,baseline,row_color)
			else: label(canvas,values[i],Vector2(808,baseline),row_color,true)
	canvas.draw_line(Vector2(50, 354), Vector2(938, 354), Color(0.56, 0.54, 0.50, 0.45))
	canvas.draw_rect(Rect2(22, 180, 8, 174), Color(0.52, 0.52, 0.49, 0.38))
	canvas.draw_rect(Rect2(22, 180 + start * 174.0 / labels.size(), 8, 174.0 * 5 / labels.size()), Color(0.88, 0.70, 0.15, 0.75))
	canvas.draw_rect(Rect2(76, 396, 808, 70), Color(0.64, 0.62, 0.59, 0.30))
	var help_index = selected if canonical_selected == -2 else canonical_selected
	var text = str(HELP.get(help_index, ""))
	# Advanced Vita controls retain canonical IDs after the existing settings.
	var help_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt")
	var lines = [""]
	for word in text.split(" "):
		var last = lines.size()-1
		if help_font.get_string_size(lines[last]+" "+word).x > 385: lines.append(word)
		else: lines[last] += (" " if lines[last] != "" else "")+word
	for i in range(lines.size()): label(canvas,lines[i],Vector2(480,442-(lines.size()-1)*10+i*22),white,true)

