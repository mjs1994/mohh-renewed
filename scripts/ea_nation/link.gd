extends Reference
# UDP connection to the original match server: connect/keep-alive packets, receipts, repeats of lost messages and the join sequence.
const Codec = preload("res://scripts/ea_nation/codec.gd")
const Crypt = preload("res://scripts/ea_nation/crypt.gd")
const INIT = 1
const CONFIRM = 2
const CLOSE = 3
const REPEAT = 4
const USER = 5
const SYNC = 0x40
const FIRST_UNRELIABLE = 0x80
const FIRST_RELIABLE = 0x100
const SEND_MSEC = 125
const BUSY_SEND_MSEC = 60 # used while more shots are waiting than one update can carry
const CONNECT_MSEC = 15000
const SILENCE_MSEC = 30000

signal received(owner, number, fields)
signal updated() # one whole game packet has been handled
signal closed(reason)

var socket = PacketPeerUDP.new()
var lookup
var token = 0
var bounds = [-1.0, 1.0, -1.0, 1.0, -1.0, 1.0]
var slot = -1
var connected = false
var finished = false
var began = 0
var last_init = -10000
var last_heard = 0
var last_sent = 0
var last_sync = -10000
var last_clock = -10000
var unreliable_out = FIRST_UNRELIABLE
var reliable_in = FIRST_RELIABLE
var peer_clock = 0
var peer_clock_at = 0
var sequence = 1
var heard = 0       # newest game packet received
var heard_mask = [] # receipts for the 128 packets before it, newest first, 16 per number
var queue = []      # [number, owner, message, writer] kept until the server confirms them
var queue_next = 0
var expected = 0    # next message of the server's ordered stream
var in_flight = {}  # game packet -> last queued message it carried
var clock_offset = 0.0
var counts = {"sent": 0, "received": 0, "bad": 0, "unreadable": 0}

func _init(shared_table): lookup = shared_table

func open(address, port, session_token):
	token = int(session_token)
	heard_mask = _full_mask()
	began = OS.get_ticks_msec()
	last_heard = began
	if socket.listen(0) != OK or socket.set_dest_address(address, port) != OK:
		_finish("Could not open a connection to the game.")
		return false
	return true

func close():
	if finished: return
	finished = true
	if socket.is_listening():
		for _i in range(2): _raw(CLOSE, token)
		socket.close()

func _finish(reason):
	if finished: return
	finished = true
	socket.close()
	emit_signal("closed", reason)

static func _full_mask(): return [0xffff,0xffff,0xffff,0xffff,0xffff,0xffff,0xffff,0xffff]

func now(): return OS.get_ticks_msec() - began + 1000
func game_time(): return (OS.get_ticks_msec() - began) / 1000.0 + clock_offset

func _header(first, second):
	var out = PoolByteArray()
	for value in [first, second]:
		for shift in [24, 16, 8, 0]: out.append(value >> shift & 255)
	return out

func _raw(first, second): socket.put_packet(_header(first, second))

# Queue a message that must arrive, in order.
func reliable(owner, number, writer):
	queue.append([queue_next, owner, number, writer])
	queue_next += 1

func phase(number): reliable(Codec.SHARED, 11, Codec.writer().flag(false).bits(number, 4))

func ready_to_send(busy = false):
	return connected and not finished and heard > 0 and OS.get_ticks_msec() - last_sent >= (BUSY_SEND_MSEC if busy else SEND_MSEC)

func poll():
	if finished: return
	var time = OS.get_ticks_msec()
	if not connected:
		if time - began > CONNECT_MSEC:
			_finish("The game server did not answer.")
			return
		if time - last_init >= 1000:
			last_init = time
			_raw(INIT, token)
	elif time - last_heard > SILENCE_MSEC:
		_finish("Connection to the game was lost.")
		return
	var budget = 64
	while budget > 0 and not finished and socket.get_available_packet_count() > 0:
		budget -= 1
		var packet = socket.get_packet()
		if packet.size() >= 8: _packet(packet)

func _u32(bytes, at): return bytes[at] << 24 | bytes[at + 1] << 16 | bytes[at + 2] << 8 | bytes[at + 3]

func _packet(packet):
	var number = _u32(packet, 0)
	var second = _u32(packet, 4)
	if number == INIT or number == CONFIRM or number == CLOSE:
		if second != token: return
		last_heard = OS.get_ticks_msec()
		if number == INIT: _raw(CONFIRM, token)
		if number == CLOSE: _finish("The server closed the game.")
		else: connected = true
		return
	if number < FIRST_UNRELIABLE or not connected: return
	last_heard = OS.get_ticks_msec()
	if number >= FIRST_RELIABLE:
		var repeats = number >> 28 & 15
		number &= 0xfffffff
		if number - repeats > reliable_in:
			_raw(REPEAT, reliable_in)
			return
		if number < reliable_in: return
		reliable_in = number + 1
	var end = packet.size() - 1
	if end < 8: return
	var kind = packet[end]
	if kind & SYNC and end - 12 >= 8:
		end -= 12
		peer_clock = _u32(packet, end + 4)
		peer_clock_at = now()
	if kind & 0x3f != USER or end - 8 <= 8: return
	var check = packet[12] | packet[13] << 8 | packet[14] << 16 | packet[15] << 24
	var body = packet.subarray(16, end - 1)
	if Crypt.crc32(body, lookup) != check:
		counts.bad += 1
		return
	counts.received += 1
	_game_packet(Codec.decode(body, bounds, slot))

func _game_packet(packet):
	if packet.seq <= heard: return
	_note_receipt(packet.seq - heard)
	heard = packet.seq
	_confirm(packet)
	if not packet.complete: counts.unreadable += 1
	for message in packet.messages:
		if finished: return
		if message[1] == 1: _ordered(message[2])
		else: emit_signal("received", message[0], message[1], message[2])
	if not finished: emit_signal("updated")

func _ordered(batch):
	if not (expected == batch.first or batch.first < expected and expected <= batch.last): return
	for entry in batch.entries:
		if entry[0] < expected: continue
		expected = entry[0] + 1
		emit_signal("received", entry[1], entry[2], entry[3])
		if finished: return
	expected = int(max(expected, batch.last + 1))

func _note_receipt(advance):
	if heard == 0: return # everything before the first packet counts as received
	if advance == 1 and heard_mask == _full_mask(): return
	# heard_mask bit 0 is the packet just before `heard`; shift it by the number of new packets.
	var wide = []
	for i in range(128): wide.append(heard_mask[i / 16] >> (i % 16) & 1)
	for i in range(int(min(advance, 129)) - 1, -1, -1): wide.push_front(1 if i == advance - 1 else 0)
	for word in range(8):
		var value = 0
		for bit in range(16): value |= wide[word * 16 + bit] << bit
		heard_mask[word] = value

func _confirm(packet):
	for carrier in in_flight.keys():
		var behind = packet.ack - carrier - 1
		var arrived = carrier == packet.ack or (behind >= 0 and behind < 128 and packet.history[behind / 16] >> (behind % 16) & 1)
		if arrived:
			var top = in_flight[carrier]
			while not queue.empty() and queue[0][0] <= top: queue.pop_front()
		if arrived or behind >= 128: in_flight.erase(carrier)

# One update to the server: waiting ordered messages, the clock and `messages` ([owner, number, writer]).
func send(messages):
	var out = []
	if not queue.empty():
		var newest_sent = -1
		for carrier in in_flight:
			if carrier >= sequence - 6: newest_sent = int(max(newest_sent, in_flight[carrier]))
		if newest_sent < queue[-1][0]:
			var batch = queue.slice(0, int(min(20, queue.size())) - 1)
			var w = Codec.writer().bits(batch[0][0], 18).bits(batch[0][0], 18).bits(batch[-1][0], 18).bits(batch.size(), 7)
			for entry in batch: w.bits(entry[0], 18).id([entry[1], entry[2]]).append(entry[3])
			out.append([Codec.SHARED, 1, w])
			in_flight[sequence] = batch[-1][0]
	var time = OS.get_ticks_msec()
	if time - last_clock >= 1000:
		var w = Codec.writer()
		w.flag(last_clock < 0)
		if last_clock < 0: w.real(-15.0)
		last_clock = time
		out.append([Codec.SHARED, 13, w.flag(true).real(game_time()).real(game_time()).flag(false)])
	out += messages
	var body = Codec.encode(sequence, heard, heard_mask, out)
	sequence += 1
	var check = Crypt.crc32(body, lookup)
	var packet = _header(unreliable_out, reliable_in - 1)
	unreliable_out = FIRST_UNRELIABLE if unreliable_out == 0xff else unreliable_out + 1
	packet.append_array(PoolByteArray([0, 0, 0, 0, check & 255, check >> 8 & 255, check >> 16 & 255, check >> 24 & 255]))
	packet.append_array(body)
	var kind = USER
	if time - last_sync >= 250:
		last_sync = time
		kind |= SYNC
		packet.append_array(_header((peer_clock + now() - peer_clock_at) & 0xFFFFFFFF if peer_clock else 0, now()))
		packet.append_array(PoolByteArray([0, 0, 0, 0]))
	packet.append(kind)
	socket.put_packet(packet)
	last_sent = time
	counts.sent += 1
