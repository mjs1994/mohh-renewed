extends Reference
# The master server's text protocol: a 12-byte header (command, status, total length) and KEY=VALUE lines.
const Crypt = preload("res://scripts/ea_nation/crypt.gd")
const Ssl = preload("res://scripts/ea_nation/ssl.gd")
const TICKET_SIZE = 84 # two 16-byte keys, then 52 bytes that only the server can read
const JOIN_INFO = "AAAAAAAAAAAAAAAAWkMAAAUAAAABAAAA"
const STEP_SECONDS = 12.0
const MAX_MESSAGE = 262144
const ERRORS = {
	"authpass": "Wrong password.", "authimst": "Unknown account name.", "authmisg": "Account name or password missing.", "authblak": "This account or address is banned.",
	"gjoiugam": "That game has ended. Refresh the list.", "gjoipass": "Wrong game password.", "gjoifull": "That game is full.", "gjoiblak": "You are banned from that game."}

signal signed_in(persona)
signal games_received(games)
signal joined(session)
signal failed(reason, fatal)

enum { OFF, RESOLVING, CONNECTING, SECURING, DIRECTORY, KEY, AUTH, PERSONA, READY }
var state = OFF
var persona = ""
var games = []
var ping = null # milliseconds the server takes to answer
var asked_at = 0
var lookup
var device = "$020000000001" # replaced by a number made up once per installation
var stream
var ssl = null # only for the first question, asked on the encrypted port one above the plain one, as the PSP does. Signing in then happens on a second, plain connection
var address = ""
var plain_link = false
var ticket = PoolByteArray() # handed out with the first answer by servers that encrypt the sign-in connection
var send_cipher = null
var receive_cipher = null
var deciphered = 0 # how much of `pending` has been unlocked
var directed = false # the server answered the first question
var pending = PoolByteArray()
var account = ""
var password = ""
var server_port = 0
var resolver = IP.RESOLVER_INVALID_ID
var waited = 0.0
var waiting = "" # the reply that must arrive before `waited` runs out
var expected_games = 0
var incoming = []

func _init(shared_table): lookup = shared_table

func connect_to(host, port, name, secret):
	close()
	account = name
	password = secret
	server_port = int(port)
	waited = 0.0
	if host.is_valid_ip_address(): _open(host)
	else:
		state = RESOLVING
		resolver = IP.resolve_hostname_queue_item(host, IP.TYPE_IPV4)
		if resolver == IP.RESOLVER_INVALID_ID: _fail("Server address could not be looked up.")

func _open(found, secure = true):
	address = found
	stream = StreamPeerTCP.new()
	stream.set_big_endian(true)
	state = CONNECTING
	plain_link = not secure
	send_cipher = null
	receive_cipher = null
	deciphered = 0
	waited = 0.0
	if stream.connect_to_host(address, server_port + (1 if secure else 0)) != OK: _fail("Could not reach the server.")

func close():
	if stream != null: stream.disconnect_from_host()
	if resolver != IP.RESOLVER_INVALID_ID: IP.erase_resolve_item(resolver)
	resolver = IP.RESOLVER_INVALID_ID
	stream = null
	ssl = null
	send_cipher = null
	receive_cipher = null
	ticket = PoolByteArray()
	directed = false
	state = OFF
	waiting = ""
	password = ""
	pending = PoolByteArray()
	games = []
	incoming = []

func _fail(reason, fatal = true):
	if fatal: close()
	waiting = ""
	emit_signal("failed", reason, fatal)

func _greet():
	state = KEY
	if ticket.size() == TICKET_SIZE:
		send_raw("?tic", ticket.subarray(32, TICKET_SIZE - 1))
		send_cipher = Ssl.Rc4.new(ticket.subarray(0, 15))
		receive_cipher = Ssl.Rc4.new(ticket.subarray(16, 31))
		ticket = PoolByteArray()
	send("addr", "ADDR=%s\nPORT=%d\n" % [local_address(stream.get_connected_host()), 1024])
	_expect("skey", "SKEY=$5075626c6963204b6579\n")

func send(command, body = ""):
	if stream == null or stream.get_status() != StreamPeerTCP.STATUS_CONNECTED: return
	var raw = body.to_utf8()
	if raw.size(): raw.append(0)
	send_raw(command, raw)

# On an encrypted connection every message ends with the first 8 bytes of its MD5, and all of it is enciphered.
func send_raw(command, raw):
	var size = 12 + raw.size() + (8 if send_cipher != null else 0)
	var out = command.to_ascii()
	for shift in [32, 32, 32, 32, 24, 16, 8, 0]: out.append(0 if shift == 32 else size >> shift & 255)
	out.append_array(raw)
	if send_cipher != null: out = send_cipher.apply(out + Ssl._md5(out).subarray(0, 7))
	if ssl != null: ssl.write(out)
	else: stream.put_data(out)

func _expect(command, body, reply = ""):
	waiting = command if reply == "" else reply
	waited = 0.0
	send(command, body)

func refresh():
	if state != READY: return
	incoming = []
	expected_games = -1
	asked_at = OS.get_ticks_msec()
	_expect("gsea", "AVAILABLE=-1\nMODE=-1\nMAP=-1\nFF=-1\nAIM=-1\nCOUNT=100\n")

func join(identity, game_password = ""):
	if state != READY: return
	_expect("gjoi", "IDENT=%s\nUSERPARAMS=%s\n%sFORCE=1\n" % [identity, JOIN_INFO, "" if game_password == "" else "PASS=%s\n" % escape(game_password)])

func leave_game():
	if state != READY: return
	send("glea", "FORCE=1\n")
	_activity(0)

func _activity(playing):
	send("sele", "INGAME=%d\nMESGS=1\nMESGTYPES=GPY\nUSERS=0\nGAMES=%d\nMYGAME=0\nROOMS=0\nASYNC=0\nUSERSETS=0\nSTATS=0\n" % [playing, 1 - playing])

func poll(delta):
	if state == OFF: return
	if state < READY or waiting != "":
		waited += delta
		if waited > STEP_SECONDS:
			if state == CONNECTING and not plain_link: _open(address, false)
			elif state == KEY and directed: _fail("The server stopped answering during sign-in.")
			else: _fail("The server did not answer.", state != READY)
			return
	if state == RESOLVING:
		var status = IP.get_resolve_item_status(resolver)
		if status == IP.RESOLVER_STATUS_WAITING: return
		var found = IP.get_resolve_item_address(resolver) if status == IP.RESOLVER_STATUS_DONE else ""
		IP.erase_resolve_item(resolver)
		resolver = IP.RESOLVER_INVALID_ID
		if found == "": _fail("Server address could not be found.")
		else: _open(found)
		return
	var status = stream.get_status()
	if status == StreamPeerTCP.STATUS_ERROR or status == StreamPeerTCP.STATUS_NONE:
		if state == CONNECTING and not plain_link:
			_open(address, false)
			return
		_fail("Could not reach the server." if state == CONNECTING else "The server closed the connection.")
		return
	if status != StreamPeerTCP.STATUS_CONNECTED: return
	if state == CONNECTING:
		stream.set_no_delay(true)
		waited = 0.0
		if plain_link: _greet()
		else:
			ssl = Ssl.new(stream)
			state = SECURING
	if ssl != null:
		pending.append_array(ssl.read())
		if ssl.state == Ssl.FAILED:
			_fail("The secure connection to the server failed.")
			return
	else:
		pending.append_array(Ssl.arrived(stream))
	if state == SECURING and ssl.state == Ssl.OPEN:
		state = DIRECTORY
		send("@tic", "RC4+MD5-V2")
		_expect("@dir", "VERS=PSP/MOH07\nSKU=MOHA\nSLUS=ULUS10141\nSDKVERS=4.7.0.0\nBUILDDATE=\"Jul 25 2006\"\n")
	if receive_cipher != null and pending.size() > deciphered:
		var fresh = receive_cipher.apply(pending.subarray(deciphered, pending.size() - 1))
		pending = fresh if deciphered == 0 else pending.subarray(0, deciphered - 1) + fresh
		deciphered = pending.size()
	while pending.size() >= 12 and state != OFF:
		var length = pending[8] << 24 | pending[9] << 16 | pending[10] << 8 | pending[11]
		if length < 12 or length > MAX_MESSAGE:
			_fail("The server sent something unexpected.")
			return
		if pending.size() < length: return
		var command = pending.subarray(0, 3).get_string_from_ascii()
		var error = ""
		if pending[4] != 0: error = pending.subarray(4, 7).get_string_from_ascii()
		var finish = length
		if receive_cipher != null:
			finish -= 8
			if finish < 12 or pending.subarray(finish, length - 1) != Ssl._md5(pending.subarray(0, finish - 1)).subarray(0, 7):
				_fail("The server sent something unexpected.")
				return
		if command == "@tic" and state == DIRECTORY and finish == 12 + TICKET_SIZE: ticket = pending.subarray(12, finish - 1)
		var body = pending.subarray(12, finish - 1).get_string_from_utf8() if finish > 12 and command != "@tic" else ""
		pending = pending.subarray(length, pending.size() - 1) if pending.size() > length else PoolByteArray()
		deciphered = pending.size()
		_received(command, error, fields(body))

func _received(command, error, values):
	if command == "~png":
		send("~png", "TIME=2\n")
		return
	var answered = command == waiting
	if answered: waiting = ""
	if error != "":
		if answered: _fail(ERRORS.get(command + error, "The server refused (%s)." % (command + error)), state != READY)
		return
	if command == "@dir" and state == DIRECTORY:
		var closed = str(values.get("DOWN", "")).trim_prefix("\"").trim_suffix("\"")
		if closed != "" and closed != "0":
			_fail("Server: " + closed.left(160))
			return
		if int(values.get("PORT", 0)) > 0: server_port = int(values.PORT)
		var next = str(values.get("ADDR", ""))
		directed = true
		stream.disconnect_from_host()
		ssl = null
		pending = PoolByteArray()
		_open(next if next.is_valid_ip_address() else address, false)
	elif command == "skey" and state == KEY:
		var key = PoolByteArray()
		var text = str(values.get("SKEY", "")).trim_prefix("$")
		for i in range(0, text.length() - 1, 2): key.append(("0x" + text.substr(i, 2)).hex_to_int())
		if key.size() == 0:
			_fail("The server sent something unexpected.")
			return
		state = AUTH
		send("news", "NAME=client.cfg\n")
		var sealed = escape(Crypt.new(key, lookup).encrypt(password))
		password = ""
		_expect("auth", "VERS=PSP/MOH07\nSKU=MOHA\nSLUS=ULUS10141\nSDKVERS=4.7.0.0\nBUILDDATE=\"Jul 25 2006\"\nLANG=en\nMAC=%s\nNAME=%s\nENTL=1\nPASS=~%s\n" % [device, account, sealed])
	elif command == "auth" and state == AUTH:
		var names = str(values.get("PERSONAS", "")).split(",", false)
		if names.empty():
			_fail("This account has no online name yet. Create one in the original game first.")
			return
		persona = names[0].strip_edges().trim_prefix("\"").trim_suffix("\"")
		state = PERSONA
		_expect("pers", "PERS=%s\nMAC=%s\n" % ["\"%s\"" % persona if " " in persona else persona, device])
	elif command == "pers" and state == PERSONA:
		state = READY
		emit_signal("signed_in", persona)
		if state == READY: refresh()
	elif command == "gsea":
		if asked_at > 0: ping = OS.get_ticks_msec() - asked_at
		asked_at = 0
		expected_games = int(values.get("COUNT", 0))
		if expected_games <= 0:
			games = []
			emit_signal("games_received", games)
		else: waiting = "+gam"
	elif command == "+gam" and expected_games > 0:
		incoming.append(game_entry(values))
		waiting = "+gam" if incoming.size() < expected_games else ""
		if waiting == "":
			games = incoming
			expected_games = 0
			emit_signal("games_received", games)
	elif command == "gjoi": waiting = "+ses"
	elif command == "+ses" and answered:
		_activity(1)
		emit_signal("joined", values)

static func game_entry(values):
	var details = str(values.get("PARAMS", "")).split(",")
	var number = func_hex(details, 1)
	return {"identity": str(values.get("IDENT", "")), "name": str(values.get("NAME", "")), "map": number, "players": max(0, int(values.get("COUNT", 1)) - 1), "maximum": max(0, int(values.get("MAXSIZE", 1)) - 1),
		"locked": (int(values.get("SYSFLAGS", 0)) >> 16 & 1) == 1, "friendly_fire": func_hex(details, 2), "port": func_hex(details, 9)}

static func func_hex(details, index):
	return ("0x" + details[index]).hex_to_int() if index < details.size() and details[index].is_valid_hex_number() else 0

static func fields(text):
	var out = {}
	for line in text.replace("\r", "\n").split("\n", false):
		var split = line.find("=")
		if split > 0: out[line.substr(0, split)] = line.substr(split + 1).trim_prefix("\"").trim_suffix("\"")
	return out

static func escape(text):
	var out = ""
	for value in text.to_ascii():
		if value < 33 or value > 126 or value in [34, 37, 61]: out += "%%%02x" % value
		else: out += char(value)
	return out

# The address other machines on the player's own network would use.
static func local_address(server):
	if server.begins_with("127."): return "127.0.0.1"
	var best = "127.0.0.1"
	for address in IP.get_local_addresses():
		if not address.is_valid_ip_address() or ":" in address or address.begins_with("127.") or address.begins_with("169.254."): continue
		if best == "127.0.0.1" or address.begins_with("192.168.") and not best.begins_with("192.168."): best = address
	return best
