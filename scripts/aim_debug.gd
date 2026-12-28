extends Control
var game
var fov_slider
var sensitivity_slider
var fov_label
var sensitivity_label
var offset_sliders = []
var offset_labels = []
var weapon_label
var syncing = false
var dirty = false

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var panel = Panel.new()
	panel.rect_position = Vector2(594, 118)
	panel.rect_size = Vector2(350, 410)
	add_child(panel)
	var title = Label.new()
	title.text = "AIM TUNING / F6"
	title.rect_position = Vector2(16, 10)
	panel.add_child(title)
	weapon_label = Label.new()
	weapon_label.rect_position = Vector2(16, 32)
	panel.add_child(weapon_label)
	fov_label = Label.new()
	fov_label.rect_position = Vector2(16, 58)
	panel.add_child(fov_label)
	fov_slider = _slider(panel, 80, 10, 70, 0.1)
	fov_slider.connect("value_changed", self, "_fov_changed")
	sensitivity_label = Label.new()
	sensitivity_label.rect_position = Vector2(16, 110)
	panel.add_child(sensitivity_label)
	sensitivity_slider = _slider(panel, 132, 0.05, 1.25, 0.01)
	sensitivity_slider.connect("value_changed", self, "_sensitivity_changed")
	for axis in range(3):
		var label = Label.new()
		label.rect_position = Vector2(16, 180 + axis*52)
		panel.add_child(label)
		offset_labels.append(label)
		var slider = _slider(panel, 202 + axis*52, -80, 80, 0.25)
		slider.connect("value_changed", self, "_offset_changed", [axis])
		offset_sliders.append(slider)
	var hint = Label.new()
	hint.text = "Position saves for this weapon only.\nLive ADS preview. Changes save when closed."
	hint.rect_position = Vector2(16, 346)
	panel.add_child(hint)
	for item in [["Reset weapon", 16, "reset_values"], ["Close / F6", 180, "close_panel"]]:
		var button = Button.new()
		button.text = item[0]
		button.rect_position = Vector2(item[1], 380)
		button.rect_size = Vector2(154, 26)
		button.connect("pressed", self, item[2])
		panel.add_child(button)
	visible = false

func _slider(panel, y, low, high, increment):
	var slider = HSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = increment
	slider.rect_position = Vector2(16, y)
	slider.rect_size = Vector2(318, 24)
	panel.add_child(slider)
	return slider

func _offset_changed(value, axis):
	if syncing: return
	var offset = game.player.get_ads_position_offset()
	offset[axis] = value / 350.0
	game.player.set_ads_position_offset(offset)
	dirty = true
	_labels()
	_preview()

func open_panel():
	if not preload("res://scripts/developer_tools.gd").enabled(): return false
	if game.player.menu_open or game.player.is_dead or game.freecam.is_active or game.hud.chat_active:
		return false
	if game.player.weapons[game.player.current_weapon].id.begins_with("grenade"):
		return false
	if not is_instance_valid(game.player.weapon_model) or not game.player.weapon_model.has_method("set_aiming"):
		return false
	syncing = true
	fov_slider.value = game.player.current_ads_fov
	sensitivity_slider.value = game.player.get_aim_sensitivity_setting()
	var offset = game.player.get_ads_position_offset()
	for axis in range(3): offset_sliders[axis].value = offset[axis] * 350.0
	syncing = false
	visible = true
	game.player.menu_open = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_labels()
	_preview()
	return true

func close_panel():
	if not visible: return
	visible = false
	if dirty:
		game.player.save_settings()
		dirty = false
	if game.game_mode_manager.results.active:
		return
	game.player.menu_open = false
	game.player.aim_held = game.player.aim_toggled if game.player.aim_toggle else Input.is_action_pressed("aim")
	game.player.weapon_model.set_aiming(game.player.aim_held)
	game.player.update_weapon_guard()
	preload("res://scripts/mouse_helper.gd").capture_mouse()

func reset_values():
	fov_slider.value = 18.0
	sensitivity_slider.value = 0.70
	for slider in offset_sliders: slider.value = 0

func _fov_changed(value):
	if syncing: return
	game.player.set_debug_ads_fov(value)
	dirty = true
	_labels()
	_preview()

func _sensitivity_changed(value):
	if syncing: return
	game.player.aim_sensitivity_custom = float(value)
	dirty = true
	_labels()

func _labels():
	weapon_label.text = str(game.player.weapons[game.player.current_weapon].get("name", "Weapon"))
	for axis in range(3):
		offset_labels[axis].text = "%s: %+.2f mm" % [["Left / right", "Down / up", "Forward / back"][axis], offset_sliders[axis].value]
	fov_label.text = "ADS FOV: %.1f degrees" % game.player.current_ads_fov
	sensitivity_label.text = "Aimed sensitivity: %.0f%% (zoom adjusted)" % (game.player.get_aim_sensitivity_setting()*100)

func _preview():
	if not visible: return
	var player = game.player
	player.aim_held = true
	player.camera.fov = player.current_ads_fov
	player.weapon_pivot.scale = Vector3.ONE
	player.weapon_pivot.translation = Vector3.ZERO
	player.weapon_pivot.rotation = Vector3.ZERO
	player.weapon_pivot.visible = true
	player.weapon_model.visible = true
	player.weapon_model.set_aiming(true)
	player.weapon_model.set_moving(false)

func _process(_delta):
	if not visible: return
	if game.player.is_dead or game.game_mode_manager.results.active:
		close_panel()
		return
	_preview()

func _input(event):
	if visible and event.is_action_pressed("ui_cancel"):
		close_panel()
		get_tree().set_input_as_handled()
