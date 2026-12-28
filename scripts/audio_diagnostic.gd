extends Control

# Standalone: invokes the real audio manager without loading gameplay or ambience.
const AudioManager = preload("res://scripts/audio_manager.gd")
const SAMPLE = "res://assets/audio/h1_samples/sample_0096.wav"
const WEAPON = "smg_mp40_gun_geo"
const MODES = ["A: Legacy WAV / Master / 0 dB", "B: Legacy WAV / Dry SFX / 0 dB", "C: Legacy WAV / Current SFX / -2 dB", "D: Recovered stereo patch 244 / per shot / 2 seconds"]
var manager
var player
var status
var details
var mode = -1
var elapsed = 0.0
var shot_clock = 0.0
var sequence = false
var sequence_index = 0
var sequence_wait = -1.0
var checking = false
var check_index = 0
var check_wait = 0.0
var failures = []

func _ready():
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	manager = AudioManager.new()
	add_child(manager)
	player = AudioStreamPlayer.new()
	add_child(player)
	player.stream = manager.get_stream(SAMPLE)
	var background = ColorRect.new()
	background.color = Color(0.055, 0.07, 0.09)
	background.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	add_child(background)
	var margin = MarginContainer.new()
	margin.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	margin.add_constant_override("margin_left", 28)
	margin.add_constant_override("margin_right", 28)
	margin.add_constant_override("margin_top", 20)
	margin.add_constant_override("margin_bottom", 20)
	add_child(margin)
	var column = VBoxContainer.new()
	column.add_constant_override("separation", 12)
	margin.add_child(column)
	_label(column, "MP40 AUDIO - legacy sample 96 (A-C), recovered source report (D)")
	_label(column, "Keys 1-4 play one mode. 5 runs A-D with 2 seconds of silence. Space stops. Esc quits.")
	_label(column, "Use the same output device and Windows app volume as your browser. Start at a comfortable volume.")
	for i in range(MODES.size()):
		var button = Button.new()
		button.text = str(i + 1) + "   " + MODES[i]
		button.rect_min_size.y = 38
		button.connect("pressed", self, "_choose", [i])
		column.add_child(button)
	var all_button = Button.new()
	all_button.text = "5   Play A-D sequence"
	all_button.connect("pressed", self, "_start_sequence")
	column.add_child(all_button)
	var stop_button = Button.new()
	stop_button.text = "Stop (Space)"
	stop_button.connect("pressed", self, "_stop")
	column.add_child(stop_button)
	status = _label(column, "Ready - no sound plays automatically.")
	details = _label(column, "")
	if player.stream is AudioStreamSample:
		var stream = player.stream
		details.text = "Imported stream: %s Hz | %.3f s | format %s | stereo %s\nMaster %.1f dB | mix rate %s Hz\nLog: user://audio_diagnostic.log" % [stream.mix_rate, stream.get_length(), stream.format, stream.stereo, AudioServer.get_bus_volume_db(0), AudioServer.get_mix_rate()]
		_log(details.text)
		var file = File.new()
		_log("source_sha256=" + file.get_sha256(SAMPLE) + " imported_pcm_md5=" + stream.data.hex_encode().md5_text())
	else:
		status.text = "ERROR: sample 96 failed to load. See output/log."
		failures.append("Sample failed to load")
	checking = "--audio-test-check" in OS.get_cmdline_args()
	if checking:
		_choose(0)

func _label(parent, text):
	var label = Label.new()
	label.text = text
	label.autowrap = true
	parent.add_child(label)
	return label

func _log(message):
	print("AUDIO_DIAGNOSTIC " + str(message))
	var file = File.new()
	if file.open("user://audio_diagnostic.log", File.READ_WRITE) != OK:
		file.open("user://audio_diagnostic.log", File.WRITE)
	file.seek_end()
	file.store_line(str(message))
	file.close()

func _stop_audio():
	player.stop()
	for voice in manager.pool_2d:
		voice.stop()
	for voice in manager.report_players: voice.stop()
	for state in manager.automatic_fire_states.values():
		if is_instance_valid(state.player):
			state.player.stop()
			state.player.queue_free()
	manager.automatic_fire_states.clear()
	mode = -1

func _stop():
	sequence = false
	sequence_wait = -1.0
	_stop_audio()
	status.text = "Stopped."

func _choose(index):
	sequence = false
	sequence_wait = -1.0
	_play_mode(index)

func _play_mode(index):
	_stop_audio()
	mode = index
	elapsed = 0.0
	shot_clock = 0.0
	var bus = AudioServer.get_bus_index(manager.SFX_BUS_NAME)
	for effect in range(AudioServer.get_bus_effect_count(bus)):
		AudioServer.set_bus_effect_enabled(bus, effect, index >= 2)
	status.text = "Playing " + MODES[index]
	_log(MODES[index] + " | SFX effects enabled=" + str(index >= 2))
	if index < 3:
		player.bus = "Master" if index == 0 else manager.SFX_BUS_NAME
		player.volume_db = -2.0 if index == 2 else 0.0
		player.pitch_scale = 1.0
		player.play()

func _start_sequence():
	sequence = true
	sequence_index = 0
	sequence_wait = -1.0
	_play_mode(0)

func _process(delta):
	if mode >= 0:
		elapsed += delta
		if mode == 3 and elapsed < 2.0:
			shot_clock -= delta
			if shot_clock <= 0.0:
				manager.play_weapon_fire(WEAPON, Vector3.ZERO, true, false, true, "diagnostic")
				shot_clock += 1.0 / 8.5
		var done = elapsed > 0.15 and not player.playing if mode < 3 else elapsed > 2.3 and manager.automatic_fire_states.empty()
		if done:
			_stop_audio()
			status.text = "Finished. Compare tone, loudness, and the release tail."
			if sequence:
				sequence_wait = 2.0
	if sequence and sequence_wait >= 0.0:
		sequence_wait -= delta
		if sequence_wait <= 0.0:
			sequence_index += 1
			sequence_wait = -1.0
			if sequence_index < 4:
				_play_mode(sequence_index)
			else:
				sequence = false
				status.text = "A-D complete. Press 1-4 to compare again."
	if checking:
		check_wait += delta
		if check_wait > 4.5:
			if mode != -1 or not manager.automatic_fire_states.empty() or player.playing:
				failures.append("Mode %s did not clean up" % check_index)
			check_index += 1
			check_wait = 0.0
			if check_index < 4:
				_choose(check_index)
			else:
				_log("SELF_CHECK failures=" + str(failures))
				get_tree().quit(0 if failures.empty() else 1)

func _unhandled_input(event):
	if event is InputEventKey and event.pressed and not event.echo:
		if event.scancode >= KEY_1 and event.scancode <= KEY_4:
			_choose(event.scancode - KEY_1)
		elif event.scancode == KEY_5:
			_start_sequence()
		elif event.scancode == KEY_SPACE:
			_stop()
		elif event.scancode == KEY_ESCAPE:
			get_tree().quit()
