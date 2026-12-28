extends "res://scripts/game_mode.gd"

# Mode 3: Demolition (Search & Destroy)
# Allies attack, Axis defend. Two bomb sites (Site A, Site B).
# NO RESPAWNING during rounds. Best of 5 rounds (first to 3 wins).

const BombSiteScript = preload("res://scripts/objectives/bomb_site.gd")

var site_a = null
var site_b = null
var bomb_planted_site = null
var bomb_carrier_id = 0

func participants():
	var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	var actors = {} if game.dedicated_server else {local_id: game.player}
	for bot in game.bot_manager.active_bots:
		if is_instance_valid(bot): actors[bot.bot_id] = bot
	for id in game.network_session.remote_players.keys(): actors[int(id)] = game.network_session.remote_players[id]
	for id in game.network_session.remote_bots.keys(): actors[int(id)] = game.network_session.remote_bots[id]
	return actors

func update_bomb_carrier(select_carrier = true):
	var actors = participants()
	if select_carrier:
		if bomb_planted_site != null or state != MatchState.ACTIVE:
			bomb_carrier_id = 0
		elif not actors.has(bomb_carrier_id) or actors[bomb_carrier_id].health <= 0 or get_player_team(bomb_carrier_id) != "Allies":
			bomb_carrier_id = 0
			for id in actors.keys():
				if actors[id].health > 0 and get_player_team(id) == "Allies":
					bomb_carrier_id = int(id)
					break
	for id in actors.keys():
		var actor = actors[id].get("body_actor") if actors[id] == game.player else actors[id].get("actor")
		if is_instance_valid(actor): actor.carrying_bomb = int(id) == bomb_carrier_id

func get_network_sync_state():
	var data = .get_network_sync_state()
	data["bomb_carrier_id"] = bomb_carrier_id
	data["planted_site"] = str(bomb_planted_site) if bomb_planted_site != null else ""
	return data

func apply_network_sync_state(data):
	.apply_network_sync_state(data)
	bomb_carrier_id = int(data.get("bomb_carrier_id", 0))
	var planted = str(data.get("planted_site",""))
	bomb_planted_site = planted if planted in ["A","B"] else null
	update_bomb_carrier(false)

func cleanup_round_entities():
	if is_instance_valid(game):
		bomb_carrier_id = 0
		update_bomb_carrier(false)
	.cleanup_round_entities()

func _init():
	mode_id = "demolition"
	mode_name = "Demolition"
	team_based = true
	round_based = true
	allow_respawn = false # Strict no-respawn rule
	respawn_delay = 999.0
	round_limit = 5
	time_limit = 150.0 # 2.5 minutes round time

func setup_objectives(map_id):
	cleanup_round_entities()
	bomb_planted_site = null
	
	var center = game.recovered_map.spawn if is_instance_valid(game) and is_instance_valid(game.recovered_map) else Vector3.ZERO
	var positions = preload("res://scripts/objectives/layouts.gd").positions(mode_id, map_id, center)
	var pos_a = positions[0][1]
	var pos_b = positions[1][1]

	site_a = Spatial.new()
	site_a.set_script(BombSiteScript)
	site_a.site_id = "A"
	site_a.translation = pos_a
	site_a.connect("bomb_planted", self, "_on_bomb_planted")
	site_a.connect("bomb_defused", self, "_on_bomb_defused")
	site_a.connect("bomb_detonated", self, "_on_bomb_detonated")
	game.add_child(site_a)
	objectives.append(site_a)

	site_b = Spatial.new()
	site_b.set_script(BombSiteScript)
	site_b.site_id = "B"
	site_b.translation = pos_b
	site_b.connect("bomb_planted", self, "_on_bomb_planted")
	site_b.connect("bomb_defused", self, "_on_bomb_defused")
	site_b.connect("bomb_detonated", self, "_on_bomb_detonated")
	game.add_child(site_b)
	objectives.append(site_b)
	
	print("[Demolition] Bomb sites A and B armed and operational.")

func _on_bomb_planted(site_id, planter):
	bomb_planted_site = site_id
	time_remaining = 45.0 # Lock round time to bomb fuse
	emit_signal("objective_event", "bomb_planted", {"site": site_id, "planter": planter.name})

func _on_bomb_defused(site_id, _defuser):
	emit_signal("objective_event", "bomb_defused", {"site": site_id})
	end_round("Axis", "Bomb Defused")

func _on_bomb_detonated(site_id):
	emit_signal("objective_event", "bomb_detonated", {"site": site_id})
	end_round("Allies", "Target Destroyed")

func on_player_killed(_killer_id, _victim_id, _headshot):
	if state != MatchState.ACTIVE:
		return
	check_elimination_win()

func check_elimination_win():
	if state != MatchState.ACTIVE or bomb_planted_site != null:
		return
	
	var alive_allies = 0
	var alive_axis = 0
	
	if is_instance_valid(game) and not game.dedicated_server and is_instance_valid(game.player):
		var p_team = get_player_team(1)
		if game.player.health > 0:
			if p_team == "Allies": alive_allies += 1
			else: alive_axis += 1
	
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		for pid in game.network_session.remote_players.keys():
			var r = game.network_session.remote_players[pid]
			var t = str(game.network_session.scores.get(pid, {}).get("team", "Axis"))
			if int(r.get("health")) > 0:
				if t == "Allies": alive_allies += 1
				else: alive_axis += 1

	if is_instance_valid(game) and game.has_node("BotManager"):
		for bot in game.get_node("BotManager").get_active_bots():
			if is_instance_valid(bot) and not bot.is_dead and bot.health > 0:
				if bot.team == "Allies": alive_allies += 1
				elif bot.team == "Axis": alive_axis += 1
	
	# If bomb not yet planted and a team is completely wiped out
	if alive_allies == 0 and alive_axis > 0:
		end_round("Axis", "Allies Eliminated")
	elif alive_axis == 0 and alive_allies > 0:
		end_round("Allies", "Axis Eliminated")

func on_time_expired():
	if bomb_planted_site == null:
		end_round("Axis", "Time Expired - Target Protected")

func process_mode(delta):
	.process_mode(delta)
	update_bomb_carrier()
	if state != MatchState.ACTIVE or not is_instance_valid(site_a) or not is_instance_valid(site_b):
		return
	
	# Check interactions
	var is_use_pressed = Input.is_action_pressed("use"+game.player.keys) and not game.player.menu_open and not game.player.typing_input_active()
	if is_instance_valid(game) and not game.dedicated_server and is_instance_valid(game.player):
		site_a.update_interaction(game.player, is_use_pressed and (get_player_team(multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1) != "Allies" or game.player.body_actor.carrying_bomb), delta)
		site_b.update_interaction(game.player, is_use_pressed and (get_player_team(multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1) != "Allies" or game.player.body_actor.carrying_bomb), delta)
	var net = game.network_session
	for peer in net.remote_players:
		var remote = net.remote_players[peer]
		var holding = net.peer_holding_use(int(peer)) and (get_player_team(int(peer)) != "Allies" or int(peer) == bomb_carrier_id)
		site_a.update_interaction(remote,holding,delta)
		site_b.update_interaction(remote,holding,delta)

	if is_instance_valid(game) and game.has_node("BotManager"):
		for bot in game.get_node("BotManager").get_active_bots():
			if is_instance_valid(bot) and not bot.is_dead and bot.health > 0:
				var holding = bot.current_target == null and (bot.team != "Allies" or bot.bot_id == bomb_carrier_id)
				site_a.update_interaction(bot, holding, delta)
				site_b.update_interaction(bot, holding, delta)

func can_interact(actor,peer_id):
	if state != MatchState.ACTIVE or not is_instance_valid(actor) or actor.health <= 0: return false
	var team = get_player_team(int(peer_id))
	for site in [site_a,site_b]:
		if not is_instance_valid(site): continue
		var offset = actor.global_transform.origin-site.global_transform.origin
		if Vector2(offset.x,offset.z).length() > site.arm_radius or abs(offset.y) > 2.5: continue
		if team == "Allies" and int(peer_id) == bomb_carrier_id and site.state == site.SiteState.IDLE: return true
		if team == "Axis" and site.state in [site.SiteState.ARMED,site.SiteState.DEFUSING]: return true
	return false
