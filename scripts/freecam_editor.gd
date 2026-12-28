extends Control

const Layouts = preload("res://scripts/objectives/layouts.gd")
var freecam = null
var editing = false
var fly_held = false
var dragging = false
var placing = ""
var map_id = ""
var draft = {}
var nav_draft = []
var nav_authored = false
var spawn_draft = []
var spawn_authored = false
var pickup_draft = []
var pickup_authored = false
var pickup_controls
var pickup_type
var pickup_amount
var pickup_respawn
var syncing_pickup_controls = false
var spawn_controls = null
var spawn_team = null
var spawn_details = null
var new_button = null
var selected = {}
var dirty = false
var history = []
var last_saved = {}
var frozen = []
var panel = null
var status = null
var selection_label = null
var category = null
var objective_filter = null
var geometry = null
var drag_origin = Vector3.ZERO
var drag_offset = Vector3.ZERO
var edit_kind = "navigation"

func _ready():
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	anchor_right = 1
	anchor_bottom = 1
	panel = PanelContainer.new()
	panel.rect_position = Vector2(674, 90)
	panel.rect_min_size = Vector2(276, 0)
	add_child(panel)
	var wrapper = VBoxContainer.new()
	panel.add_child(wrapper)
	var scroll = ScrollContainer.new()
	scroll.scroll_horizontal_enabled = false
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	wrapper.add_child(scroll)
	var column = VBoxContainer.new()
	column.rect_min_size.x = 264
	scroll.add_child(column)
	var title = Label.new()
	title.text = "MAP POINT EDITOR"
	column.add_child(title)
	category = OptionButton.new()
	category.focus_mode = Control.FOCUS_NONE
	category.add_item("Bot navigation points (P)")
	category.add_item("Objective locations (O)")
	category.add_item("Spawn points (F3)")
	category.add_item("Pickup locations (F4)")
	category.connect("item_selected", self, "_category_changed")
	column.add_child(category)
	objective_filter = OptionButton.new()
	objective_filter.focus_mode = Control.FOCUS_NONE
	objective_filter.add_item("All objective modes")
	for mode in Layouts.MODES:
		objective_filter.add_item(mode.replace("_", " ").capitalize())
	objective_filter.connect("item_selected", self, "_objective_filter_changed")
	column.add_child(objective_filter)
	selection_label = Label.new()
	selection_label.text = "Click a point to select / drag"
	selection_label.autowrap = true
	selection_label.rect_min_size = Vector2(264, 48)
	column.add_child(selection_label)
	new_button = button(column, "New bot point [N], then click floor", "arm_new")
	button(column, "Place selected on surface [F]", "arm_surface")
	var height_buttons = HBoxContainer.new()
	column.add_child(height_buttons)
	button(height_buttons, "Y -0.25 [PgDn]", "adjust_height", [-0.25])
	button(height_buttons, "Y +0.25 [PgUp]", "adjust_height", [0.25])
	button(column, "Delete selected point [Del]", "delete_selected")
	spawn_controls = VBoxContainer.new()
	column.add_child(spawn_controls)
	spawn_team = OptionButton.new()
	spawn_team.focus_mode = Control.FOCUS_NONE
	for team in ["Neutral / either team", "Allies", "Axis"]:
		spawn_team.add_item(team)
	spawn_team.connect("item_selected", self, "set_spawn_team")
	spawn_controls.add_child(spawn_team)
	var facing = HBoxContainer.new()
	spawn_controls.add_child(facing)
	button(facing, "Yaw -15 [", "rotate_spawn", [-15])
	button(facing, "Yaw +15 ]", "rotate_spawn", [15])
	button(spawn_controls, "Use camera facing [R]", "face_spawn")
	button(spawn_controls, "Enable / disable spawn [B]", "toggle_spawn")
	button(spawn_controls, "Test selected spawn [T]", "test_spawn")
	spawn_details = Label.new()
	spawn_details.autowrap = true
	spawn_details.rect_min_size = Vector2(264, 56)
	spawn_controls.add_child(spawn_details)
	pickup_controls = VBoxContainer.new()
	column.add_child(pickup_controls)
	pickup_type = OptionButton.new()
	pickup_type.focus_mode = Control.FOCUS_NONE
	for type in ["Health", "Ammo (active weapon)", "Rocket ammo", "Grenades"]:
		pickup_type.add_item(type)
	pickup_type.select(1)
	pickup_type.connect("item_selected", self, "set_pickup_type")
	pickup_controls.add_child(pickup_type)
	for field_title in ["Amount (ammo 0 = one magazine)", "Respawn seconds"]:
		var label = Label.new()
		label.text = field_title
		pickup_controls.add_child(label)
		var spin = SpinBox.new()
		spin.min_value = 0 if field_title.begins_with("Amount") else 1
		spin.max_value = 9999 if field_title.begins_with("Amount") else 300
		spin.step = 1
		pickup_controls.add_child(spin)
		if field_title.begins_with("Amount"):
			pickup_amount = spin
			spin.connect("value_changed", self, "set_pickup_amount")
		else:
			pickup_respawn = spin
			spin.value = 15
			spin.connect("value_changed", self, "set_pickup_respawn")
	button(pickup_controls, "Enable / disable pickup [B]", "toggle_pickup")
	button(column, "Undo [Ctrl+Z]", "undo")
	var help = Label.new()
	help.autowrap = true
	help.rect_min_size = Vector2(264, 47)
	help.text = "Drag = horizontal move. Hold right mouse to fly. Every completed edit saves automatically."
	column.add_child(help)
	status = Label.new()
	status.autowrap = true
	status.rect_min_size = Vector2(264, 48)
	wrapper.add_child(status)
	var footer = HBoxContainer.new()
	wrapper.add_child(footer)
	button(footer, "Save [Ctrl+S]", "save")
	button(footer, "Done [Enter / F2]", "finish")
	geometry = ImmediateGeometry.new()
	geometry.set_as_toplevel(true)
	var material = SpatialMaterial.new()
	material.flags_unshaded = true
	material.flags_no_depth_test = true
	material.vertex_color_use_as_albedo = true
	geometry.material_override = material
	add_child(geometry)
	visible = false

func button(parent, text, method, args = []):
	var control = Button.new()
	control.text = text
	control.focus_mode = Control.FOCUS_NONE
	control.connect("pressed", self, method, args)
	parent.add_child(control)
	return control

func message(text, failed = false):
	status.text = text
	status.modulate = Color(1, 0.4, 0.3) if failed else Color(0.6, 1, 0.7)

func begin():
	if not preload("res://scripts/developer_tools.gd").enabled(): return false
	if editing:
		return finish()
	if not freecam.is_active or not (freecam.show_paths or freecam.show_objectives or freecam.show_spawns or freecam.show_pickups):
		return false
	if multiplayer.has_network_peer():
		freecam.help_label.text = "Map editing is available in offline skirmish."
		return false
	map_id = str(freecam.game.recovered_map.map_id)
	draft = GameplayEdits.data_for(map_id)
	if GameplayEdits.errors.has(map_id):
		freecam.help_label.text = GameplayEdits.errors[map_id]
		return false
	var bm = freecam.game.bot_manager
	if not bm.nav_graph_ready:
		bm.build_navigation_graph()
	nav_draft = []
	nav_authored = draft.navigation != null
	if nav_authored:
		nav_draft = draft.navigation.duplicate(true)
	else:
		for i in range(bm.nav_points.size()):
			var p = bm.nav_points[i]
			var id = bm.nav_point_ids[i] if i < bm.nav_point_ids.size() else "nav_%d" % i
			nav_draft.append({"id": id, "position": array(p)})
	spawn_draft = freecam.game.recovered_map.get_spawn_records()
	spawn_authored = draft.get("spawns", null) != null
	pickup_draft = freecam.game.pickup_manager.get_records(map_id)
	pickup_authored = draft.get("pickups", null) != null
	selected = {}
	history.clear()
	dirty = false
	dragging = false
	placing = ""
	edit_kind = "pickups" if freecam.show_pickups else ("spawns" if freecam.show_spawns else ("navigation" if freecam.show_paths else "objectives"))
	category.select(["navigation", "objectives", "spawns", "pickups"].find(edit_kind))
	editing = true
	visible = true
	last_saved = snapshot()
	frozen.clear()
	for bot in bm.get_active_bots():
		freeze_entity(bot)
	freeze_entity(freecam.game.pickup_manager)
	freeze_entity(freecam.game.game_mode_manager)
	var mode = freecam.game.game_mode_manager.current_mode
	if is_instance_valid(mode):
		for actor in mode.objectives:
			if is_instance_valid(actor):
				freeze_entity(actor)
	preload("res://scripts/mouse_helper.gd").release_mouse()
	message("Edits save to:\n" + GameplayEdits.save_path(map_id))
	status.hint_tooltip = ProjectSettings.globalize_path(GameplayEdits.save_path(map_id))
	return true

func freeze_entity(node):
	frozen.append([weakref(node), node.is_physics_processing(), node.is_processing()])
	node.set_physics_process(false)
	node.set_process(false)

func snapshot():
	return {"draft": draft.duplicate(true), "navigation": nav_draft.duplicate(true), "authored": nav_authored, "spawns": spawn_draft.duplicate(true), "spawn_authored": spawn_authored, "pickups": pickup_draft.duplicate(true), "pickup_authored": pickup_authored}

func vector(p):
	return Vector3(float(p[0]), float(p[1]), float(p[2]))
func array(p):
	return [p.x, p.y, p.z]

func connection_count(record):
	if record.get("kind", "") != "navigation":
		return -1
	var bm = freecam.game.bot_manager
	var index = bm.nav_point_ids.find(record.id)
	return bm.nav_astar.get_point_connections(index).size() if index >= 0 else 0

func record_color(record):
	var active = not selected.empty() and selected.kind == record.kind and selected.id == record.id and selected.get("mode", "") == record.get("mode", "")
	if active:
		return Color(1, 0.4, 0.9)
	if record.kind == "pickups":
		return freecam.pickup_overlay.color(record)
	if record.kind == "spawns":
		if not record.enabled:
			return Color(0.6, 0.6, 0.6)
		return Color(0.4, 0.75, 1) if record.team == "allies" else (Color(1, 0.65, 0.2) if record.team == "axis" else Color(0.5, 1, 0.5))
	return Color(1, 0.35, 0.25) if connection_count(record) == 0 else Color(0.3, 1, 1)

func _category_changed(index):
	category.select(index)
	edit_kind = ["navigation", "objectives", "spawns", "pickups"][index]
	selected = {}
	placing = ""
	freecam.set_inspection_view(edit_kind)

func _objective_filter_changed(_index):
	selected = {}
	placing = ""

func records():
	var result = []
	if edit_kind == "navigation":
		for i in range(nav_draft.size()):
			result.append({"kind": "navigation", "id": nav_draft[i].id, "index": i, "position": vector(nav_draft[i].position)})
	elif edit_kind in ["spawns", "pickups"]:
		var source = pickup_draft if edit_kind == "pickups" else spawn_draft
		for i in range(source.size()):
			var record = source[i].duplicate(true)
			record["kind"] = edit_kind
			record["index"] = i
			record.position = vector(record.position)
			result.append(record)
	else:
		for marker in freecam.objective_overlay.collect_markers():
			if objective_filter.selected > 0 and marker.mode != Layouts.MODES[objective_filter.selected - 1]:
				continue
			var position = GameplayEdits.objective_position(map_id, marker.mode, marker.id, marker.position)
			var pending = draft.objectives.get(marker.mode, {}).get(marker.id, null)
			if pending != null:
				position = vector(pending)
			result.append({"kind": "objectives", "mode": marker.mode, "id": marker.id, "position": position})
	return result

func pick(screen):
	var closest = {}
	var best = 20.0
	for record in records():
		if freecam.is_position_behind(record.position):
			continue
		var distance = freecam.unproject_position(record.position).distance_to(screen)
		if distance < best:
			best = distance
			closest = record.duplicate()
	selected = closest
	if not selected.empty() and selected.kind == "spawns":
		spawn_team.select(["neutral", "allies", "axis"].find(spawn_draft[selected.index].team))
	if not selected.empty() and selected.kind == "pickups":
		sync_pickup_controls()
	return not selected.empty()

func set_selected_position(position):
	if selected.empty():
		return false
	if selected.kind == "navigation":
		nav_draft[selected.index].position = array(position)
		nav_authored = true
	elif selected.kind == "pickups":
		pickup_draft[selected.index].position = array(position)
		pickup_authored = true
	elif selected.kind == "spawns":
		spawn_draft[selected.index].position = array(position)
		spawn_authored = true
	else:
		if not draft.objectives.has(selected.mode):
			draft.objectives[selected.mode] = {}
		draft.objectives[selected.mode][selected.id] = array(position)
	selected.position = position
	dirty = true
	return true

func ray_surface(screen):
	var origin = freecam.project_ray_origin(screen)
	var direction = freecam.project_ray_normal(screen)
	var excluded = freecam.game.bot_manager.navigation_exclusions()
	var hit = freecam.get_world().direct_space_state.intersect_ray(origin, origin + direction * 1000, excluded, 1)
	if hit.empty() or hit.normal.y < 0.707:
		return null
	return hit.position

func arm_new():
	_category_changed(3 if edit_kind == "pickups" else (2 if edit_kind == "spawns" else 0))
	placing = "new"
	message("Click a walkable surface to add a " + ("pickup." if edit_kind == "pickups" else ("spawn." if edit_kind == "spawns" else "bot point.")))

func arm_surface():
	if selected.empty():
		message("Select a point first.", true)
		return
	placing = "surface"
	message("Click the floor/storey to use for this point.")

func add_point(position):
	if edit_kind == "pickups":
		var id = "custom_pickup_%d_%d" % [OS.get_unix_time(), OS.get_ticks_usec()]
		var type = ["health", "ammo", "rocket", "grenade"][pickup_type.selected]
		var amount = int(pickup_amount.value)
		if type != "ammo" and amount < 1:
			amount = 50 if type == "health" else (2 if type == "grenade" else 1)
		pickup_draft.append({"id": id, "source_id": "custom", "position": array(position), "type": type, "amount": amount, "respawn": pickup_respawn.value, "enabled": true})
		selected = {"kind": "pickups", "id": id, "index": pickup_draft.size() - 1, "position": position}
		pickup_authored = true
		dirty = true
		return save()
	var is_spawn = edit_kind == "spawns"
	var id = ("custom_spawn_" if is_spawn else "custom_") + str(OS.get_unix_time())
	var suffix = 0
	var ids = {}
	for point in (spawn_draft if is_spawn else nav_draft):
		ids[point.id] = true
	while ids.has(id + "_%d" % suffix):
		suffix += 1
	id += "_%d" % suffix
	if is_spawn:
		spawn_draft.append({"id": id, "source_id": "custom", "position": array(position), "yaw": rad2deg(freecam.yaw), "team": ["neutral", "allies", "axis"][spawn_team.selected], "enabled": true, "team_source": "custom"})
		selected = {"kind": "spawns", "id": id, "index": spawn_draft.size() - 1, "position": position}
		spawn_authored = true
		dirty = true
		return save()
	nav_draft.append({"id": id, "position": array(position)})
	selected = {"kind": "navigation", "id": id, "index": nav_draft.size() - 1, "position": position}
	nav_authored = true
	dirty = true
	return save()

func delete_selected():
	if selected.empty() or not selected.kind in ["navigation", "spawns", "pickups"]:
		message("Only bot, spawn and pickup points can be deleted. Move objectives instead.", true)
		return false
	if selected.kind == "pickups":
		pickup_draft.remove(selected.index)
		pickup_authored = true
	elif selected.kind == "spawns":
		spawn_draft.remove(selected.index)
		spawn_authored = true
	else:
		nav_draft.remove(selected.index)
		nav_authored = true
	selected = {}
	dirty = true
	return save()

func adjust_height(amount):
	if set_selected_position(selected.get("position", Vector3.ZERO) + Vector3(0, amount, 0)):
		return save()
	return false

func set_spawn_team(index):
	if selected.empty() or selected.kind != "spawns":
		return false
	spawn_draft[selected.index].team = ["neutral", "allies", "axis"][index]
	spawn_draft[selected.index].team_source = "custom"
	spawn_authored = true
	dirty = true
	return save()

func rotate_spawn(amount):
	if selected.empty() or selected.kind != "spawns":
		return false
	spawn_draft[selected.index].yaw = fposmod(float(spawn_draft[selected.index].yaw) + amount, 360.0)
	spawn_authored = true
	dirty = true
	return save()

func face_spawn():
	if selected.empty() or selected.kind != "spawns":
		return false
	return rotate_spawn(rad2deg(freecam.yaw) - float(spawn_draft[selected.index].yaw))

func toggle_spawn():
	if selected.empty() or selected.kind != "spawns":
		return false
	spawn_draft[selected.index].enabled = not spawn_draft[selected.index].enabled
	spawn_authored = true
	dirty = true
	return save()

func test_spawn():
	if selected.empty() or selected.kind != "spawns":
		return false
	var point = spawn_draft[selected.index]
	var resolved = freecam.game.recovered_map.resolve_spawn_position(vector(point.position), freecam.game.bot_manager.navigation_exclusions())
	if not resolved.ok:
		message("Cannot test spawn: " + resolved.message, true)
		return false
	var player = freecam.player
	player.spawn_position = resolved.position
	player.spawn_yaw = deg2rad(float(point.yaw))
	player.reset_to_spawn()
	freecam.global_transform.origin = resolved.position + Vector3(0, 2.5, 5)
	freecam.look_at(resolved.position, Vector3.UP)
	freecam.yaw = freecam.rotation.y
	freecam.pitch = freecam.rotation.x
	message("Testing %s at (%.2f, %.2f, %.2f)" % [point.id, resolved.position.x, resolved.position.y, resolved.position.z])
	return true

func apply_runtime():
	var game = freecam.game
	if str(game.recovered_map.map_id) != map_id:
		return
	if JSON.print(game.pickup_manager.records) != JSON.print(game.pickup_manager.get_records(map_id)):
		game.pickup_manager.reload()
	if edit_kind == "pickups":
		return
	game.recovered_map.reload_spawn_data()
	game.bot_manager.build_navigation_graph()
	for bot in game.bot_manager.get_active_bots():
		bot.current_path = PoolVector3Array()
		bot.path_idx = 0
		bot.goal_wait_timer = 0
		bot.path_retry_timer = 0
	var mode = game.game_mode_manager.current_mode
	if is_instance_valid(mode):
		var locations = {}
		for entry in Layouts.positions(mode.mode_id, map_id, game.recovered_map.spawn):
			locations[str(entry[0])] = entry[1]
		for actor in mode.objectives:
			if not is_instance_valid(actor) or actor.is_queued_for_deletion():
				continue
			var id = actor.get("team") if mode.mode_id == "infiltration" else (actor.get("site_id") if mode.mode_id == "demolition" else actor.get("point_id"))
			var position = locations.get(str(id), actor.global_transform.origin)
			if mode.mode_id == "infiltration":
				var flag_position = actor.flag_node.global_transform.origin
				actor.global_transform.origin = position
				actor.home_position = position
				if actor.state != actor.FlagState.HOME:
					actor.flag_node.global_transform.origin = flag_position
			else:
				actor.global_transform.origin = position
	freecam.objective_overlay.cached_key = ""

func save(record_history = true):
	draft.navigation = nav_draft.duplicate(true) if nav_authored else null
	draft.spawns = spawn_draft.duplicate(true) if spawn_authored else null
	draft.pickups = pickup_draft.duplicate(true) if pickup_authored else null
	var result = GameplayEdits.commit(map_id, draft)
	if not result.ok:
		dirty = true
		message("NOT SAVED: " + result.message + "\nRetry Save before leaving.", true)
		return false
	if dirty and record_history:
		history.append(last_saved.duplicate(true))
		if history.size() > 32:
			history.pop_front()
	dirty = false
	last_saved = snapshot()
	apply_runtime()
	var links = connection_count(selected)
	message("SAVED\n" + result.path + ("\n%d walkable links" % links if links >= 0 else ""))
	status.hint_tooltip = ProjectSettings.globalize_path(result.path)
	return true

func undo():
	if history.empty():
		return false
	var previous = history.pop_back()
	draft = previous.draft.duplicate(true)
	nav_draft = previous.navigation.duplicate(true)
	nav_authored = previous.authored
	spawn_draft = previous.spawns.duplicate(true)
	spawn_authored = previous.spawn_authored
	pickup_draft = previous.pickups.duplicate(true)
	pickup_authored = previous.pickup_authored
	selected = {}
	dirty = true
	return save(false)

func finish():
	if not editing:
		return true
	if dirty and not save():
		return false
	dragging = false
	placing = ""
	editing = false
	fly_held = false
	visible = false
	geometry.clear()
	for state in frozen:
		var bot = state[0].get_ref()
		if is_instance_valid(bot):
			bot.set_physics_process(state[1])
			bot.set_process(state[2])
	frozen.clear()
	preload("res://scripts/mouse_helper.gd").capture_mouse()
	return true

func handle_input(event):
	if not editing:
		return false
	if event is InputEventMouseButton:
		if event.button_index == BUTTON_RIGHT:
			fly_held = event.pressed
			if fly_held:
				preload("res://scripts/mouse_helper.gd").capture_mouse()
			else:
				preload("res://scripts/mouse_helper.gd").release_mouse()
			return true
		if fly_held:
			return false
		if event.button_index == BUTTON_LEFT:
			if not event.pressed:
				if dragging:
					dragging = false
					if dirty:
						save()
				return true
			if placing != "":
				var surface = ray_surface(event.position)
				if surface == null:
					message("No walkable surface under the cursor.", true)
					return true
				if placing == "new":
					add_point(surface + Vector3(0, 0.95 if edit_kind == "spawns" else (0.03 if edit_kind == "pickups" else 0.9), 0))
				else:
					set_selected_position(surface + Vector3(0, 0.9 if selected.kind == "navigation" else (0.95 if selected.kind == "spawns" else (0.03 if selected.kind == "pickups" else 0)), 0))
					save()
				placing = ""
				return true
			if pick(event.position):
				drag_origin = selected.position
				var plane = Plane(Vector3.UP, drag_origin.y)
				var intersection = plane.intersects_ray(freecam.project_ray_origin(event.position), freecam.project_ray_normal(event.position))
				drag_offset = drag_origin - intersection if intersection != null else Vector3.ZERO
				dragging = true
			return true
		return true
	if event is InputEventMouseMotion and not fly_held:
		if dragging and not selected.empty():
			var plane = Plane(Vector3.UP, drag_origin.y)
			var point = plane.intersects_ray(freecam.project_ray_origin(event.position), freecam.project_ray_normal(event.position))
			if point != null:
				point += drag_offset
				if selected.kind in ["navigation", "spawns", "pickups"]:
					var height = 0.95 if selected.kind == "spawns" else (0.03 if selected.kind == "pickups" else 0.9)
					var hit = preload("res://scripts/map_floor.gd").find_floor(freecam.get_world().direct_space_state, point, freecam.game.bot_manager.navigation_exclusions())
					if hit.empty() or abs(hit.position.y + height - drag_origin.y) > 0.75:
						message("No floor at this height. F places a point on another surface.", true)
						return true
					point.y = hit.position.y + height
				set_selected_position(point)
		return true
	if event is InputEventKey and event.pressed and not event.echo:
		if event.control and event.scancode == KEY_S:
			save()
		elif event.control and event.scancode == KEY_Z:
			undo()
		elif event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_F1, KEY_F2, KEY_ESCAPE]:
			finish()
		elif event.scancode == KEY_TAB:
			_category_changed((category.selected + 1) % 4)
		elif event.scancode == KEY_N:
			arm_new()
		elif event.scancode == KEY_F:
			arm_surface()
		elif event.scancode == KEY_DELETE:
			delete_selected()
		elif event.scancode == KEY_PAGEUP:
			adjust_height(0.25)
		elif event.scancode == KEY_PAGEDOWN:
			adjust_height(-0.25)
		elif edit_kind == "pickups" and not fly_held and event.scancode == KEY_B:
			toggle_pickup()
		elif edit_kind == "spawns" and not fly_held and event.scancode == KEY_B:
			toggle_spawn()
		elif edit_kind == "spawns" and not fly_held and event.scancode == KEY_R:
			face_spawn()
		elif edit_kind == "spawns" and not fly_held and event.scancode == KEY_T:
			test_spawn()
		elif edit_kind == "spawns" and event.scancode in [KEY_BRACKETLEFT, KEY_BRACKETRIGHT]:
			rotate_spawn(-15 if event.scancode == KEY_BRACKETLEFT else 15)
		else:
			return false
		return true
	return false

func _input(event):
	if not editing:
		return
	# Numeric field editing must receive Delete/Enter before map hotkeys.
	if event is InputEventKey and get_focus_owner() is LineEdit and not event.control and event.scancode != KEY_ESCAPE:
		return
	# Catch release even over the sidebar, and commands before the game's
	# Escape/chat handling. Ordinary clicks still go through GUI hit testing.
	if event is InputEventKey or (dragging and (event is InputEventMouseMotion or (event is InputEventMouseButton and not event.pressed))):
		if handle_input(event):
			get_tree().set_input_as_handled()

func _process(_delta):
	if not editing:
		return
	if str(freecam.game.recovered_map.map_id) != map_id:
		finish()
		return
	panel.rect_position.x = max(8, get_viewport_rect().size.x - 296)
	panel.rect_size = Vector2(286, max(160, get_viewport_rect().size.y - 100))
	objective_filter.visible = edit_kind == "objectives"
	spawn_controls.visible = edit_kind == "spawns"
	pickup_controls.visible = edit_kind == "pickups"
	new_button.text = "New pickup [N], then click floor" if edit_kind == "pickups" else ("New spawn [N], then click floor" if edit_kind == "spawns" else "New bot point [N], then click floor")
	freecam.info_label.text = "EDITING %s | Bots held | %d bot points | %s | Right mouse + WASD to fly" % [map_id, nav_draft.size(), "UNSAVED" if dirty else "Saved edits"]
	if selected.empty():
		selection_label.text = "Click a point to select / drag"
	else:
		var p = selected.position
		var links = connection_count(selected)
		selection_label.text = "%s %s%s\nX %.2f  Y %.2f  Z %.2f%s" % [selected.get("mode", "PICKUP" if selected.kind == "pickups" else ("SPAWN" if selected.kind == "spawns" else "BOT")), selected.id, " (%d links)" % links if links >= 0 else "", p.x, p.y, p.z, "  *unsaved" if dirty else ""]
	spawn_details.text = "Select a spawn. Grey points are disabled. Legacy team labels are inferred."
	if not selected.empty() and selected.kind == "spawns":
		var point = spawn_draft[selected.index]
		var resolved = freecam.game.recovered_map.resolve_spawn_position(vector(point.position), freecam.game.bot_manager.navigation_exclusions())
		spawn_details.text = "%s | %s\nYaw %.1f | %s\n%s" % [point.get("source_id", point.id), "ENABLED" if point.enabled else "DISABLED", point.yaw, point.get("team_source", "custom"), resolved.message]
		var p = vector(point.position)
		selection_label.text = "%s | %s\n%s %s | Yaw %.1f\nX %.2f  Y %.2f  Z %.2f\n%s" % [point.id, point.get("source_id", "custom"), point.team.to_upper(), "on" if point.enabled else "off", point.yaw, p.x, p.y, p.z, resolved.message]
	geometry.clear()
	geometry.begin(Mesh.PRIMITIVE_LINES)
	for record in records():
		var is_selected = not selected.empty() and selected.kind == record.kind and selected.id == record.id and selected.get("mode", "") == record.get("mode", "")
		geometry.set_color(record_color(record))
		var p = record.position
		for axis in [Vector3.RIGHT, Vector3.UP, Vector3.FORWARD]:
			geometry.add_vertex(p - axis * (0.55 if is_selected else 0.2))
			geometry.add_vertex(p + axis * (0.55 if is_selected else 0.2))
	geometry.end()
	update()

func _draw():
	if not editing:
		return
	for record in records():
		if freecam.is_position_behind(record.position):
			continue
		var p = freecam.unproject_position(record.position)
		if panel.get_global_rect().has_point(p):
			continue
		var is_selected = not selected.empty() and selected.kind == record.kind and selected.id == record.id and selected.get("mode", "") == record.get("mode", "")
		draw_circle(p, 6 if is_selected else 4, record_color(record))

func sync_pickup_controls():
	syncing_pickup_controls = true
	var point = pickup_draft[selected.index]
	pickup_type.select(["health", "ammo", "rocket", "grenade"].find(point.type))
	pickup_amount.min_value = 0 if point.type == "ammo" else 1
	pickup_amount.value = point.amount
	pickup_respawn.value = point.respawn
	syncing_pickup_controls = false
func set_pickup_type(index):
	if syncing_pickup_controls or selected.empty() or selected.kind != "pickups":
		return false
	var point = pickup_draft[selected.index]
	point.type = ["health", "ammo", "rocket", "grenade"][index]
	point.amount = [50, 0, 1, 2][index]
	sync_pickup_controls()
	pickup_authored = true
	dirty = true
	return save()
func set_pickup_amount(value):
	return set_pickup_property("amount", int(value))
func set_pickup_respawn(value):
	return set_pickup_property("respawn", float(value))
func set_pickup_property(key, value):
	if syncing_pickup_controls or selected.empty() or selected.kind != "pickups":
		return false
	pickup_draft[selected.index][key] = value
	pickup_authored = true
	dirty = true
	return save()
func toggle_pickup():
	if selected.empty() or selected.kind != "pickups":
		return false
	return set_pickup_property("enabled", not pickup_draft[selected.index].enabled)
