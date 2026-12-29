extends Control
# The campaign's pages: which game, how hard, where, the mission's details, and the service record. Every page after the first looks
# like that of the game it belongs to (campaign_pages_h1.gd, campaign_pages_h2.gd). All missions are open from the start.
const Data = preload("res://scripts/campaign_data.gd")
const Prompts = preload("res://scripts/menu_prompts.gd")
const Pages = {"h1": preload("res://scripts/campaign_pages_h1.gd"), "h2": preload("res://scripts/campaign_pages_h2.gd")}
const NOTES = ["", "Green is recommended for beginners.", "Veteran is recommended for experienced players and those looking for a challenge.", "Hero is recommended for expert players seeking to master the game."]
const RECORDS = ["stats", "multiplayer", "ranks", "awards", "films"]
const RECORD_NAMES = ["Campaign Stats", "Multiplayer Stats", "Ranks", "Awards", "Campaign Videos"]
const RECORD_NOTES = ["Your Campaign Stats and Service Record.", "Your results in Skirmish and Multiplayer matches.", "The ranks you have reached.", "The awards you have earned.", "The films of both campaigns."]

var game
var page = "game" # game, difficulty, globe (Heroes), mission, details, record and RECORDS
var which = "h1"
var selection = 0
var list = preload("res://scripts/campaign_list.gd").new()
var order = []
var at = 0
var difficulty = 2
var pending_launch = false
var rehearsal = false # tests: stop short of loading the map
var details = {}
var progress
var pen = preload("res://scripts/menu_pen.gd").new()
var chosen = false # a campaign has been picked: come back to its map
var clock = 0.0
const Layer = preload("res://scripts/page_layer.gd")
var back # the backdrop and maps, under the page
var live # what flies and glows, between the two
var drawn = [] # what the page showed when it was last drawn
var row_cache = {} # the lists of the service record: counted once
var pan = Vector2.ZERO
var save_path = "user://campaign.json"
var film = null # playing over this menu
var told = "" # the mission whose film was just shown: not again when it is chosen a second time

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	order = Data.order()
	back = Layer.add(self, "back", true)
	live = Layer.add(self, "live", true)
	list.menu = self
	add_child(list)
	visible = false

func open_menu(start = ""):
	var stay = pending_launch
	pending_launch = false
	progress = preload("res://scripts/campaign_progress.gd").new(save_path if game.seat < 1 else game.saved("campaign.json"))
	if start == "": start = "mission" if chosen else "game"
	if start in ["game", "split"]:
		chosen = false
		which = front_style()
	elif start == "record": which = front_style()
	elif not stay: at = _next(order[at].campaign)
	if not stay: told = ""
	row_cache.clear()
	game.main_menu.visible = false
	game.options_menu.visible = false
	game.player.menu_open = true
	game.hud.get_child(0).visible = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	visible = true
	go(start)

func close_menu():
	visible = false
	pen = preload("res://scripts/menu_pen.gd").new() # lets the pictures go

func front_style(): return "h2" if game.main_menu.style() == 1 else "h1"
func page_style(): return front_style() if page in ["game", "split", "seats"] else which
func shows_backdrop(): return film == null and page in ["game", "difficulty", "split", "seats"] or page_style() == "h2"
func map_id(): return Data.map_for_mission(order[at].id)

func go(to):
	page = to
	list.reset()
	match page:
		"game": selection = 0 if which == "h1" else 1
		"difficulty": selection = difficulty - 1
		"record": selection = int(clamp(selection, 0, RECORDS.size() - 1))
		_: selection = 0 if not page in RECORDS else selection
	if page in ["ranks", "awards", "stats", "multiplayer", "films"]: selection = 0
	_refresh()
	pan = Pages.h1.map_pan(self) # the map does not slide in, only between its places

func _refresh():
	details = Data.mission(order[at].id)
	list.setup(Pages[which].list_box(self) if page in RECORDS else {})
	redraw()

# The first mission of a campaign without a medal at this difficulty, else its first.
func _next(campaign):
	var first = -1
	for i in range(order.size()):
		if order[i].campaign != campaign: continue
		if first < 0: first = i
		if progress.medal(order[i].id, difficulty) == 0: return i
	return max(0, first)

func campaign_missions():
	var found = []
	for i in range(order.size()): if order[i].campaign == order[at].campaign: found.append(i)
	return found

# The two cards: {title, rows: [[left, right], ...], note}
func card():
	if page == "record":
		var names = []
		for name in RECORD_NAMES: names.append([name, ""])
		return {"title": "RECORDS", "rows": names, "note": RECORD_NOTES[selection] if RECORDS[selection] != "films" else "The films of the %s campaign." % ("Heroes 2" if which == "h2" else "Heroes")}
	if page == "split":
		return {"title": "SPLIT SCREEN", "rows": [["Campaign", "Co-op"], ["Skirmish", "Any mode, bots"], ["Multiplayer", "Join a game"]], "note": ["Play the missions together, against the same enemies.", "Fight each other or together against bots, in every mode.", "Everyone joins the same game, each as a player of their own."][selection]}
	if page == "seats":
		return {"title": {"campaign": "CAMPAIGN", "skirmish": "SKIRMISH", "online": "MULTIPLAYER"}[split_kind] + " - PLAYERS", "rows": seat_rows(), "note": seat_note()}
	if page == "game":
		return {"title": "CAMPAIGN", "rows": [["Heroes", _done("h1")], ["Heroes 2", _done("h2")], ["Co-op", "2-4 Players"]],
			"note": ["Three soldiers in Italy, the Netherlands and Belgium.", "Lt. Berg and the O.S.S. from the beach to the secret base.", "Play the missions together, over the network."][selection]}
	var rows = []
	for level in range(1, 4):
		var percent = progress.summary(which, level)[0]
		rows.append([Data.DIFFICULTIES[level], "New Game" if percent == 0 else "%d%%" % percent])
	return {"title": "DIFFICULTY SELECT", "rows": rows, "note": NOTES[selection + 1]}

func _done(name):
	var best = 0
	for level in range(1, 4): best = max(best, progress.summary(name, level)[0])
	return "New Game" if best == 0 else "%d%%" % best

# Split screen: who plays, first the first player. -1 is the keyboard and mouse, else a controller. The keyboard can always work the
# page, a controller joins with A and leaves with B, and the first player says when it starts.
const START_ROW = 4
var people = []
var hand = -1 # the device the event at hand came from
var remark = ""
var pads = null # tests: the controllers there are
func controllers():
	var found = pads if pads != null else Input.get_connected_joypads()
	found = Array(found)
	found.sort()
	return found

func seat_name(device):
	if device >= 0: return "Controller %d" % (device + 1)
	return "Connect a controller" if Prompts.touch_device() else "Keyboard, mouse" # a touch screen is nobody's seat

func seat_rows():
	var rows = []
	for i in range(4):
		var name = "Press A or Enter" if not -1 in people else "Press A"
		if i < people.size(): name = seat_name(people[i])
		if i == 0: name = "< %s >" % name
		rows.append(["Player %d" % (i + 1), name])
	rows.append(["Start", ""])
	return rows

func seat_note():
	if remark != "": return remark
	if people.size() < 2: return "Press A on each controller that plays. Player 1 can change with left and right."
	return "%d players. Player 1 chooses Start." % people.size()

func _open_seats():
	var all = controllers()
	people = [all[0] if (hand >= 0 or Prompts.touch_device()) and not all.empty() else -1]
	remark = ""
	go("seats")
	selection = START_ROW
	redraw()

# The first player changes between the keyboard and the first controller; whoever had it before gives it up.
func _change_first():
	var to = -1
	if Prompts.touch_device(): # from one controller to the next; there is no keyboard to change to
		var free = controllers()
		for device in people.slice(1, people.size() - 1) if people.size() > 1 else []: free.erase(device)
		if free.empty():
			remark = "No controller is connected."
			return
		people[0] = free[(free.find(people[0]) + 1) % free.size()]
		return
	if people[0] == -1:
		if controllers().empty():
			remark = "No controller is connected."
			return
		to = controllers()[0]
	if people.find(to) > 0: people.erase(to)
	people[0] = to

func _start_split():
	if Prompts.touch_device() and -1 in people:
		remark = "Split screen needs a controller for each player."
		return
	if people.size() < 2:
		remark = "At least two players are needed."
		return
	var all = people.duplicate()
	close_menu()
	preload("res://scripts/split_screen.gd").new().call_deferred("start", game, all, split_kind)

var split_kind = "campaign"
func _seat_input(event):
	var pad = event is InputEventJoypadButton and event.pressed
	var key = event is InputEventKey and event.pressed and not event.echo
	var mine = hand == people[0] or hand == -1 and not -1 in people
	if event is InputEventMouseMotion:
		redraw()
		return
	if not pad and not key and not Prompts.clicked(event): return
	var nintendo = OS.get_name() == "Switch"
	var yes = pad and event.button_index == (JOY_BUTTON_1 if nintendo else JOY_BUTTON_0)
	var no = pad and event.button_index in [JOY_BUTTON_0 if nintendo else JOY_BUTTON_1, JOY_BUTTON_3] or key and event.scancode == KEY_ESCAPE
	if key and event.scancode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]: yes = true
	var cue = "confirm"
	remark = ""
	if Prompts.clicked(event):
		var spot = pen.at(event.position)
		if spot == null: return
		if spot[1] == "cancel": leave()
		elif spot[1] == "accept" or spot[1] == "row" and spot[2] == START_ROW: _start_split()
		elif spot[1] == "row" and spot[2] == 0: _change_first()
		else: return
	elif yes and not hand in people:
		if Prompts.touch_device() and hand == -1: return
		if Prompts.touch_device() and people[0] == -1: people[0] = hand
		elif people.size() < 4: people.append(hand)
	elif no and hand in people and hand != people[0] and pad:
		people.erase(hand)
		cue = "back"
	elif no and mine:
		leave()
		cue = "back"
	elif not mine: return
	elif yes or pad and event.button_index == JOY_START:
		if selection == 0 and yes: _change_first()
		else: _start_split()
	elif event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right") or pad and event.button_index in [JOY_DPAD_LEFT, JOY_DPAD_RIGHT] or key and preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_A, KEY_D]:
		_change_first()
		cue = "navigate"
	elif event.is_action_pressed("ui_up") or event.is_action_pressed("ui_down") or pad and event.button_index in [JOY_DPAD_UP, JOY_DPAD_DOWN] or key and preload("res://scripts/menu_prompts.gd").key_at(event) in [KEY_W, KEY_S]:
		selection = START_ROW - selection
		cue = "navigate"
	else: return
	game.audio_manager.play_ui(cue)
	if visible: redraw()
	if is_inside_tree(): get_tree().set_input_as_handled()

# A controller that is unplugged gives its place up.
func _drop_missing():
	for i in range(people.size() - 1, -1, -1):
		if people[i] >= 0 and not people[i] in controllers():
			if i == 0: people[0] = -1 if not -1 in people else people.pop_back()
			else: people.remove(i)

func activate():
	match page:
		"split":
			split_kind = ["campaign", "skirmish", "online"][selection]
			_open_seats()
		"game":
			if selection == 2: # our own: to where a mission is hosted or joined
				close_menu()
				game.lobby_menu.open_coop()
				return
			which = ["h1", "h2"][selection]
			go("difficulty")
		"difficulty":
			difficulty = selection + 1
			chosen = true
			at = _next("h2" if which == "h2" else (order[at].campaign if order[at].campaign != "h2" else order[0].campaign))
			go("mission" if which == "h2" else "globe")
			if which == "h2" and not progress.data.films.has("started_%d" % difficulty): play("h2_intro")
		"globe":
			at = _next(order[at].campaign)
			go("mission")
			var name = Data.film_for(order[at].campaign)
			if not progress.data.films.has(name): play(name)
		"mission":
			var id = order[at].id
			if which == "h2":
				progress.saw("started_%d" % difficulty)
				# The film of a place comes before its first part.
				if told != id and Data.first_part(id, "" if at == 0 else order[at - 1].id):
					told = id
					if play(Data.film_for(Data.place(id))):
						yield(film, "done")
						if not visible: return
			launch()
		"films":
			var row = Pages[which].rows_of(self)[selection]
			if row[1][1]: play(row[1][0])
		"record": go(RECORDS[selection])
		_: leave()

# A film over the menu, which stands still behind it.
func play(name):
	if film != null or name == "" or not preload("res://scripts/film.gd").exists(name): return false
	film = preload("res://scripts/film.gd").new()
	film.game = game
	if not film.open(name):
		film.free()
		film = null
		return false
	film.connect("done", self, "_film_done", [name])
	set_process(false)
	set_process_input(false)
	get_parent().add_child(film)
	return true

func _film_done(name):
	film = null
	progress.saw(name)
	row_cache.clear()
	set_process(true)
	set_process_input(true)
	redraw()

func launch():
	visible = false
	pending_launch = true
	if rehearsal: return
	# No Player Options here: the soldier and his gun belong to the mission.
	var kit = Data.kit(game, order[at].id)
	game.options_menu.started = true
	game.options_menu.visible = false
	game.player.menu_open = false
	game.hud.get_child(0).visible = true
	preload("res://scripts/mouse_helper.gd").capture_mouse()
	game.main_menu.close_menu()
	if is_instance_valid(game.lobby_menu): game.lobby_menu.close_menu()
	game.player.apply_loadout(kit[0], kit[1], true)
	game.current_map_idx = game.available_maps.find(map_id())
	var loading = game.load_map_by_id(map_id(), false)
	if loading is GDScriptFunctionState: yield(loading, "completed")
	apply_match(true)

func leave():
	match page:
		"difficulty": go("game")
		"globe": go("difficulty")
		"mission": go("difficulty" if which == "h2" else "globe")
		"details": go("mission")
		"seats":
			go("split")
			selection = ["campaign", "skirmish", "online"].find(split_kind)
			redraw()
		"game", "record", "split":
			close_menu()
			game.main_menu.open_menu()
		_:
			var row = RECORDS.find(page)
			go("record")
			selection = row

# Rows of the page that up and down run through, or 0 where they do something else.
func _rows_down():
	if page == "record": return RECORDS.size()
	if page in ["game", "difficulty", "split"]: return card().rows.size()
	return _list_size()

func _list_size(): return Pages[which].rows_of(self).size() if page in RECORDS else 0

func move(way):
	var side = int(way.x)
	var down = int(way.y)
	match page:
		"game", "difficulty", "split": selection = posmod(selection + side + down, card().rows.size())
		"record":
			if side != 0: _other_game()
			else: selection = posmod(selection + down, RECORDS.size())
		"globe":
			var names = []
			for entry in order: if entry.campaign != "h2" and not entry.campaign in names: names.append(entry.campaign)
			at = _next(names[posmod(names.find(order[at].campaign) + side + down, names.size())])
		"mission":
			var mine = campaign_missions()
			if which == "h1": at = Pages.h1.neighbour(self, mine, way)
			elif side != 0: at = mine[posmod(mine.find(at) + side, mine.size())]
			else:
				var to = at
				while Data.place(order[to].id) == Data.place(order[at].id): to = mine[posmod(mine.find(to) + down, mine.size())]
				while down < 0 and to != mine[0] and Data.place(order[to - 1].id) == Data.place(order[to].id): to -= 1
				at = to
		"details": pass
		_:
			if side != 0: _other_game()
			else:
				selection = posmod(selection + down, max(1, _list_size()))
	_refresh()
	if page in RECORDS: list.reveal(selection)

func _other_game():
	which = "h2" if which == "h1" else "h1"
	selection = int(min(selection, (RECORDS.size() if page == "record" else _list_size()) - 1))
	list.reset()

# The rows in sight of a long list, on the node that cuts them off (campaign_list.gd).
func draw_rows(canvas):
	pen.canvas = canvas
	pen.shift = canvas.rect_position
	pen._plain()
	var rows = Pages[which].rows_of(self)
	for i in range(pen.hot.size() - 1, -1, -1): if pen.hot[i][1] == "row": pen.hot.remove(i) # this node is drawn more often than the page
	var first = pen.hot.size()
	for i in range(int(floor(list.place)), int(min(rows.size(), ceil(list.place) + list.box.shown))):
		Pages[which].table_row(self, pen, rows, i, list.box.area.position.y + (i - list.place) * list.box.step)
	for i in range(first, pen.hot.size()): pen.hot[i][0] = pen.hot[i][0].clip(list.box.area)
	pen.shift = Vector2.ZERO
	canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
	pen.canvas = self

func awards():
	var mine = []
	for award in Data.award_list(): if str(award.rule.get("game", "h1")) == which: mine.append(award)
	return Pages.h1.in_order(mine) if which == "h1" else mine

func _pressed(event, buttons): return event is InputEventJoypadButton and event.pressed and event.button_index in buttons

func _input(event):
	if not visible: return
	hand = event.device if event is InputEventJoypadButton or event is InputEventJoypadMotion else -1
	if event is InputEventMouse: event = preload("res://scripts/display_layout.gd").local_mouse_event(self, event)
	if page == "seats":
		_seat_input(event)
		return
	if page in RECORDS and event is InputEventMouse:
		var held = list.pointer(event)
		if held is String: # let go where it was pressed: a click
			var row = pen.at(event.position)
			if row != null: game.audio_manager.play_ui(click(row[1], row[2]))
		if held:
			redraw()
			get_tree().set_input_as_handled()
			return
	if event is InputEventMouseMotion:
		var over = pen.at(event.position) if Prompts.mouse_ui(self) else null
		if over != null and over[1] == "row" and over[2] != selection:
			selection = over[2]
			game.audio_manager.play_ui("navigate")
		redraw()
		return
	var nintendo = OS.get_name() == "Switch"
	var cue = "navigate"
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if wheel != 0:
		if page in RECORDS and list.furthest() > 0.0:
			list.turn(wheel * 2.0)
			get_tree().set_input_as_handled()
			return
		# A wheel, and so a swipe, stops at the ends; only the arrows go round.
		var rows = _rows_down()
		if rows == 0 or (selection + wheel >= 0 and selection + wheel < rows): move(Vector2(0, wheel))
	elif Prompts.pressed(event, "ui_up"): move(Vector2(0, -1))
	elif Prompts.pressed(event, "ui_down"): move(Vector2(0, 1))
	elif Prompts.pressed(event, "ui_left") or _pressed(event, [JOY_L]): move(Vector2(-1, 0))
	elif Prompts.pressed(event, "ui_right") or _pressed(event, [JOY_R]): move(Vector2(1, 0))
	elif _pressed(event, [JOY_BUTTON_1 if nintendo else JOY_BUTTON_0]) or (event is InputEventKey and event.is_action_pressed("ui_accept")):
		if not page in RECORDS or page == "films":
			activate()
			cue = "confirm"
	elif _pressed(event, [JOY_BUTTON_0 if nintendo else JOY_BUTTON_1, JOY_BUTTON_3]) or (event is InputEventKey and event.is_action_pressed("ui_cancel")):
		leave()
		cue = "back"
	elif page == "mission" and (_pressed(event, [JOY_BUTTON_2]) or (event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_TAB)):
		go("details")
		cue = "confirm"
	elif Prompts.clicked(event):
		var spot = pen.at(event.position)
		if spot == null: return
		cue = click(spot[1], spot[2])
	else: return
	game.audio_manager.play_ui(cue)
	redraw()
	get_tree().set_input_as_handled()

func click(action, value):
	match action:
		"cancel":
			leave()
			return "back"
		"accept": activate()
		"details": go("details")
		"row":
			selection = value
			if not page in RECORDS or page == "films": activate()
		"turn": move(Vector2(value, 0))
		"way": move(value)
		"at": # a place on a map: the first click goes there, the second starts
			if value == at:
				if page == "mission" and which == "h2": return "navigate"
				activate()
			else:
				at = value
				_refresh()
				return "navigate"
	return "confirm"

func _process(delta):
	if not visible: return
	clock += delta
	list.watch(delta)
	list.step(delta)
	game.main_menu.use_backdrop(1 if page_style() == "h2" else 0)
	if page == "seats": _drop_missing()
	var before = pan
	pan = pan.linear_interpolate(Pages.h1.map_pan(self), min(1.0, delta * 8.0))
	if pan.distance_to(Pages.h1.map_pan(self)) < 0.05: pan = Pages.h1.map_pan(self)
	var seen = [page, which, selection, at, difficulty, list.place, pan, str(people) + remark, Prompts.mouse_ui(self), Prompts.touch_prompts(), rect_size]
	if seen != drawn: redraw()
	drawn = seen
	if shows_backdrop() and moving_backdrop(): back.update()
	# The bird and the glow glide, the flag has six pictures a second.
	if page_style() == "h1" and (page == "globe" or (page in ["mission", "details"] and (before != pan or int(clock * 6.0) != int((clock - delta) * 6.0)))): live.update()

# A console cannot spare the time for a moving picture that little is seen of.
func moving_backdrop(): return game.main_menu.flipbook == null or page in ["game", "difficulty", "split", "seats"]

func redraw():
	back.update()
	live.update()
	update()
	list.update() # after the page, which clears what can be clicked

func draw_part(sheet, part):
	if not visible: return
	var style = page_style()
	var hot = pen.hot
	pen.begin(sheet, style)
	pen.hot = hot
	if part == "back":
		pen.cover(Color.black)
		if shows_backdrop():
			pen.finish()
			game.main_menu.draw_backdrop(sheet)
			pen._plain()
	Pages[style].draw_part(self, pen, part)
	pen.finish()
	pen.canvas = self

var pages_drawn = 0 # for tests
func _draw():
	pages_drawn += 1
	pen.begin(self, page_style())
	Pages[page_style()].draw(self, pen)
	pen.finish()

# --- starting a mission ---

func apply_match(staged = false):
	if not pending_launch: return
	pending_launch = false
	pen = preload("res://scripts/menu_pen.gd").new()
	if details.empty() or str(details.get("id", "")) != str(order[at].id): details = Data.mission(order[at].id)
	if staged:
		game.player.menu_open = true
		game.loading_screen.continue_loading(str(details.get("title", "")), "BRIEFING THE SQUAD...", game.recovered_map.map_id, 0.85)
		yield(get_tree(), "idle_frame")
	game.skirmish_active = true
	game.hud.reset_match_ui()
	game.set_match_rules(false, false)
	game.bot_manager.clear_bots()
	game.network_session.scores.clear()
	game.network_session.ensure_score(1)
	game.network_session.scores[1].team = "Allies"
	game.game_mode_manager.set_mode("campaign")
	var mode = game.game_mode_manager.current_mode
	mode.score_limit = difficulty
	if staged: yield(get_tree(), "idle_frame")
	mode.respawn_all_players()
	if staged:
		game.loading_screen.hide_loading()
		# The officer's letter; the world waits behind it.
		var letter = preload("res://scripts/mission_letter.gd").new()
		letter.game = game
		if letter.set_mission(order[at].id):
			get_parent().add_child(letter)
			yield(letter, "read")
		else: letter.free()
		game.player.menu_open = false
