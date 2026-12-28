extends Control
# One of the original campaign films over the whole screen (tools/export_campaign_films.py): a video on the desktops and Android, a
# flipbook with its own sound on the consoles. Any button ends it, as Start does in the originals.
signal done
signal skipped # shared: this player agrees to skip
const FOLDER = "res://assets/films/"
const LEAD = 0.4 # the press that started the film must not end it
var game
var video
var book
var sound
var clock = 0.0
var length = 0.0
var music
var over = false
var shared = false # with others (shared_film.gd): a press is a vote, and the film stays until it is closed
var votes = [0, 0]
var voted = false
var pen = preload("res://scripts/menu_pen.gd").new()

static func flipbook(): return OS.get_name() in ["Vita", "PSVita", "Switch"] or OS.get_environment("MOHH_FORCE_FLIPBOOK") == "1" or not ClassDB.class_exists("VideoPlayer")
static func exists(name):
	if flipbook(): return File.new().file_exists(FOLDER + name + ".bin")
	return ResourceLoader.exists(FOLDER + name + ".ogv")

func _init(): pause_mode = PAUSE_MODE_PROCESS

func open(name):
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	pen.game = "h2" if str(name).begins_with("h2") else "h1"
	if flipbook():
		book = preload("res://scripts/menu_flipbook.gd").new()
		if not book.open(FOLDER + name + ".bin"): return false
		length = book.count() / book.rate
		if ResourceLoader.exists(FOLDER + name + ".ogg"):
			sound = AudioStreamPlayer.new()
			sound.stream = load(FOLDER + name + ".ogg")
			sound.stream.loop = false
			add_child(sound)
	else:
		video = ClassDB.instance("VideoPlayer")
		video.stream = load(FOLDER + name + ".ogv")
		if video.stream == null: return false
		video.visible = false
		add_child(video)
	return true

func _ready():
	if OS.get_name() in ["Vita", "PSVita"]: OS.keep_screen_on = true
	music = game.audio_manager.music_player if is_instance_valid(game) else null
	if is_instance_valid(music): music.stream_paused = true
	if is_instance_valid(game) and game.seat > 0: # split screen: heard once
		if sound != null: sound.volume_db = -80.0
		if video != null: video.volume_db = -80.0
	if sound != null: sound.play()
	if video != null: video.play()

func _exit_tree():
	if OS.get_name() in ["Vita", "PSVita"]: OS.keep_screen_on = false
	if is_instance_valid(music): music.stream_paused = false

func _process(delta):
	clock += delta
	if book != null:
		# The sound leads; pictures that come too late are left out.
		if sound != null and sound.playing: clock = max(clock - delta, sound.get_playback_position())
		if clock >= length:
			end()
			return
		book.show(int(clock * book.rate))
	elif clock > 1.0 and not video.is_playing():
		end()
		return
	update()

func end():
	if over: return
	_stop()
	emit_signal("done")
	if shared: update() # black until the others are ready
	else: close()

func close():
	if not over: _stop()
	set_process_input(false)
	queue_free()

func _stop():
	over = true
	if video != null: video.stop()
	if sound != null: sound.stop()
	set_process(false)

func _input(event):
	var pressed = (event is InputEventKey and event.pressed and not event.echo) or (event is InputEventJoypadButton and event.pressed and not event.button_index in [JOY_DPAD_UP, JOY_DPAD_DOWN, JOY_DPAD_LEFT, JOY_DPAD_RIGHT]) or preload("res://scripts/menu_prompts.gd").clicked(event)
	get_tree().set_input_as_handled()
	if not pressed or clock <= LEAD: return
	if not shared: end()
	elif not voted and not over:
		voted = true
		emit_signal("skipped")
		update()

func _draw():
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color.black)
	var picture = book.newer if book != null else video.get_video_texture()
	if not over and picture != null and picture.get_width() > 0: draw_texture_rect(picture, Rect2(0, 0, 960, 544), false)
	if clock < 3.0 or shared:
		pen.begin(self, pen.game)
		var text = "SKIP"
		if shared: text = "%s  %d/%d" % ["WAITING" if voted or over else "SKIP", votes[0], max(1, votes[1])]
		pen.prompts([[text, "cancel"]])
		pen.finish()
