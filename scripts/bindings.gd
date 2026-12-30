extends Reference
# The player's own buttons and keys, laid over what main.gd configure_input() sets up. One set for everyone at this machine
# (split screen copies it for each seat), kept in user://settings.cfg. An action without an entry keeps its default.
const FILE = "user://settings.cfg"
# [name, controller action, keyboard and mouse action]
const ROWS = [
	["Fire", "fire", "fire"], ["Aim", "aim", "aim"], ["Jump", "jump", "jump"], ["Reload", "reload_weapon", "reload_weapon"],
	["Use", "use", "use"], ["Melee", "melee", "melee"], ["Grenade", "equip_grenade", "equip_grenade"],
	["Next Weapon", "next_weapon", "next_weapon"], ["Previous Weapon", "previous_weapon", "previous_weapon"],
	["Crouch", "crouch_toggle", "crouch_toggle"], ["Sprint", "sprint", "sprint"],
	["Lean Left", "controller_lean_left", "lean_left"], ["Lean Right", "controller_lean_right", "lean_right"],
	["Quick Chat", "quick_communication", "quick_communication"],
	["Move Forward", "", "move_forward"], ["Move Back", "", "move_back"], ["Move Left", "", "move_left"], ["Move Right", "", "move_right"]]
const PAD_NAMES = {
	"": ["A", "B", "X", "Y", "LB", "RB", "LT", "RT", "Left Stick Click", "Right Stick Click", "Back", "Start", "D-Pad Up", "D-Pad Down", "D-Pad Left", "D-Pad Right"],
	"Switch": ["B", "A", "Y", "X", "L", "R", "ZL", "ZR", "Left Stick Click", "Right Stick Click", "Minus", "Plus", "D-Pad Up", "D-Pad Down", "D-Pad Left", "D-Pad Right"],
	"Vita": ["Cross", "Circle", "Square", "Triangle", "L", "R", "L2", "R2", "L3 (Stick Click)", "R3 (Stick Click)", "Select", "Start", "D-Pad Up", "D-Pad Down", "D-Pad Left", "D-Pad Right"]}
const MOUSE_NAMES = {BUTTON_LEFT: "Left Mouse", BUTTON_RIGHT: "Right Mouse", BUTTON_MIDDLE: "Middle Mouse", 8: "Mouse Button 4", 9: "Mouse Button 5"}
const START = 11 # always pauses

static func _config():
	var config = ConfigFile.new()
	config.load(FILE)
	return config

static func _key(kind, action): return "%s/%s" % [kind, action]

# What was chosen: a controller button number, or "key:<code>" / "mouse:<button>"; null for the default.
static func chosen(kind, action): return _config().get_value("bindings", _key(kind, action), null)

# Called at the end of configure_input(), and after a change.
static func apply():
	var config = _config()
	if not config.has_section("bindings"): return
	for row in ROWS:
		for kind in ["pad", "key"]:
			var action = row[1] if kind == "pad" else row[2]
			if action == "" or not config.has_section_key("bindings", _key(kind, action)): continue
			_set_events(kind, action, config.get_value("bindings", _key(kind, action)))

static func _is_kind(event, kind):
	if kind == "pad": return event is InputEventJoypadButton or event is InputEventJoypadMotion
	return event is InputEventKey or event is InputEventMouseButton

static func _set_events(kind, action, value):
	if not InputMap.has_action(action): InputMap.add_action(action)
	for event in InputMap.get_action_list(action): if _is_kind(event, kind): InputMap.action_erase_event(action, event)
	if kind == "pad":
		var button = int(value)
		if button < 0: return
		var event = InputEventJoypadButton.new()
		event.button_index = button
		InputMap.action_add_event(action, event)
		if button in [JOY_L2, JOY_R2]: # triggers also arrive as axes
			var trigger = InputEventJoypadMotion.new()
			trigger.axis = button
			trigger.axis_value = 1.0
			InputMap.action_add_event(action, trigger)
		return
	var parts = str(value).split(":")
	if parts.size() != 2 or int(parts[1]) <= 0: return
	if parts[0] == "mouse":
		var click = InputEventMouseButton.new()
		click.button_index = int(parts[1])
		InputMap.action_add_event(action, click)
	else:
		var key = InputEventKey.new()
		var code = int(parts[1])
		# Letters by their place on the keyboard, as configure_input() does.
		if code >= KEY_A and code <= KEY_Z and not OS.get_name() in ["Vita", "PSVita", "Switch"]: key.physical_scancode = code
		else: key.scancode = code
		InputMap.action_add_event(action, key)

# What an action has now, in the form chosen() uses; -1 or "" for nothing.
static func current(kind, action):
	if InputMap.has_action(action):
		for event in InputMap.get_action_list(action):
			if not _is_kind(event, kind): continue
			if event is InputEventJoypadButton: return event.button_index
			if event is InputEventJoypadMotion: return event.axis
			if event is InputEventMouseButton: return "mouse:%d" % event.button_index
			return "key:%d" % (event.physical_scancode if event.physical_scancode != 0 else event.scancode)
	return -1 if kind == "pad" else ""

# What the page shows where nothing is bound but something still does it.
static func unbound(kind, action):
	if kind == "key": return {"next_weapon": "Wheel Down", "previous_weapon": "Wheel Up"}.get(action, "-")
	if action == "melee" and stick_free(9) and not OS.get_name() in ["Vita", "PSVita"]: return label("pad", 9)
	return "-"

static func label(kind, value):
	if kind == "pad":
		var names = PAD_NAMES.get("Vita" if OS.get_name() == "PSVita" else OS.get_name(), PAD_NAMES[""])
		return "-" if int(value) < 0 else (names[int(value)] if int(value) < names.size() else "Button %d" % int(value))
	var parts = str(value).split(":")
	if parts.size() != 2: return "-"
	if parts[0] == "mouse": return MOUSE_NAMES.get(int(parts[1]), "Mouse %s" % parts[1])
	return OS.get_scancode_string(int(parts[1]))

# Gives an action a button or key. Whoever had it takes this one's old one, so that nothing is ever bound twice.
static func assign(row, kind, value):
	var column = 1 if kind == "pad" else 2
	var action = ROWS[row][column]
	var old = current(kind, action)
	var config = _config()
	for other in ROWS:
		var name = other[column]
		if name == "" or name == action or str(current(kind, name)) != str(value): continue
		config.set_value("bindings", _key(kind, name), old)
		_set_events(kind, name, old)
	config.set_value("bindings", _key(kind, action), value)
	_set_events(kind, action, value)
	config.save(FILE)

static func reset(game):
	var config = _config()
	if not config.has_section("bindings"): return
	config.erase_section("bindings")
	config.save(FILE)
	for row in ROWS:
		for action in [row[1], row[2]]:
			if action != "" and InputMap.has_action(action): InputMap.action_erase_events(action)
	game.configure_input()

# The stick clicks also lean while aiming and hit, unless the player has given them something else to do.
static func stick_free(button):
	var config = _config()
	if not config.has_section("bindings"): return true
	if button == 9 and config.has_section_key("bindings", _key("pad", "melee")): return false
	for row in ROWS:
		if row[1] != "" and int(config.get_value("bindings", _key("pad", row[1]), -2)) == button: return false
	return true
