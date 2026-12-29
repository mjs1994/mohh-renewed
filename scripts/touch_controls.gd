extends CanvasLayer
# On-screen controls for Android and iOS, drawn here (thin rings, our own icons). Everything routes through the same
# InputMap actions the keyboard/controller use, plus Player.apply_look_delta for aiming, so no gameplay code
# changes. Hidden whenever a controller is connected, a menu is open or no map is active.
#   left part of the screen  = floating move stick
#   any other free touch     = look (drag), with aim assist (player._touch_assist)
#   right thumb cluster      = fire, aim (toggle), jump, reload, crouch, melee, use (only when usable)
#   above the move stick     = sprint (toggle; dragging the stick up onto it also sprints)
#   bottom middle            = weapon slots 1 / 2 / grenade
#   under the health bar     = pause
# Auto Shoot (a row in Settings) fires when the crosshair is on an enemy and takes the fire button away, except for
# grenades and rocket launchers, which it never fires.
# Sprint turns itself off when the stick is released, on crouch, and when stamina runs out.
# Menus (controls hidden): Godot's touch->mouse emulation is off (project.godot); taps are sent as a click on RELEASE
# only if the finger barely moved, vertical drags scroll with mouse-wheel events, and a registered BACK prompt button
# (menu_prompts.gd) sends the cancel button.
const STICK_RADIUS = 90.0
const STICK_DEADZONE = 0.12
const LOOK_SCALE = 3.0
const TAP_SLOP = 20.0
const TAP_MAX_MS = 700
const SCROLL_STEP = 34.0
const SWIPE_STEP = 70.0
const SPRINT_PUSH = 1.25 # stick radii above its centre
const STICK_HOME = Vector2(100, 100) # from the left and the bottom edge: the ring stands 10 from each, as the radar does
const AUTO_FILE = "user://touch.cfg"
const AUTO_REACT = 0.08 # seconds on a target before the first shot
const AUTO_PULSE = 0.12 # weapons that fire once a press are pressed again this often
const ACCENT = Color(0.86, 0.65, 0.23)

var game
var forced = false
var active = false
var screen = Vector2(960, 544)
var auto_fire = false
var auto_firing = false
var auto_timer = 0.0
var auto_on_target = 0.0
var reload_wait = 0.0
var texture_cache = {}
var buttons = {}
var button_touch = {}
var stick_id = -1
var stick_origin = Vector2.ZERO
var stick_vec = Vector2.ZERO
var look_id = -1
var sprint_latched = false
var aim_latched = false
var held_actions = {}
var removed_mouse_events = []
var canvas
var menu_touch = {}

func _ready():
	layer = 90
	pause_mode = PAUSE_MODE_PROCESS # the officer's letter pauses the world and waits for a tap
	forced = OS.get_environment("MOHH_FORCE_TOUCH") == "1"
	var config = ConfigFile.new()
	if config.load(AUTO_FILE) == OK: auto_fire = bool(config.get_value("touch", "auto_fire", false))
	canvas = Control.new()
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	canvas.connect("draw", self, "_draw_controls")
	add_child(canvas)
	_layout()
	visible = false

var touch_platform = OS.has_feature("Android") or OS.has_feature("iOS")
func platform_wants_touch():
	# Split screen is played with controllers, on a tablet too.
	return (forced or touch_platform) and not (game != null and is_instance_valid(game) and game.seat >= 0)

# The Vita has its buttons: its screen only works the menus, and nothing is drawn.
var menu_only = OS.get_name() in ["Vita", "PSVita"] or OS.get_environment("MOHH_FORCE_MENU_TOUCH") == "1"

func _playing():
	return game.map_active and is_instance_valid(game.player) and not game.player.menu_open

# What a notch or a round corner takes from the right of the picture, in the picture's own units.
static func right_inset(window, safe, width):
	if window.x <= 0.0 or safe.size.x <= 0.0: return 0.0
	return clamp((window.x - safe.end.x) * width / window.x, 0.0, width * 0.12)

func _layout():
	screen = get_viewport().get_visible_rect().size
	var w = screen.x
	if OS.get_name() == "iOS": w -= right_inset(OS.get_window_size(), OS.get_window_safe_area(), screen.x)
	var h = screen.y
	buttons = {
		"fire": {"pos": Vector2(w - 160, h - 184), "r": 50.0, "mode": "hold", "action": "fire"},
		"aim": {"pos": Vector2(w - 60, h - 228), "r": 40.0, "mode": "toggle", "action": "aim"},
		"jump": {"pos": Vector2(w - 60, h - 140), "r": 38.0, "mode": "tap", "action": "jump"},
		"crouch": {"pos": Vector2(w - 144, h - 100), "r": 32.0, "mode": "tap", "action": "crouch_toggle"},
		"reload": {"pos": Vector2(w - 256, h - 108), "r": 36.0, "mode": "tap", "action": "reload_weapon"},
		"melee": {"pos": Vector2(w - 272, h - 202), "r": 32.0, "mode": "tap", "action": "melee"},
		"sprint": {"pos": Vector2(STICK_HOME.x, h - STICK_HOME.y - 156), "r": 48.0, "mode": "toggle", "action": "sprint"},
		"use": {"pos": Vector2(w - 272, h - 290), "r": 38.0, "mode": "hold", "action": "use", "needs_use": true},
		"pause": {"pos": Vector2(218, 92), "r": 28.0, "mode": "pause", "action": "pause"},
		"primary": {"pos": Vector2(w * 0.5 - 84, h - 38), "r": 36.0, "mode": "slot", "slot": 0, "shape": "square"},
		"secondary": {"pos": Vector2(w * 0.5, h - 38), "r": 36.0, "mode": "slot", "slot": 1, "shape": "square"},
		"grenade": {"pos": Vector2(w * 0.5 + 84, h - 38), "r": 36.0, "mode": "slot", "slot": 2, "shape": "square"}}
	_place_pause()

# Under the health bar, wherever the game on screen has put it. Heroes 2 shows no health bar: there, over the stamina bar.
func _place_pause():
	if game == null or not is_instance_valid(game) or not is_instance_valid(game.hud) or not is_instance_valid(game.hud.health_bar): return
	var h2 = game.hud.style == game.hud.Style.HEROES2
	var bar = game.hud.health_bar.get_global_rect() # in Heroes 2 that panel draws only the stamina bar, upright at its left edge
	if bar.position.x >= 0.0 and bar.position.y >= 0.0 and bar.end.y < screen.y * 0.5:
		# (the radar is just left of the upright bar, so the button leans a little to the right)
		buttons.pause.pos = Vector2(bar.position.x + 22.0, bar.position.y - 30.0) if h2 else Vector2(bar.position.x + 36.0, bar.end.y + 34.0)

# Grenades and rocket launchers: Auto Shoot leaves them alone, so the thumb keeps its button.
func _by_hand_only():
	var player = game.player
	if not is_instance_valid(player) or player.current_weapon >= player.weapons.size(): return false
	var id = str(player.weapons[player.current_weapon].id)
	return id.begins_with("grenade") or id.begins_with("bazooka") or "bazooka" in id or "panz" in id

func set_auto_fire(on):
	auto_fire = on
	if not on and auto_firing:
		auto_firing = false
		_send("fire", false)
	var config = ConfigFile.new()
	config.set_value("touch", "auto_fire", auto_fire)
	config.save(AUTO_FILE)

func button_visible(name):
	var b = buttons[name]
	if name == "fire" and auto_fire and is_instance_valid(game.player): return _by_hand_only()
	if b.get("needs_use", false):
		return is_instance_valid(game.player) and game.player.can_use_something() # an objective, or a gun on the ground
	return true

func _process(delta):
	if not (forced or touch_platform or active): return
	var want = false
	if game and is_instance_valid(game) and platform_wants_touch():
		want = game.map_active and is_instance_valid(game.player) and not game.player.menu_open and not get_tree().paused and Input.get_connected_joypads().empty()
	if want != active: _set_active(want)
	if active:
		if get_viewport().get_visible_rect().size != screen: _layout()
		_place_pause()
		_auto_untoggle()
		_auto_fire(delta)
		canvas.update()

func _auto_untoggle():
	var player = game.player
	if not sprint_latched: return
	if stick_id == -1 or player.stamina_exhausted or player.crouched or player.stamina <= 0.0:
		_set_sprint(false)

# Auto fire presses the same "fire" action a thumb would, and only while an enemy is under the crosshair.
func _auto_fire(delta):
	var on_target = auto_fire and _enemy_under_crosshair()
	auto_on_target = auto_on_target + delta if on_target else 0.0
	if auto_fire: _auto_reload(delta)
	if _fire_held(): # the thumb has it
		auto_firing = false
		return
	if auto_on_target < AUTO_REACT:
		if auto_firing:
			auto_firing = false
			_send("fire", false)
		return
	auto_firing = true
	if game.player.is_automatic_weapon():
		_send("fire", true)
		return
	auto_timer -= delta
	if auto_timer <= 0.0:
		auto_timer = AUTO_PULSE * 0.5
		_send("fire", not held_actions.get("fire", false))

# With no fire button to press on an empty gun, Auto Shoot has to ask for the reload itself.
func _auto_reload(delta):
	reload_wait -= delta
	var player = game.player
	if reload_wait > 0.0 or player.health <= 0 or player.pending_reload or player.current_weapon >= player.weapons.size(): return
	var id = str(player.weapons[player.current_weapon].id)
	if _by_hand_only() or not player.ammunition.has(id) or player.ammunition[id].loaded > 0 or player.ammunition[id].reserve <= 0: return
	reload_wait = 0.5
	_tap("reload_weapon")

func _tap(action):
	_send(action, true)
	get_tree().create_timer(0.08).connect("timeout", self, "_send", [action, false])

func _fire_held():
	return button_touch.values().has("fire")

func _enemy_under_crosshair():
	var player = game.player
	if player.health <= 0 or player.is_sprinting or player.current_weapon >= player.weapons.size(): return false
	var id = str(player.weapons[player.current_weapon].id)
	if _by_hand_only(): return false # never blow yourself up
	if player.ammunition.has(id) and player.ammunition[id].loaded <= 0: return false
	var eye = player.camera.global_transform.origin
	var reach = 120.0 if player.is_scoped_aiming() else 60.0
	var mask = 2 if game.map_active and game.recovered_map.has_scenery_collision() else 1
	var hit = player.get_world().direct_space_state.intersect_ray(eye, eye - player.camera.global_transform.basis.z * reach, [player], mask | 4)
	if hit.empty(): return false
	var node = hit.collider
	while node != null and node != game:
		if "health" in node and "team" in node: return player.aim_assist.enemy(player, node)
		node = node.get_parent()
	return false

func _set_sprint(on):
	if sprint_latched == on: return
	sprint_latched = on
	_send("sprint", on)

func _set_aim(on):
	if aim_latched == on: return
	aim_latched = on
	_send("aim", on)

func _set_active(on):
	active = on
	visible = on
	menu_touch.clear()
	if is_instance_valid(game.player): game.player.touch_active = on
	if on:
		# Touch must not also fire through the mouse bindings: park them while the controls are active.
		for action in ["fire", "aim"]:
			for event in InputMap.get_action_list(action):
				if event is InputEventMouseButton:
					removed_mouse_events.append([action, event])
					InputMap.action_erase_event(action, event)
	else:
		_release_all()
		for pair in removed_mouse_events:
			if not InputMap.action_has_event(pair[0], pair[1]): InputMap.action_add_event(pair[0], pair[1])
		removed_mouse_events.clear()

func _send(action, pressed, strength = 1.0):
	if not InputMap.has_action(action): return
	var moving = action.begins_with("move_")
	if not moving and held_actions.get(action, false) == pressed: return
	if moving and not pressed and not held_actions.get(action, false): return
	var event = InputEventAction.new()
	event.action = action
	event.pressed = pressed
	event.strength = strength if pressed else 0.0
	Input.parse_input_event(event)
	held_actions[action] = pressed

func _release_all():
	for action in held_actions.keys():
		if held_actions[action]: _send(action, false)
	held_actions.clear()
	button_touch.clear()
	auto_firing = false
	stick_id = -1
	look_id = -1
	stick_vec = Vector2.ZERO
	sprint_latched = false
	aim_latched = false

func _button_at(pos):
	var best = ""
	var best_dist = 1e9
	for name in buttons:
		if not button_visible(name): continue
		var b = buttons[name]
		var d = pos.distance_to(b.pos)
		if d <= b.r * 1.12 and d < best_dist:
			best = name
			best_dist = d
	return best

func _press_button(name):
	var b = buttons[name]
	match b.mode:
		"hold": _send(b.action, true)
		"tap", "pause":
			if b.action == "crouch_toggle": _set_sprint(false)
			_send(b.action, true)
			get_tree().create_timer(0.08).connect("timeout", self, "_send", [b.action, false])
		"toggle":
			if b.action == "sprint": _set_sprint(not sprint_latched)
			else: _set_aim(not aim_latched)
		"slot":
			if is_instance_valid(game.player): game.player.select_active_slot(b.slot)

func _release_button(name):
	var b = buttons[name]
	if b.mode == "hold": _send(b.action, false)

func _update_stick(pos):
	stick_vec = (pos - stick_origin) / STICK_RADIUS
	var pushed = stick_vec.y < -SPRINT_PUSH and abs(stick_vec.x) < abs(stick_vec.y) * 0.7
	var on_icon = stick_vec.y < -0.5 and pos.distance_to(buttons.sprint.pos) <= buttons.sprint.r * 1.12
	if pushed or on_icon: _set_sprint(true)
	if stick_vec.length() > 1.0: stick_vec = stick_vec.normalized()
	var v = stick_vec if stick_vec.length() > STICK_DEADZONE else Vector2.ZERO
	_send("move_right", v.x > 0.0, max(v.x, 0.0))
	_send("move_left", v.x < 0.0, max(-v.x, 0.0))
	_send("move_back", v.y > 0.0, max(v.y, 0.0))
	_send("move_forward", v.y < 0.0, max(-v.y, 0.0))

# ---- menus -------------------------------------------------------------------------------------------------

func _menu_back_tap(pos):
	# Menus draw touch BACK buttons through menu_prompts.gd, which records their screen rects here.
	var entry = Engine.get_meta("touch_back_prompt") if Engine.has_meta("touch_back_prompt") else null
	if entry == null or OS.get_ticks_msec() - entry.stamp > 1500: return false
	if not entry.rect.has_point(pos): return false
	# Player Options only goes back from its first row; touching a row moves the selection, so reset it first.
	if is_instance_valid(game.options_menu) and game.options_menu.visible and "selection" in game.options_menu:
		game.options_menu.selection = 0
	var cancel = JOY_BUTTON_0 if OS.get_name() == "Switch" else JOY_BUTTON_1
	for pressed in [true, false]:
		var press = InputEventJoypadButton.new()
		press.button_index = cancel
		press.pressed = pressed
		Input.parse_input_event(press)
	return true

func _window_pos(pos):
	# Touch events reach us in viewport (stretched) coordinates, but Input.parse_input_event expects raw window
	# coordinates and the viewport applies the stretch transform again - without this, taps land in the wrong place
	# on any screen whose stretch factor is not 1.
	return get_viewport().get_final_transform().xform(pos)

func _mouse_click(pos):
	pos = _window_pos(pos)
	var motion = InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	Input.parse_input_event(motion)
	for pressed in [true, false]:
		var click = InputEventMouseButton.new()
		click.button_index = BUTTON_LEFT
		click.pressed = pressed
		click.position = pos
		click.global_position = pos
		click.button_mask = BUTTON_MASK_LEFT if pressed else 0
		Input.parse_input_event(click)

func _carousel_menu_showing():
	# The main-menu carousel only moves left/right; vertical drags there must do nothing.
	return is_instance_valid(game.main_menu) and game.main_menu.visible and not game.main_menu.settings_open and game.main_menu.quit_confirm == null

func _swipe_key(direction):
	# Left/right swipes step the carousel and value rows exactly like the arrow keys (which map to ui_left/ui_right).
	for pressed in [true, false]:
		var key = InputEventKey.new()
		key.scancode = KEY_RIGHT if direction > 0 else KEY_LEFT
		key.pressed = pressed
		Input.parse_input_event(key)

func _mouse_wheel(pos, up):
	pos = _window_pos(pos)
	for pressed in [true, false]:
		var wheel = InputEventMouseButton.new()
		wheel.button_index = BUTTON_WHEEL_UP if up else BUTTON_WHEEL_DOWN
		wheel.pressed = pressed
		wheel.position = pos
		wheel.global_position = pos
		Input.parse_input_event(wheel)

# Where the rows stay put and only the highlight moves, it has to go the way the finger goes, not against it.
func _still_list():
	var menu = game.main_menu
	var pages = menu.campaign_setup if is_instance_valid(menu) else null
	if is_instance_valid(pages) and pages.visible: return true
	var lobby = game.lobby_menu
	if not is_instance_valid(lobby): return false
	var online = lobby.psp_menu
	if is_instance_valid(online) and online.visible: return online.games.size() <= online.ROWS
	return lobby.visible and lobby.current_view == lobby.ViewMode.BROWSER and lobby._get_discovered_list().size() <= 8

# The record pages follow the finger itself, not steps of a wheel.
func _long_list():
	var pages = game.main_menu.campaign_setup if is_instance_valid(game.main_menu) else null
	return is_instance_valid(pages) and pages.visible and pages.list.visible and pages.list.furthest() > 0.0

func _hold(pos, kind):
	pos = _window_pos(pos)
	var event = InputEventMouseMotion.new() if kind == "move" else InputEventMouseButton.new()
	if kind != "move":
		event.button_index = BUTTON_LEFT
		event.pressed = kind == "press"
	event.position = pos
	event.global_position = pos
	Input.parse_input_event(event)

func _menu_input(event):
	if event is InputEventScreenTouch:
		if event.pressed:
			menu_touch[event.index] = {"start": event.position, "pos": event.position, "ms": OS.get_ticks_msec(), "moved": false, "scrolled": 0.0, "axis": 0, "stepped": false}
		elif menu_touch.has(event.index):
			var t = menu_touch[event.index]
			menu_touch.erase(event.index)
			# The Vita's engine can give a lifted finger the place of an earlier one.
			var at = t.pos if menu_only else event.position
			if t.get("held", false): _hold(at, "release")
			if not t.moved and OS.get_ticks_msec() - t.ms <= TAP_MAX_MS:
				if not _menu_back_tap(at): _mouse_click(at)
		get_tree().set_input_as_handled()
	elif event is InputEventScreenDrag and menu_touch.has(event.index):
		var t = menu_touch[event.index]
		t.pos = event.position
		var total = event.position - t.start
		if not t.moved and total.length() > TAP_SLOP:
			# Lock the gesture to one axis so a horizontal swipe's vertical jitter can never scroll (and vice versa).
			t.moved = true
			t.axis = 2 if abs(total.x) > abs(total.y) else 1
			t.scrolled = total.x if t.axis == 2 else total.y
			if t.axis == 1 and _long_list():
				t.held = true
				_hold(t.start, "press")
		elif t.moved:
			t.scrolled += event.relative.x if t.axis == 2 else event.relative.y
		if t.moved:
			if t.get("held", false): _hold(event.position, "move")
			elif t.axis == 2:
				# One step per swipe however long it is (a long swipe used to race through many items).
				if not t.stepped and abs(t.scrolled) >= SWIPE_STEP:
					t.stepped = true
					# Finger moves left = content moves left = next item.
					_swipe_key(-1 if t.scrolled > 0 else 1)
			elif not _carousel_menu_showing():
				while abs(t.scrolled) >= SCROLL_STEP:
					# Dragging the content up (finger moves up) scrolls down.
					_mouse_wheel(event.position, (t.scrolled > 0) != _still_list())
					t.scrolled -= SCROLL_STEP * sign(t.scrolled)
		get_tree().set_input_as_handled()

func _input(event):
	if not (event is InputEventScreenTouch or event is InputEventScreenDrag): return
	if not active:
		if platform_wants_touch() or (menu_only and (not _playing() or menu_touch.has(event.index))): _menu_input(event)
		return
	if event is InputEventScreenTouch:
		var index = event.index
		if event.pressed:
			var name = _button_at(event.position)
			if name != "":
				button_touch[index] = name
				_press_button(name)
			elif stick_id == -1 and event.position.x < screen.x * 0.42 and event.position.y > screen.y * 0.18:
				stick_id = index
				stick_origin = event.position
				_update_stick(event.position)
			elif look_id == -1:
				look_id = index
		else:
			if button_touch.has(index):
				var released = button_touch[index]
				button_touch.erase(index)
				_release_button(released)
			elif index == stick_id:
				stick_id = -1
				stick_vec = Vector2.ZERO
				for action in ["move_right", "move_left", "move_back", "move_forward"]: _send(action, false)
				_set_sprint(false)
			elif index == look_id:
				look_id = -1
		get_tree().set_input_as_handled()
	elif event is InputEventScreenDrag:
		if event.index == stick_id:
			_update_stick(event.position)
		elif event.index == look_id and is_instance_valid(game.player):
			game.player.apply_look_delta(event.relative, LOOK_SCALE, true)
		get_tree().set_input_as_handled()

# ---- drawing -----------------------------------------------------------------------------------------------

func _cached(path):
	if not texture_cache.has(path):
		texture_cache[path] = load(path) if path != "" and ResourceLoader.exists(path) else null
	return texture_cache[path]

func _draw_texture_fit(texture, center, box, color):
	if texture == null: return
	var size = texture.get_size()
	var fit = min(box / size.x, box / size.y)
	canvas.draw_texture_rect(texture, Rect2(center - size * fit * 0.5, size * fit), false, color)

func _slot_icon(slot):
	var player = game.player
	if slot < player.active_loadout.size():
		var index = player.active_loadout[slot]
		if index >= 0 and index < player.weapons.size():
			var w = player.weapons[index]
			if slot == 2:
				return _cached("res://assets/touch/%s.png" % str(w.id))
			var path = w.get("icon", "") if w is Dictionary else ""
			return _cached(str(path) if path != null else "")
	return null

func _disc(center, radius, lit, alpha = 1.0):
	canvas.draw_circle(center, radius, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.85) if lit else Color(0.04, 0.05, 0.06, 0.36 * alpha))
	canvas.draw_arc(center, radius, 0.0, TAU, 40, Color(1, 1, 1, (0.9 if lit else 0.55) * alpha), 2.0, true)

# Line pieces and filled shapes in units of the button's radius.
func _line(c, r, points, color, width = 0.11):
	var out = PoolVector2Array()
	for p in points: out.append(c + p * r)
	canvas.draw_polyline(out, color, r * width, true)

func _fill(c, r, points, color):
	var out = PoolVector2Array()
	for p in points: out.append(c + p * r)
	canvas.draw_colored_polygon(out, color, PoolVector2Array(), null, null, true)

func _round(c, r, x, color):
	# One rifle cartridge: case, shoulder and point.
	_fill(c, r, [Vector2(x - 0.11, 0.5), Vector2(x - 0.11, -0.05), Vector2(x - 0.07, -0.2), Vector2(x - 0.07, -0.28), Vector2(x, -0.55),
		Vector2(x + 0.07, -0.28), Vector2(x + 0.07, -0.2), Vector2(x + 0.11, -0.05), Vector2(x + 0.11, 0.5)], color)

func _draw_icon(name, c, r, color):
	# A picture dropped in as assets/touch/button_<name>.png (white on clear) replaces the drawing here.
	var file = "stand" if name == "crouch" and game.player.crouched else name
	var picture = _cached("res://assets/touch/button_%s.png" % file)
	if picture: picture.flags = Texture.FLAG_FILTER # imports are nearest by default, which is jagged when scaled down
	if picture:
		_draw_texture_fit(picture, c, r * 1.3, color)
		return
	match name:
		"fire":
			for x in [-0.3, 0.0, 0.3]: _round(c, r, x, color)
		"aim":
			canvas.draw_arc(c, r * 0.46, 0.0, TAU, 32, color, r * 0.09, true)
			for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]: _line(c, r, [d * 0.22, d * 0.68], color, 0.09)
		"jump":
			_line(c, r, [Vector2(-0.4, -0.02), Vector2(0, -0.45), Vector2(0.4, -0.02)], color, 0.14)
			_line(c, r, [Vector2(0, -0.4), Vector2(0, 0.28)], color, 0.14)
			_line(c, r, [Vector2(-0.45, 0.52), Vector2(0.45, 0.52)], color, 0.14)
		"crouch":
			var down = not game.player.crouched # an arrow the way the press will go
			var way = 1.0 if down else -1.0
			_line(c, r, [Vector2(-0.4, -0.25 * way), Vector2(0, 0.12 * way), Vector2(0.4, -0.25 * way)], color, 0.14)
			_line(c, r, [Vector2(-0.45, 0.45 * way), Vector2(0.45, 0.45 * way)], color, 0.14)
		"reload":
			canvas.draw_arc(c, r * 0.56, -PI * 0.35, PI * 1.35, 32, color, r * 0.1, true)
			_fill(c, r, [Vector2(0.20, -0.62), Vector2(0.58, -0.56), Vector2(0.40, -0.22)], color)
			_round(c, r * 0.6, 0.0, color)
		"melee": # a knife, point up and to the right
			_fill(c, r, [Vector2(-0.14, 0.02), Vector2(0.48, -0.60), Vector2(0.56, -0.56), Vector2(0.50, -0.30), Vector2(0.08, 0.20)], color)
			_line(c, r, [Vector2(-0.32, -0.04), Vector2(0.14, 0.42)], color, 0.11)
			_line(c, r, [Vector2(-0.14, 0.22), Vector2(-0.5, 0.58)], color, 0.18)
		"sprint":
			for offset in [-0.22, 0.26]: _line(c, r, [Vector2(-0.45, offset + 0.2), Vector2(0, offset - 0.25), Vector2(0.45, offset + 0.2)], color, 0.15)
		"use": # a hand
			for finger in [[-0.27, -0.36], [-0.09, -0.56], [0.09, -0.52], [0.27, -0.34]]:
				_line(c, r, [Vector2(finger[0], 0.12), Vector2(finger[0], finger[1])], color, 0.14)
			_line(c, r, [Vector2(-0.55, -0.02), Vector2(-0.27, 0.34)], color, 0.14)
			_fill(c, r, [Vector2(-0.34, 0.02), Vector2(0.34, 0.02), Vector2(0.30, 0.42), Vector2(0.12, 0.58), Vector2(-0.16, 0.58), Vector2(-0.34, 0.34)], color)
		"pause":
			for x in [-0.22, 0.22]: _line(c, r, [Vector2(x, -0.4), Vector2(x, 0.4)], color, 0.2)

func _draw_controls():
	var white = Color(1, 1, 1, 0.92)
	var origin = stick_origin if stick_id != -1 else Vector2(STICK_HOME.x, screen.y - STICK_HOME.y)
	_disc(origin, STICK_RADIUS, false, 0.8)
	canvas.draw_circle(origin + stick_vec.limit_length(1.0) * STICK_RADIUS * 0.7, 30.0, Color(1, 1, 1, 0.55))
	var player = game.player
	for name in buttons:
		if not button_visible(name): continue
		var b = buttons[name]
		var down = button_touch.values().has(name) or (b.mode == "toggle" and ((b.action == "sprint" and sprint_latched) or (b.action == "aim" and aim_latched)))
		var current_slot = b.mode == "slot" and b.slot < player.active_loadout.size() and player.active_loadout[b.slot] == player.current_weapon
		if b.mode == "slot":
			var box = Rect2(b.pos - Vector2(b.r, b.r * 0.82), Vector2(b.r * 2.0, b.r * 1.64))
			canvas.draw_rect(box, Color(0.04, 0.05, 0.06, 0.4))
			canvas.draw_rect(box, ACCENT if current_slot else Color(1, 1, 1, 0.35), false, 2.0)
			_draw_texture_fit(_slot_icon(b.slot), b.pos, b.r * 1.7, white)
			continue
		_disc(b.pos, b.r, down)
		var ink = Color(0.08, 0.07, 0.04) if down else white
		_draw_icon(name, b.pos, b.r, ink)
