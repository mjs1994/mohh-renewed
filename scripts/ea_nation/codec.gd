extends Reference
# Messages of the PSP game (decoded from its own traffic; see docs/EA_NATION_PROTOCOL.md).
# A message is [owner slot, message number, fields]. An unknown message makes the rest of that packet unreadable, so decoding stops there.
const Reader = preload("res://scripts/ea_nation/bit_reader.gd")
const Writer = preload("res://scripts/ea_nation/bit_writer.gd")
const YAW_STEP = 0.024736950173974037
const PITCH_STEP = 0.012319971807301044
const SHARED = 255

static func writer(): return Writer.new()

static func decode(body, bounds, own_slot):
	var r = Reader.new(body)
	var packet = {"seq": r.bits(32), "ack": r.bits(32), "history": [], "messages": [], "complete": true}
	var masks = [0xffff,0xffff,0xffff,0xffff,0xffff,0xffff,0xffff,0xffff]
	if not r.flag():
		var present = r.bits(8)
		for i in range(8):
			if present >> i & 1: masks[i] = r.bits(16)
	packet.history = masks
	r.flag()
	for _i in range(r.bits(7)):
		var id = r.id()
		var fields = _message(r, id[0], id[1], bounds, own_slot)
		if fields == null or r.failed:
			packet.complete = false
			break
		packet.messages.append([id[0], id[1], fields])
	return packet

static func encode(sequence, ack, history, messages):
	var w = Writer.new()
	w.bits(sequence, 32).bits(ack, 32)
	var present = 0
	for i in range(8):
		if history[i] != 0xffff: present |= 1 << i
	w.flag(present == 0)
	if present:
		w.bits(present, 8)
		for i in range(8):
			if present >> i & 1: w.bits(history[i], 16)
	w.flag(false).bits(messages.size(), 7)
	for message in messages: w.id([message[0], message[1]]).append(message[2])
	return w.data

static func _message(r, owner, number, bounds, own):
	var d = {}
	if number == 0: d.slot = r.bits(8)
	elif number == 1:
		d.first = r.bits(18)
		r.bits(18)
		d.last = r.bits(18)
		d.entries = []
		for _i in range(r.bits(7)):
			var sequence = r.bits(18)
			var id = r.id()
			var fields = _message(r, id[0], id[1], bounds, own)
			if fields == null or r.failed: return null
			d.entries.append([sequence, id[0], id[1], fields])
	elif number == 8:
		d.present = r.flag()
		d.id = r.id()
		d.team = r.bits(2)
		d.uniform = r.bits(32)
		if d.present:
			r.id()
			r.id()
			r.flag()
			r.id()
			d.name = r.text()
	elif number == 9:
		d.id = r.id()
		if r.flag():
			if not r.flag(): r.bits(8)
		else:
			for _i in range(9): r.bits(32)
		d.position = r.position(bounds)
		d.type = r.bits(32)
		r.bits(2)
		d.amount = [r.bits(32), r.bits(32)]
		if r.flag():
			for _i in range(3): r.bits(32)
	elif number == 10:
		d.id = r.id()
		d.weapon = r.bits(32)
		r.bits(32)
		d.position = r.position(bounds)
		d.pitch = r.quantized(8, -PI / 2, PI / 2)
		d.yaw = r.quantized(9, -PI, PI)
		d.speed = r.quantized(16, 0.0, 10.0)
		d.owner = r.id()
	elif number == 11:
		if not r.flag(): d.phase = r.bits(4)
		else: d.loading = [r.bits(4) + 1, r.bits(8), r.bits(8)]
	elif number == 12:
		d.winner = r.bits(2)
		if r.flag(): d.id = r.id()
		d.seconds = r.real()
		r.bits(4)
		d.next_map = _variable(r)
	elif number == 13:
		if r.flag(): r.real()
		if r.flag(): d.asked = [r.real(), r.real()]
		if r.flag(): d.answer = [r.real(), r.real(), r.real()]
	elif number == 14: return _game_state(r, bounds)
	elif number == 15:
		var kind = r.bits(8)
		if kind in [1, 2]: d.notice = r.text()
		elif kind in [3, 4]:
			r.bits(8)
			d.notice = r.text()
		elif kind == 6: r.flag()
		elif kind == 14: _variable(r)
		elif kind == 5: return null
	elif number == 16:
		if r.flag(): r.bits(4)
		if r.flag():
			d.team = r.bits(2)
			r.flag()
		if r.flag(): d.name = r.text()
		if r.flag():
			d.uniform = r.bits(32)
			r.flag()
	elif number == 17:
		if r.flag(): d.reset = true
		elif r.flag():
			d.alive = true
			d.matrix = []
			for _i in range(16): d.matrix.append(r.real())
		else:
			d.alive = false
			if r.flag(): d.killer = r.id()
			r.flag()
			if r.flag(): d.bone = r.bits(8)
			r.bits(2)
			if r.flag(): d.respawn = r.quantized(9, 0.0, 40.0)
	elif number == 18:
		if r.flag(): d.maximum = r.quantized(8, 35.0, 250.0)
		else:
			d.life = r.bits(1)
			if r.flag(): d.healed = r.bits(11)
			if r.flag():
				d.damage = r.bits(11)
				if r.flag():
					d.by = r.id()
					d.zone = r.bits(3)
				r.flag()
				if r.flag():
					d.by = r.id()
					d.explosive = true
					r.bits(3)
				if r.flag():
					d.by = r.id()
					d.melee = true
	elif number == 19: return _player_state(r, bounds, owner == own)
	elif number == 20:
		if r.flag():
			d.taken = r.flag()
			d.id = r.id()
			r.real()
		else: r.bits(1)
	elif number == 0x1e:
		d.kind = r.ranged(0, 2)
		if d.kind == 0: d.id = r.id()
	elif number == 0x1f:
		d.kind = r.ranged(0, 2)
		if d.kind == 0: d.value = r.bits(2)
		else: d.id = r.id()
	elif number == 0x20:
		d.kind = r.ranged(0, 3)
		d.team = r.bits(2)
		if d.kind < 2: d.id = r.id()
		elif d.kind == 3: d.flag = r.flag()
	elif number >= 0x21 and number < 0x2b:
		d.kind = r.ranged(0, 4)
		if d.kind < 3: d.id = r.id()
		elif d.kind == 3:
			d.state = [r.bits(3), r.ranged(0, 5), r.ranged(0, 2)]
			d.times = []
			for _i in range(2): d.times.append(r.real() if r.flag() else null)
			if r.flag(): d.id = r.id()
		else: d.value = r.real()
	elif number >= 0x2b and number < 0x2e:
		d.kind = r.ranged(0, 3)
		if d.kind == 0: d.team = r.bits(2)
		elif d.kind == 1:
			d.flag = r.flag()
			d.id = r.id()
		elif d.kind == 2: d.progress = r.quantized(6, -1.0, 1.0)
		else: d.flag = r.flag()
	elif number == 0x2e:
		d.kind = r.ranged(0, 4)
		d.allied = r.flag()
		if d.kind in [0, 1, 4]: r.flag()
		if d.kind == 1: r.ranged(0, 31)
		elif d.kind == 2: d.score = r.ranged(0, 1023)
		elif d.kind == 3: d.score = int(round(r.bits(10) * 999.0 / 1023.0)) # seconds the line was held
		elif d.kind == 4: d.score = r.ranged(0, 15)
	elif number >= 0x2f and number < 0x93: d.pickup = r.bits(2)
	elif number == 0x93:
		d.id = r.id()
		if r.flag():
			d.team_only = r.flag()
			d.say = r.text()
		else: d.voice = r.ranged(0, 14)
	elif number >= 0x94 and number < 0xf4:
		d.kind = r.bits(2)
		if d.kind == 0: d.position = r.position(bounds)
		elif d.kind < 3:
			d.matrix = []
			for _i in range(16): d.matrix.append(r.real())
			for _i in range(3): r.real()
	elif number >= 0xf4 and number < 0x108:
		d.kind = r.bits(2)
		d.id = r.id()
	else: return null
	return d

static func _variable(r):
	if r.flag(): return r.bits(8) - 127
	if r.flag(): return r.bits(11) - 1023
	return r.bits(32)

static func _player_state(r, bounds, own):
	var d = {"kind": r.bits(2)}
	if d.kind == 1: d.weapon = r.bits(5)
	elif d.kind == 2:
		d.grenade = r.bits(9)
		d.position = r.position(bounds)
	elif d.kind == 3 and not own:
		d.absolute = r.flag()
		if r.flag():
			if d.absolute: d.position = r.position(bounds)
			else: d.moved = [r.quantized(5, -1.2, 1.28), r.quantized(5, -1.2, 1.28), r.quantized(4, -0.583, 0.212)]
		if r.flag():
			if d.absolute:
				d.yaw = r.bits(8) * YAW_STEP - PI
				d.pitch = (r.bits(5) << 3) * PITCH_STEP - PI / 2
			else:
				d.turned = r.quantized(4, -0.933, 1.066)
				d.tilted = r.quantized(2, -0.1, 0.1)
		if r.flag():
			var count = 1
			var fine = false
			if r.flag():
				if r.flag(): d.target = r.bits(32)
				else: count = 2
			else: fine = r.flag()
			d.shots = []
			for _i in range(count):
				var pitch = r.quantized(11 if fine else 8, -PI / 2, PI / 2)
				var yaw = r.quantized(12 if fine else 9, -PI, PI)
				d.shots.append([pitch, yaw, r.position(bounds)])
		if r.flag(): d.ceased = true
		if r.flag(): d.reload = true
		if r.flag(): d.melee = true
		if r.flag():
			if r.flag(): d.stance = r.bits(2)
			d.aiming = r.flag()
			if d.aiming:
				if r.flag(): d.lean = r.signed(8) / 127.0
				if r.flag(): r.signed(8)
			if r.flag(): d.jumped = true
	return d

static func _game_state(r, bounds):
	var d = {"kind": r.ranged(0, 3)}
	if d.kind == 1:
		d.names = []
		for _i in range(r.bits(6)): d.names.append([r.bits(6), r.text()])
		return d
	if d.kind == 3: return d
	d.map = r.signed(10)
	if d.kind == 2: return d
	var mode = d.map / 10 % 10
	if mode != 8:
		d.waiting = r.flag() # for the first player of the other team
		d.tickets = [r.bits(16), r.bits(16)]
	r.bits(8)
	d.limits = [r.signed(16), r.signed(16), r.signed(16)]
	if mode == 1:
		d.scores = [r.bits(4), r.bits(4)]
		d.points = _points(r)
	elif mode == 2:
		d.flags = []
		for _i in range(2):
			var f = {}
			if r.flag():
				f.id = r.id()
				if not r.flag():
					f.position = r.position(bounds)
					f.home = r.flag()
			else: f.carrier = r.bits(8)
			d.flags.append(f)
	elif mode == 3:
		var bomb = {"state": r.ranged(0, 8), "planted": [r.bits(3), r.bits(3)]}
		if bomb.state == 0:
			bomb.id = r.id()
			bomb.position = r.position(bounds)
		elif bomb.state in [1, 2]: bomb.time = r.real()
		elif bomb.state in [3, 4, 5]: bomb.id = r.id()
		elif bomb.state in [6, 7]:
			bomb.id = r.id()
			bomb.time = r.real()
		d.bomb = bomb
	elif mode == 4 or mode == 5:
		var width = 16 if mode == 4 else 10
		d.scores = [r.bits(width), r.bits(width), r.bits(width)]
		d.points = _points(r)
	d.live = r.flag()
	d.players = []
	for _i in range(r.signed(6)):
		var slot = r.bits(6)
		var weapon = r.bits(5) if r.flag() else null
		d.players.append([slot, weapon, r.signed(9), r.signed(9)])
	d.pickups = []
	for _i in range(r.bits(6)):
		if r.failed: break
		d.pickups.append([r.flag(), r.position(bounds), r.id()])
	return d

static func _points(r):
	var out = []
	for _i in range(r.bits(4)): out.append([r.bits(8), r.bits(2)])
	return out

# What this player is doing, as the PSP reports it eight times a second. Shots are [pitch, yaw, eye position].
static func own_state(point, yaw, pitch, shots, extra, bounds):
	var w = Writer.new()
	w.bits(3, 2).flag(true).flag(true).position(point, bounds).flag(true)
	w.bits(int((yaw + PI) / (2 * PI) * 254 + 0.5) % 255, 8).bits(int(clamp((pitch + PI / 2) / PITCH_STEP, 0, 255)) >> 3, 5)
	w.flag(not shots.empty())
	if not shots.empty():
		w.flag(shots.size() > 1).flag(false)
		for i in range(2 if shots.size() > 1 else 1):
			w.quantized(shots[i][0], 8, -PI / 2, PI / 2).quantized(wrapf(shots[i][1], -PI, PI), 9, -PI, PI).position(shots[i][2], bounds)
	w.flag(extra.get("ceased", false)).flag(extra.get("reload", false)).flag(extra.get("melee", false))
	w.flag(true).flag(true).bits(1 if extra.get("crouched", false) else 2, 2)
	var aiming = extra.get("aiming", false)
	w.flag(aiming)
	if aiming:
		w.flag(true).bits(int(clamp(extra.get("lean", 0.0), -1.0, 1.0) * 127), 8).flag(false)
	return w.flag(extra.get("jumped", false))
