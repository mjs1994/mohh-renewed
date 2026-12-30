extends Control

const TexturePolicy = preload("res://scripts/texture_policy.gd")

var game
var title_font
var body_font
var icon_font
var map_preview_texture: Texture
var status_message = ""
var status_color = Color(0.9, 0.9, 0.85)

enum ViewMode {
	BROWSER,
	HOST_SETUP,
	JOIN_SETUP,
	ROOM
}

var current_view = ViewMode.BROWSER
var selection = 0
var roster_scroll = 0
var chat_scroll = 0
var native_art = {}
var host_name_edit
var dark_font
var highlight_style
var tab_style
var callsign_edit
var callsign_panel_open = false
var callsign_action = 0
var known_server_count = 0
var last_footer_action = 0
var psp_menu
var psp_tab_selected = false
var psp_servers = false # off in the game for now; the tests switch it on
const PSP_TAB = Rect2(28,60,250,42)
var display_callsign = "Soldier"
# While a game is being joined: the ring the PSP servers page uses, which draws its words through centred() and `lobby`.
var busy
var lobby
var connecting = ""
const FOOTER_Y = 492
const HOST_DONE = Rect2(764,492,168,44)
const HOST_BACK = Rect2(28,492,168,44)
# Create game: the rows' places; a row's value sits between its arrows at the right.
const HOST_ROWS = Rect2(40,122,528,32)
const HOST_STEP = 39
const HOST_VALUE_X = 268
const JOIN_CONNECT = Rect2(572,330,216,44)
const JOIN_BACK = Rect2(124,330,168,44)
const HOST_ROW_ORDER = [7, 2, 1, 3, 0, 4, 5, 6]
var is_host = false

# Host Setup State
var host_match_name = ""
var host_name_custom = false
var host_map_idx = 0
var host_mode_idx = 0
var host_port = 24567
var host_fill_target = 0
var host_rules = preload("res://scripts/match_rules.gd").defaults("dm")
var rules_mode_id = "dm"
var chat_messages = []
var chat_entry
const CHAT_FIELD = Rect2(46,430,404,36)
const CHAT_SEND = Rect2(460,430,88,36)
# The room's buttons stand where the browser's do.
const ROOM_START = Rect2(764,492,168,44)
const ROOM_LEAVE = Rect2(28,492,168,44)
const FILL_TARGETS = [0, 4, 8, 16, 24, 32]
const CAMPAIGN_PLAYERS = 4

func _fill_label():
	return "OFF" if host_fill_target == 0 else "FILL TO %d PLAYERS" % host_fill_target

# Join Setup State
var join_address = "127.0.0.1"
var join_port = 24567
var join_name = "Soldier"
var ip_edit: LineEdit

# Room State
var room_match_name = "LAN Match"
var room_map_id = "2_285"
var room_mode_id = "dm"

const CALLSIGN_PRESETS = ["Soldier", "Hero", "Patterson", "Powell", "Baker", "Miller", "Winters", "Jones", "Garand", "Hawk"]
var callsign_idx = 0

const MODES = [
	{"id": "dm", "name": "Deathmatch", "desc": "Free-For-All individual combat. Default: first to 30 kills wins; host can customize."},
	{"id": "infiltration", "name": "Infiltration", "desc": "Capture the Flag. Infiltrate enemy base, capture flag, return home."},
	{"id": "demolition", "name": "Demolition", "desc": "Search & Destroy. Plant or defuse explosive ordinance. No respawns."},
	{"id": "hold_the_line", "name": "Hold the Line", "desc": "Occupy and defend the contested central tower area to score."},
	{"id": "battlelines", "name": "Battlelines", "desc": "Capture and hold forward control points across the battlefront."},
	{"id": "domination", "name": "Domination", "desc": "Dominate all three sectors simultaneously for rapid victory."},
	{"id":"tdm","name":"Team Deathmatch","desc":"Allies versus Axis. Enemy kills score one point; team kills and suicides lose one. First team to 50 wins."},
	{"id":"campaign","name":"Campaign","desc":"The original missions for up to four players. Objectives, checkpoints and medals are shared."}
]

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	title_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/moh_18.fnt")
	body_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/netcore/online_body.fnt")
	if not body_font:
		body_font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/mainhud.fnt")
	dark_font = load("res://assets/ui/original/netcore/online_bodydark.fnt")
	TexturePolicy.nearest(dark_font)
	icon_font = load("res://assets/ui/original/auxgraph.fnt")

	if title_font:
		TexturePolicy.nearest(title_font)
	if body_font:
		TexturePolicy.nearest(body_font)
	if icon_font:
		TexturePolicy.nearest(icon_font)

	for item in ["globe_1", "boot_0", "netart_NetArt_18", "netart_NetArt_55", "netart_NetArt_56", "netart_NetArt_15", "netart_NetArt_16", "nethighlight_NetHighlight_0", "nethighlight_NetHighlight_1", "nethighlight_NetHighlight_3"]:
		native_art[item] = load("res://assets/ui/original/netcore/" + item + ".png")
	_build_highlight_style()
	tab_style = StyleBoxFlat.new()
	tab_style.bg_color = Color(0.86,0.88,0.88)
	tab_style.corner_radius_top_right = 10
	tab_style.border_color = Color(0.68,0.72,0.74)
	tab_style.border_width_top = 1
	tab_style.border_width_right = 1
	callsign_edit = LineEdit.new()
	callsign_edit.rect_position = Vector2(280,236)
	callsign_edit.rect_size = Vector2(200,20)
	callsign_edit.rect_scale = Vector2.ONE*2
	callsign_edit.add_stylebox_override("normal",StyleBoxEmpty.new())
	callsign_edit.add_stylebox_override("focus",StyleBoxEmpty.new())
	callsign_edit.max_length = 16
	callsign_edit.align = LineEdit.ALIGN_CENTER
	callsign_edit.visible = false
	callsign_edit.add_font_override("font",body_font)
	callsign_edit.connect("text_entered",self,"_save_callsign")
	add_child(callsign_edit)
	callsign_edit.rect_position.y = 236 + (40 - max(callsign_edit.rect_size.y,callsign_edit.get_combined_minimum_size().y)*2)/2 + 3
	chat_entry = LineEdit.new()
	chat_entry.rect_position = CHAT_FIELD.position
	chat_entry.rect_size = CHAT_FIELD.size/2
	chat_entry.rect_scale = Vector2.ONE*2
	chat_entry.max_length = 80
	chat_entry.placeholder_text = ""
	chat_entry.add_font_override("font",body_font)
	chat_entry.add_stylebox_override("normal",StyleBoxEmpty.new())
	chat_entry.add_stylebox_override("focus",StyleBoxEmpty.new())
	chat_entry.visible=false
	chat_entry.connect("text_entered",self,"_send_lobby_chat")
	add_child(chat_entry)
	chat_entry.rect_position = Vector2(CHAT_FIELD.position.x+4,CHAT_FIELD.position.y+(CHAT_FIELD.size.y-chat_entry.rect_size.y*2)/2+3)
	chat_entry.rect_size.x = (CHAT_FIELD.size.x-8)/2
	host_name_edit = LineEdit.new()
	host_name_edit.rect_position = Vector2(HOST_VALUE_X,HOST_ROWS.position.y)
	host_name_edit.rect_size = Vector2(200,16)
	host_name_edit.rect_scale = Vector2.ONE*2
	host_name_edit.add_font_override("font",body_font)
	host_name_edit.add_stylebox_override("normal",StyleBoxEmpty.new())
	host_name_edit.add_stylebox_override("focus",StyleBoxEmpty.new())
	host_name_edit.max_length = 28
	host_name_edit.align = LineEdit.ALIGN_CENTER
	host_name_edit.visible = false
	host_name_edit.connect("text_entered",self,"_finish_host_name")
	add_child(host_name_edit)
	host_name_edit.rect_position.y = HOST_ROWS.position.y + (HOST_ROWS.size.y - max(host_name_edit.rect_size.y,host_name_edit.get_combined_minimum_size().y)*2)/2 + 3
	ip_edit = LineEdit.new()
	ip_edit.text = "127.0.0.1"
	ip_edit.rect_position = Vector2(388, 208)
	ip_edit.rect_size = Vector2(200, 20)
	ip_edit.rect_scale = Vector2.ONE*2
	ip_edit.placeholder_text = "Host LAN IP address" if preload("res://scripts/console_policy.gd").client_only() else "IPv4 address"
	ip_edit.add_font_override("font",body_font)
	ip_edit.add_stylebox_override("normal",StyleBoxEmpty.new())
	ip_edit.add_stylebox_override("focus",StyleBoxEmpty.new())
	ip_edit.visible = false
	ip_edit.connect("text_changed", self, "_on_ip_text_changed")
	add_child(ip_edit)
	psp_menu = Control.new()
	psp_menu.set_script(preload("res://scripts/ea_nation_menu.gd"))
	psp_menu.lobby = self
	psp_menu.game = game
	add_child(psp_menu)

	visible = false

func _open_psp_menu():
	psp_tab_selected = false
	if game.seat >= 0: # everybody would need an account of their own there
		status_message = "PSP servers are for one player: leave the split screen first"
		status_color = Color(1.0, 0.6, 0.3)
		update()
		return
	_play_ui("confirm")
	psp_menu.open_menu()

# From the campaign menu: straight to a new game with a mission; a console that cannot host sees the games to join.
func open_coop(id = "campaign"):
	open_menu()
	if preload("res://scripts/console_policy.gd").client_only() and game.seat < 0:
		status_message = "Join a game whose mode is Campaign"
		status_color = Color(0.85, 0.9, 0.7)
		update()
		return
	current_view = ViewMode.HOST_SETUP
	if not host_name_custom: host_match_name = _default_game_name()
	for i in range(MODES.size()): if MODES[i].id == id: host_mode_idx = i
	_ensure_rules_mode(id)
	if id == "campaign": host_continue = true
	_fit_map(id)
	selection = 7
	update()

func open_menu():
	psp_menu.close_menu()
	psp_tab_selected = false
	current_view = ViewMode.BROWSER
	selection = 0
	status_message = ""
	known_server_count = _get_discovered_list().size()
	selection = known_server_count
	last_footer_action = 0
	callsign_panel_open = false
	callsign_edit.visible = false
	ip_edit.visible = false
	_connect_network_signals()
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		game.network_session.start_discovery_listener()
		var cur_name = game.network_session.get_callsign()
		display_callsign = cur_name
		var c_idx = CALLSIGN_PRESETS.find(cur_name)
		callsign_idx = c_idx if c_idx != -1 else 0
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = true
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.get_child(0).visible = false
	visible = true
	update()
	_play_ui("confirm")

func _start_match():
	var net = game.network_session
	net.rpc("rpc_launch_match", room_map_id, room_mode_id, host_fill_target if room_mode_id != "campaign" else 0, game.hardcore, game.normal_friendly_fire, -1, host_rules)

func close_menu():
	psp_menu.close_menu()
	chat_entry.visible=false
	chat_entry.release_focus()
	callsign_panel_open = false
	callsign_edit.visible = false
	host_name_edit.visible = false
	visible = false
	ip_edit.visible = false
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		game.network_session.stop_discovery_listener()
	if is_instance_valid(game) and is_instance_valid(game.player):
		game.player.menu_open = false
	if is_instance_valid(game) and is_instance_valid(game.hud):
		game.hud.get_child(0).visible = true
	preload("res://scripts/mouse_helper.gd").capture_mouse()

func _connect_network_signals():
	if not is_instance_valid(game) or not is_instance_valid(game.network_session):
		return
	var net = game.network_session
	if not net.is_connected("connected_to_host", self, "_on_net_connected"):
		net.connect("connected_to_host", self, "_on_net_connected")
	if not net.is_connected("connection_failed", self, "_on_net_conn_failed"):
		net.connect("connection_failed", self, "_on_net_conn_failed")
	if not net.is_connected("server_disconnected", self, "_on_net_server_disc"):
		net.connect("server_disconnected", self, "_on_net_server_disc")
	if not net.is_connected("peer_list_changed", self, "_on_net_peers_changed"):
		net.connect("peer_list_changed", self, "_on_net_peers_changed")
	if not net.is_connected("discovered_servers_updated", self, "_on_net_discovered_updated"):
		net.connect("discovered_servers_updated", self, "_on_net_discovered_updated")

func _on_net_discovered_updated():
	var count = _get_discovered_list().size()
	if current_view == ViewMode.BROWSER:
		if selection >= known_server_count:
			selection = count + int(clamp(selection-known_server_count,0,4))
		elif count > 0:
			selection = min(selection,count-1)
		else: selection = 0
		update()
	known_server_count = count

func _on_ip_text_changed(new_text):
	join_address = new_text.strip_edges()

func _get_btn_confirm():
	return JOY_BUTTON_1 if OS.get_name() == "Switch" else JOY_BUTTON_0

func _get_btn_cancel():
	return JOY_BUTTON_0 if OS.get_name() == "Switch" else JOY_BUTTON_1

func _get_discovered_list() -> Array:
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		var rows = game.network_session.discovered_servers.values()
		# A game in this house is also on the internet's list: once is enough, and the short way.
		for i in range(rows.size() - 1, -1, -1):
			if not rows[i].get("online", false): continue
			for other in rows: if not other.get("online", false) and int(other.get("port", 0)) == int(rows[i].get("port", 0)) and str(other.get("name")) == str(rows[i].get("name")):
				rows.remove(i)
				break
		return rows
	return []

func _input(event):
	if not visible or psp_menu.visible:
		return

	if callsign_panel_open:
		_callsign_input(event)
		return
	if connecting != "" and busy != null:
		_input_while_connecting(event)
		return
	if current_view == ViewMode.BROWSER:
		var open_psp = event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_F7
		open_psp = open_psp or (event is InputEventJoypadButton and event.pressed and event.button_index in [JOY_BUTTON_4,JOY_BUTTON_5])
		if event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
			open_psp = PSP_TAB.has_point(get_global_transform_with_canvas().affine_inverse().xform(event.position))
		if open_psp and psp_servers:
			_open_psp_menu()
			get_tree().set_input_as_handled()
			return
	if current_view == ViewMode.BROWSER and event is InputEventKey and event.pressed:
		if event.scancode in [KEY_F5,KEY_F6]:
			if event.scancode==KEY_F6 and preload("res://scripts/console_policy.gd").client_only(): return
			selection = _get_discovered_list().size() + (0 if event.scancode == KEY_F5 else 1)
			_activate()
			get_tree().set_input_as_handled()
			return
	if current_view==ViewMode.JOIN_SETUP and selection==0 and event is InputEventKey and (event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right")):
		return
	if host_name_edit.visible:
		if event.is_action_pressed("ui_cancel") or _text_confirm(event):
			_finish_host_name(host_name_edit.text)
			get_tree().set_input_as_handled()
		return
	if current_view==ViewMode.ROOM:
		if event is InputEventJoypadButton and event.pressed and event.button_index in [JOY_BUTTON_4,JOY_BUTTON_5]:
			var step=-1 if event.button_index==JOY_BUTTON_4 else 1
			if chat_entry.has_focus() or selection==(9 if is_host else 2): chat_scroll=max(0,chat_scroll-step)
			else: roster_scroll=max(0,roster_scroll+step)
			update()
			get_tree().set_input_as_handled()
			return
		if event is InputEventKey and event.pressed and event.scancode in [KEY_PAGEUP,KEY_PAGEDOWN]:
			var step=-3 if event.scancode==KEY_PAGEUP else 3
			if event.shift: roster_scroll=max(0,roster_scroll+step)
			else: chat_scroll=max(0,chat_scroll-step)
			update()
			get_tree().set_input_as_handled()
			return
		if chat_entry.has_focus() and (event is InputEventKey or event is InputEventJoypadButton):
			if (event is InputEventKey and event.pressed and event.scancode in [KEY_ENTER,KEY_KP_ENTER]) or (event is InputEventJoypadButton and event.pressed and event.button_index==_get_btn_confirm()):
				_send_lobby_chat(chat_entry.text)
				get_tree().set_input_as_handled()
			elif event.is_action_pressed("ui_cancel"):
				chat_entry.release_focus()
				get_tree().set_input_as_handled()
			return
		if (event is InputEventKey and event.pressed and event.scancode==KEY_T) or (event is InputEventJoypadButton and event.pressed and event.button_index==JOY_BUTTON_2):
			_begin_lobby_chat()
			get_tree().set_input_as_handled()
			return
	if event is InputEventMouseButton and event.pressed:
		var point = get_global_transform_with_canvas().affine_inverse().xform(event.position)
		if current_view == ViewMode.BROWSER and event.button_index in [BUTTON_WHEEL_UP,BUTTON_WHEEL_DOWN]:
			var count = _get_discovered_list().size()
			if count>0: selection=int(clamp(selection+(-1 if event.button_index==BUTTON_WHEEL_UP else 1),0,count-1))
			update()
			get_tree().set_input_as_handled()
			return
		if current_view == ViewMode.ROOM and event.button_index in [BUTTON_WHEEL_UP, BUTTON_WHEEL_DOWN]:
			var step=-1 if event.button_index == BUTTON_WHEEL_UP else 1
			if Rect2(28,110,552,196).has_point(point): roster_scroll=max(0,roster_scroll+step)
			elif Rect2(28,304,538,174).has_point(point): chat_scroll=max(0,chat_scroll-step)
			update()
			get_tree().set_input_as_handled()
			return
		if event.button_index == BUTTON_LEFT:
			if current_view==ViewMode.ROOM and CHAT_SEND.has_point(point):
				_send_lobby_chat(chat_entry.text)
				get_tree().set_input_as_handled()
				return
			if current_view==ViewMode.ROOM and CHAT_FIELD.has_point(point):
				_begin_lobby_chat()
				return
			chat_entry.release_focus()
			var clicked=_item_at_point(point)
			if clicked>=0:
				selection=clicked
				if current_view==ViewMode.JOIN_SETUP and clicked==0: ip_edit.grab_focus()
				elif _steps_back(point,clicked): _cycle_option(-1)
				else: _activate()
				update()
				get_tree().set_input_as_handled()
				return
	if event is InputEventMouseMotion:
		var hovered=_item_at_point(get_global_transform_with_canvas().affine_inverse().xform(event.position))
		if hovered>=0 and hovered!=selection:
			selection=hovered
			update()
		return

	if event.is_action_pressed("ui_down") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_DOWN):
		_navigate(1)
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_up") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_UP):
		_navigate(-1)
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_left") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_LEFT):
		_cycle_option(-1)
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_right") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_DPAD_RIGHT):
		_cycle_option(1)
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_accept") or (event is InputEventJoypadButton and event.pressed and event.button_index == _get_btn_confirm()):
		_activate()
		get_tree().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel") or (event is InputEventJoypadButton and event.pressed and (event.button_index == _get_btn_cancel() or event.button_index == JOY_BUTTON_3)):
		_back()
		get_tree().set_input_as_handled()

func _navigate(dir):
	var max_items = 3
	match current_view:
		ViewMode.BROWSER:
			var count = _get_discovered_list().size()
			if psp_tab_selected:
				if dir < 0: return
				psp_tab_selected = false
			elif dir < 0 and psp_servers and (count == 0 or selection == 0): psp_tab_selected = true
			elif selection >= count:
				if dir < 0 and count > 0: selection = count-1
				else: return
			else:
				selection = int(clamp(selection+dir,0,count))
			_play_ui("navigate")
			update()
			return
		ViewMode.HOST_SETUP:
			if selection in [5,6]:
				if dir<0: selection=4
				else: return
			else:
				var body=_host_selectable_order()
				var index=body.find(selection)+dir
				selection=5 if index>=body.size() else body[max(0,index)]
			_play_ui("navigate")
			update()
			return
		ViewMode.JOIN_SETUP:
			if selection==0 and dir>0:
				selection=1
				ip_edit.release_focus()
			elif selection in [1,2] and dir<0:
				selection=0
				ip_edit.grab_focus()
			else: return
			_play_ui("navigate")
			update()
			return
		ViewMode.ROOM:
			var order=_room_order()
			selection=order[posmod(order.find(selection)+dir,order.size())]
			_play_ui("navigate")
			update()
			return
	selection = posmod(selection + dir, max_items)
	_play_ui("navigate")
	if current_view == ViewMode.BROWSER:
		var srvs = _get_discovered_list()
		if selection < srvs.size():
			_load_map_preview(srvs[selection].get("map", "2_285"))
	update()

func _cycle_callsign(dir):
	callsign_idx = posmod(callsign_idx + dir, CALLSIGN_PRESETS.size())
	var new_name = CALLSIGN_PRESETS[callsign_idx]
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		game.network_session.set_callsign(new_name)
	_play_ui("select")
	update()

func _cycle_option(dir):
	match current_view:
		ViewMode.BROWSER:
			var count = _get_discovered_list().size()
			var actions=preload("res://scripts/console_policy.gd").browser_actions()
			last_footer_action = actions[posmod(actions.find(selection-count)+dir,actions.size())] if selection>=count else last_footer_action
			selection = count+last_footer_action
			_play_ui("navigate")
			update()
		ViewMode.JOIN_SETUP:
			if selection in [1,2]:
				selection = 2 if selection == 1 else 1
				_play_ui("navigate")
				update()
		ViewMode.HOST_SETUP:
			if selection == 11:
				_cycle_network(dir)
				status_message = ""
				_play_ui("select")
				update()
			elif selection in [5,6]:
				selection = 6 if selection == 5 else 5
				_play_ui("navigate")
				update()
			elif selection == 0:
				_cycle_fill(dir)
				_play_ui("select")
				update()
			elif selection == 1:
				_step_map(dir, MODES[host_mode_idx].id)
				_load_map_preview(game.available_maps[host_map_idx])
				_play_ui("select")
				update()
			elif selection == 2:
				host_mode_idx = posmod(host_mode_idx + dir, MODES.size())
				_ensure_rules_mode(MODES[host_mode_idx].id)
				_fit_map(MODES[host_mode_idx].id)
				_play_ui("select")
				update()
			elif selection in [8,9,10]:
				_cycle_rule(selection,dir,MODES[host_mode_idx].id)
				if MODES[host_mode_idx].id == "campaign" and host_continue: _choose_mission(_next_mission())
				update()
			elif selection in [12, 13, 14, 15]:
				_cycle_campaign(selection, dir)
				_play_ui("select")
				update()
			elif selection == 3:
				if is_instance_valid(game):
					game.set_match_rules(game.hardcore, not game.normal_friendly_fire)
				_play_ui("select")
				update()
			elif selection == 4:
				game.set_match_rules(not game.hardcore, game.normal_friendly_fire)
				update()
		ViewMode.ROOM:
			if is_host:
				if selection==0:
					_step_map(dir,room_mode_id)
					room_map_id=game.available_maps[host_map_idx]
					_load_map_preview(room_map_id)
				elif selection==1:
					host_mode_idx=posmod(host_mode_idx+dir,MODES.size())
					room_mode_id=MODES[host_mode_idx].id
					_ensure_rules_mode(room_mode_id)
					_fit_map(room_mode_id)
					room_map_id=game.available_maps[host_map_idx]
					if not selection in _room_order(): selection=1
				elif selection==2 and not room_mode_id in ["dm","campaign"]: game.network_session.cycle_local_team(dir)
				elif selection==5: _cycle_fill(dir)
				elif selection in [6,7,8]: _cycle_rule({6:8,7:9,8:10}[selection],dir,room_mode_id)
				elif selection in [3,4]: selection=4 if selection==3 else 3
				elif selection in [12, 14, 15]:
					host_continue = false
					_cycle_campaign(selection, dir)
					room_map_id = game.available_maps[host_map_idx]
				_broadcast_room_info()
			else:
				if selection==0 and not room_mode_id in ["dm","campaign"]: game.network_session.cycle_local_team(dir)
			_play_ui("navigate")
			update()

func _activate():
	if current_view == ViewMode.BROWSER and psp_tab_selected:
		_open_psp_menu()
		return
	_play_ui("confirm")
	match current_view:
		ViewMode.BROWSER:
			var srvs = _get_discovered_list()
			var n_srvs = srvs.size()
			if selection>=n_srvs: last_footer_action = selection-n_srvs
			if selection < n_srvs:
				var srv = srvs[selection]
				status_message = ""
				update()
				var net = game.network_session
				is_host = false
				net.stop_discovery_listener()
				if net.join_host(srv.get("ip", "127.0.0.1"), int(srv.get("port", 24567))): connecting = str(srv.get("name", "the game"))
				else:
					status_message = net.status
					status_color = Color(1.0, 0.2, 0.2)
					net.start_discovery_listener()
			elif selection == n_srvs:
				if is_instance_valid(game) and is_instance_valid(game.network_session):
					game.network_session.send_discovery_ping()
				status_message = "Probing LAN for active matches..."
				status_color = Color(0.85, 0.9, 0.7)
				update()
			elif selection == n_srvs + 1:
				if preload("res://scripts/console_policy.gd").client_only(): return
				current_view = ViewMode.HOST_SETUP
				if not host_name_custom: host_match_name = _default_game_name()
				selection = 7
				if is_instance_valid(game) and game.available_maps.size() > host_map_idx:
					_load_map_preview(game.available_maps[host_map_idx])
				update()
			elif selection == n_srvs + 2:
				current_view = ViewMode.JOIN_SETUP
				selection = 0
				ip_edit.visible = true
				ip_edit.grab_focus()
				update()
			elif selection == n_srvs + 3:
				_open_callsign()
			elif selection == n_srvs + 4:
				_back()
		ViewMode.HOST_SETUP:
			if selection == 7:
				host_name_edit.text = host_match_name
				host_name_edit.visible = true
				host_name_edit.grab_focus()
				host_name_edit.select_all()
				return
			match selection:
				0, 1, 2, 3, 4, 8, 9, 10, 11, 12, 13, 14, 15:
					_cycle_option(1)
				5:
					var net = game.network_session
					net.stop_discovery_listener()
					is_host = true
					var map_id = game.available_maps[host_map_idx] if (is_instance_valid(game) and game.available_maps.size() > host_map_idx) else "2_285"
					var mode_id = MODES[host_mode_idx].id
					room_match_name = host_match_name
					room_map_id = map_id
					room_mode_id = mode_id
					_ensure_rules_mode(mode_id)
					if net.start_host(host_port):
						current_view = ViewMode.ROOM
						selection = 3
						status_message = net.status
						status_color = Color(0.3, 0.9, 0.4)
						_load_map_preview(room_map_id)
						update()
					else:
						status_message = net.status
						status_color = Color(1.0, 0.2, 0.2)
						update()
				6:
					current_view = ViewMode.BROWSER
					selection = 0
					update()
		ViewMode.JOIN_SETUP:
			match selection:
				0, 1:
					status_message = ""
					update()
					var net = game.network_session
					net.stop_discovery_listener()
					is_host = false
					if net.join_host(join_address, join_port): connecting = "%s:%d" % [join_address, join_port]
					else:
						status_message = net.status
						status_color = Color(1.0, 0.2, 0.2)
						update()
				2:
					ip_edit.visible = false
					current_view = ViewMode.BROWSER
					selection = 0
					update()
		ViewMode.ROOM:
			if is_host:
				match selection:
					0, 1, 2, 5, 6, 7, 8, 12, 14, 15:
						_cycle_option(1)
					3:
						var net = game.network_session
						if room_mode_id=="campaign" and net.remote_players.size()+1>CAMPAIGN_PLAYERS:
							status_message="The campaign is for up to %d players" % CAMPAIGN_PLAYERS
							net.server_lobby_chat(1,status_message)
							return
						if net.films.before_match(room_map_id, room_mode_id, [self, "_start_match", []]): return
						_start_match()
					4:
						var net = game.network_session
						if net.transfer.busy() or net.transfer.begin(0,"browser"): return
						net.leave_session()
						current_view = ViewMode.BROWSER
						selection = 0
						if is_instance_valid(net):
							net.start_discovery_listener()
						update()
					9: _begin_lobby_chat()
			else:
				match selection:
					2: _begin_lobby_chat()
					0:
						_cycle_option(1)
					1:
						var net = game.network_session
						net.leave_session()
						current_view = ViewMode.BROWSER
						selection = 0
						if is_instance_valid(net):
							net.start_discovery_listener()
						update()

func _back():
	_play_ui("back")
	match current_view:
		ViewMode.BROWSER:
			visible = false
			if is_instance_valid(game) and is_instance_valid(game.network_session):
				game.network_session.stop_discovery_listener()
			if is_instance_valid(game) and is_instance_valid(game.main_menu):
				game.main_menu.open_menu()
		ViewMode.HOST_SETUP, ViewMode.JOIN_SETUP:
			host_name_edit.visible = false
			ip_edit.visible = false
			current_view = ViewMode.BROWSER
			selection = _get_discovered_list().size()+last_footer_action
			update()
		ViewMode.ROOM:
			if is_instance_valid(game) and is_instance_valid(game.network_session):
				if is_host and (game.network_session.transfer.busy() or game.network_session.transfer.begin(0,"browser")): return
				game.network_session.leave_session()
				game.network_session.start_discovery_listener()
			current_view = ViewMode.BROWSER
			selection = _get_discovered_list().size()+last_footer_action
			update()

func _load_map_preview(map_id):
	var path = "res://assets/maps/%s/preview.png" % map_id
	var f = File.new()
	if f.file_exists(path):
		map_preview_texture = load(path)
		if map_preview_texture:
			TexturePolicy.nearest(map_preview_texture)
	else:
		map_preview_texture = null

func _broadcast_room_info():
	game.network_session.reconcile_mode_teams(room_mode_id)
	if is_host and is_instance_valid(game) and is_instance_valid(game.network_session):
		game.network_session.rpc("receive_lobby_info", room_match_name, room_map_id, room_mode_id, host_fill_target, game.hardcore, game.normal_friendly_fire, host_rules)

func set_remote_lobby_info(match_name, map_id, mode_id):
	room_match_name = match_name
	room_map_id = map_id
	room_mode_id = mode_id
	if current_view==ViewMode.ROOM and not selection in _room_order(): selection=3 if is_host else 1
	_load_map_preview(room_map_id)
	update()

func _on_net_connected():
	current_view = ViewMode.ROOM
	ip_edit.visible = false
	selection = 0 if room_mode_id!="dm" else 2
	status_message = "Connected to room!"
	status_color = Color(0.3, 0.9, 0.4)
	update()

func _on_net_conn_failed(_reason = ""):
	current_view = ViewMode.BROWSER
	ip_edit.visible = false
	selection = 0
	status_message = "Connection failed! Check host IP and firewall."
	status_color = Color(1.0, 0.2, 0.2)
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		game.network_session.start_discovery_listener()
	update()

func _on_net_server_disc():
	current_view = ViewMode.BROWSER
	ip_edit.visible = false
	selection = 0
	status_message = "Host ended the match or disconnected."
	status_color = Color(1.0, 0.5, 0.2)
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		game.network_session.start_discovery_listener()
	update()

func _on_net_peers_changed():
	if current_view == ViewMode.ROOM:
		if not selection in _room_order(): selection=3 if is_host else 1
		update()

func _play_ui(cue):
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui(cue)

func _draw_label_vcentered(font: Font, pos_x: float, box: Rect2, text: String, color: Color):
	var box_center_y = box.position.y + box.size.y / 2.0
	var baseline_y = box_center_y + (font.get_ascent() - font.get_height() / 2.0) * multiplayer_font_factor() + 3.0
	_network_text(font, Vector2(pos_x, baseline_y), text, color)

func _draw_label_centered_in_box(font: Font, box: Rect2, text: String, color: Color):
	var sz = font.get_string_size(text) * multiplayer_font_factor()
	var pos_x = box.position.x + (box.size.x - sz.x) / 2.0
	_draw_label_vcentered(font, pos_x, box, text, color)

func _process(_delta):
	if connecting != "" and (not visible or not game.network_session.active or current_view == ViewMode.ROOM): connecting = ""
	if connecting != "":
		if busy == null:
			lobby = self
			busy = preload("res://scripts/busy_overlay.gd").new()
			busy.menu = self
			add_child(busy)
		busy.show_wait("JOINING GAME", connecting)
	elif busy != null and busy.visible:
		busy.visible = false
		update()

func centred(canvas, text, baseline, factor, color = Color.white, measured = ""):
	factor = min(factor, 460.0 / max(1, body_font.get_string_size(text).x))
	canvas.draw_set_transform(Vector2(480 - body_font.get_string_size(text if measured == "" else measured).x * factor / 2, baseline), 0, Vector2.ONE * factor)
	canvas.draw_string(body_font, Vector2.ZERO, text, color)
	canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

# Nothing under the ring can be used; only giving up is possible.
func _input_while_connecting(event):
	var give_up = event.is_action_pressed("ui_cancel") or event is InputEventJoypadButton and event.pressed and event.button_index in [_get_btn_cancel(), JOY_BUTTON_3]
	if event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		give_up = busy.CANCEL.has_point(get_global_transform_with_canvas().affine_inverse().xform(event.position))
	if give_up:
		connecting = ""
		status_message = ""
		game.network_session.leave_session()
		game.network_session.start_discovery_listener()
		_play_ui("back")
		update()
	get_tree().set_input_as_handled()

func _draw():
	if not visible:
		if is_instance_valid(ip_edit):
			ip_edit.visible = false
		return

	if is_instance_valid(ip_edit):
		ip_edit.visible = (current_view == ViewMode.JOIN_SETUP)

	chat_entry.visible = current_view==ViewMode.ROOM
	_draw_network_backdrop()
	var tf = body_font
	var bf = body_font
	draw_rect(Rect2(0,0,960,32),Color(0,0,0,0.7))
	var header = ["LOBBY","CREATE GAME","DIRECT CONNECT","GAME LOBBY"][current_view]
	_small_text(Vector2(32,25),header,Color.white)
	draw_texture_rect_region(native_art.boot_0,Rect2(776,6,54,24),Rect2(0,0,170,74))
	_small_text(Vector2(836,25),"N A T I O N",Color(0.8,0.82,0.84))
	if current_view in [ViewMode.HOST_SETUP, ViewMode.BROWSER] and not status_message.empty() and not psp_servers:
		_small_text(Vector2(32,58),status_message.substr(0,56),status_color)
		_small_text(Vector2(32,78),status_message.substr(56,56),status_color)
	if current_view == ViewMode.BROWSER:
		_draw_available_tab()
		if psp_servers: _draw_button(PSP_TAB,"PSP SERVERS",psp_tab_selected)

	match current_view:
		ViewMode.BROWSER:
			_draw_browser_view(tf, bf)
		ViewMode.HOST_SETUP:
			_draw_host_setup_view(tf, bf)
		ViewMode.JOIN_SETUP:
			_draw_join_setup_view(tf, bf)
		ViewMode.ROOM:
			_draw_room_view(tf, bf)

	if callsign_panel_open: _draw_callsign_panel()

func _draw_browser_view(_tf, bf):
	var servers = _get_discovered_list()
	draw_rect(Rect2(28, 110, 904, 352), Color(0, 0, 0, 0.55))
	draw_rect(Rect2(28,110,904,352),Color(0.4,0.44,0.45,0.7),false)
	var columns = [192, 420, 496, 728, 842]
	var headings = ["Game Name", "Mode", "Map", "Players", "Ping"]
	for i in range(columns.size()):
		_network_text(bf, Vector2(columns[i], 152), headings[i], Color.white)
	var first = max(0, min(selection, servers.size() - 1) - 7)
	for i in range(8):
		var index = first + i
		var box = Rect2(42, 164 + i * 36, 856, 32)
		_network_row(box, index < servers.size() and selection == index)
		if index < servers.size():
			var server = servers[index]
			var values = [str(server.get("name", "LAN Match")), preload("res://scripts/mode_names.gd").short(server.get("mode", "dm")), game.get_map_label(str(server.get("map", "2_285"))), "%d/%d" % [int(server.get("players", 1)), int(server.get("max", 32))], preload("res://scripts/server_ping.gd").text(server.get("ping"))]
			for c in range(values.size()):
				_network_text(bf, Vector2(columns[c], box.position.y + 29), values[c].substr(0, 29 if c == 0 else 24), Color.white,(columns[c+1] if c+1<columns.size() else 922)-columns[c]-12)
	if servers.empty():
		_network_text(bf, Vector2(56, 193), "No games found" if game.network_session.internet.configured() else "No local games found", Color(0.68, 0.73, 0.75))
	_small_text(Vector2(32,484),"CALLSIGN: "+display_callsign,Color(0.74,0.79,0.81))
	var actions = ["REFRESH", "CREATE GAME", "DIRECT JOIN", "CALLSIGN", "BACK"]
	for i in preload("res://scripts/console_policy.gd").browser_actions():
		_draw_button(_footer_rect(i),actions[i],selection==servers.size()+i)

func _draw_host_setup_view(_tf, bf):
	var id=MODES[host_mode_idx].id
	_ensure_rules_mode(id)
	_draw_tab("NEW GAME")
	draw_rect(Rect2(28,110,904,376),Color(0,0,0,0.55))
	draw_rect(Rect2(28,110,904,376),Color(0.4,0.44,0.45,0.7),false)
	draw_line(Vector2(580,122),Vector2(580,474),Color(0.4,0.44,0.45,0.5))
	var map_label=game.get_map_label(game.available_maps[host_map_idx]).replace(" [MOH:H1]", "").replace(" [MOH:H2]", "")
	var rows={11:["Network",_network_name()],7:["Game Name",host_match_name],2:["Game Mode",MODES[host_mode_idx].name],1:["Map",map_label],3:["Friendly Fire","On" if game.friendly_fire else "Off"],0:["Bot Fill",_fill_label() if id in ["dm","tdm"] else "DM / TDM ONLY"],4:["Hardcore","On" if game.hardcore else "Off"],8:["Difficulty" if id=="campaign" else ("Hold Time" if id=="hold_the_line" else "Score Limit"),_rule_label(8,id)],9:["Round Time" if id=="demolition" else "Time Limit",_rule_label(9,id)],10:["Rounds",_rule_label(10,id)]}
	if id == "campaign":
		var words = _campaign_words(game.available_maps[host_map_idx])
		for row in words: rows[row] = words[row]
		rows[13] = ["Continue Saved Game", "Yes" if host_continue else "No"]
	var order=_host_body_order()
	for i in range(order.size()):
		var index=order[i]
		var box=Rect2(HOST_ROWS.position+Vector2(0,i*HOST_STEP),HOST_ROWS.size)
		if index == 16:
			_small_text(Vector2(54,box.position.y+22),campaign_note,Color(0.85,0.82,0.62))
			continue
		var enabled = index != 0 or rows[index][1] != "DM / TDM ONLY"
		var selected = selection==index and enabled
		var color = preload("res://scripts/menu_selection.gd").text(selection==index,enabled)
		_network_row(box,selected)
		_small_text(Vector2(54,box.position.y+22),rows[index][0],color)
		if index != 7 or not host_name_edit.visible:
			var value=str(rows[index][1])
			var factor=min(multiplayer_small_factor(),250.0/max(1.0,body_font.get_string_size(value).x))
			draw_set_transform(Vector2((HOST_VALUE_X+box.end.x)/2-body_font.get_string_size(value).x*factor/2,box.position.y+22),0,Vector2.ONE*factor)
			draw_string(body_font,Vector2.ZERO,value,color)
			draw_set_transform(Vector2.ZERO,0,Vector2.ONE)
		if selected and index != 7:
			_small_text(Vector2(HOST_VALUE_X+8,box.position.y+22),"<",color)
			_small_text(Vector2(box.end.x-20,box.position.y+22),">",color)
	# The map as a picture, and what the chosen kind of game is.
	if map_preview_texture:
		var size=map_preview_texture.get_size()
		var crop=Vector2(size.x,size.x*176.0/310.0)
		draw_texture_rect_region(map_preview_texture,Rect2(606,122,310,176),Rect2((size-crop)/2,crop))
		draw_rect(Rect2(606,122,310,176),Color(0.4,0.44,0.45,0.7),false)
	_network_text(bf,Vector2(606,334),map_label,Color.white,310)
	_network_text(bf,Vector2(606,374),MODES[host_mode_idx].name,Color(0.85,0.82,0.62),310)
	var line=""
	var y=402.0
	for word in str(MODES[host_mode_idx].desc).split(" "):
		if line!="" and body_font.get_string_size(line+" "+word).x*multiplayer_small_factor()>308:
			_small_text(Vector2(606,y),line,Color(0.74,0.79,0.81))
			y+=21
			line=""
		line=word if line=="" else line+" "+word
	_small_text(Vector2(606,y),line,Color(0.74,0.79,0.81))
	_draw_button(HOST_DONE,"CREATE GAME",selection==5)
	_draw_button(HOST_BACK,"BACK",selection==6)

# Where a new game can be found: Online is there when the build or the player names a server for it (online.gd).
func _networks(): return ["Online", "LAN"] if game.network_session.internet.configured() else ["LAN"]
func _network_name(): return "Online" if game.network_session.prefer_online else "LAN"
func _cycle_network(way):
	var all = _networks()
	var to = all[posmod(all.find(_network_name()) + way, all.size())]
	game.network_session.prefer_online = to == "Online"

func _finish_host_name(value):
	host_match_name = str(value).strip_edges().substr(0,28)
	if host_match_name.empty(): host_match_name=_default_game_name()
	host_name_custom = host_match_name != _default_game_name()
	host_name_edit.visible=false
	host_name_edit.release_focus()
	update()

func _draw_join_setup_view(_tf, bf):
	draw_rect(Rect2(96,156,768,134),Color(0,0,0,0.6))
	_network_text(bf,Vector2(124,236),"HOST LAN IP" if preload("res://scripts/console_policy.gd").client_only() else "HOST IP",Color.white)
	_network_row(Rect2(388,208,400,40),selection==0)
	_draw_button(JOIN_CONNECT,"CONNECT",selection==1)
	_draw_button(JOIN_BACK,"BACK",selection==2)
	if not status_message.empty():
		_network_text(bf,Vector2(124,420),status_message,status_color)

# Laid out as the server browser is: one bordered table under a tab, the originals' highlight strips, the buttons along the foot.
func _draw_room_view(_tf,bf):
	var net=game.network_session
	var map_label=game.get_map_label(room_map_id).replace(" [MOH:H1]", "").replace(" [MOH:H2]", "")
	var mode_name=game.game_mode_manager.get_mode_name(room_mode_id)
	var peers=[1]
	if multiplayer.has_network_peer() and multiplayer.get_network_unique_id()!=1: peers.append(multiplayer.get_network_unique_id())
	for id in net.remote_players:
		if not int(id) in peers: peers.append(int(id))
	_draw_tab("%d %s" % [peers.size(), "PLAYER" if peers.size()==1 else "PLAYERS"])
	_network_text(bf,Vector2(32,96),str(room_match_name),Color.white,580)
	draw_rect(Rect2(28,110,904,376),Color(0,0,0,0.55))
	draw_rect(Rect2(28,110,904,376),Color(0.4,0.44,0.45,0.7),false)
	draw_line(Vector2(580,122),Vector2(580,474),Color(0.4,0.44,0.45,0.5))
	for column in [["Player",54],["Team",342],["Role",464]]:
		_network_text(bf,Vector2(column[1],142),column[0],Color.white)
	roster_scroll=int(clamp(roster_scroll,0,max(0,peers.size()-ROSTER_ROWS)))
	var local=multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	for i in range(ROSTER_ROWS):
		var box=Rect2(42,150+i*32,524,29)
		var index=roster_scroll+i
		var id=peers[index] if index<peers.size() else 0
		_network_row(box,id==local)
		if id==0: continue
		var info=net.scores.get(id,{})
		var team=str(info.get("team","DM"))
		var color=Color(0.45,0.85,0.45) if team=="Allies" else (Color(1,0.45,0.4) if team=="Axis" else Color.white)
		_small_text(Vector2(54,box.position.y+21),str(info.get("name","Soldier")).substr(0,22)+(" (You)" if id==local else ""),Color.white)
		_small_text(Vector2(342,box.position.y+21),team if team!="DM" else "--",color)
		_small_text(Vector2(464,box.position.y+21),"Host" if id==1 else "Player",Color(0.8,0.8,0.75))
	if peers.size()>ROSTER_ROWS: _small_text(Vector2(464,296),"%d-%d of %d" % [roster_scroll+1,roster_scroll+ROSTER_ROWS,peers.size()],Color(0.74,0.79,0.81))
	_draw_room_chat()
	if map_preview_texture:
		var size=map_preview_texture.get_size()
		var crop=Vector2(size.x,size.x*118.0/310.0)
		draw_texture_rect_region(map_preview_texture,Rect2(606,122,310,118),Rect2((size-crop)/2,crop))
		draw_rect(Rect2(606,122,310,118),Color(0.4,0.44,0.45,0.7),false)
	var my_team=net.get_local_team()
	var rows={0:["Map",map_label],1:["Mode",mode_name],5:["Bot Fill",_fill_label() if room_mode_id != "campaign" else "None"],6:["Difficulty" if room_mode_id=="campaign" else ("Hold Time" if room_mode_id=="hold_the_line" else "Score Limit"),_rule_label(8,room_mode_id)],7:["Round Time" if room_mode_id=="demolition" else "Time Limit",_rule_label(9,room_mode_id)],8:["Rounds",_rule_label(10,room_mode_id)],2:["My Team",my_team]}
	if room_mode_id == "campaign":
		var words = _campaign_words(room_map_id)
		for row in words: rows[row] = words[row]
	var order=_room_body_order()
	for i in range(order.size()):
		var id=order[i]
		var selected=selection==id if is_host else (id==2 and selection==0)
		var box=Rect2(594,250+i*28,324,26)
		var enabled = id != 5 or room_mode_id != "campaign"
		_network_row(box,selected and enabled)
		var color=preload("res://scripts/menu_selection.gd").text(selected,enabled)
		_small_text(Vector2(606,box.position.y+19),str(rows[id][0]),color)
		var value=str(rows[id][1])
		var factor=min(multiplayer_small_factor(),170.0/max(1.0,body_font.get_string_size(value).x))
		draw_set_transform(Vector2(908-body_font.get_string_size(value).x*factor,box.position.y+19),0,Vector2.ONE*factor)
		draw_string(body_font,Vector2.ZERO,value,color)
		draw_set_transform(Vector2.ZERO,0,Vector2.ONE)
	if is_host: _draw_button(ROOM_START,"START MATCH",selection==3)
	else: _small_text(Vector2(660,520),"Waiting for the host",Color(0.74,0.79,0.81))
	_draw_button(ROOM_LEAVE,"LEAVE",selection==(4 if is_host else 1))

const ROSTER_ROWS = 4

func _draw_room_chat():
	draw_line(Vector2(42,306),Vector2(566,306),Color(0.4,0.44,0.45,0.5))
	_network_text(body_font,Vector2(54,332),"Chat",Color.white)
	var lines=[]
	for entry in chat_messages:
		var text=str(entry.get("name","Soldier"))+": "+str(entry.get("text",""))
		var line=""
		for character in text:
			if body_font.get_string_size(line+character).x*multiplayer_small_factor()>500:
				lines.append({"text":line,"team":entry.get("team","DM")})
				line=""
			line+=character
		lines.append({"text":line,"team":entry.get("team","DM")})
	var visible_lines=3 if OS.window_fullscreen else 4
	chat_scroll=int(clamp(chat_scroll,0,max(0,lines.size()-visible_lines)))
	var first=max(0,lines.size()-visible_lines-chat_scroll)
	for i in range(first,min(first+visible_lines,lines.size())):
		var entry=lines[i]
		var color=Color(0.45,0.85,0.45) if entry.team=="Allies" else (Color(1,0.45,0.4) if entry.team=="Axis" else Color.white)
		_small_text(Vector2(54,358+(i-first)*(22 if OS.window_fullscreen else 18)),entry.text,color)
	_network_row(CHAT_FIELD,chat_entry.has_focus())
	if chat_entry.text.empty() and not chat_entry.has_focus():
		var hint="Press T to chat" if preload("res://scripts/menu_prompts.gd").mouse_ui(self) else "T / Square to chat"
		var offset=preload("res://scripts/comms_text.gd").offset(body_font,hint)*multiplayer_small_factor()
		_small_text(CHAT_FIELD.position+CHAT_FIELD.size/2+offset,hint,Color(0.85,0.87,0.87))
	_draw_button(CHAT_SEND,"SEND",selection==(9 if is_host else 2))


func _draw_brackets(box: Rect2):
	var length = 8.0
	var col = Color(0.90, 0.88, 0.75, 0.85)
	draw_line(box.position, box.position + Vector2(length, 0), col, 1.5)
	draw_line(box.position, box.position + Vector2(0, length), col, 1.5)
	draw_line(Vector2(box.position.x + box.size.x, box.position.y), Vector2(box.position.x + box.size.x - length, box.position.y), col, 1.5)
	draw_line(Vector2(box.position.x + box.size.x, box.position.y), Vector2(box.position.x + box.size.x, box.position.y + length), col, 1.5)
	draw_line(Vector2(box.position.x, box.position.y + box.size.y), Vector2(box.position.x + length, box.position.y + box.size.y), col, 1.5)
	draw_line(Vector2(box.position.x, box.position.y + box.size.y), Vector2(box.position.x, box.position.y + box.size.y - length), col, 1.5)
	draw_line(box.position + box.size, box.position + box.size - Vector2(length, 0), col, 1.5)
	draw_line(box.position + box.size, box.position + box.size - Vector2(0, length), col, 1.5)

func _draw_multiline_text(font: Font, text: String, pos: Vector2, max_width: float, line_height: float):
	var words = text.split(" ")
	var current_line = ""
	var current_y = pos.y

	for line in text.split("\n"):
		var line_words = line.split(" ")
		current_line = ""
		for w in line_words:
			var test_line = (current_line + " " + w).strip_edges()
			if font.get_string_size(test_line).x * multiplayer_font_factor() > max_width and not current_line.empty():
				_network_text(font, Vector2(pos.x, current_y), current_line, Color(0.85, 0.87, 0.82))
				current_y += line_height
				current_line = w
			else:
				current_line = test_line
		if not current_line.empty():
			_network_text(font, Vector2(pos.x, current_y), current_line, Color(0.85, 0.87, 0.82))
			current_y += line_height

func _draw_bottom_bar(bf):
	if preload("res://scripts/menu_prompts.gd").mouse_ui(self): return
	draw_rect(Rect2(0,500,960,44),Color(0.015,0.02,0.022,0.96))
	for i in range(3):
		preload("res://scripts/menu_prompts.gd").centered(self,bf,icon_font,["CHANGE","BACK","SELECT"][i],["","C","A"][i],Rect2(536+i*136,500,132,44),2.0)

func _network_row(box, selected):
	draw_style_box(highlight_style if selected else _row_style,box)

func _build_highlight_style():
	# Dedicated/headless runtimes have no texture readback surface.
	if game.dedicated_server:
		highlight_style=StyleBoxFlat.new()
		_button_style=highlight_style
		return
	# The matching 18px strip/right cap share a scanline profile; the old 32px cap did not.
	var middle=native_art.nethighlight_NetHighlight_1.get_data()
	var right=native_art.nethighlight_NetHighlight_3.get_data()
	middle.convert(Image.FORMAT_RGBA8)
	right.convert(Image.FORMAT_RGBA8)
	# The ninth cap column is atlas padding; sampling it creates a dark seam.
	right=right.get_rect(Rect2(0,0,8,18))
	var left=right.duplicate()
	right.flip_x()
	var sheet=Image.new()
	sheet.create(32,18,false,Image.FORMAT_RGBA8)
	sheet.fill(Color(0,0,0,0))
	sheet.blit_rect(left,Rect2(0,0,8,18),Vector2.ZERO)
	sheet.blit_rect(middle,Rect2(0,0,16,18),Vector2(8,0))
	sheet.blit_rect(right,Rect2(0,0,8,18),Vector2(24,0))
	sheet.resize(64,36,Image.INTERPOLATE_NEAREST)
	var texture=ImageTexture.new()
	texture.create_from_image(sheet,0)
	highlight_style=StyleBoxTexture.new()
	highlight_style.texture=texture
	highlight_style.set_margin_size(MARGIN_LEFT,16)
	highlight_style.set_margin_size(MARGIN_RIGHT,16)
	highlight_style.set_margin_size(MARGIN_TOP,4)
	highlight_style.set_margin_size(MARGIN_BOTTOM,6)
	_button_style=highlight_style.duplicate()
	_button_style.modulate_color=Color(0.22,0.24,0.26,1.0)

var _button_style

var _row_style = _make_row_style()
func _make_row_style():
	var style=StyleBoxFlat.new()
	style.bg_color=Color(0.16,0.18,0.19,0.7)
	style.set_corner_radius_all(6)
	return style

func _draw_network_backdrop():
	draw_texture_rect(native_art.globe_1,preload("res://scripts/display_layout.gd").background_rect(self),false)
func layout_multiplayer_text():
	if not is_instance_valid(host_name_edit): return
	var factor=multiplayer_font_factor()
	for field in [[callsign_edit,Rect2(280,236,400,40)],[host_name_edit,Rect2(HOST_VALUE_X,HOST_ROWS.position.y,300,HOST_ROWS.size.y)],[ip_edit,Rect2(388,208,400,40)],[chat_entry,Rect2(CHAT_FIELD.position+Vector2(4,0),CHAT_FIELD.size-Vector2(8,0))]]:
		var edit=field[0]
		var box=field[1]
		edit.rect_scale=Vector2.ONE*factor
		edit.rect_size=Vector2(box.size.x/factor,max(body_font.get_height(),box.size.y/factor))
		edit.rect_position=box.position+Vector2(0,(box.size.y-edit.rect_size.y*factor)/2+3)

func multiplayer_font_factor(): return 2.2 if OS.window_fullscreen else 2.0
func multiplayer_small_factor(): return 1.75 if OS.window_fullscreen else 1.5
func _network_text(font, position, text, color, max_width=0.0):
	var factor = 1.0 if font == icon_font else multiplayer_font_factor()
	if max_width>0: factor=min(factor,max_width/max(1,font.get_string_size(text).x))
	draw_set_transform(position, 0, Vector2.ONE * factor)
	draw_string(font, Vector2.ZERO, text, color)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _footer_rect(index,platform=""):
	if preload("res://scripts/console_policy.gd").client_only(platform):
		var position=preload("res://scripts/console_policy.gd").browser_actions(platform).find(index)
		if position<0: return Rect2(-1000,-1000,0,0)
		return Rect2(28+position*230,FOOTER_Y,214,44)
	return Rect2(28+index*184,FOOTER_Y,168,44)

func _draw_button(box, text, selected):
	draw_style_box(highlight_style if selected else _button_style,box)
	_draw_label_centered_in_box(body_font,box,text,preload("res://scripts/menu_selection.gd").button_text(selected))

func _small_text(position,text,color):
	draw_set_transform(position,0,Vector2.ONE*multiplayer_small_factor())
	draw_string(body_font,Vector2.ZERO,text,color)
	draw_set_transform(Vector2.ZERO,0,Vector2.ONE)

func _draw_available_tab(): _draw_tab("GAMES AVAILABLE")

func _draw_tab(text):
	var box=Rect2(652,56,280,54)
	draw_colored_polygon(PoolVector2Array([Vector2(628,110),Vector2(652,56),Vector2(652,110)]),tab_style.bg_color)
	draw_style_box(tab_style,box)
	var width=dark_font.get_string_size(text).x*multiplayer_font_factor()
	draw_set_transform(Vector2(780-width/2,94),0,Vector2.ONE*multiplayer_font_factor())
	draw_string(dark_font,Vector2.ZERO,text,Color.white)
	draw_set_transform(Vector2.ZERO,0,Vector2.ONE)

func _open_callsign():
	callsign_panel_open=true
	callsign_action=0
	callsign_edit.text=game.network_session.get_callsign()
	callsign_edit.visible=true
	callsign_edit.grab_focus()
	callsign_edit.select_all()
	update()

func _save_callsign(value):
	game.network_session.set_callsign(value)
	display_callsign=game.network_session.get_callsign()
	if not host_name_custom: host_match_name = _default_game_name()
	_close_callsign()
	status_message="Callsign: "+game.network_session.get_callsign()

func _close_callsign():
	callsign_panel_open=false
	callsign_edit.visible=false
	callsign_edit.release_focus()
	update()

func _draw_callsign_panel():
	draw_rect(Rect2(0,32,960,512),Color(0,0,0,0.7))
	draw_style_box(_row_style,Rect2(240,158,480,222))
	_network_text(body_font,Vector2(280,202),"CALLSIGN",Color.white)
	_network_row(Rect2(280,236,400,40),callsign_edit.has_focus())
	_draw_button(Rect2(280,308,168,44),"SAVE",callsign_action==0 and not callsign_edit.has_focus() or _pointed_at(Rect2(280,308,168,44)))
	_draw_button(Rect2(512,308,168,44),"CANCEL",callsign_action==1 and not callsign_edit.has_focus() or _pointed_at(Rect2(512,308,168,44)))

func _pointed_at(box): return preload("res://scripts/menu_prompts.gd").mouse_ui(self) and box.has_point(get_local_mouse_position())

func _callsign_input(event):
	var accept_pressed=_text_confirm(event)
	var cancel_pressed=event.is_action_pressed("ui_cancel")
	if event is InputEventJoypadButton:
		accept_pressed=event.pressed and event.button_index==_get_btn_confirm()
		cancel_pressed=event.pressed and event.button_index in [_get_btn_cancel(),JOY_BUTTON_3]
	if cancel_pressed:
		_close_callsign()
	elif accept_pressed:
		if callsign_edit.has_focus() or callsign_action==0: _save_callsign(callsign_edit.text)
		else: _close_callsign()
	elif event.is_action_pressed("ui_down"):
		callsign_edit.release_focus()
	elif event.is_action_pressed("ui_up"):
		callsign_edit.grab_focus()
	elif not callsign_edit.has_focus() and (event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right")):
		callsign_action=1-callsign_action
	elif event is InputEventMouseMotion:
		update()
		return
	elif event is InputEventMouseButton and event.pressed and event.button_index==BUTTON_LEFT:
		var point=get_global_transform_with_canvas().affine_inverse().xform(event.position)
		if Rect2(280,308,168,44).has_point(point): _save_callsign(callsign_edit.text)
		elif Rect2(512,308,168,44).has_point(point): _close_callsign()
		else: return
	else: return
	update()
	get_tree().set_input_as_handled()

# The left part of a value steps to the one before it.
func _steps_back(point,item):
	if current_view==ViewMode.HOST_SETUP: return not item in [5,6,7] and point.x>=HOST_VALUE_X and point.x<HOST_VALUE_X+110
	return current_view==ViewMode.ROOM and (item in [0,1,2,5,6,7,8,12,14,15] if is_host else item==0) and point.x<680

func _item_at_point(point):
	match current_view:
		ViewMode.HOST_SETUP:
			if Rect2(HOST_ROWS.position,Vector2(HOST_ROWS.size.x,_host_body_order().size()*HOST_STEP)).has_point(point):
				var row = _host_body_order()[int((point.y-HOST_ROWS.position.y)/HOST_STEP)]
				return row if row in _host_selectable_order() else -1
			if HOST_DONE.has_point(point): return 5
			if HOST_BACK.has_point(point): return 6
		ViewMode.JOIN_SETUP:
			if JOIN_CONNECT.has_point(point): return 1
			if JOIN_BACK.has_point(point): return 2
			if Rect2(388,208,400,40).has_point(point): return 0
		ViewMode.ROOM:
			if ROOM_LEAVE.has_point(point): return 4 if is_host else 1
			if is_host and ROOM_START.has_point(point): return 3
			if CHAT_FIELD.has_point(point) or CHAT_SEND.has_point(point): return 9 if is_host else 2
			var order=_room_body_order()
			for i in range(order.size()):
				if Rect2(594,250+i*28,324,26).has_point(point):
					if is_host: return order[i] if order[i] in _room_order() else -1
					if order[i]==2: return 0
		ViewMode.BROWSER:
			var count=_get_discovered_list().size()
			for i in range(5):
				if _footer_rect(i).has_point(point): return count+i
			if Rect2(42,164,856,288).has_point(point):
				var row=int((point.y-164)/36)
				var first=max(0,min(selection,count-1)-7)
				if first+row<count: return first+row
	return -1

func _host_body_order():
	if MODES[host_mode_idx].id=="campaign": return [7,11,2,12,8,13]+([16] if host_continue else [14,15])+[3]
	return [7,11,2,1,0,9,10,3,4] if MODES[host_mode_idx].id=="demolition" else [7,11,2,1,0,8,9,3,4]

func _host_selectable_order():
	var result = _host_body_order()
	if MODES[host_mode_idx].id == "campaign": result.erase(16) # a note, nothing to choose
	return result

func _default_game_name():
	return game.network_session.get_callsign() + "'s Game"

func _text_confirm(event):
	if event is InputEventKey:
		return event.pressed and not event.echo and event.scancode in [KEY_ENTER,KEY_KP_ENTER]
	return event is InputEventJoypadButton and event.pressed and event.button_index == _get_btn_confirm()

func _room_body_order():
	if room_mode_id=="campaign": return [1,12,14,15,6]
	var result=[0,1,5,7,8] if room_mode_id=="demolition" else [0,1,5,6,7]
	if room_mode_id!="dm": result.append(2)
	return result

func _room_order():
	if is_host:
		var result = _room_body_order()+[9,3,4]
		if room_mode_id == "campaign": result.erase(5)
		return result
	return ([0] if not room_mode_id in ["dm","campaign"] else [])+[2,1]

# --- a mission in layers: the game, then go on where it was left, or a theatre and one of its missions ---
const Campaign = preload("res://scripts/campaign_data.gd")
var host_continue = true

func _progress(): return preload("res://scripts/campaign_progress.gd").new(game.saved("campaign.json"))
func _mission_here(): return Campaign.mission_for_map(game.available_maps[host_map_idx])
func _next_mission(): return _progress().next_mission(int(host_rules.score_limit), Campaign.game_of(_mission_here()))

func _choose_mission(id):
	host_map_idx = int(max(0, game.available_maps.find(Campaign.map_for_mission(id))))
	campaign_note = _continue_note()
	_load_map_preview(game.available_maps[host_map_idx])

# [theatre, mission] as places in Campaign.theatres()
func _mission_place(id):
	var all = Campaign.theatres(Campaign.game_of(id))
	for i in range(all.size()): if id in all[i][1]: return [i, all[i][1].find(id)]
	return [0, 0]

func _cycle_campaign(row, way):
	var id = _mission_here()
	var which = Campaign.game_of(id)
	var all = Campaign.theatres(which)
	var at = _mission_place(id)
	match row:
		12: _choose_mission(Campaign.theatres("h1" if which == "h2" else "h2")[0][1][0])
		13: host_continue = not host_continue
		14: _choose_mission(all[posmod(at[0] + way, all.size())][1][0])
		15: _choose_mission(all[at[0]][1][posmod(at[1] + way, all[at[0]][1].size())])
	if host_continue: _choose_mission(_next_mission())

func _campaign_words(map):
	var id = Campaign.mission_for_map(map)
	if id == "": return {}
	var which = Campaign.game_of(id)
	var at = _mission_place(id)
	var theatre = Campaign.theatres(which)[at[0]]
	var number = "%d of %d" % [at[1] + 1, theatre[1].size()]
	return {12: ["Game", "Heroes 1" if which == "h1" else "Heroes 2"], 14: ["Theatre" if which == "h1" else "Operation", theatre[0]],
		15: ["Mission", "%d: %s" % [at[1] + 1, Campaign.title(id)] if which == "h1" else number]}

var campaign_note = ""
func _continue_note():
	var id = _mission_here()
	var saved = _progress()
	var level = int(host_rules.score_limit)
	var done = saved.summary(Campaign.game_of(id), level)[0]
	var title = Campaign.title(id)
	if done == 0: return "No saved game found on %s, will create a new one: %s" % [Campaign.DIFFICULTIES[level], title]
	if done == 100: return "Every mission is done on %s, starts again: %s" % [Campaign.DIFFICULTIES[level], title]
	return "Next mission: " + title

# The campaign goes to its own missions' places; the other modes take every map but those only a mission uses.
func _step_map(direction,id):
	var places=preload("res://scripts/campaign_data.gd").maps() if id=="campaign" else game.available_maps.slice(0,game.open_map_count-1)
	var wanted=places[posmod(places.find(game.available_maps[host_map_idx])+direction,places.size())]
	host_map_idx=int(max(0,game.available_maps.find(wanted)))

func _fit_map(id):
	if id!="campaign" and host_map_idx<game.open_map_count: return
	if id=="campaign":
		if _mission_here()=="":
			var last = str(_progress().data.last)
			_choose_mission(Campaign.theatres(Campaign.game_of(last))[0][1][0])
		if host_continue and current_view!=ViewMode.ROOM: _choose_mission(_next_mission())
		return
	host_map_idx=0
	_load_map_preview(game.available_maps[host_map_idx])

func _ensure_rules_mode(id):
	if rules_mode_id!=id:
		host_rules=preload("res://scripts/match_rules.gd").defaults(id)
		rules_mode_id=id

func _cycle_fill(direction):
	var id=room_mode_id if current_view==ViewMode.ROOM else MODES[host_mode_idx].id
	if id == "campaign": return
	# The host is one of the players, so a console offers up to its bot limit plus one.
	var targets=preload("res://scripts/performance_options.gd").bot_choices(FILL_TARGETS,preload("res://scripts/performance_options.gd").max_bots()+1)
	host_fill_target=targets[posmod(targets.find(host_fill_target)+direction,targets.size())]

func _cycle_rule(index,direction,id):
	_ensure_rules_mode(id)
	var key={8:"score_limit",9:"time_limit",10:"round_limit"}[index]
	if id=="campaign":
		host_rules.score_limit=1+posmod(int(host_rules.score_limit)-1+direction,3)
		return
	var choices=[0,150,300,480,600,720,900,1200,1800,3600] if index==9 else ([1,3,5,7,9,11,15] if index==10 else ([1,3,5,10] if id=="infiltration" else ([60,120,180,300,600] if id=="hold_the_line" else ([100,200,500,1000] if id in ["battlelines","domination"] else [5,10,20,25,50,75,100,200]))))
	host_rules[key]=choices[posmod(max(0,choices.find(int(host_rules[key])))+direction,choices.size())]

func _rule_label(index,id):
	var rules=preload("res://scripts/match_rules.gd").sanitize(id,host_rules)
	var value=int(rules[{8:"score_limit",9:"time_limit",10:"round_limit"}[index]])
	if id=="campaign" and index==8: return preload("res://scripts/campaign_data.gd").DIFFICULTIES[value]
	if index==9 or (index==8 and id=="hold_the_line"):
		return "OFF" if value==0 else "%d:%02d" % [value/60,value%60]
	return str(value)

func _begin_lobby_chat():
	selection=9 if is_host else 2
	chat_entry.visible=true
	chat_entry.grab_focus()
	update()

func _send_lobby_chat(value):
	if str(value).strip_edges().empty(): return
	game.network_session.request_lobby_chat(value)
	chat_entry.text=""
	update()

func add_chat_entry(entry):
	if chat_scroll>0: chat_scroll+=1
	chat_messages.append(entry.duplicate(true))
	while chat_messages.size()>20: chat_messages.pop_front()
	update()
