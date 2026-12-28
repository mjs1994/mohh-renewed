extends Control
# The officer's letter before a mission: Heroes types it over the soldier's file, Heroes 2 shows it on paper with a photo.
signal read
const Data = preload("res://scripts/campaign_data.gd")
const Prompts = preload("res://scripts/menu_prompts.gd")
const TYPING = 42.0 # letters a second
var game
var id = ""
var style = "h1"
var pages = []
var page = 0
var typed = 0.0
var pen = preload("res://scripts/menu_pen.gd").new()

func _init(): pause_mode = PAUSE_MODE_PROCESS

func set_mission(which):
	id = str(which)
	style = Data.game_of(id)
	var letter = Data.letter(id)
	if letter.empty(): return false
	pen.game = style
	pages = []
	if style == "h1":
		for part in letter: pages.append(PoolStringArray(pen.lines("moh_11", part, 453)).join("\n"))
	else:
		# The first page shares its room with the photo, the others hold six lines.
		var lines = pen.lines("typewriter_13", letter[0], 386)
		while lines.size() > 0:
			var room = 7 if pages.empty() else 6
			pages.append(PoolStringArray(lines.slice(0, min(room, lines.size()) - 1)).join("\n"))
			lines = lines.slice(room, lines.size() - 1) if lines.size() > room else []
			while not lines.empty() and lines[0] == "": lines.pop_front()
	return true

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func _exit_tree(): get_tree().paused = false

func _process(delta):
	typed += delta * TYPING
	update()

func _whole(): return style == "h2" or typed >= pages[page].length()

func next():
	if not _whole():
		typed = 100000.0
		return
	page += 1
	typed = 0.0
	if page < pages.size(): return
	page = pages.size() - 1
	close()

func close():
	set_process_input(false)
	get_tree().paused = false
	preload("res://scripts/mouse_helper.gd").capture_mouse()
	emit_signal("read")
	queue_free()

func _input(event):
	if event is InputEventMouse: event = preload("res://scripts/display_layout.gd").local_mouse_event(self, event)
	var nintendo = OS.get_name() == "Switch"
	var accept = (event is InputEventJoypadButton and event.pressed and event.button_index == (JOY_BUTTON_1 if nintendo else JOY_BUTTON_0)) or (event is InputEventKey and event.pressed and not event.echo and event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE])
	var skip = (event is InputEventJoypadButton and event.pressed and event.button_index in [JOY_BUTTON_0 if nintendo else JOY_BUTTON_1, JOY_BUTTON_3, JOY_START]) or (event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_ESCAPE)
	if Prompts.clicked(event):
		var spot = pen.at(event.position)
		if spot != null and spot[1] == "cancel": skip = true
		else: accept = true
	if accept or skip:
		if is_instance_valid(game): game.audio_manager.play_ui("confirm")
		if skip: close()
		else: next()
	get_tree().set_input_as_handled()

func _draw():
	pen.begin(self, style)
	pen.cover(Color.black)
	var last = page == pages.size() - 1
	if style == "h1":
		pen.draw("end%d" % preload("res://scripts/campaign_pages_h1.gd").HEROES[preload("res://scripts/campaign_pages_h1.gd").campaign_of(id)], 0, 0, Color(0.5, 0.5, 0.5))
		var y = 85.0 if pages[page].split("\n").size() < 9 else 40.0
		for line in pages[page].left(int(min(typed, pages[page].length()))).split("\n"):
			pen.words("moh_11", line, 20, y, Color8(226, 226, 226))
			y += 12.7
		if _whole():
			pen.draw("next", 16, 247, Color(1, 1, 1, 0.6 + 0.4 * sin(OS.get_ticks_msec() / 160.0)))
		pen.prompts([["CONTINUE", "accept"], ["SKIP", "cancel"]])
	else:
		pen.draw("letter", 0, 0)
		if page == 0: pen.draw("lvmp00" + str((int(Data.place(id)) - 1) % 7 + 1), 283, 4)
		var y = 94.0
		for line in pages[page].split("\n"):
			pen.words("typewriter_13", line, 49, y, pen.DARK)
			y += 15.0
		pen.prompts([["CONTINUE" if last else "NEXT", "accept"], ["SKIP", "cancel"]], 230, pen.DARK, 35)
	pen.finish()
