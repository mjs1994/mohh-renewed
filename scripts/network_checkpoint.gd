extends Reference

static func capture(net):
	var game = net.game
	var now = OS.get_ticks_msec()/1000.0
	net.states[1] = net.local_state()
	net.server_inventory[1] = game.player.ammunition.duplicate(true)
	net.server_health[1] = game.player.health
	var drops = []
	for drop in game.weapon_pickups.values():
		if is_instance_valid(drop): drops.append({"id":drop.drop_id,"weapon":drop.weapon_index,"position":drop.translation,"life":drop.lifetime})
	var bots = game.bot_manager.get_network_snapshot()
	for bot in game.bot_manager.active_bots:
		if is_instance_valid(bot) and bots.has(bot.bot_id):
			for field in ["ammo_loaded","reserve_ammo","grenade_charges","reload_timer","respawn_timer","invulnerable_timer","grenade_phase","grenade_elapsed","grenade_target","grenade_weapon_index"]: bots[bot.bot_id][field] = bot.get(field)
	var retired = []
	for bot in net.retired_bots.values():
		if is_instance_valid(bot):
			retired.append(bot.bot_id)
			bots[bot.bot_id] = {"position":bot.translation,"yaw":bot.rotation.y,"weapon":bot.weapon_index,"uniform":game.player.uniforms.find(bot.uniform),"health":bot.health,"team":bot.team}
	var grenades = []
	for grenade in game.active_grenades.values():
		if is_instance_valid(grenade) and not grenade.detonated:
			grenades.append({"id":grenade.grenade_id,"owner":grenade.owner_peer_id,"weapon":grenade.weapon_index,"position":grenade.translation,"velocity":grenade.linear_velocity,"fuse":grenade.fuse,"bot":grenade.bot_owned,"cooked":grenade.cooked_in_hand})
	var respawns = {}
	for id in net.server_respawn_at: respawns[id] = max(0.0,float(net.server_respawn_at[id])-now)
	var reloads = {}
	for id in net.server_reload_until: reloads[id] = max(0.0,float(net.server_reload_until[id])-now)
	var shells = net.server_shell_reload.duplicate(true)
	for item in shells.values(): item.next = max(0.0,float(item.next)-net.server_shell_clock)
	var pending = []
	for record in net.pending_weapon_drops.values():
		var item = record.duplicate(true)
		item.at = max(0.0,float(item.at)-now)
		pending.append(item)
	if game.game_mode_manager.current_mode_id=="campaign": game.game_mode_manager.current_mode.sync_count=0 # the whole mission, not just what the screens show
	var room = {"map":game.lobby_menu.room_map_id,"mode":game.lobby_menu.room_mode_id,"fill":game.lobby_menu.host_fill_target,"rules":game.lobby_menu.host_rules.duplicate(true),"chat":net.lobby_chat_history.duplicate(true)}
	return {"states":net.states.duplicate(true),"scores":net.scores.duplicate(true),"health":net.server_health.duplicate(true),"inventory":net.server_inventory.duplicate(true),"ammo":net.server_ammo.duplicate(true),"ammo_weapon":net.server_ammo_weapon.duplicate(true),"respawns":respawns,"reloads":reloads,"shells":shells,"bots":bots,"retired":retired,"drops":drops,"pending_drops":pending,"grenades":grenades,"pickups":game.pickup_manager.state(),"mode":game.game_mode_manager.current_mode.get_network_sync_state(),"map":game.recovered_map.map_id,"scoring_started":net.scoring_started,"participants":net.participants.duplicate(),"match_id":net.match_id,"running":net.match_running,"fill":net.bot_fill_target,"hardcore":game.hardcore,"ff":game.normal_friendly_fire,"epoch":net.match_epoch+1,"name":game.lobby_menu.room_match_name,"room":room}

static func remap(checkpoint,mapping):
	var data = checkpoint.duplicate(true)
	var tombstone = -1
	while data.scores.has(tombstone): tombstone -= 1
	var routes = mapping.duplicate()
	routes[1] = tombstone
	for field in ["scores","states","health","inventory","ammo","ammo_weapon","respawns","reloads","shells"]:
		var values = {}
		for old in data[field]:
			var bot = bool(data.scores.get(old,{}).get("is_bot",false)) if field != "scores" else bool(data[field][old].get("is_bot",false))
			if routes.has(int(old)):
				var id = int(routes[int(old)])
				if id > 0 or field == "scores": values[id] = data[field][old]
			elif bot or int(old) < 0: values[old] = data[field][old]
			elif field == "scores":
				# Preserve disconnected score rows without occupying a live route.
				var retired_id = tombstone-1
				while values.has(retired_id) or data.scores.has(retired_id): retired_id -= 1
				values[retired_id] = data[field][old]
				values[retired_id].connected = false
		data[field] = values
	if data.scores.has(tombstone): data.scores[tombstone].connected = false
	var routed_participants={}
	for old in data.get("participants",{}):
		var routed=int(routes.get(int(old),old))
		if routed>0: routed_participants[routed]=true
	data.participants=routed_participants
	for grenade in data.grenades:
		grenade.owner = int(routes.get(int(grenade.owner),grenade.owner))
	for item in data.pending_drops: item.peer = int(routes.get(int(item.peer),item.peer))
	for objective in data.mode.get("objectives",[]):
		if objective.has("carrier"): objective.carrier = int(routes.get(int(objective.carrier),objective.carrier))
	var mission = data.mode.get("mode_state",{}).get("deep",{})
	for holder in [mission,mission.get("checkpoint",{})]:
		if not holder.has("people"): continue
		var people = {}
		for old in holder.people: people[int(routes.get(int(old),old))] = holder.people[old]
		holder.people = people
	if data.mode.has("bomb_carrier_id"): data.mode.bomb_carrier_id = int(routes.get(int(data.mode.bomb_carrier_id),0))
	return data

static func restore(net,data):
	var game = net.game
	var server = net.multiplayer.is_network_server()
	var local = net.multiplayer.get_network_unique_id()
	net.active = false
	for id in net.remote_players.keys(): net.remove_remote_player(int(id))
	for bot in net.remote_bots.values():
		if is_instance_valid(bot): bot.queue_free()
	net.remote_bots.clear()
	for bot in net.retired_bots.values():
		if is_instance_valid(bot): bot.queue_free()
	net.retired_bots.clear()
	game.bot_manager.clear_bots()
	net.scores = data.scores.duplicate(true)
	net.states = data.states.duplicate(true)
	net.server_health = data.health.duplicate(true)
	net.server_inventory = data.inventory.duplicate(true)
	net.server_ammo = data.ammo.duplicate(true)
	net.server_ammo_weapon = data.ammo_weapon.duplicate(true)
	net.server_reload_until.clear()
	net.server_respawn_at.clear()
	net.server_shell_reload = data.shells.duplicate(true)
	var now = OS.get_ticks_msec()/1000.0
	for id in data.reloads: net.server_reload_until[int(id)] = now+float(data.reloads[id])
	for id in data.respawns: net.server_respawn_at[int(id)] = now+float(data.respawns[id])
	for item in net.server_shell_reload.values(): item.next += net.server_shell_clock
	net.last_state_time.clear()
	net.accepted_state_sequence.clear()
	net.client_state_sequence = 0
	net.last_shot_time.clear()
	net.history.clear()
	net.peer_rtt.clear()
	net.latency_probes.clear()
	net.snapshot_sequence = 0
	net.received_snapshot_sequence = -1
	net.received_bot_sequence = -1
	net.pending_bot_snapshot.clear()
	net.ready_peers.clear()
	net.pending_ready.clear()
	net.late_join_peers.clear()
	net.match_epoch = int(data.epoch)
	net.scoring_started=bool(data.get("scoring_started",true))
	net.participants=data.get("participants",{}).duplicate()
	net.match_id=str(data.get("match_id",""))
	net.match_running = bool(data.running)
	net.bot_fill_target = int(data.fill)
	game.set_match_rules(data.hardcore,data.ff)
	for id in net.states:
		net.states[id].use = false
		net.last_state_time[int(id)] = now
		if int(id) != local:
			net.spawn_remote(int(id),net.states[id])
			var body = net.remote_players[int(id)]
			var hp = int(data.health.get(id,100))
			if hp <= 0: body.take_hit(100)
			body.health = hp
		if int(id) != 1: net.ready_peers[int(id)] = true
	if net.states.has(local):
		var state = net.states[local]
		# Transfer authority for the current life; do not grant a spawn,
		# invulnerability, or cancel a local reload that was merely paused.
		if game.player.is_dead and int(data.health.get(local,100)) > 0:
			var invulnerability = game.player.invulnerable_timer
			game.player.apply_server_spawn(state.position,float(state.get("yaw",0)))
			game.player.invulnerable_timer = invulnerability
		else:
			game.player.translation = state.position
			game.player.rotation.y = float(state.get("yaw",0))
			game.player.velocity = Vector3.ZERO
		if game.player.current_weapon != int(state.get("weapon",0)): game.player.select_weapon(int(state.get("weapon",0)))
		game.player.pitch = float(state.get("pitch",0.0))
		game.player.crouch_latched = bool(state.get("crouched",false))
		game.player.update_stance()
		game.player.ammunition = data.inventory.get(local,game.player.ammunition).duplicate(true)
		game.player.restoring_network_state = true
		game.player.apply_authoritative_health(int(data.health.get(local,100)),int(data.health.get(local,100)) <= 0)
		game.player.restoring_network_state = false
		if data.respawns.has(local):
			game.player.death_timer = float(data.respawns[local])
			game.player.respawn_delay = float(data.respawns[local])
	if server:
		for id in data.bots:
			var state = data.bots[id]
			var row = data.scores.get(id,{})
			var bot = KinematicBody.new()
			bot.set_script(preload("res://scripts/bot_agent.gd"))
			bot.configure(game,int(id),str(row.get("name","Bot")),str(state.team),game.player.uniforms[int(clamp(int(state.uniform),0,game.player.uniforms.size()-1))],game.weapons[int(state.weapon)],int(state.weapon))
			bot.set_waypoints(game.recovered_map.get_authentic_waypoints())
			game.add_child(bot)
			bot.translation = state.position
			bot.rotation.y = float(state.yaw)
			bot.previous_position = state.position
			bot.current_position = state.position
			bot.previous_yaw = float(state.yaw)
			bot.current_yaw = float(state.yaw)
			bot.health = int(state.health)
			for field in ["ammo_loaded","reserve_ammo","grenade_charges","reload_timer","respawn_timer","invulnerable_timer","grenade_phase","grenade_elapsed","grenade_target","grenade_weapon_index"]:
				if state.has(field): bot.set(field,state[field])
			if bot.grenade_phase!="": bot.actor.set_weapon(game.weapons[bot.grenade_weapon_index])
			if bot.reload_timer > 0: bot.state = bot.BotState.RELOAD
			if int(state.health) <= 0:
				bot.is_dead = true
				bot.state = bot.BotState.DEAD
				bot.collision_layer = 0
				bot.collision_mask = 0
				bot.actor.death_locked = true
				bot.actor.play_clip("ras_xx_dth_chest_01",false)
			if int(id) in data.retired:
				bot.visible = false
				bot.collision_layer = 0
				bot.set_physics_process(false)
				net.retired_bots[int(id)] = bot
			else: game.bot_manager.active_bots.append(bot)
		game.bot_manager.bot_count = game.bot_manager.active_bots.size()
	else:
		var visible_bots = data.bots.duplicate(true)
		for id in data.retired: visible_bots.erase(int(id))
		net.loading_match = false
		net.receive_bot_snapshot(visible_bots)
	for id in game.weapon_pickups.keys(): game.remove_weapon_pickup(id)
	for drop in data.drops:
		var pickup = game.spawn_weapon_pickup(int(drop.id),int(drop.weapon),drop.position)
		pickup.lifetime = float(drop.life)
	for id in game.active_grenades.keys(): game.remove_grenade(id)
	for item in data.grenades:
		var grenade = game.spawn_grenade(int(item.id),int(item.owner),int(item.weapon),item.position,item.velocity)
		grenade.fuse = float(item.fuse)
		grenade.bot_owned = bool(item.bot)
		grenade.cooked_in_hand = bool(item.cooked)
		if grenade.bot_owned:
			for bot in game.bot_manager.active_bots:
				if int(bot.bot_id) == int(item.owner): grenade.source_bot = bot
			if net.retired_bots.has(int(item.owner)): grenade.source_bot = net.retired_bots[int(item.owner)]
			if is_instance_valid(grenade.source_bot) and grenade.source_bot.grenade_phase=="recover": grenade.source_bot.grenade_projectile=grenade
	game.pickup_manager.restore_checkpoint(data.pickups)
	if game.game_mode_manager.current_mode_id != str(data.mode.mode_id): game.game_mode_manager.set_mode(str(data.mode.mode_id))
	game.game_mode_manager.current_mode.apply_network_sync_state(data.mode)
	game.game_mode_manager.received_sync_sequence = -1
	game.game_mode_manager.received_sync_epoch = -1
	var room = game.lobby_menu
	room.room_map_id = str(data.room.map)
	room.room_mode_id = str(data.room.mode)
	room.room_match_name = str(data.name)
	room.host_fill_target = int(data.room.fill)
	room.host_rules=preload("res://scripts/match_rules.gd").sanitize(room.room_mode_id,data.room.get("rules",{}))
	room.rules_mode_id=room.room_mode_id
	net.rules_config=preload("res://scripts/match_rules.gd").sanitize(room.room_mode_id,data.mode.get("limits",room.host_rules))
	net.lobby_chat_history=data.room.get("chat",[]).duplicate(true)
	room.chat_messages=net.lobby_chat_history.duplicate(true)
	room.host_map_idx = max(0,game.available_maps.find(room.room_map_id))
	for i in range(room.MODES.size()):
		if str(room.MODES[i].id) == room.room_mode_id: room.host_mode_idx = i
	room._load_map_preview(room.room_map_id)
	room.host_port = net.host_port
	net.active = true
	net.loading_match = false
	net.pending_weapon_drops.clear()
	if server:
		for item in data.pending_drops: net.spawn_weapon_drop(int(item.peer),int(item.weapon),item.position,float(item.at))
	net.presence_announced.clear()
	for id in net.states: net.presence_announced[int(id)] = true
	net.refresh_status()
	# Taking over a bigger match on a console: drop the bots it may not run.
	if server and game.bot_manager.active_bots.size() > preload("res://scripts/performance_options.gd").max_bots(): net.reconcile_bot_fill()
