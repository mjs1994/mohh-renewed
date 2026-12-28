extends Reference
# The ping in the list of games on the own network. A host answers on a port of its own, which its call on the LAN names ("echo"):
# whatever short packet comes in goes back to where it came from. Games on the internet are measured by online.gd.
const EVERY = 2.0
const MARK = "MOHP"
var answers = null # as host
var asks = null    # as the one who looks
var sent = {}      # "ip:port" -> [number, when]
var found = {}     # "ip:port" -> milliseconds
var number = 0
var ask_in = 0.0

# --- as host ---
func port():
	if answers == null:
		answers = PacketPeerUDP.new()
		for _i in range(20):
			var at = 40000 + randi() % 20000
			if answers.listen(at) == OK:
				answers.set_meta("port", at)
				break
	return answers.get_meta("port") if answers.has_meta("port") else 0

func answer():
	if answers == null or not answers.is_listening(): return
	var left = 32
	while left > 0 and answers.get_available_packet_count() > 0:
		left -= 1
		var packet = answers.get_packet()
		if packet.size() != 8 or packet.subarray(0, 3).get_string_from_ascii() != MARK: continue
		answers.set_dest_address(answers.get_packet_ip(), answers.get_packet_port())
		answers.put_packet(packet)

func close():
	for socket in [answers, asks]: if socket != null: socket.close()
	answers = null
	asks = null
	sent.clear()
	found.clear()
	ask_in = 0.0

# --- as the one who looks; true when a number changed ---
func look(rows, delta):
	if asks == null:
		asks = PacketPeerUDP.new()
		asks.listen(0)
	var changed = false
	while asks.get_available_packet_count() > 0:
		var packet = asks.get_packet()
		var from = "%s:%d" % [asks.get_packet_ip(), asks.get_packet_port()]
		if packet.size() != 8 or not sent.has(from) or packet.subarray(4, 7) != _digits(sent[from][0]): continue
		found[from] = smooth(found.get(from), OS.get_ticks_msec() - sent[from][1])
		sent.erase(from)
		changed = true
	ask_in -= delta
	if ask_in <= 0.0:
		ask_in = EVERY
		for row in rows:
			var to = int(row.get("echo", 0))
			var ip = str(row.get("ip", ""))
			if row.get("online", false) or to < 1024 or to > 65535 or not ip.is_valid_ip_address(): continue
			number = (number + 1) & 0x7fffffff
			sent["%s:%d" % [ip, to]] = [number, OS.get_ticks_msec()]
			asks.set_dest_address(ip, to)
			asks.put_packet(MARK.to_ascii() + _digits(number))
	for row in rows:
		var key = "%s:%d" % [row.get("ip", ""), int(row.get("echo", 0))]
		if not row.get("online", false) and found.has(key): row["ping"] = found[key]
	return changed

static func _digits(value): return PoolByteArray([value >> 24 & 255, value >> 16 & 255, value >> 8 & 255, value & 255])

# One late answer should not make the number jump, and a better one counts at once.
static func smooth(before, now): return int(now) if before == null or now < before else int(round(lerp(before, now, 0.3)))

static func text(value): return str(int(value)) if value != null else "--"
