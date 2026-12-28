extends Control
# "PSP servers": sign in to an EA Nation server, pick a game, join it. Sits on top of the lobby browser and borrows its look.

const Tables = preload("res://scripts/ea_nation/tables.gd")
const Selection = preload("res://scripts/menu_selection.gd")
const FIELDS = [Rect2(388, 146, 440, 40), Rect2(388, 200, 440, 40), Rect2(388, 254, 440, 40)]
const LABELS = ["Server", "Account", "Password"]
const REMEMBER = Rect2(388, 304, 440, 36)
const SIGN_IN = Rect2(608, 356, 220, 44)
const LOGIN_BACK = Rect2(124, 356, 168, 44)
enum { AT_REMEMBER = 3, AT_SIGN_IN, AT_BACK } # after the three fields
const ACTIONS = ["REFRESH", "SIGN OUT", "BACK"]
const COLUMNS = [92, 420, 496, 800]
const PASSWORD_BOX = Rect2(280, 236, 400, 40)
const PASSWORD_JOIN = Rect2(280, 308, 168, 44)
const PASSWORD_CANCEL = Rect2(512, 308, 168, 44)
const ROWS = 8

var lobby # the lobby menu this belongs to
var game
var edits = []
var game_password
var games = []
var received = false       # a games list has arrived since signing in
var selection = 0
var asking = -1            # the locked game whose password is being typed
var asking_action = 0
var message = ""
var message_is_error = false
var remember = false       # keep the password on this device
var tried = null           # [account, password] on their way to the server; kept once it has accepted them
var overlay

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in range(3): edits.append(_field(32 if i == 0 else 16, FIELDS[i], i == 2))
	edits[0].max_length = 64
	game_password = _field(16, PASSWORD_BOX, true)
	overlay = preload("res://scripts/busy_overlay.gd").new()
	overlay.menu = self
	add_child(overlay)
	visible = false

func _process(_delta):
	if not is_open(): return
	var waiting = _waiting_for()
	if waiting != null: overlay.show_wait(waiting[0], waiting[1])
	elif overlay.visible:
		overlay.visible = false
		update()

# What the player is waiting for, or null: [title, step].
func _waiting_for():
	var net = game.network_session
	if net.signing_in(): return ["SIGNING IN", net.sign_in_step()]
	if net.joining(): return ["JOINING GAME", str(net.online_game.get("name", ""))]
	if net.signed_in() and not received and net.lobby.waiting != "": return ["SIGNED IN", "Getting the list of games"]
	return null

func _field(length, box, secret):
	var edit = LineEdit.new()
	edit.max_length = length
	edit.secret = secret
	edit.context_menu_enabled = false
	edit.add_font_override("font", lobby.body_font)
	edit.add_stylebox_override("normal", StyleBoxEmpty.new())
	edit.add_stylebox_override("focus", StyleBoxEmpty.new())
	edit.set_meta("box", box)
	edit.visible = false
	add_child(edit)
	return edit

func open_menu():
	var net = game.network_session
	if not net.is_connected("online_status", self, "_on_status"):
		net.connect("online_status", self, "_on_status")
		net.connect("online_games", self, "_on_games")
	net.stop_discovery_listener()
	var saved = net.saved_login()
	edits[0].text = saved.host if saved.port == net.DEFAULT_PORT else "%s:%d" % [saved.host, saved.port]
	if edits[1].text == "" or edits[2].text == "": # what was typed stays until the game is closed
		edits[1].text = saved.account
		edits[2].text = net.saved_password(saved.account)
		remember = net.has_saved_password()
	tried = null
	asking = -1
	message = net.status_line if net.signed_in() else ""
	message_is_error = false
	visible = true
	selection = 0
	if not net.signed_in(): _focus_login(1 if edits[1].text == "" else (2 if edits[2].text == "" else AT_SIGN_IN))
	update()

func close_menu():
	for edit in edits + [game_password]: edit.release_focus()
	overlay.visible = false
	game_password.text = ""
	asking = -1
	visible = false

func is_open(): return visible and is_visible_in_tree()

func show_error(text):
	message = text
	message_is_error = true
	update()

func _signed_in(): return game.network_session.signed_in()

func _on_status(text, is_error):
	message = text
	message_is_error = is_error
	if not _signed_in():
		received = false
		games = []
	elif tried != null:
		if remember and not game.network_session.keep_password(tried[0], tried[1]):
			message = "Signed in, but the password could not be saved."
			message_is_error = true
		tried = null
	if is_open(): update()

func _on_games(list):
	var first = not received
	received = true
	var chosen = games[selection].identity if selection < games.size() else -1
	var action = selection - games.size()
	games = list
	if first: selection = 0
	elif chosen >= 0:
		selection = 0
		for i in range(games.size()):
			if games[i].identity == chosen: selection = i
	else: selection = games.size() + action
	if asking >= 0 and _asked_game() == null: _stop_asking()
	update()

# --- doing things -----------------------------------------------------------------------------------------------------------------

func _focus_login(index):
	selection = int(clamp(index, 0, AT_BACK))
	for i in range(3):
		if i == selection:
			edits[i].visible = true
			edits[i].grab_focus()
			edits[i].caret_position = edits[i].text.length()
		else: edits[i].release_focus()
	update()

func _sign_in():
	var net = game.network_session
	var address = edits[0].text.strip_edges()
	var port = net.DEFAULT_PORT
	if address.count(":") == 1:
		port = int(address.split(":")[1])
		address = address.split(":")[0]
	if address == "" or port <= 0 or port > 65535: return show_error("Enter the server's address.")
	if edits[1].text.strip_edges() == "" or edits[2].text == "": return show_error("Enter your account name and password.")
	for edit in edits: edit.release_focus()
	received = false
	games = []
	tried = [edits[1].text, edits[2].text]
	net.sign_in(address, port, edits[1].text, edits[2].text)
	selection = AT_SIGN_IN
	update()

func _activate():
	lobby._play_ui("confirm")
	if not _signed_in():
		match selection:
			0, 1: _focus_login(selection + 1)
			2, AT_SIGN_IN: _sign_in()
			AT_REMEMBER: _toggle_remember()
			AT_BACK: _back()
		return
	if selection < games.size():
		_choose(games[selection])
		return
	match selection - games.size():
		0: game.network_session.lobby.refresh()
		1:
			game.network_session.sign_out()
			received = false
			games = []
			message = "Signed out"
			message_is_error = false
			_focus_login(AT_SIGN_IN if edits[2].text != "" else 2)
		2: _back()
	update()

func _toggle_remember():
	remember = not remember
	if not remember and game.network_session.has_saved_password():
		game.network_session.forget_password()
		message = "The saved password was deleted from this device."
		message_is_error = false
	update()

func _choose(entry):
	var net = game.network_session
	if net.online: return # already joining one
	if entry.players >= entry.maximum: return show_error("That game is full.")
	if entry.locked and net.playable(entry):
		asking = entry.identity
		asking_action = 0
		game_password.text = ""
		game_password.visible = true
		game_password.grab_focus()
		update()
		return
	net.join_game(entry)

func _asked_game():
	for entry in games:
		if entry.identity == asking: return entry
	return null

func _stop_asking():
	asking = -1
	game_password.text = ""
	game_password.release_focus()
	game_password.visible = false
	update()

func _join_locked():
	var entry = _asked_game()
	var secret = game_password.text
	_stop_asking()
	if entry != null: game.network_session.join_game(entry, secret)

func _back():
	lobby._play_ui("back")
	if game.network_session.signing_in():
		tried = null
		game.network_session.sign_out()
		_on_status("Cancelled", false)
		_focus_login(AT_SIGN_IN)
		return
	if game.network_session.online: # give up on a game that is still being joined
		game.network_session.leave_session()
		_on_status("Cancelled", false)
		return
	if asking >= 0: return _stop_asking()
	close_menu()
	game.network_session.start_discovery_listener()
	lobby.update()

# --- input ------------------------------------------------------------------------------------------------------------------------

func _footer(i): return Rect2(28 + i * 230, 492, 214, 44)

func _first_row(): return int(max(0, min(selection, games.size() - 1) - ROWS + 1))

func _item_at(point):
	if not _signed_in():
		for i in range(3):
			if FIELDS[i].has_point(point): return i
		if REMEMBER.has_point(point): return AT_REMEMBER
		if SIGN_IN.has_point(point): return AT_SIGN_IN
		if LOGIN_BACK.has_point(point): return AT_BACK
		return -1
	for i in range(ACTIONS.size()):
		if _footer(i).has_point(point): return games.size() + i
	if Rect2(42, 164, 856, ROWS * 36).has_point(point):
		var row = _first_row() + int((point.y - 164) / 36)
		if row < games.size(): return row
	return -1

func _move(vertical, horizontal):
	if asking >= 0:
		if vertical > 0: game_password.release_focus()
		elif vertical < 0: game_password.grab_focus()
		elif not game_password.has_focus(): asking_action = 1 - asking_action
	elif not _signed_in():
		if vertical != 0:
			if selection == AT_BACK: _focus_login(AT_REMEMBER if vertical < 0 else AT_BACK)
			else: _focus_login(int(clamp(selection + vertical, 0, AT_SIGN_IN)))
		elif selection >= AT_SIGN_IN: _focus_login(AT_SIGN_IN + AT_BACK - selection)
	elif vertical != 0:
		if selection >= games.size():
			if vertical < 0 and not games.empty(): selection = games.size() - 1
		else: selection = int(min(max(0, selection + vertical), games.size()))
	elif selection >= games.size(): selection = games.size() + posmod(selection - games.size() + horizontal, ACTIONS.size())
	lobby._play_ui("navigate")
	update()

func _input(event):
	if not is_open(): return
	if _waiting_for() != null: return _input_while_waiting(event)
	var typing = get_focus_owner() in edits + [game_password]
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		_pointer(event)
		return
	var pad = event.button_index if event is InputEventJoypadButton and event.pressed else -1
	if lobby._text_confirm(event) or pad == lobby._get_btn_confirm() or (not typing and event.is_action_pressed("ui_accept")):
		if asking >= 0:
			if game_password.has_focus() or asking_action == 0: _join_locked()
			else: _stop_asking()
		# A controller first opens the field under the cursor; pressing again moves on.
		elif pad >= 0 and not _signed_in() and selection < 3 and not typing: _focus_login(selection)
		else: _activate()
	elif event.is_action_pressed("ui_cancel") or pad == lobby._get_btn_cancel() or pad == JOY_BUTTON_3: _back()
	elif event.is_action_pressed("ui_down") or pad == JOY_DPAD_DOWN: _move(1, 0)
	elif event.is_action_pressed("ui_up") or pad == JOY_DPAD_UP: _move(-1, 0)
	elif not typing and (event.is_action_pressed("ui_left") or pad == JOY_DPAD_LEFT): _move(0, -1)
	elif not typing and (event.is_action_pressed("ui_right") or pad == JOY_DPAD_RIGHT): _move(0, 1)
	elif event is InputEventKey and event.pressed and event.scancode == KEY_TAB: _move(1, 0)
	elif event is InputEventKey and event.pressed and event.scancode == KEY_F5 and _signed_in(): game.network_session.lobby.refresh()
	else: return
	get_tree().set_input_as_handled()

# Nothing under the ring can be used; only giving up is possible.
func _input_while_waiting(event):
	var give_up = event.is_action_pressed("ui_cancel") or event is InputEventJoypadButton and event.pressed and event.button_index in [lobby._get_btn_cancel(), JOY_BUTTON_3]
	if event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		give_up = overlay.CANCEL.has_point(get_global_transform_with_canvas().affine_inverse().xform(event.position))
	if give_up:
		if game.network_session.signed_in() and not game.network_session.online:
			game.network_session.sign_out()
			_on_status("Cancelled", false)
			_focus_login(AT_SIGN_IN)
		else: _back()
	get_tree().set_input_as_handled()

func _pointer(event):
	var point = get_global_transform_with_canvas().affine_inverse().xform(event.position)
	if event is InputEventMouseMotion:
		var hovered = _item_at(point)
		if asking < 0 and hovered >= 0 and hovered != selection and (_signed_in() or hovered >= AT_REMEMBER and not get_focus_owner() in edits):
			selection = hovered
			update()
		return
	if not event.pressed: return
	if event.button_index in [BUTTON_WHEEL_UP, BUTTON_WHEEL_DOWN]:
		if asking < 0 and _signed_in() and not games.empty():
			selection = int(clamp(selection + (-1 if event.button_index == BUTTON_WHEEL_UP else 1), 0, games.size() - 1))
			update()
	elif event.button_index != BUTTON_LEFT: return
	elif asking >= 0:
		if PASSWORD_JOIN.has_point(point): _join_locked()
		elif PASSWORD_CANCEL.has_point(point): _stop_asking()
		elif PASSWORD_BOX.has_point(point): return # let the text field place its cursor
	else:
		var clicked = _item_at(point)
		if clicked >= 0:
			if not _signed_in() and clicked < 3:
				if selection != clicked or not edits[clicked].has_focus(): _focus_login(clicked)
				return
			selection = clicked
			_activate()
	get_tree().set_input_as_handled()

# --- drawing ----------------------------------------------------------------------------------------------------------------------

func _layout():
	var factor = lobby.multiplayer_font_factor()
	var login = not _signed_in()
	for edit in edits + [game_password]:
		var box = edit.get_meta("box")
		edit.visible = asking >= 0 if edit == game_password else login
		edit.rect_scale = Vector2.ONE * factor
		edit.rect_size = Vector2((box.size.x - 16) / factor, max(lobby.body_font.get_height(), box.size.y / factor))
		edit.rect_position = box.position + Vector2(8, (box.size.y - edit.rect_size.y * factor) / 2 + 3)

func _text(position, text, color = Color.white, max_width = 0.0, factor = 0.0):
	if factor == 0.0: factor = lobby.multiplayer_font_factor()
	if max_width > 0: factor = min(factor, max_width / max(1, lobby.body_font.get_string_size(text).x))
	draw_set_transform(position, 0, Vector2.ONE * factor)
	draw_string(lobby.body_font, Vector2.ZERO, text, color)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func centred(canvas, text, baseline, factor, color = Color.white, measured = ""):
	var font = lobby.body_font
	factor = min(factor, 460.0 / max(1, font.get_string_size(text).x))
	canvas.draw_set_transform(Vector2(480 - font.get_string_size(text if measured == "" else measured).x * factor / 2, baseline), 0, Vector2.ONE * factor)
	canvas.draw_string(font, Vector2.ZERO, text, color)
	canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _small(position, text, color = Color.white, max_width = 0.0): _text(position, text, color, max_width, lobby.multiplayer_small_factor())

func _button(box, text, selected):
	draw_style_box(lobby.highlight_style if selected else lobby._button_style, box)
	var factor = lobby.multiplayer_font_factor()
	var font = lobby.body_font
	var baseline = box.position.y + box.size.y / 2 + (font.get_ascent() - font.get_height() / 2) * factor + 3
	_text(Vector2(box.position.x + (box.size.x - font.get_string_size(text).x * factor) / 2, baseline), text, Selection.button_text(selected))

func _row(box, selected): draw_style_box(lobby.highlight_style if selected else lobby._row_style, box)

func _draw():
	_layout()
	draw_texture_rect(lobby.native_art.globe_1, preload("res://scripts/display_layout.gd").background_rect(self), false)
	draw_rect(Rect2(0, 0, 960, 32), Color(0, 0, 0, 0.7))
	_small(Vector2(32, 25), "PSP SERVERS")
	draw_texture_rect_region(lobby.native_art.boot_0, Rect2(776, 6, 54, 24), Rect2(0, 0, 170, 74))
	_small(Vector2(836, 25), "N A T I O N", Color(0.8, 0.82, 0.84))
	if _signed_in(): _draw_games()
	else: _draw_login()
	if asking >= 0: _draw_password()

func _draw_login():
	draw_rect(Rect2(96, 118, 768, 302), Color(0, 0, 0, 0.6))
	for i in range(3):
		_text(Vector2(124, FIELDS[i].position.y + 28), LABELS[i])
		_row(FIELDS[i], selection == i)
	if selection == AT_REMEMBER: _row(REMEMBER, true)
	var box = Rect2(REMEMBER.position + Vector2(10, 7), Vector2(22, 22))
	draw_rect(box, Color(0, 0, 0, 0.7))
	draw_rect(box, Color(0.75, 0.78, 0.8), false, 2.0)
	if remember: draw_polyline(PoolVector2Array([box.position + Vector2(4, 11), box.position + Vector2(9, 17), box.position + Vector2(18, 5)]), Color(0.93, 0.76, 0.32), 3.5, true)
	_text(Vector2(REMEMBER.position.x + 44, REMEMBER.position.y + 28), "Remember password", Selection.text(selection == AT_REMEMBER, true))
	_button(SIGN_IN, "SIGN IN", selection == AT_SIGN_IN)
	_button(LOGIN_BACK, "BACK", selection == AT_BACK)
	_small(Vector2(124, 448), "Sign in with the account you use on that server from a PSP or PPSSPP.", Color(0.74, 0.79, 0.81), 712)
	_draw_message(Vector2(124, 478), 712)

func _draw_message(position, width):
	if message != "": _small(position, message, Color(1, 0.4, 0.35) if message_is_error else Color(0.9, 0.85, 0.4), width)

func _draw_games():
	draw_rect(Rect2(28, 110, 904, 352), Color(0, 0, 0, 0.55))
	draw_rect(Rect2(28, 110, 904, 352), Color(0.4, 0.44, 0.45, 0.7), false)
	var headings = ["Game Name", "Mode", "Map", "Players"]
	for i in range(COLUMNS.size()): _text(Vector2(COLUMNS[i], 152), headings[i])
	var ping = game.network_session.lobby.ping
	if ping != null: _small(Vector2(748, 98), "SERVER PING: %d MS" % ping, Color(0.74, 0.79, 0.81), 184)
	var first = _first_row()
	for i in range(ROWS):
		var index = first + i
		var box = Rect2(42, 164 + i * 36, 856, 32)
		_row(box, index < games.size() and selection == index)
		if index >= games.size(): continue
		var entry = games[index]
		var color = Selection.text(selection == index, game.network_session.playable(entry) and entry.players < entry.maximum)
		var values = [entry.name, Tables.mode_label(entry.map), Tables.map_name(entry.map), "%d/%d" % [entry.players, entry.maximum]]
		if entry.locked: _small(Vector2(54, box.position.y + 23), "PW", Color(0.95, 0.8, 0.4))
		for c in range(values.size()): _text(Vector2(COLUMNS[c], box.position.y + 29), values[c], color, (COLUMNS[c + 1] if c + 1 < COLUMNS.size() else 898) - COLUMNS[c] - 12)
	if games.empty(): _text(Vector2(56, 193), "No games are running" if received else "Getting the list of games...", Color(0.68, 0.73, 0.75))
	_draw_message(Vector2(32, 484), 896)
	for i in range(ACTIONS.size()): _button(_footer(i), ACTIONS[i], selection == games.size() + i)

func _draw_password():
	draw_rect(Rect2(0, 32, 960, 512), Color(0, 0, 0, 0.7))
	draw_style_box(lobby._row_style, Rect2(240, 158, 480, 222))
	_text(Vector2(280, 202), "GAME PASSWORD")
	_row(PASSWORD_BOX, game_password.has_focus())
	_button(PASSWORD_JOIN, "JOIN", asking_action == 0 and not game_password.has_focus())
	_button(PASSWORD_CANCEL, "CANCEL", asking_action == 1 and not game_password.has_focus())
