extends Reference

# Host-only bearer credentials. Never include these in scores or checkpoints.
# A new host/session starts a new namespace; names and public profile IDs are
# deliberately not accepted as proof of ownership.
var session_id = ""
var credentials = {}
var issued = {}
var path = "user://reconnect.cfg"

func reset():
	session_id = ""
	credentials.clear()
	issued.clear()

func challenge():
	if session_id.empty(): session_id = preload("res://scripts/random_bytes.gd").make(32).hex_encode()
	return session_id

func prepare(net, peer):
	# ENet IDs are transport IDs, not identities. Archive an old row if an ID
	# happens to be reused, so it cannot inherit stats before proving ownership.
	if not net.scores.has(peer): return
	var archived = -2147483647
	while net.scores.has(archived): archived += 1
	net.scores[archived] = net.scores[peer]
	net.scores.erase(peer)
	for token in credentials:
		if int(credentials[token]) == peer: credentials[token] = archived
	if net.participants.has(peer):
		net.participants.erase(peer)
		net.participants[archived] = true
	remap_grenades(net, peer, archived)

func remap_grenades(net, old_peer, new_peer):
	for grenade in net.game.active_grenades.values():
		if is_instance_valid(grenade) and not grenade.bot_owned and int(grenade.owner_peer_id) == old_peer:
			grenade.owner_peer_id = new_peer

func accept(net, peer, proof):
	if issued.has(peer) or not net.scores.has(peer): return ""
	var old_peer = int(credentials.get(str(proof), 0))
	if old_peer != 0 and old_peer != peer and net.scores.has(old_peer) and not net.scores[old_peer].get("connected", true):
		var current_name = net.scores[peer].name
		var restored = net.scores[old_peer].duplicate(true)
		# Only the score/participant identity resumes. Health, position and weapon
		# state must still pass the normal fresh-join/deployment handshake.
		restored.connected = true
		restored.name = current_name
		net.scores.erase(old_peer)
		net.scores[peer] = restored
		remap_grenades(net, old_peer, peer)
		if net.participants.has(old_peer):
			net.participants.erase(old_peer)
			net.participants[peer] = true
		for token in credentials.keys():
			if int(credentials[token]) == old_peer: credentials.erase(token)
	elif old_peer != 0:
		# An already-connected owner cannot be displaced by a second connection.
		proof = ""
	var token = preload("res://scripts/random_bytes.gd").make(32).hex_encode()
	if token.length() != 64: return ""
	credentials[token] = peer
	issued[peer] = true
	return token

func load_proof(identity):
	var config = ConfigFile.new()
	config.load(path)
	return str(config.get_value("sessions", str(identity), ""))

func save_proof(identity, proof):
	if str(identity).length() != 64 or str(proof).length() != 64: return
	var config = ConfigFile.new()
	config.load(path)
	var keys = config.get_section_keys("sessions") if config.has_section("sessions") else PoolStringArray()
	if keys.size() >= 16 and not str(identity) in keys:
		config.erase_section_key("sessions", keys[0])
	config.set_value("sessions", str(identity), str(proof))
	config.save(path)
