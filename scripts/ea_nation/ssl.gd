extends Reference
# The PSP's own SSL: version 3.0 with RC4 and SHA-1. The servers only accept players who connect this way, and Godot's library no longer offers it.
# Good enough to be let in and to keep a password out of plain sight, not modern security: the server's identity cannot be checked.
const PAD = 40
enum { HELLO, FINISHING, OPEN, FAILED }
var state = HELLO
var stream # connected StreamPeerTCP
var pending = PoolByteArray() # raw bytes from the server
var handshake = PoolByteArray() # handshake bytes not yet handled
var transcript = PoolByteArray()
var plain = PoolByteArray() # what the server said, unlocked
var client_random
var server_random
var modulus = []
var exponent = 0
var master
var send_mac
var receive_mac
var send_cipher = null
var receive_cipher = null
var next_cipher
var sent = 0
var received = 0

class Rc4:
	var box = []
	var i = 0
	var j = 0
	func _init(key):
		for n in range(256): box.append(n)
		var k = 0
		for n in range(256):
			k = (k + box[n] + key[n % key.size()]) & 255
			var t = box[n]
			box[n] = box[k]
			box[k] = t
	func apply(bytes):
		for n in range(bytes.size()):
			i = (i + 1) & 255
			var a = box[i]
			j = (j + a) & 255
			var b = box[j]
			box[i] = b
			box[j] = a
			bytes[n] = bytes[n] ^ box[(a + b) & 255]
		return bytes

func _init(connected_stream):
	stream = connected_stream
	client_random = _random(32)
	var hello = PoolByteArray([3, 0]) + client_random
	hello.append_array(PoolByteArray([0, 0, 2, 0, 5, 1, 0]))
	_handshake(1, hello)

func write(bytes): _record(23, bytes)

# What has come in, without waiting for more. Never ask get_available_bytes() first: the Vita's engine always says none there.
static func arrived(from):
	var out = PoolByteArray()
	while out.size() < 65536:
		var got = from.get_partial_data(4096)
		out.append_array(got[1])
		if got[0] != OK or got[1].size() < 4096: break
	return out

# Returns whatever has arrived; `state` becomes FAILED when the other side does something unexpected.
func read():
	pending.append_array(arrived(stream))
	while state != FAILED and pending.size() >= 5:
		var length = pending[3] << 8 | pending[4]
		if length > 18432 or pending[1] != 3: state = FAILED
		if state == FAILED or pending.size() < 5 + length: break
		var kind = pending[0]
		var body = pending.subarray(5, 4 + length) if length else PoolByteArray()
		pending = pending.subarray(5 + length, pending.size() - 1) if pending.size() > 5 + length else PoolByteArray()
		_received(kind, body)
	var out = plain
	plain = PoolByteArray()
	return out

func _received(kind, body):
	if receive_cipher != null:
		body = receive_cipher.apply(body)
		if body.size() < 20:
			state = FAILED
			return
		var mac = body.subarray(body.size() - 20, body.size() - 1)
		body = body.subarray(0, body.size() - 21) if body.size() > 20 else PoolByteArray()
		if mac != _mac(receive_mac, received, kind, body):
			state = FAILED
			return
		received += 1
	if kind == 20 and state == FINISHING: receive_cipher = next_cipher
	elif kind == 22 and state != OPEN:
		handshake.append_array(body)
		while handshake.size() >= 4 and state != FAILED:
			var length = handshake[1] << 16 | handshake[2] << 8 | handshake[3]
			if handshake.size() < 4 + length: return
			var message = handshake.subarray(0, 3 + length)
			handshake = handshake.subarray(4 + length, handshake.size() - 1) if handshake.size() > 4 + length else PoolByteArray()
			_answer(message)
	elif kind == 23 and state == OPEN: plain.append_array(body)
	elif kind == 21 and body.size() == 2 and body[0] == 1 and body[1] != 0: pass # a warning
	else: state = FAILED

func _answer(message):
	var kind = message[0]
	if kind == 20 and receive_cipher != null:
		state = OPEN if message.subarray(4, message.size() - 1) == _finished("SRVR") else FAILED
		return
	transcript.append_array(message)
	if kind == 2 and message.size() >= 42 + message[38]:
		server_random = message.subarray(6, 37)
		var at = 39 + message[38]
		if message[at] != 0 or message[at + 1] != 5: state = FAILED
	elif kind == 11: _find_key(message)
	elif kind == 14:
		if modulus.empty() or server_random == null: state = FAILED
		else: _exchange()
	else: state = FAILED

func _exchange():
	var secret = PoolByteArray([3, 0]) + _random(46)
	var size = modulus.size()
	var block = PoolByteArray([0, 2])
	for value in _random(size - 51): block.append(1 + value % 255)
	block.append(0)
	block.append_array(secret)
	_handshake(16, _power(block, modulus, exponent))
	master = _expand(secret, client_random + server_random, 48)
	var keys = _expand(master, server_random + client_random, 72)
	send_mac = keys.subarray(0, 19)
	receive_mac = keys.subarray(20, 39)
	next_cipher = Rc4.new(keys.subarray(56, 71))
	_record(20, PoolByteArray([1]))
	send_cipher = Rc4.new(keys.subarray(40, 55))
	_handshake(20, _finished("CLNT"))
	state = FINISHING

func _handshake(kind, body):
	var message = PoolByteArray([kind, body.size() >> 16 & 255, body.size() >> 8 & 255, body.size() & 255]) + body
	_record(22, message)
	transcript.append_array(message)

func _record(kind, body):
	if send_cipher != null:
		var mac = _mac(send_mac, sent, kind, body)
		sent += 1
		body = send_cipher.apply(body + mac)
	stream.put_data(PoolByteArray([kind, 3, 0, body.size() >> 8 & 255, body.size() & 255]) + body)

func _mac(key, number, kind, body):
	var head = PoolByteArray()
	for shift in [56, 48, 40, 32, 24, 16, 8, 0]: head.append(number >> shift & 255)
	head.append_array(PoolByteArray([kind, body.size() >> 8 & 255, body.size() & 255]))
	return _sha(key + _filled(0x5c, PAD) + _sha(key + _filled(0x36, PAD) + head + body))

func _finished(who):
	var tail = who.to_ascii() + master
	var md5 = _md5(master + _filled(0x5c, 48) + _md5(transcript + tail + _filled(0x36, 48)))
	return md5 + _sha(master + _filled(0x5c, 40) + _sha(transcript + tail + _filled(0x36, 40)))

static func _expand(secret, seed_bytes, size):
	var out = PoolByteArray()
	var round_number = 1
	while out.size() < size:
		out.append_array(_md5(secret + _sha(_filled(64 + round_number, round_number) + secret + seed_bytes)))
		round_number += 1
	return out.subarray(0, size - 1)

static func _filled(value, count):
	var out = PoolByteArray()
	out.resize(count)
	out.fill(value)
	return out

static func _md5(bytes): return _hash(HashingContext.HASH_MD5, bytes)
static func _sha(bytes): return _hash(HashingContext.HASH_SHA1, bytes)
static func _hash(kind, bytes):
	var context = HashingContext.new()
	context.start(kind)
	context.update(bytes)
	return context.finish()

static func _random(count): return preload("res://scripts/random_bytes.gd").make(count)

# The public key inside the server's certificate: the RSA label, then a bit string holding two numbers.
func _find_key(message):
	var label = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 1, 1, 1]
	for at in range(message.size() - 40):
		if message[at] != 0x2a or Array(message.subarray(at, at + 8)) != label: continue
		at += 9
		while at < message.size() - 8 and message[at] != 3: at += 1
		at = _inside(message, at)[0] + 1
		at = _inside(message, at)[0]
		var number = _inside(message, at)
		var power = _inside(message, number[0] + number[1])
		if number[1] < 64 or number[1] > 513 or power[1] > 4 or power[0] + power[1] > message.size(): break
		modulus = Array(message.subarray(number[0], number[0] + number[1] - 1))
		while modulus[0] == 0: modulus.pop_front()
		for i in range(power[1]): exponent = exponent << 8 | message[power[0] + i]
		return
	state = FAILED

# Where the contents of the certificate entry at `at` start, and how long they are.
static func _inside(bytes, at):
	if at + 6 >= bytes.size(): return [at, 0]
	var length = bytes[at + 1]
	at += 2
	if length & 128:
		var count = length & 127
		length = 0
		for _i in range(int(min(count, 4))):
			length = length << 8 | bytes[at]
			at += 1
	return [at, length]

# base ^ power mod number, big-endian bytes in and out (Montgomery's method on 24-bit pieces).
static func _power(base, number, power):
	var n = _pieces(number)
	var inverse = 1
	for _i in range(5): inverse = inverse * (2 - n[0] * inverse) & 0xffffff
	inverse = -inverse & 0xffffff
	var x = _pieces(base)
	while x.size() < n.size(): x.append(0)
	for _i in range(24 * n.size()): # x * 2^(24 * size) mod n
		var carry = 0
		for i in range(x.size()):
			carry += x[i] << 1
			x[i] = carry & 0xffffff
			carry = carry >> 24
		_reduce(x, carry, n)
	var bits = 0
	while power >> bits > 1: bits += 1
	var result = x
	for bit in range(bits - 1, -1, -1):
		result = _times(result, result, n, inverse)
		if power >> bit & 1: result = _times(result, x, n, inverse)
	var one = [1]
	while one.size() < n.size(): one.append(0)
	result = _times(result, one, n, inverse)
	var out = PoolByteArray()
	for i in range(number.size() - 1, -1, -1): out.append(result[i / 3] >> (i % 3 * 8) & 255)
	return out

static func _pieces(bytes):
	var out = []
	var last = bytes.size() - 1
	for i in range(bytes.size()):
		if i % 3 == 0: out.append(0)
		out[i / 3] |= bytes[last - i] << (i % 3 * 8)
	return out

static func _times(a, b, n, inverse):
	var size = n.size()
	var t = []
	for _i in range(size + 1): t.append(0)
	for i in range(size):
		var factor = a[i]
		var m = ((t[0] + factor * b[0]) & 0xffffff) * inverse & 0xffffff
		var carry = (t[0] + factor * b[0] + m * n[0]) >> 24
		for j in range(1, size):
			carry += t[j] + factor * b[j] + m * n[j]
			t[j - 1] = carry & 0xffffff
			carry = carry >> 24
		carry += t[size]
		t[size - 1] = carry & 0xffffff
		t[size] = carry >> 24
	var top = t.pop_back()
	_reduce(t, top, n)
	return t

# Subtract n once if the value (with `top` above it) is not below n.
static func _reduce(x, top, n):
	if top == 0:
		for i in range(n.size() - 1, -1, -1):
			if x[i] > n[i]: break
			if x[i] < n[i]: return
	var borrow = 0
	for i in range(n.size()):
		borrow += x[i] - n[i]
		x[i] = borrow & 0xffffff
		borrow = borrow >> 24
