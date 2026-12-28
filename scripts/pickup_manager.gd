extends Spatial

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")
const TYPES = ["health", "ammo", "rocket", "grenade"]
var game
var records = []
var items = {}
var cooling = {} # ids of pickups with a cooldown running: the per-tick cooldown loop only visits these instead of every pickup
var map_id = ""
var revision = -1
var scan_timer = 0.0
var scan_turn = 0
var pending_state = {}
var model_catalog = {}
var denied_contacts = {}

func _ready():
	name = "PickupManager"
	var file = File.new()
	if file.open("res://assets/pickups/original/catalog.json", File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		file.close()
		if parsed.error == OK:
			model_catalog = parsed.result
func model_for(kind, id):
	return str(model_catalog.get("maps", {}).get(str(id), {}).get("models", {}).get(str(kind), {}).get("path", model_catalog.get("fallbacks", {}).get(str(kind), "")))
func source_records(id):
	var file = File.new()
	var result = []
	if file.open("res://assets/maps/" + str(id) + "/pickups_source.json", File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		file.close()
		if parsed.error == OK:
			for point in parsed.result.get("pickups", []):
				var kind = point.kind
				if "bazooka" in point.definition.to_lower():
					kind = "rocket"
				result.append({"id": point.id, "source_id": point.id, "position": point.position_godot,
					"type": kind, "amount": 50 if kind == "health" else (2 if kind == "grenade" else (1 if kind == "rocket" else 0)),
					"respawn": clamp(float(point.get("source_seconds_field_0x64", 15)), 1.0, 300.0), "enabled": true,
					"definition": point.definition})
	return result
var mission_records = null # the campaign lays out its own (mode_campaign.gd)
func get_records(id):
	if mission_records != null: return mission_records.duplicate(true)
	var edited = GameplayEdits.data_for(id).get("pickups", null)
	return edited.duplicate(true) if edited != null else source_records(id)
func clear():
	denied_contacts.clear()
	for item in items.values():
		remove_child(item)
		item.queue_free()
	items.clear()
	cooling.clear()
func reload(ask_host = true, from_checkpoint = false):
	clear()
	map_id = str(game.recovered_map.map_id)
	revision = GameplayEdits.revision(map_id)
	records = get_records(map_id)
	if (from_checkpoint or not authority()) and pending_state.get("map", "") == map_id:
		records = pending_state.records.duplicate(true)
	for point in records:
		if not point.enabled:
			continue
		var item = preload("res://scripts/map_pickup.gd").new()
		item.record = point.duplicate(true)
		item.model_path = model_for(point.type, map_id)
		item.translation = Vector3(point.position[0], point.position[1], point.position[2])
		add_child(item)
		items[point.id] = item
	if (from_checkpoint or not authority()) and pending_state.get("map", "") == map_id:
		apply_cooldowns(pending_state.get("cooldowns", {}))
	if from_checkpoint: return
	if multiplayer.has_network_peer():
		if authority():
			sync_peer()
		elif ask_host and multiplayer.network_peer.get_connection_status()==2:
			rpc_id(1, "request_state")
func authority():
	return not multiplayer.has_network_peer() or multiplayer.is_network_server()
func state():
	var cooldowns = {}
	for id in items:
		cooldowns[id] = items[id].cooldown
	return {"map": map_id, "records": records, "cooldowns": cooldowns}

func restore_checkpoint(data):
	pending_state = data.duplicate(true)
	reload(false,true)
func sync_peer(peer = 0):
	if not authority() or not multiplayer.has_network_peer():
		return
	if peer > 0:
		rpc_id(peer, "receive_state", state())
	elif multiplayer.get_network_connected_peers().size() > 0:
		rpc("receive_state", state())
remote func request_state():
	if authority() and multiplayer.get_rpc_sender_id() > 1:
		sync_peer(multiplayer.get_rpc_sender_id())
puppet func receive_state(data):
	if not data is Dictionary or not data.get("records") is Array:
		return
	pending_state = data.duplicate(true)
	if str(game.recovered_map.map_id) == str(data.get("map", "")):
		reload(false)
func apply_cooldowns(values):
	for id in values:
		if items.has(id):
			items[id].cooldown = float(values[id])
			items[id].visible = items[id].cooldown <= 0
			if items[id].cooldown > 0: cooling[id] = true
puppet func receive_cooldown(id, remaining):
	apply_cooldowns({str(id): float(remaining)})
var script_budget = OS.get_name() in ["Vita", "PSVita"]
var _script_accumulator = 0.0

func _process(delta):
	# Console: cooldowns and the proximity scan only need 20 Hz.
	if script_budget:
		_script_accumulator += delta
		if _script_accumulator < 0.05: return
		delta = _script_accumulator
		_script_accumulator = 0.0
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.pickups.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if not is_instance_valid(game) or not is_instance_valid(game.recovered_map):
		return
	if map_id != str(game.recovered_map.map_id) or revision != GameplayEdits.revision(game.recovered_map.map_id):
		if map_id == str(game.recovered_map.map_id) and JSON.print(records) == JSON.print(get_records(map_id)):
			revision = GameplayEdits.revision(map_id)
		else:
			reload()
	visible = game.map_active and not game.main_menu.visible
	if game.network_session.active and not game.network_session.match_running:
		visible = false
	if not visible or (is_instance_valid(game.freecam) and game.freecam.point_editor.editing):
		return
	for id in cooling.keys():
		if not items.has(id):
			cooling.erase(id)
			continue
		var item = items[id]
		var before = item.cooldown
		if before > 0:
			item.cooldown = max(0.0, before - delta)
			if item.cooldown==0: item.visible = true
		if item.cooldown == 0: cooling.erase(id)
		if before > 0 and item.cooldown == 0 and authority() and multiplayer.has_network_peer():
			rpc("receive_cooldown", id, 0.0)
	if not authority():
		return
	scan_timer -= delta
	if scan_timer > 0:
		return
	scan_timer = 0.1
	var actors = [[game.player, multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1]]
	# Vita: every bot is checked three times a second instead of ten; the player still ten.
	scan_turn = (scan_turn + 1) % 3
	var turn = 0
	for bot in game.bot_manager.get_active_bots() if mission_records == null else []: # campaign supplies are for the players
		turn += 1
		if script_budget and turn % 3 != scan_turn: continue
		actors.append([bot, 0])
	if multiplayer.has_network_peer():
		for peer in game.network_session.remote_players:
			actors.append([game.network_session.remote_players[peer], int(peer)])
	for pair in actors:
		if pair[0] == game.player and (game.player.menu_open or (is_instance_valid(game.freecam) and game.freecam.is_active)):
			continue
		var actor = pair[0]
		if not is_instance_valid(actor): continue
		var position = actor.global_transform.origin
		if int(pair[1]) > 1 and game.network_session.states.has(int(pair[1])):
			position = game.network_session.states[int(pair[1])].get("position", position)
		# Most pairs are far apart: reject them inline (no function call) unless a denied-contact
		# entry might need clearing, which collect() handles.
		var no_denials = denied_contacts.empty()
		for id in items:
			if no_denials and position.distance_squared_to(items[id].translation + Vector3(0, 0.65, 0)) > 2.25: continue
			collect(id, actor, pair[1])
func collect(id, actor, peer_id = 0):
	if not authority() or not items.has(id) or not is_instance_valid(actor):
		return false
	# Every actor is tested against every pickup several times a second; building the contact
	# key (two string allocations) before the cheap rejections was the pickup system's whole cost
	# on Vita and scaled with the bot count. The key is only needed when denied_contacts has entries
	# to clear, or once the actor is actually in reach.
	var contact = "" if denied_contacts.empty() else str(actor.get_instance_id()) + "/" + str(id)
	if actor.health <= 0:
		denied_contacts.erase(contact)
		return false
	var item = items[id]
	if item.cooldown > 0:
		denied_contacts.erase(contact)
		return false
	var position = actor.global_transform.origin
	if peer_id > 1 and game.network_session.states.has(peer_id):
		position = game.network_session.states[peer_id].get("position", position)
	if position.distance_squared_to(item.translation + Vector3(0, 0.65, 0)) > 2.25:
		denied_contacts.erase(contact)
		return false
	if contact.empty(): contact = str(actor.get_instance_id()) + "/" + str(id)
	var mask = 2 if game.recovered_map.has_scenery_collision() else 1
	var hit = get_world().direct_space_state.intersect_ray(position + Vector3(0, 0.2, 0), item.translation + Vector3(0, 0.2, 0), [actor], mask)
	if not hit.empty():
		denied_contacts.erase(contact)
		return false
	var grant = grant_effect(actor, item.record, peer_id)
	if grant.empty():
		if not denied_contacts.has(contact) and (actor == game.player or peer_id > 1):
			denied_contacts[contact] = true
			var text = "Full Health!" if item.record.type == "health" else ("Grenade Ammo Full" if item.record.type == "grenade" else "Ammo Full")
			if actor == game.player:
				receive_pickup_message(text)
			elif multiplayer.has_network_peer():
				rpc_id(peer_id, "receive_pickup_message", text)
		return false
	denied_contacts.erase(contact)
	item.cooldown = float(item.record.respawn)
	item.visible = false
	if item.cooldown > 0: cooling[id] = true
	if multiplayer.has_network_peer():
		rpc("receive_cooldown", str(id), item.cooldown)
		if peer_id > 0:
			rpc("receive_grant", peer_id, grant)
	if actor == game.player:
		receive_grant(peer_id, grant)
	return true
func grant_effect(actor, point, peer_id):
	var kind = point.type
	if kind == "health":
		var limit = int(actor.get("max_health")) if actor.get("max_health") != null else 100
		if actor.health >= limit:
			return {}
		actor.health = min(limit, actor.health + int(point.amount))
		if multiplayer.has_network_peer() and peer_id > 0:
			game.network_session.server_health[peer_id] = actor.health
		return {"health": actor.health, "label": "Health", "message": "You picked up a health pack"}
	var bot = "bot_id" in actor
	var index = actor.weapon_index if bot else (game.player.current_weapon if actor == game.player else int(game.network_session.states.get(peer_id, {}).get("weapon", -1)))
	if index < 0 or index >= game.weapons.size():
		return {}
	var weapon = game.weapons[index].id
	if kind == "rocket" and not weapon.begins_with("misc_"):
		return {}
	if kind == "grenade":
		if bot:
			if actor.grenade_charges >= 4:
				return {}
			actor.grenade_charges = min(4, actor.grenade_charges + int(point.amount))
			return {"label": "Grenades"}
		weapon = "grenade_stick_geo" if game.network_session.scores.get(peer_id, {}).get("team", "Allies") == "Axis" else "grenade_frag_gun_geo"
	var ammo
	if bot:
		ammo = {"loaded": actor.ammo_loaded, "reserve": actor.reserve_ammo}
	elif multiplayer.has_network_peer():
		ammo = game.network_session.ammunition_for(peer_id, weapon)
	else:
		ammo = actor.ammunition.get(weapon, {"loaded": 0, "reserve": 0})
	var cap = game.player.magazine_capacity(weapon)
	var amount = int(point.amount) if int(point.amount) > 0 else cap
	var reserve_limit = int(game.player.get_weapon_stat(weapon, "reserve_ammo", cap * 4))
	var before = int(ammo.loaded) if kind == "grenade" else int(ammo.reserve)
	if kind == "grenade":
		if ammo.loaded >= cap:
			return {}
		ammo.loaded = min(cap, ammo.loaded + amount)
	else:
		if weapon.begins_with("grenade") or ammo.reserve >= reserve_limit:
			return {}
		ammo.reserve = min(reserve_limit, ammo.reserve + amount)
	if bot:
		actor.reserve_ammo = int(ammo.reserve)
	elif not multiplayer.has_network_peer():
		actor.ammunition[weapon] = ammo
	var added = (int(ammo.loaded) if kind == "grenade" else int(ammo.reserve)) - before
	var weapon_name = "Grenade" if weapon == "grenade_frag_gun_geo" else ("Stick Grenade" if weapon == "grenade_stick_geo" else str(game.weapons[index].name))
	var text = "Picked up %d %s of %s ammo" % [added, "round" if added == 1 else "rounds", weapon_name]
	if kind == "grenade":
		# Grenades are items, not rounds of ammo: "Picked up 2 Grenades" / "1 Stick Grenade".
		text = "Picked up %d %s%s" % [added, weapon_name, "" if added == 1 else "s"]
	return {"weapon": weapon, "ammo": ammo.duplicate(), "label": "Grenades" if kind == "grenade" else "Ammo", "message": text}
puppet func receive_grant(peer, grant):
	if grant.has("health"):
		if multiplayer.has_network_peer():
			game.network_session.receive_player_health_sync(peer, int(grant.health), false)
		else:
			game.player.health = int(grant.health)
	if not multiplayer.has_network_peer() or int(peer) == multiplayer.get_network_unique_id():
		if grant.has("weapon"):
			game.player.ammunition[grant.weapon] = grant.ammo.duplicate()
		receive_pickup_message(str(grant.get("message", "Picked up " + grant.label)))

func supply_goal(actor):
	if mission_records != null: return null
	var candidates = []
	for item in items.values():
		if item.cooldown > 0:
			continue
		var useful = (item.record.type == "health" and actor.health < 60) or (item.record.type == "ammo" and actor.reserve_ammo < actor.mag_capacity)
		if useful:
			candidates.append([actor.translation.distance_squared_to(item.translation), item.translation])
	candidates.sort_custom(self, "_nearer_supply")
	for index in range(min(3, candidates.size())):
		var target = candidates[index][1] + Vector3(0, 0.9, 0)
		if not game.bot_manager.get_nav_path(actor.translation, target).empty():
			return target
	return null

func _nearer_supply(a, b):
	return a[0] < b[0]

puppet func receive_pickup_message(message):
	game.hud.add_feed_message(str(message))
