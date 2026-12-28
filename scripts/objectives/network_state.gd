extends Reference

static func key(objective):
	if "point_id" in objective: return "point:"+str(objective.point_id)
	if "site_id" in objective: return "bomb:"+str(objective.site_id)
	if "flag_node" in objective: return "flag:"+str(objective.team)
	return str(objective.name)

static func actor_id(game,actor):
	if not is_instance_valid(actor): return 0
	if actor == game.player: return game.multiplayer.get_network_unique_id() if game.multiplayer.has_network_peer() else 1
	if actor.has_method("get_network_peer_id"): return actor.get_network_peer_id()
	if "bot_id" in actor: return int(actor.bot_id)
	return 0

static func actor_for(game,id):
	var local = game.multiplayer.get_network_unique_id() if game.multiplayer.has_network_peer() else 1
	if int(id) == local: return game.player
	if game.network_session.remote_players.has(int(id)): return game.network_session.remote_players[int(id)]
	if game.network_session.remote_bots.has(int(id)): return game.network_session.remote_bots[int(id)]
	for bot in game.bot_manager.active_bots:
		if is_instance_valid(bot) and int(bot.bot_id) == int(id): return bot
	return null

static func capture(game,objective):
	var data = {"id":key(objective),"position":objective.translation}
	if "point_id" in objective:
		data.merge({"kind":"point","team":objective.current_team,"progress":objective.progress,"capturing":objective.capturing_team,"contested":objective.contested})
	elif "site_id" in objective:
		data.merge({"kind":"bomb","state":objective.state,"fuse":objective.fuse_time_left,"progress":objective.interaction_progress})
	elif "flag_node" in objective:
		data.merge({"kind":"flag","state":objective.state,"carrier":actor_id(game,objective.carrier),"drop_timer":objective.drop_timer,"flag_position":objective.flag_node.global_transform.origin})
	return data

static func apply(game,objective,data):
	objective.translation = data.get("position",objective.translation)
	match str(data.get("kind","")):
		"point":
			objective.current_team = str(data.team)
			objective.progress = float(data.progress)
			objective.contested = bool(data.contested)
			objective.capturing_team = str(data.get("capturing",""))
			objective._update_colors()
		"bomb":
			objective.state = int(data.state)
			objective.fuse_time_left = float(data.fuse)
			objective.interaction_progress = float(data.progress)
			objective.bomb_mesh.visible = objective.state in [objective.SiteState.ARMED,objective.SiteState.DEFUSING,objective.SiteState.DEFUSED]
			objective.beacon_light.visible = objective.bomb_mesh.visible
			objective.beacon_light.light_color = objective.COLOR_DEFUSED if objective.state == objective.SiteState.DEFUSED else objective.COLOR_ARMED
		"flag":
			objective.state = int(data.state)
			objective.carrier = actor_for(game,int(data.carrier))
			objective.drop_timer = float(data.drop_timer)
			objective.flag_node.global_transform.origin = data.flag_position
			if objective.state == objective.FlagState.HOME: objective.flag_node.rotation = Vector3(0,objective.flag_home_yaw,0)
