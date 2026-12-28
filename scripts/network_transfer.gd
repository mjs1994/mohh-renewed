extends Node
# Graceful LAN host departure. A replacement listens before the old host
# releases its connection; all surviving peers resume a frozen checkpoint.
const Checkpoint = preload("res://scripts/network_checkpoint.gd")
var net
var stage = ""
var checkpoint = {}
var transfer_id = ""
var target_id = 0
var original_id = 0
var address = ""
var port = 0
var ticket = ""
var expected = {}
var mapping = {}
var replacement = null
var deadline = 0.0
var previous_pause = false
var completed_count = 0
var cancelled_count = 0
var overlay
var exit_destination = "main"
var force_exit_until = 0.0

func _ready():
	name = "HostTransfer"
	pause_mode = Node.PAUSE_MODE_PROCESS
	var layer = CanvasLayer.new()
	layer.layer = 110
	add_child(layer)
	overlay = Label.new()
	overlay.rect_position = Vector2(240,240)
	overlay.rect_size = Vector2(480,64)
	overlay.align = Label.ALIGN_CENTER
	overlay.add_font_override("font",load("res://assets/ui/original/moh_14.fnt"))
	layer.add_child(overlay)
	overlay.visible = false

func busy(): return stage != ""
func freeze(message):
	previous_pause = get_tree().paused
	get_tree().paused = true
	overlay.text = message
	overlay.visible = true
	net.game.hud.close_chat()
	net.game.game_mode_manager.communication.close_wheel(false)

func reset():
	force_exit_until = 0.0
	if replacement:
		replacement.close_connection(0)
		replacement = null
	if busy(): get_tree().paused = previous_pause
	stage = ""
	checkpoint.clear()
	expected.clear()
	mapping.clear()
	if is_instance_valid(overlay): overlay.visible = false

func begin(target = 0, destination = "main"):
	# In split screen the others go with the first player, and who came over the internet cannot reach the next one.
	if net.game.seat>=0 or not net.internet.visitors.empty(): return false
	if busy() or not net.active or not multiplayer.is_network_server(): return false
	# A failed handoff must never trap the host in the match. A second
	# explicit Quit/Leave within ten seconds ends the old session normally.
	if OS.get_ticks_msec()/1000.0 < force_exit_until:
		force_exit_until = 0.0
		return false
	var peers = []
	var candidates = []
	for peer in multiplayer.get_network_connected_peers():
		if (not net.match_running or net.ready_peers.has(int(peer))) and net.valid_player_state(net.states.get(int(peer),{})):
			peers.append(int(peer))
			if bool(net.states.get(int(peer),{}).get("can_host",true)): candidates.append(int(peer))
	peers.sort()
	candidates.sort()
	if candidates.empty(): return false
	exit_destination = str(destination)
	target_id = int(target) if int(target) in candidates else int(candidates[0])
	address = multiplayer.network_peer.get_peer_address(target_id)
	port = net.host_port+1 if net.host_port < 65535 else net.PORT
	if port == net.DISCOVERY_PORT: port += 1
	var Bytes = preload("res://scripts/random_bytes.gd")
	var nonce = Bytes.make(24)
	if nonce.size() != 24: return false
	transfer_id = nonce.hex_encode()
	var tickets = {}
	for peer in peers:
		var proof = Bytes.make(24)
		if proof.size() != 24 or proof.hex_encode() in tickets.values(): return false
		tickets[peer] = proof.hex_encode()
	freeze("Passing host... Please wait")
	checkpoint = Checkpoint.capture(net)
	stage = "offering"
	deadline = OS.get_ticks_msec()/1000.0+5.0
	for peer in peers:
		rpc_id(peer,"receive_offer",transfer_id,target_id,address,port,checkpoint,str(tickets[peer]),tickets if peer == target_id else {})
	return true

puppet func receive_offer(token,target,endpoint,next_port,data,own_ticket,tickets):
	if not net.active or busy() or multiplayer.get_rpc_sender_id() != 1: return
	if str(data.get("map","")) != str(net.game.recovered_map.map_id): return
	original_id = multiplayer.get_network_unique_id()
	transfer_id = str(token)
	target_id = int(target)
	address = str(endpoint)
	port = int(next_port)
	checkpoint = data.duplicate(true)
	ticket = str(own_ticket)
	expected = tickets.duplicate(true)
	freeze("Switching host... Please wait")
	stage = "prepared"
	deadline = OS.get_ticks_msec()/1000.0+8.0
	if original_id == target_id:
		if preload("res://scripts/console_policy.gd").client_only():
			rpc_id(1,"submit_listener_ready",transfer_id,ERR_UNAVAILABLE)
			return
		replacement = net._create_network_peer()
		var error = replacement.create_server(port,net.MAX_CLIENTS-1) if replacement else ERR_UNAVAILABLE
		rpc_id(1,"submit_listener_ready",transfer_id,int(error))

remote func submit_listener_ready(token,error):
	if stage != "offering" or str(token) != transfer_id or multiplayer.get_rpc_sender_id() != target_id: return
	if int(error) != OK:
		cancel_offer("Could not pass host; the match is still hosted here.")
		return
	rpc("receive_commit",transfer_id)
	stage = "draining"
	# Keep the old socket alive long enough to flush reliable commit packets.
	deadline = OS.get_ticks_msec()/1000.0+0.75

func bind_transport(peer,server):
	for item in [["network_peer_connected","_on_peer_connected"],["network_peer_disconnected","_on_peer_disconnected"],["connected_to_server","_on_connected"],["connection_failed","_on_connection_failed"],["server_disconnected","_on_server_disconnected"]]:
		if multiplayer.is_connected(item[0],net,item[1]): multiplayer.disconnect(item[0],net,item[1])
	multiplayer.set_network_peer(null)
	multiplayer.set_network_peer(peer)
	net.session_generation += 1
	net.host_port = port
	if server:
		multiplayer.connect("network_peer_connected",net,"_on_peer_connected")
		multiplayer.connect("network_peer_disconnected",net,"_on_peer_disconnected")
	else:
		multiplayer.connect("connected_to_server",net,"_on_connected")
		multiplayer.connect("connection_failed",net,"_on_connection_failed")
		multiplayer.connect("server_disconnected",net,"_on_server_disconnected")

puppet func receive_commit(token):
	if stage != "prepared" or str(token) != transfer_id or multiplayer.get_rpc_sender_id() != 1: return
	if original_id == target_id:
		var listener = replacement
		replacement = null
		stage = "accepting"
		mapping[target_id] = 1
		expected.erase(target_id)
		bind_transport(listener,true)
		if expected.empty(): call_deferred("finish_accepting")
	else:
		var peer = net._create_network_peer()
		if not peer or peer.create_client(address,port) != OK:
			fail_client()
			return
		stage = "reconnecting"
		bind_transport(peer,false)
	deadline = OS.get_ticks_msec()/1000.0+8.0

func connected():
	if stage == "reconnecting": rpc_id(1,"submit_resume",transfer_id,ticket,original_id)

remote func submit_resume(token,proof,old_id):
	if stage != "accepting" or str(token) != transfer_id: return
	var id = multiplayer.get_rpc_sender_id()
	if not expected.has(int(old_id)) or str(expected[int(old_id)]) != str(proof): return
	if not int(id) in multiplayer.get_network_connected_peers(): return
	mapping[int(old_id)] = int(id)
	expected.erase(int(old_id))
	if expected.empty(): call_deferred("finish_accepting")

func finish_accepting():
	if stage != "accepting": return
	var data = Checkpoint.remap(checkpoint,mapping)
	rpc("receive_restored",transfer_id,data)
	apply_restored(data)

puppet func receive_restored(token,data):
	if stage != "reconnecting" or str(token) != transfer_id or multiplayer.get_rpc_sender_id() != 1: return
	apply_restored(data)

func apply_restored(data):
	Checkpoint.restore(net,data)
	var game = net.game
	var running = bool(data.running)
	game.lobby_menu.is_host = multiplayer.is_network_server()
	if running:
		game.pause_menu.close_menu()
		game.main_menu.close_menu()
		game.lobby_menu.close_menu()
		game.player.menu_open = false
	else:
		game.main_menu.close_menu()
		game.lobby_menu.visible = true
		game.lobby_menu.current_view = game.lobby_menu.ViewMode.ROOM
		game.lobby_menu.selection = 0
		game.lobby_menu.ip_edit.visible = false
		game.hud.get_child(0).visible = false
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		game.player.menu_open = true
	game.hud.add_chat_message("Host switched. Match resumed." if running else "Host switched.")
	net.status = "Hosting port %d" % port if multiplayer.is_network_server() else "Connected to replacement host"
	completed_count += 1
	get_tree().paused = false
	stage = ""
	checkpoint.clear()
	expected.clear()
	mapping.clear()
	overlay.visible = false
	net.refresh_status()

puppet func receive_cancel(token,message):
	if stage != "prepared" or str(token) != transfer_id or multiplayer.get_rpc_sender_id() != 1: return
	cancelled_count += 1
	reset()
	net.game.hud.add_chat_message(str(message))

func cancel_offer(message):
	var notice = str(message)+(" Leave again to end this session." if exit_destination == "browser" else " Choose Quit again to end this session.")
	rpc("receive_cancel",transfer_id,notice)
	reset()
	force_exit_until = OS.get_ticks_msec()/1000.0+10.0
	net.game.hud.add_chat_message(notice)

func fail_client():
	var generation = net.session_generation
	reset()
	get_tree().paused = false
	net._finish_host_loss(generation)

func transport_lost():
	if stage == "offering": cancel_offer("Host transfer cancelled: replacement disconnected.")
	elif stage != "draining": call_deferred("fail_client")

func _process(_delta):
	if not busy() or OS.get_ticks_msec()/1000.0 < deadline: return
	match stage:
		"offering": cancel_offer("Could not pass host; the match is still hosted here.")
		"draining":
			reset()
			get_tree().paused = false
			if exit_destination == "browser":
				net.leave_session()
				net.game.lobby_menu.open_menu()
			else: net.game.return_to_main_menu()
		"accepting": finish_accepting()
		_: fail_client()
