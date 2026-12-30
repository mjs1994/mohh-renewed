extends Control

signal applied(uniform_index, weapon_index)
const TexturePolicy = preload("res://scripts/texture_policy.gd")

var game
var menu_background
var uniforms = []
var weapons = []
var selected_uniform = 0
var selected_weapon = 0
var selected_map = 0
var selection = 0
var started = false
var deployment = false
var from_pause_menu = false
var old_mouse_mode = Input.MOUSE_MODE_VISIBLE
var row_labels = []
var uniform_value
var weapon_value
var map_value
var uniform_preview
var weapon_preview
var arrows = []
var hint_labels = []
var hint_icons = []
var help_label
var body_font
var title_font
var icon_font
var preview_viewport
var preview_root
var preview_camera
const PICTURE_DELAY = 0.25 # seconds a choice must rest before its picture is loaded
var picture_wait = 0.0
var shown_choice = []

func make_label(text, position, width, font, scale_factor = 2.0, centered = false):
	var label = Label.new()
	label.text = text
	label.rect_position = position
	label.rect_scale = Vector2(scale_factor, scale_factor)
	label.rect_size = Vector2(width / scale_factor, 18)
	label.add_font_override("font", font)
	label.add_color_override("font_color", Color(0.94, 0.94, 0.91))
	label.add_color_override("font_color_shadow", Color(0.08, 0.08, 0.07, 0.9))
	label.add_constant_override("shadow_offset_x", 1)
	label.add_constant_override("shadow_offset_y", 1)
	label.align = Label.ALIGN_CENTER if centered else Label.ALIGN_LEFT
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)
	return label

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_STOP
	body_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/mainhud.fnt")
	title_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_18.fnt")
	icon_font = load("res://assets/ui/original/auxgraph.fnt")
	menu_background = load("res://assets/ui/original/frontend/bg2.png")
	TexturePolicy.nearest(menu_background)
	TexturePolicy.nearest(body_font)
	TexturePolicy.nearest(title_font)
	TexturePolicy.nearest(icon_font)

	make_label("PLAYER OPTIONS", Vector2(28, 22), 560, title_font, 1.5)

	# Top-right hints (SELECT, RANDOMIZE, BACK)
	for i in range(3):
		var label = Label.new()
		label.rect_position = Vector2(700, 10 + i * 25)
		label.rect_scale = Vector2(1.5, 1.5)
		label.rect_size = Vector2((904 - 700) / 1.5, 18)
		label.add_font_override("font", body_font)
		label.add_color_override("font_color", Color(0.94, 0.94, 0.91))
		label.add_color_override("font_color_shadow", Color(0.08, 0.08, 0.07, 0.9))
		label.add_constant_override("shadow_offset_x", 1)
		label.add_constant_override("shadow_offset_y", 1)
		label.align = Label.ALIGN_RIGHT
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(label)
		hint_labels.append(label)

		var icon = Label.new()
		icon.rect_position = Vector2(910, 10 + i * 25)
		icon.rect_scale = Vector2(1.5, 1.5)
		icon.rect_size = Vector2(24, 18)
		icon.add_font_override("font", icon_font)
		icon.add_color_override("font_color", Color(0.94, 0.94, 0.91))
		icon.add_color_override("font_color_shadow", Color(0.08, 0.08, 0.07, 0.9))
		icon.add_constant_override("shadow_offset_x", 1)
		icon.add_constant_override("shadow_offset_y", 1)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(icon)
		hint_icons.append(icon)

	# Left column rows (Row 0: Start Game, Row 1: Uniform, Row 2: Weapon, Row 3: Map)
	row_labels.append(make_label("Start Game", Vector2(38, 146), 566, body_font, 2, true))
	row_labels.append(make_label("Uniform", Vector2(56, 184), 220, body_font, 2))
	row_labels.append(make_label("Weapon", Vector2(56, 222), 220, body_font, 2))
	row_labels.append(make_label("Map", Vector2(56, 260), 220, body_font, 2))

	uniform_value = make_label("", Vector2(296, 184), 276, body_font, 2, true)
	weapon_value = make_label("", Vector2(296, 222), 276, body_font, 2, true)
	map_value = make_label("", Vector2(296, 260), 276, body_font, 2, true)

	# Right preview rectangles
	uniform_preview = TextureRect.new()
	uniform_preview.rect_position = Vector2(630, 98)
	uniform_preview.rect_size = Vector2(306, 290)
	uniform_preview.expand = true
	uniform_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	uniform_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(uniform_preview)

	weapon_preview = TextureRect.new()
	weapon_preview.rect_position = Vector2(630, 388)
	weapon_preview.rect_size = Vector2(306, 74)
	weapon_preview.expand = true
	weapon_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	weapon_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(weapon_preview)

	preview_viewport = Viewport.new()
	preview_viewport.size = Vector2(608, 152)
	preview_viewport.transparent_bg = true
	preview_viewport.own_world = true
	preview_viewport.usage = Viewport.USAGE_3D_NO_EFFECTS
	preview_viewport.render_target_update_mode = Viewport.UPDATE_DISABLED
	add_child(preview_viewport)

	preview_root = Spatial.new()
	preview_viewport.add_child(preview_root)
	preview_camera = Camera.new()
	preview_camera.projection = Camera.PROJECTION_ORTHOGONAL
	preview_camera.size = 0.4
	preview_camera.translation = Vector3(0, 0, 3)
	preview_root.add_child(preview_camera)

	help_label = make_label("ARROWS CHANGE    ENTER SELECT    ESC BACK    TAB PLAYER OPTIONS", Vector2(38, 512), 880, body_font, 1)
	help_label.visible = false
	visible = false

func open_deployment():
	from_pause_menu=false
	started=true
	open_menu()
	deployment=true
	game.player.deployment_pending=true
	game.player.collision_layer=0
	game.player.invulnerable_timer=100000.0
	refresh()

# A mission in co-op: nothing to choose, straight in with its own soldier and gun.
func deploy_with(kit):
	started = true
	from_pause_menu = false
	selected_uniform = kit[0]
	selected_weapon = kit[1]
	game.player.pending_mission_kit = true
	deployment = true
	close_menu()

func open_menu():
	if is_instance_valid(game) and is_instance_valid(game.main_menu) and (game.main_menu.visible or not started):
		started = false
	selected_uniform = game.player.uniform_index
	selected_weapon = game.player.selected_spawn_weapon()
	selected_map = game.current_map_idx
	var config = ConfigFile.new()
	if config.load(game.saved("settings.cfg")) == OK:
		var saved_u = config.get_value("player", "uniform", "")
		var saved_w = config.get_value("player", "weapon", "")
		var saved_m = config.get_value("player", "map", "")
		for i in range(uniforms.size()):
			if uniforms[i].get("id", "") == saved_u:
				selected_uniform = i
				break
		for i in range(weapons.size()):
			if weapons[i].get("id", "") == saved_w:
				selected_weapon = i
				break
		if not preload("res://scripts/model_tools.gd").is_player_option_weapon(weapons[selected_weapon]):
			selected_weapon = _next_option_weapon(selected_weapon, 1)
		if saved_m != "":
			var midx = game.available_maps.find(saved_m)
			if midx != -1 and midx < game.open_map_count:
				selected_map = midx
	if not preload("res://scripts/model_tools.gd").is_player_option_weapon(weapons[selected_weapon]):
		selected_weapon = _next_option_weapon(selected_weapon, 1)
	selected_uniform = game.player.uniform_for_team(selected_uniform, _team())
	selection = 0
	old_mouse_mode = Input.get_mouse_mode()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	game.player.menu_open = true
	game.hud.get_child(0).visible = false
	visible = true
	shown_choice = []
	refresh()

func close_menu(apply_selection = false):
	if deployment:
		_keep_to_side()
		deployment=false
		visible=false
		game.player.pending_uniform_index = selected_uniform
		game.player.pending_weapon_index = selected_weapon
		game.player.apply_server_respawn()
		game.player.replenish_ammunition()
		game.player.deployment_pending=false
		game.player.menu_open=false
		game.player.collision_layer=1|4
		game.player.invulnerable_timer=0.0 if game.hardcore else 3.0
		game.hud.root.show()
		game.player.save_settings()
		game.network_session.finish_local_deployment()
		preload("res://scripts/mouse_helper.gd").capture_mouse()
		return
	started = true
	from_pause_menu = false
	visible = false
	game.player.menu_open = false
	game.hud.get_child(0).visible = true
	preload("res://scripts/mouse_helper.gd").capture_mouse()
	if is_instance_valid(game) and is_instance_valid(game.main_menu):
		game.main_menu.close_menu()
	if is_instance_valid(game) and is_instance_valid(game.lobby_menu):
		game.lobby_menu.close_menu()
	if apply_selection or not game.is_map_loaded:
		game.player.apply_loadout(selected_uniform, selected_weapon)
		if game.available_maps.size() > selected_map:
			game.current_map_idx = selected_map
			var loading = game.load_map_by_id(game.available_maps[selected_map], not apply_selection)
			var setup = game.main_menu.campaign_setup if is_instance_valid(game.main_menu.campaign_setup) and game.main_menu.campaign_setup.pending_launch else game.main_menu.skirmish_setup
			if is_instance_valid(setup) and setup.pending_launch:
				if loading is GDScriptFunctionState:
					yield(loading, "completed")
				var deploying = setup.apply_match(apply_selection)
				if deploying is GDScriptFunctionState: yield(deploying, "completed")
		emit_signal("applied", selected_uniform, selected_weapon)
		var config = ConfigFile.new()
		config.load(game.saved("settings.cfg"))
		if uniforms.size() > selected_uniform:
			var worn = str(uniforms[selected_uniform].get("id", ""))
			config.set_value("player", "uniform", worn)
			config.set_value("player", "uniform_" + game.player.uniform_team(worn), worn)
		if weapons.size() > selected_weapon:
			config.set_value("player", "weapon", weapons[selected_weapon].get("id", ""))
		if game.available_maps.size() > selected_map:
			config.set_value("player", "map", game.available_maps[selected_map])
		config.save(game.saved("settings.cfg"))

# The side whose uniforms are offered. A skirmish being set up is not running yet: there the player is Allied.
func _team():
	var setup = game.main_menu.skirmish_setup if is_instance_valid(game.main_menu) else null
	if is_instance_valid(setup) and setup.pending_launch:
		var manager = game.game_mode_manager
		return "Allies" if manager.is_team_mode(manager.MODE_ORDER[setup.mode_index]) else ""
	return game.player.required_team()

func cycle_option(direction):
	if selection == 1:
		selected_uniform = game.player.next_uniform(selected_uniform, direction, _team())
	elif selection == 2:
		selected_weapon = _next_option_weapon(selected_weapon, direction)
	elif selection == 3 and _team_row():
		game.network_session.cycle_local_team(direction)
		_keep_to_side() # at once where we are the host; a guest hears back in a moment
	elif selection == 3:
		if not started and game.available_maps.size() > 0:
			selected_map = posmod(selected_map + direction, game.open_map_count)
	refresh()

func randomize_selection():
	if selection != 2 and selection != 3:
		selected_uniform = game.player.uniform_for_team(randi() % uniforms.size(), "")
		if _team() != "":
			while game.player.uniform_team(uniforms[selected_uniform].get("id", "")) != _team(): selected_uniform = randi() % uniforms.size()
	if selection != 1 and selection != 3:
		selected_weapon = randi() % weapons.size()
		if not preload("res://scripts/model_tools.gd").is_player_option_weapon(weapons[selected_weapon]):
			selected_weapon = _next_option_weapon(selected_weapon, 1)
	if _row_count() == 4 and not _team_row() and selection != 1 and selection != 2 and game.available_maps.size() > 0:
		selected_map = randi() % game.open_map_count
	refresh()

func _next_option_weapon(from_index, direction):
	var index = int(from_index)
	for _i in range(weapons.size()):
		index = posmod(index + int(direction), weapons.size())
		if preload("res://scripts/model_tools.gd").is_player_option_weapon(weapons[index]):
			return index
	return 0

func set_value_text(label, text, row_y):
	label.text = text
	var text_w = body_font.get_string_size(text).x
	var target_w = 276.0
	var scale_f = 2.0
	if text_w * 2.0 > target_w:
		scale_f = target_w / text_w
	label.rect_scale = Vector2(scale_f, scale_f)
	label.rect_size = Vector2(target_w / scale_f, 18)
	label.rect_position = Vector2(296, row_y + (1.0 - scale_f / 2.0) * 8)

func refresh():
	for i in range(row_labels.size()): row_labels[i].modulate=preload("res://scripts/menu_selection.gd").text(selection==i)
	uniform_value.modulate=preload("res://scripts/menu_selection.gd").text(selection==1)
	weapon_value.modulate=preload("res://scripts/menu_selection.gd").text(selection==2)
	map_value.modulate=preload("res://scripts/menu_selection.gd").text(selection==3)
	var show_map = _row_count() == 4
	row_labels[3].visible = show_map
	map_value.visible = show_map
	row_labels[3].text = "Team" if _team_row() else "Map"
	row_labels[0].text = "Deploy" if deployment else ("Resume Game" if started else "Start Game")
	set_value_text(uniform_value, uniforms[selected_uniform].name, 184)
	set_value_text(weapon_value, weapons[selected_weapon].name, 222)
	var map_id = game.available_maps[selected_map] if game.available_maps.size() > selected_map else "2_285"
	var map_name = game.get_map_label(map_id)
	set_value_text(map_value, "< %s >" % _team() if _team_row() else map_name, 260)

	# Flipping through the list loads nothing: the pictures follow once the choice rests. The models wait for the confirmation.
	var wanted = [_map_row(), selected_uniform, selected_weapon, selected_map]
	if wanted != shown_choice:
		if shown_choice.empty(): _show_pictures()
		else: picture_wait = PICTURE_DELAY

	# Update top-right hints based on selection state:
	# Reference shows SELECT only when Start Game is selected.
	# When Uniform/Weapon is selected, only RANDOMIZE and BACK are shown.
	if selection == 0:
		hint_labels[0].text = "SELECT"
		hint_icons[0].text = "A" # Cross
		hint_labels[0].visible = true
		hint_icons[0].visible = true

		hint_labels[1].text = "RANDOMIZE"
		hint_icons[1].text = "D" # Square
		hint_labels[1].visible = true
		hint_icons[1].visible = true

		hint_labels[2].text = "BACK"
		hint_icons[2].text = "C" # Triangle
		hint_labels[2].visible = true
		hint_icons[2].visible = true
	else:
		hint_labels[0].text = "RANDOMIZE"
		hint_icons[0].text = "D" # Square
		hint_labels[0].visible = true
		hint_icons[0].visible = true

		hint_labels[1].text = "BACK"
		hint_icons[1].text = "C" # Triangle
		hint_labels[1].visible = true
		hint_icons[1].visible = true

		hint_labels[2].visible = false
		hint_icons[2].visible = false

	for label in hint_labels: label.visible=false
	for icon in hint_icons: icon.visible=false
	TexturePolicy.apply(self)
	update()

# Joining a team game: everybody picks a side before deploying (also all on the same one, while bots can make room).
func _team_row(): return deployment and _team() != "" and game.network_session.active and game.network_session.allowed_teams().size() > 1
func _map_row(): return selection == 3 and not _team_row()
var shown_team = ""

# A side can be given after this screen is already open (a match being joined): the uniform offered then follows it.
func _keep_to_side():
	if not visible or uniforms.empty() or game.player.mission_kit: return
	var team = _team()
	var wanted = game.player.uniform_for_team(selected_uniform, team)
	if wanted == selected_uniform and team == shown_team: return
	shown_team = team
	selected_uniform = wanted
	refresh()

func _process(delta):
	_keep_to_side()
	if picture_wait <= 0.0 or not visible: return
	picture_wait -= delta
	if picture_wait <= 0.0: _show_pictures()

func _show_pictures():
	picture_wait = 0.0
	shown_choice = [_map_row(), selected_uniform, selected_weapon, selected_map]
	var map_id = game.available_maps[selected_map] if game.available_maps.size() > selected_map else "2_285"
	if _map_row():
		var map_preview_path = "res://assets/maps/" + map_id + "/preview.png"
		if ResourceLoader.exists(map_preview_path):
			uniform_preview.texture = load(map_preview_path)
		else:
			var portrait = _uniform_render()
			uniform_preview.texture = load(portrait)
	else:
		var portrait = _uniform_render()
		uniform_preview.texture = load(portrait)

	for child in preview_root.get_children():
		if child != preview_camera:
			preview_root.remove_child(child)
			child.queue_free()

	var weapon_id = weapons[selected_weapon].id
	var weapon_render_path = "res://assets/ui/renders/weapons/" + weapon_id + ".png"
	if ResourceLoader.exists(weapon_render_path):
		weapon_preview.texture = load(weapon_render_path)
		preview_viewport.render_target_update_mode = Viewport.UPDATE_DISABLED
	elif weapons[selected_weapon].has("icon") and ResourceLoader.exists(weapons[selected_weapon].icon):
		weapon_preview.texture = load(weapons[selected_weapon].icon)
		preview_viewport.render_target_update_mode = Viewport.UPDATE_DISABLED
	else:
		var model = preload("res://scripts/model_tools.gd").centered_instance(weapons[selected_weapon].path)
		preview_root.add_child(model)
		var bounds = preload("res://scripts/model_tools.gd").gather_bounds(model)[0]
		preview_camera.size = max(bounds.size.y * 1.3, bounds.size.x / 4.0 * 1.3)
		weapon_preview.texture = preview_viewport.get_texture()
		preview_viewport.render_target_update_mode = Viewport.UPDATE_ONCE
	TexturePolicy.apply(self)

func _input(event):
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match preload("res://scripts/menu_prompts.gd").key_at(event):
			KEY_UP, KEY_W:
				selection = posmod(selection - 1, _row_count())
			KEY_DOWN, KEY_S:
				selection = posmod(selection + 1, _row_count())
			KEY_LEFT, KEY_A:
				cycle_option(-1)
			KEY_RIGHT, KEY_D:
				cycle_option(1)
			KEY_ENTER, KEY_KP_ENTER, KEY_SPACE:
				if selection == 0:
					close_menu(true)
				else:
					selection = 0
			KEY_ESCAPE:
				if deployment and selection != 0: selection = 0
				else: _leave()
			KEY_F:
				randomize_selection()
		refresh()
		get_tree().set_input_as_handled()
	elif event is InputEventMouse:
		event = preload("res://scripts/display_layout.gd").local_mouse_event(self, event)
		_pointer(event)
		if not event is InputEventMouseMotion: get_tree().set_input_as_handled()
	elif event is InputEventJoypadButton and event.pressed:
		var btn_confirm = 1 if OS.get_name() == "Switch" else 0
		var btn_cancel = 0 if OS.get_name() == "Switch" else 1
		if event.button_index == btn_confirm:
			if selection == 0:
				close_menu(true)
			else:
				selection = 0
		elif event.button_index == 2:
			randomize_selection()
		elif event.button_index == btn_cancel or event.button_index == 3:
			if selection == 0: _leave()
			else: selection = 0
		elif event.button_index == 12:
			selection = posmod(selection - 1, _row_count())
		elif event.button_index == 13:
			selection = posmod(selection + 1, _row_count())
		elif event.button_index == 14:
			cycle_option(-1)
		elif event.button_index == 15:
			cycle_option(1)
		refresh()
		get_tree().set_input_as_handled()

# Out of the menu without applying anything, to wherever it was opened from.
func _leave():
	if from_pause_menu and is_instance_valid(game) and is_instance_valid(game.pause_menu):
		visible = false
		from_pause_menu = false
		game.pause_menu.open_menu()
	elif not started and is_instance_valid(game) and is_instance_valid(game.main_menu):
		visible = false
		if is_instance_valid(game.main_menu.campaign_setup) and game.main_menu.campaign_setup.pending_launch: game.main_menu.open_campaign_setup()
		else: game.main_menu.open_skirmish_setup()
	else: close_menu(false)

# There is nothing to go back to while waiting to deploy.
func _buttons(): return ["RANDOMIZE"] if deployment else ["RANDOMIZE", "BACK"]

func _pointer(event):
	var point = event.position
	var row = int((point.y - 142) / 38) if Rect2(38, 142, 566, _row_count() * 38).has_point(point) else -1
	if event is InputEventMouseMotion:
		if preload("res://scripts/menu_prompts.gd").mouse_ui(self):
			if row >= 0 and row != selection:
				selection = row
				refresh()
			update()
		return
	if not event.pressed: return
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0:
		if row > 0: selection = row
		cycle_option(wheel)
		return
	if event.button_index != BUTTON_LEFT: return
	match preload("res://scripts/menu_prompts.gd").button_at(_buttons(), point, self):
		"BACK":
			_leave()
			return
		"RANDOMIZE":
			selection = 0 # everything, not only the row the pointer crossed on its way here
			randomize_selection()
			return
	if row == 0: close_menu(true)
	elif row > 0:
		selection = row
		cycle_option(-1 if point.x >= 266 and point.x < 434 else 1)

func _row_count():
	if deployment: return 4 if _team_row() else 3
	if is_instance_valid(game) and is_instance_valid(game.main_menu) and is_instance_valid(game.main_menu.campaign_setup) and game.main_menu.campaign_setup.pending_launch: return 3
	if is_instance_valid(game) and is_instance_valid(game.main_menu) and is_instance_valid(game.main_menu.skirmish_setup):
		if game.main_menu.skirmish_setup.pending_launch:
			return 3
	return 4

func brackets(rect):
	var white = Color(0.94, 0.95, 0.91)
	var arm = 12.0
	var points = [
		rect.position,
		Vector2(rect.position.x + rect.size.x, rect.position.y),
		Vector2(rect.position.x, rect.position.y + rect.size.y),
		rect.position + rect.size
	]
	for p in points:
		var dx = arm if p.x == rect.position.x else -arm
		var dy = arm if p.y == rect.position.y else -arm
		draw_line(p, p + Vector2(dx, 0), white, 2)
		draw_line(p, p + Vector2(0, dy), white, 2)

func _draw():
	# Screen overlay background
	if menu_background:
		draw_texture_rect(menu_background, preload("res://scripts/display_layout.gd").background_rect(self), false)
	else:
		draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0.025, 0.035, 0.025))

	preload("res://scripts/menu_prompts.gd").buttons(self,_buttons())
	var prompts=[["SELECT","A"],["RANDOMIZE","D"],["BACK","C"]] if selection==0 else [["RANDOMIZE","D"],["BACK","C"]]
	for i in range(prompts.size()):
		preload("res://scripts/menu_prompts.gd").right(self,body_font,icon_font,prompts[i][0],prompts[i][1],25+i*25,1.5,1.5)

	# Left options dividing lines
	for line in range(_row_count() + 1):
		var y = 142 + line * 38
		draw_line(Vector2(38, y), Vector2(604, y), Color(0.58, 0.58, 0.54, 0.55), 2)

	# Active row highlight and corner brackets
	var row = Rect2(38, 142 + selection * 38, 566, 38)
	draw_rect(row.grow(-2), Color(0.61, 0.62, 0.58, 0.42))
	brackets(row)

	# Solid white selection arrows on active option row
	if selection in [1, 2, 3]:
		var arrow_y = 199 if selection == 1 else (237 if selection == 2 else 275)
		var white = Color(0.94, 0.95, 0.91)
		# Left arrow pointing left (tip at 280, base at 289)
		draw_colored_polygon(PoolVector2Array([
			Vector2(280, arrow_y),
			Vector2(289, arrow_y - 6),
			Vector2(289, arrow_y + 6)
		]), white)
		# Right arrow pointing right (tip at 588, base at 579)
		draw_colored_polygon(PoolVector2Array([
			Vector2(588, arrow_y),
			Vector2(579, arrow_y - 6),
			Vector2(579, arrow_y + 6)
		]), white)

	# Right preview boxes
	draw_rect(Rect2(630, 98, 306, 290), Color(0, 0, 0, 0.28))
	draw_rect(Rect2(630, 388, 306, 74), Color(0, 0, 0, 0.28))
	for y in [98, 388, 462]:
		draw_line(Vector2(630, y), Vector2(936, y), Color(0.58, 0.58, 0.54, 0.65), 1)

	# Highlight and brackets on preview box when editing options
	if selection in [1, 2, 3]:
		var preview = Rect2(630, 98, 306, 290) if (selection == 1 or _map_row()) else Rect2(630, 388, 306, 74)
		draw_rect(preview, Color(0.65, 0.65, 0.62, 0.4))
		brackets(preview)

func _uniform_render():
	var path = "res://assets/ui/renders/uniforms/%s.png" % uniforms[selected_uniform].id
	return path if ResourceLoader.exists(path) else uniforms[selected_uniform].get("portrait", "res://assets/ui/original/ufrm0.png")
