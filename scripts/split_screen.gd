extends Node
# Up to four people at one machine. Everybody has a whole game of their own (world, camera, HUD, menus) in a picture of their own;
# the first one hosts and the others join over the machine's own network, so whatever works between machines works here.
const Scene = "res://scenes/main.tscn"
const DESIGN = Vector2(960, 544)
const PLAYERS = 4
var kind = "campaign" # campaign, skirmish or online: what the first one starts with
var together = false # the first one is in a room or a match, and the others follow
var alone = 0 # whose picture has the whole window; -1: everybody is playing, each in a place of their own
var ready_at = 0 # since when the first one waits for the others to load
var note # a line at the bottom: who is still joining, whose controller is gone
var limiter
var tried = {} # seat -> when it last tried to join
var seats = [] # {view, picture, game, api, device}: device -1 is the keyboard and mouse, else a controller

func _init():
	name = "SplitScreen"
	pause_mode = PAUSE_MODE_PROCESS
	process_priority = -1000

# The Vita has neither the memory nor the buttons for it.
static func offered(): return not OS.get_name() in ["Vita", "PSVita", "Android", "iOS"] and not "--dedicated-server" in OS.get_cmdline_args()

# From the main menu: the one game there is makes way for one per person.
# (Call it deferred: the old game is usually still busy with the button that asked for this.)
func start(old, devices, what):
	var tree = old.get_tree()
	kind = what
	tree.current_scene = null
	old.get_parent().remove_child(old)
	old.queue_free()
	var pointer = tree.root.get_node_or_null("InputDevice")
	if pointer != null: pointer.queue_free()
	tree.root.add_child(self)
	begin(devices)

func begin(devices):
	# The same shot is heard by several: keep the sum from clipping.
	limiter = AudioEffectLimiter.new()
	limiter.ceiling_db = -0.5
	limiter.threshold_db = -6.0
	AudioServer.add_bus_effect(0, limiter)
	note = Label.new()
	note.add_font_override("font", preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt"))
	note.add_color_override("font_color_shadow", Color(0, 0, 0, 0.9))
	note.align = Label.ALIGN_CENTER
	note.rect_scale = Vector2(1.5, 1.5)
	var over = CanvasLayer.new()
	over.layer = 100
	over.add_child(note)
	add_child(over)
	for i in range(devices.size()): _bind(i, devices[i])
	for device in devices: add_seat(device)
	var first = seats[0].game
	first.main_menu.close_menu()
	match kind:
		"campaign": first.lobby_menu.open_coop()
		"skirmish":
			first.lobby_menu.host_fill_target = 8
			first.lobby_menu.open_coop("tdm")
		_: first.lobby_menu.open_menu()

# Back to one game for one person.
func finish():
	set_process(false)
	for seat in seats: seat.game.network_session.leave_session()
	for i in range(PLAYERS): _unbind(i)
	if Engine.has_meta("menu_pad"): Engine.remove_meta("menu_pad")
	for i in range(AudioServer.get_bus_effect_count(0) - 1, -1, -1): if AudioServer.get_bus_effect(0, i) == limiter: AudioServer.remove_bus_effect(0, i)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	var tree = get_tree()
	var game = load(Scene).instance()
	get_parent().remove_child(self)
	queue_free()
	tree.root.add_child(game)
	tree.current_scene = game

# Every action once more for this seat alone: "fire@1" is "fire" on the second one's controller.
func _bind(index, device):
	_unbind(index)
	for action in InputMap.get_actions():
		if "@" in action: continue
		var own = "%s@%d" % [action, index]
		InputMap.add_action(own, InputMap.action_get_deadzone(action))
		for event in InputMap.get_action_list(action):
			var pad = event is InputEventJoypadButton or event is InputEventJoypadMotion
			if pad != (device >= 0): continue
			if pad:
				event = event.duplicate()
				event.device = device
			InputMap.action_add_event(own, event)

func _unbind(index):
	for action in InputMap.get_actions(): if str(action).ends_with("@%d" % index): InputMap.erase_action(action)

func _ready():
	add_to_group("split_screen")
	get_tree().connect("node_added", self, "_on_node_added")
	get_tree().connect("idle_frame", self, "_poll")
	get_tree().root.connect("size_changed", self, "arrange")

func _exit_tree():
	get_tree().disconnect("node_added", self, "_on_node_added")
	get_tree().disconnect("idle_frame", self, "_poll")

# Where the engine polls its own connection: what a message sets off is settled before anybody's frame begins.
func _poll(): for seat in seats: if seat.api.has_network_peer(): seat.api.poll()

# A node's calls to other machines go through the connection of the seat it belongs to.
func _on_node_added(node):
	for seat in seats:
		if seat.view == node or seat.view.is_a_parent_of(node):
			node.custom_multiplayer = seat.api
			return

func add_seat(device):
	var view = Viewport.new()
	view.name = "Seat%d" % seats.size()
	view.own_world = true
	view.usage = Viewport.USAGE_3D
	view.hdr = false
	view.render_target_v_flip = true
	view.render_target_update_mode = Viewport.UPDATE_ALWAYS
	view.audio_listener_enable_3d = true
	view.handle_input_locally = true
	view.gui_disable_input = false
	var picture = TextureRect.new()
	picture.expand = true
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	view.set_meta("pad", device >= 0) # which hints its menus show (menu_prompts.gd)
	var api = MultiplayerAPI.new()
	api.root_node = view
	var seat = {"view": view, "picture": picture, "api": api, "device": device, "game": load(Scene).instance()}
	seats.append(seat)
	add_child(view)
	add_child(picture)
	picture.texture = view.get_texture()
	arrange()
	var number = seats.size() - 1
	seat["number"] = number
	seat.game.seat = number
	seat.game.seat_pad = device if device >= 0 else 99 # no such controller: its sticks rest
	_own_settings(seat.game)
	view.add_child(seat.game)
	return seat

# The first time a second, third or fourth player sits down they get the first one's settings and a name of their own.
func _own_settings(game):
	var path = game.saved("settings.cfg")
	if game.seat < 1 or File.new().file_exists(path): return
	var config = ConfigFile.new()
	config.load("user://settings.cfg")
	config.set_value("profile", "callsign", "Player %d" % (game.seat + 1))
	config.save(path)

func remove_seat(index):
	var seat = seats[index]
	seats.remove(index)
	if seat.api.has_network_peer(): seat.api.network_peer = null
	seat.view.queue_free()
	seat.picture.queue_free()
	arrange()

# Two sit beside or above one another, whichever is less narrow; from three on everybody has a quarter.
static func places(count, size):
	if count <= 1: return [Rect2(Vector2.ZERO, size)]
	if count == 2:
		if size.x >= size.y * 2.2: return [Rect2(0, 0, size.x / 2, size.y), Rect2(size.x / 2, 0, size.x / 2, size.y)]
		return [Rect2(0, 0, size.x, size.y / 2), Rect2(0, size.y / 2, size.x, size.y / 2)]
	var half = size / 2
	var found = [Rect2(Vector2.ZERO, half), Rect2(Vector2(half.x, 0), half), Rect2(Vector2(0, half.y), half), Rect2(half, half)]
	return found.slice(0, count - 1)

func arrange():
	var root = get_tree().root
	var logical = root.get_visible_rect().size
	var pixels = root.size
	var spots = places(seats.size(), logical)
	if alone >= 0:
		for i in range(seats.size()): spots[i] = Rect2(Vector2.ZERO, logical)
	for i in range(seats.size()):
		var size = (spots[i].size / logical * pixels).round()
		var view = seats[i].view
		seats[i].picture.visible = alone < 0 or i == alone
		view.render_target_update_mode = Viewport.UPDATE_ALWAYS if alone < 0 or i == alone else Viewport.UPDATE_DISABLED
		if view.size != size: view.size = size
		var scale = min(size.x / DESIGN.x, size.y / DESIGN.y)
		view.set_size_override(true, (size / scale).round())
		view.size_override_stretch = true
		seats[i].picture.rect_position = spots[i].position
		seats[i].picture.rect_size = spots[i].size

func _process(_delta):
	if seats.empty(): return
	_mouse()
	_gather()
	if is_processing():
		_share()
		_tell()

# The first one's session decides: when it hosts or joins, the others follow it; when it ends, they leave with it.
func _gather():
	var first = seats[0].game
	var net = first.network_session
	var here = net.active and seats[0].api.has_network_peer() and seats[0].api.network_peer.get_connection_status() == 2
	if first.main_menu.visible:
		set_process(false)
		call_deferred("finish")
		return
	if here != together:
		together = here
		tried.clear()
		if not here: for i in range(1, seats.size()): seats[i].game.network_session.leave_session()
	if not here: return
	var where = ["127.0.0.1", net.host_port] if seats[0].api.is_network_server() else net.joined_at
	var now = OS.get_ticks_msec()
	for i in range(seats.size() - 1, 0, -1):
		var seat = seats[i]
		var own = seat.game.network_session
		if tried.has(seat.number) and seat.game.main_menu.visible and alone < 0: # this one has had enough
			remove_seat(i)
			continue
		if own.active or now - tried.get(seat.number, -10000) < 4000: continue
		tried[seat.number] = now
		seat.game.main_menu.close_menu()
		seat.game.lobby_menu.open_menu()
		own.stop_discovery_listener()
		own.join_host(where[0], int(where[1]))

# One picture for what is the same for all: choosing, the waiting room, loading and the films. Everybody gets their own when the
# last one has loaded, and keeps it until the first one's match is over or loads the next map.
func _loading(seat): return seat.game.loading_screen.is_active or not seat.game.map_active or seat.game.in_frontend()
func _filming(): return seats[0].game.network_session.films.film != null

func _share():
	var wanted = 0
	if together and not _filming() and not _loading(seats[0]):
		if alone < 0: wanted = -1
		else:
			if ready_at == 0: ready_at = OS.get_ticks_msec()
			wanted = -1
			if OS.get_ticks_msec() - ready_at < 30000:
				for i in range(seats.size() - 1, 0, -1): if _loading(seats[i]): wanted = i
			# Somebody who has not even joined has nothing to show.
			if wanted > 0 and not seats[wanted].game.loading_screen.is_active: wanted = 0 if alone == 0 else alone
	if wanted <= 0: ready_at = 0 if wanted < 0 or _loading(seats[0]) else ready_at
	if wanted == alone or wanted >= seats.size(): return
	alone = wanted
	arrange()

func _tell():
	var said = []
	for seat in seats:
		if seat.device >= 0 and not Input.get_connected_joypads().has(seat.device) and not Engine.has_meta("no_controllers"): said.append("Player %d: controller disconnected" % (seat.number + 1))
		elif together and seat.number > 0 and not seat.game.network_session.active: said.append("Player %d is joining..." % (seat.number + 1))
	var text = PoolStringArray(said).join("   ")
	if note.text != text: note.text = text
	var size = get_tree().root.get_visible_rect().size
	note.rect_size = Vector2(size.x / 1.5, 14)
	note.rect_position = Vector2(0, size.y - 26)

# There is one mouse: it belongs to the seat with the keyboard, whatever the others' menus do.
func _mouse():
	if not preload("res://scripts/mouse_helper.gd").is_capture_allowed(): return
	var wanted = Input.MOUSE_MODE_HIDDEN
	for seat in seats:
		if seat.device >= 0 or not (alone < 0 or seat == seats[0]): continue
		var game = seat.game
		wanted = Input.MOUSE_MODE_CAPTURED if game.map_active and not game.player.menu_open and not game.in_frontend() else Input.MOUSE_MODE_VISIBLE
	if Input.get_mouse_mode() != wanted: Input.set_mouse_mode(wanted)

func _input(event):
	var device = event.device if event is InputEventJoypadButton or event is InputEventJoypadMotion else -1
	for i in range(seats.size()):
		var seat = seats[i]
		if seat.device != device or not (alone < 0 or i == 0 or _filming()): continue
		var own = event
		if device >= 0:
			own = event.duplicate()
			own.device = 0
		elif event is InputEventMouse:
			# From the window's places to the picture's own points.
			var share = seat.view.size / seat.picture.rect_size
			own = event.xformed_by(Transform2D(Vector2(share.x, 0), Vector2(0, share.y), -seat.picture.rect_position * share))
		seat.view.input(own)
		if not get_tree().is_input_handled(): seat.view.unhandled_input(own)
		get_tree().set_input_as_handled()
		return
