extends Node
# Games over the internet, for the desktops and the consoles alike. A small program on a server of our own (server/finder.py) lists
# them and introduces two machines to each other; after that they talk directly. The engine's own connection stays as it is: each
# side has a doorway in this file, a socket of its own to the outside that hands everything to and from the engine on this machine.
const PORT = 24570
const CONTROL = "MOHF"
const DATA = "MOHR"
const KNOCK = 0.2 # seconds between tries to reach the other side
const PATIENCE = 4.0 # then the server is asked to pass packets on
var net
var servers = [] # {place, ip, port, asked: the look-up of its name, again}; all are asked for games, and ours is listed at all
var clock = 0.0
var cookie = {} # one for each socket and server
# The list:
var lister
var list_in = 0.0
# As host:
var door
var key = ""
var tell_in = 0.0
var visitors = {} # visit -> {inner, to: [[ip, port]], at: [ip, port] or null, relay, knock, seen}
var known = {} # "ip:port" -> visit
var number = "" # the server knows us by it
# As guest:
var outer
var inner
var inner_port = 0
var engine_port = 0 # where the engine's own socket is
var goal = "" # the game
var host_server = null # the server it was found at
var visit = ""
var targets = []
var route = null # [ip, port]
var relayed = false
var knock_in = 0.0
var tried = 0.0
var lost = false
var only_relay = false # tests: as if the routers let nobody through

func _init():
	name = "Online"
	pause_mode = PAUSE_MODE_PROCESS
	process_priority = -500

# Which servers: one in each line of user://online.txt, read at every start, and those this build knows (config/online.json).
const NOTE = """# Servers for online games, one in each line: an address or a name, with :port if it is not 24570.
# They are asked in addition to those the game knows. To use only your own, add a line with the word: only
# To run one yourself, see docs/VPS_SERVER.md of the project.
"""
func _ready():
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--finder="):
			use(arg.substr(9))
			return
	# A test (it replaces the tree's script) stays off the public list.
	if get_tree().get_script() != null: return
	var lines = []
	var file = File.new()
	if file.file_exists("user://online.txt"):
		if file.open("user://online.txt", File.READ) == OK:
			lines = Array(file.get_as_text().split("\n"))
			file.close()
	elif file.open("user://online.txt", File.WRITE) == OK:
		file.store_string(NOTE)
		file.close()
	var known_ones = []
	if file.open("res://config/online.json", File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		file.close()
		if parsed.error == OK and parsed.result is Dictionary and parsed.result.get("servers") is Array: known_ones = parsed.result.servers
	use(PoolStringArray(chosen(lines, known_ones)).join(","))
	if not "--dedicated-server" in OS.get_cmdline_args() and not Engine.has_meta("newer_version"): check_version()

static func chosen(lines, known_ones):
	var own = []
	var only = false
	for line in lines:
		line = str(line).replace("\ufeff", "").split("#")[0].strip_edges()
		if line.to_lower() == "only": only = true
		elif line != "" and not " " in line and not line in own: own.append(line)
	if not only: for each in known_ones: if not str(each) in own: own.append(str(each))
	return own.slice(0, 7) if own.size() > 8 else own

func use(places):
	servers = []
	for each in str(places).split(",", false):
		var parts = each.strip_edges().split(":")
		servers.append({"place": parts[0], "ip": "", "port": int(parts[1]) if parts.size() == 2 and int(parts[1]) > 0 else PORT, "asked": -1, "again": 0.0, "listed": 0, "ping": null})

func configured(): return not servers.empty()

func _resolve():
	for server in servers:
		if server.ip != "": continue
		if server.asked < 0:
			if clock < server.again: continue
			if server.place.is_valid_ip_address(): server.ip = server.place
			else: server.asked = IP.resolve_hostname_queue_item(server.place, IP.TYPE_IPV4)
			continue
		var state = IP.get_resolve_item_status(server.asked)
		if state == IP.RESOLVER_STATUS_WAITING: continue
		if state == IP.RESOLVER_STATUS_DONE: server.ip = IP.get_resolve_item_address(server.asked)
		IP.erase_resolve_item(server.asked)
		server.asked = -1
		if server.ip == "": server.again = clock + 10.0 # no internet yet: look again later

func _jar(socket, server): return "%d %s:%d" % [socket.get_instance_id(), server.place, server.port]

func _tell(socket, server, what):
	if server.ip == "": return
	what["c"] = cookie.get(_jar(socket, server), "")
	socket.set_dest_address(server.ip, server.port)
	socket.put_packet((CONTROL + JSON.print(what)).to_utf8())

func _read(packet):
	if packet.size() < 6 or packet.size() > 1400 or packet.subarray(0, 3).get_string_from_ascii() != CONTROL: return null
	var parsed = JSON.parse(packet.subarray(4, packet.size() - 1).get_string_from_utf8())
	return parsed.result if parsed.error == OK and parsed.result is Dictionary else null

func _is_control(packet): return packet.size() > 4 and packet[0] == 77 and packet[1] == 79 and packet[2] == 72 and packet[3] == 70
func _is_data(packet): return packet.size() > 12 and packet[0] == 77 and packet[1] == 79 and packet[2] == 72 and packet[3] == 82
func _from_server(socket): # which of them sent the packet just read, or null
	for server in servers: if server.ip != "" and socket.get_packet_port() == server.port and socket.get_packet_ip() == server.ip: return server
	return null

static func _socket():
	var socket = PacketPeerUDP.new()
	for _i in range(20):
		var port = 40000 + randi() % 20000
		if socket.listen(port, "*", 262144) == OK: return [socket, port]
	return null

# Whether somebody already plays a newer version: asked of the list once at start, so that the menu can say so.
var asker
var ask_until = 0.0
var ask_in = 0.0
func check_version():
	if not configured(): return
	asker = PacketPeerUDP.new()
	if asker.listen(0) != OK: asker = null
	ask_until = clock + 8.0
	ask_in = 0.0

static func newer(version, than):
	var a = str(version).split(".")
	var b = str(than).split(".")
	if a.size() != 3 or b.size() != 3: return false
	for i in range(3):
		if not a[i].is_valid_integer() or int(a[i]) < 0: return false
	for i in range(3):
		if int(a[i]) != int(b[i]): return int(a[i]) > int(b[i])
	return false

func _note_version(version):
	if newer(version, ProjectSettings.get_setting("application/config/version")) and (not Engine.has_meta("newer_version") or newer(version, Engine.get_meta("newer_version"))):
		Engine.set_meta("newer_version", str(version))

func _check(delta):
	ask_in -= delta
	if ask_in <= 0.0:
		ask_in = 1.0
		for server in servers: _tell(asker, server, {"t": "list"})
	var left = 16
	while left > 0 and asker.get_available_packet_count() > 0:
		left -= 1
		var packet = asker.get_packet()
		var server = _from_server(asker)
		var said = _read(packet) if server != null else null
		if said == null: continue
		if said.get("t") == "cookie":
			cookie[_jar(asker, server)] = str(said.get("c", ""))
			_tell(asker, server, {"t": "list"})
		elif said.get("t") == "games" and said.get("list") is Array:
			for row in said.list:
				if row is Dictionary: _note_version(row.get("version", ""))
	if clock > ask_until:
		asker.close()
		asker = null

func _process(delta):
	clock += delta
	_resolve()
	if asker != null: _check(delta)
	if lister != null: _list(delta)
	if door != null: _host(delta)
	if outer != null: _guest(delta)

# --- the list ---

func browse(on):
	if not on:
		if lister != null:
			lister.close()
		lister = null
	elif configured() and lister == null:
		lister = PacketPeerUDP.new()
		if lister.listen(0) != OK: lister = null
		list_in = 0.0

func _ask_list(server):
	server.listed = OS.get_ticks_msec()
	_tell(lister, server, {"t": "list"})

func _list(delta):
	list_in -= delta
	if list_in <= 0.0:
		list_in = 2.0
		for server in servers: _ask_list(server)
	var left = 16
	while left > 0 and lister.get_available_packet_count() > 0:
		left -= 1
		var packet = lister.get_packet()
		var server = _from_server(lister)
		var said = _read(packet) if server != null else null
		if said == null: continue
		if said.get("t") == "cookie":
			cookie[_jar(lister, server)] = str(said.get("c", ""))
			_ask_list(server)
		elif said.get("t") == "games" and said.get("list") is Array:
			if server.listed > 0: # the first part of the answer
				server.ping = preload("res://scripts/server_ping.gd").smooth(server.ping, OS.get_ticks_msec() - server.listed)
				server.listed = 0
			for row in said.list:
				if not row is Dictionary or net.discovered_servers.size() >= 128: continue
				var id = str(row.get("id", ""))
				if id == "" or id == number: continue
				_note_version(row.get("version", ""))
				if str(row.get("version", "")) != str(ProjectSettings.get_setting("application/config/version")): continue # it could not be joined
				var direct = row.has("ip")
				row["ip"] = "net:%d:%s" % [servers.find(server), id] if not direct else (server.ip if str(row.ip) == "" else str(row.ip))
				row["online"] = true
				# A dedicated game runs where its list comes from. How far away a player's own game is shows only once connected.
				row.erase("ping")
				if direct and str(row.ip) == server.ip and server.ping != null: row["ping"] = server.ping
				row["last_seen"] = OS.get_ticks_msec() / 1000.0 + 4.0 # it is asked for less often than the LAN calls
				net.discovered_servers["net:" + id] = row
				net.emit_signal("discovered_servers_updated")

# --- as host ---

# `server`: a dedicated game, whose own port everybody can reach.
var is_server = false
func open(server = false):
	close_host()
	if not configured(): return
	is_server = server
	var made = _socket()
	if made == null: return
	door = made[0]
	door.set_meta("port", made[1])
	key = preload("res://scripts/random_bytes.gd").make(16).hex_encode()
	number = ""
	tell_in = 0.0

func close_host():
	if door == null: return
	for server in servers: _tell(door, server, {"t": "gone", "key": key})
	for each in visitors.values(): each.inner.close()
	visitors.clear()
	known.clear()
	door.close()
	door = null
	number = ""

func _home():
	var found = []
	for ip in IP.get_local_addresses():
		var parts = str(ip).split(".")
		if parts.size() == 4 and (parts[0] == "10" or parts[0] == "192" and parts[1] == "168" or parts[0] == "172" and int(parts[1]) in range(16, 32)) and found.size() < 4: found.append(str(ip))
	return found

func _announce(to = null):
	var info = net.game_info()
	for server in ([to] if to != null else servers): _tell(door, server, {"t": "host", "key": key, "info": info, "server": is_server, "lan": [] if is_server else _home(), "lan_port": door.get_meta("port")})

func _host(delta):
	tell_in -= delta
	if tell_in <= 0.0:
		tell_in = 5.0
		_announce()
	var left = 256
	while left > 0 and door.get_available_packet_count() > 0:
		left -= 1
		var packet = door.get_packet()
		var from = [door.get_packet_ip(), door.get_packet_port()]
		if _is_control(packet):
			var said = _read(packet)
			if said != null: _host_said(said, from, _from_server(door))
		elif _is_data(packet) and _from_server(door) != null:
			var each = visitors.get(packet.subarray(4, 11).hex_encode())
			if each != null and each.relay and each.server == _from_server(door): _let_in(each, packet.subarray(12, packet.size() - 1))
		else:
			var each = visitors.get(known.get("%s:%d" % from))
			if each != null and packet.size() > 0:
				each.at = from
				_let_in(each, packet)
	for id in visitors.keys():
		var each = visitors[id]
		while each.inner.get_available_packet_count() > 0:
			var packet = each.inner.get_packet()
			if packet.size() == 0: break
			_send(door, packet, each.at, each.relay, id, each.server)
		if each.at == null and not each.relay:
			each.knock -= delta
			if each.knock <= 0.0:
				each.knock = KNOCK
				for to in each.to: _knock(door, to, id)
		if clock - each.seen > 40.0:
			each.inner.close()
			visitors.erase(id)
			for from in known.keys(): if known[from] == id: known.erase(from)

func _let_in(each, packet):
	each.seen = clock
	each.inner.put_packet(packet)

func _host_said(said, from, by_server):
	var id = str(said.get("n", ""))
	match str(said.get("t")):
		"cookie":
			if by_server != null and cookie.get(_jar(door, by_server)) != str(said.get("c")):
				cookie[_jar(door, by_server)] = str(said.get("c"))
				_announce(by_server)
		"ok": if by_server != null: number = str(said.get("id", ""))
		"visitor":
			if by_server == null or visitors.has(id) or visitors.size() >= 32 or not said.get("to") is Array or id.length() != 16: return
			var own = PacketPeerUDP.new()
			own.set_dest_address("127.0.0.1", net.host_port)
			visitors[id] = {"server": by_server, "inner": own, "to": said.to, "at": null, "relay": false, "knock": 0.0, "seen": clock}
		"relay": if by_server != null and visitors.has(id) and visitors[id].server == by_server: visitors[id].relay = true
		"knock": # only who was introduced knows the number of the visit
			if not visitors.has(id): return
			known["%s:%d" % from] = id
			_knock(door, from, id)

func _knock(socket, to, id):
	if only_relay or not to is Array or to.size() != 2 or not str(to[0]).is_valid_ip_address(): return
	socket.set_dest_address(str(to[0]), int(to[1]))
	socket.put_packet((CONTROL + JSON.print({"t": "knock", "n": id})).to_utf8())

func _bytes(id):
	var bytes = PoolByteArray()
	for i in range(0, id.length(), 2): bytes.append(("0x" + id.substr(i, 2)).hex_to_int())
	return bytes

func _send(socket, packet, to, relay, id, server):
	if to != null:
		socket.set_dest_address(to[0], int(to[1]))
		socket.put_packet(packet)
	elif relay:
		var whole = DATA.to_ascii()
		whole.append_array(_bytes(id))
		whole.append_array(packet)
		socket.set_dest_address(server.ip, server.port)
		socket.put_packet(whole)

# --- as guest ---

# The port on this machine where the engine finds the game; 0 if that is impossible.
func enter(id):
	leave_visit()
	var parts = str(id).split(":")
	if parts.size() != 2 or int(parts[0]) < 0 or int(parts[0]) >= servers.size(): return 0
	host_server = servers[int(parts[0])]
	var out = _socket()
	var into = _socket()
	if out == null or into == null: return 0
	outer = out[0]
	inner = into[0]
	inner_port = into[1]
	engine_port = 0
	goal = parts[1]
	visit = ""
	targets = []
	route = null
	relayed = false
	lost = false
	knock_in = 0.0
	tried = 0.0
	return inner_port

func leave_visit():
	if outer == null: return
	outer.close()
	inner.close()
	outer = null
	inner = null

func way(): return "direct" if route != null else ("relay" if relayed else "")

func _guest(delta):
	tried += delta
	if route == null:
		knock_in -= delta
		if knock_in <= 0.0:
			knock_in = KNOCK if visit != "" else 0.5
			if visit == "": _tell(outer, host_server, {"t": "join", "id": goal})
			else:
				for to in targets: _knock(outer, to, visit)
				if tried > PATIENCE and not relayed: _tell(outer, host_server, {"t": "relay", "n": visit})
	var left = 256
	while left > 0 and outer.get_available_packet_count() > 0:
		left -= 1
		var packet = outer.get_packet()
		var from = [outer.get_packet_ip(), outer.get_packet_port()]
		if _is_control(packet):
			var said = _read(packet)
			if said == null: continue
			if _from_server(outer) == host_server:
				match str(said.get("t")):
					"cookie":
						cookie[_jar(outer, host_server)] = str(said.get("c"))
						if visit == "": _tell(outer, host_server, {"t": "join", "id": goal})
					"meet":
						if visit == "" and said.get("to") is Array:
							visit = str(said.get("n"))
							targets = said.to
							tried = 0.0
							knock_in = 0.0
					"relay": relayed = str(said.get("n")) == visit
					"no": lost = true
			elif str(said.get("t")) == "knock" and str(said.get("n")) == visit and route == null and not relayed: route = from
		elif _is_data(packet) and _from_server(outer) == host_server:
			if relayed and engine_port > 0: _inwards(packet.subarray(12, packet.size() - 1))
		elif route != null and packet.size() > 0 and from == route: _inwards(packet)
	while inner.get_available_packet_count() > 0:
		var packet = inner.get_packet()
		if packet.size() == 0: break
		engine_port = inner.get_packet_port()
		_send(outer, packet, route, relayed, visit, host_server)

func _inwards(packet):
	if engine_port == 0: return
	inner.set_dest_address("127.0.0.1", engine_port)
	inner.put_packet(packet)

func _exit_tree():
	browse(false)
	close_host()
	leave_visit()
