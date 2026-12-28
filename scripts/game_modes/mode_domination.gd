extends "res://scripts/game_mode.gd"

# Mode 6: Domination
# Both teams compete to capture all designated control areas simultaneously.
# Holding all points wins the match.

const CapturePointScript = preload("res://scripts/objectives/capture_point.gd")

var points = []

func _init():
	mode_id = "domination"
	mode_name = "Domination"
	team_based = true
	round_based = false
	allow_respawn = true
	respawn_delay = 12.0
	score_limit = 500
	time_limit = 600.0

func setup_objectives(map_id):
	cleanup_round_entities()
	points.clear()
	
	var center = game.recovered_map.spawn if is_instance_valid(game) and is_instance_valid(game.recovered_map) else Vector3.ZERO
	var positions = preload("res://scripts/objectives/layouts.gd").positions(mode_id, map_id, center)

	for item in positions:
		var pt = Spatial.new()
		pt.set_script(CapturePointScript)
		pt.point_id = item[0]
		pt.translation = item[1]
		pt.connect("point_captured", self, "_on_point_captured")
		game.add_child(pt)
		points.append(pt)
		objectives.append(pt)
	
	print("[Domination] %d control areas active for simultaneous domination." % points.size())

func _on_point_captured(point_id, new_owner):
	emit_signal("objective_event", "point_captured", {"point": point_id, "owner": new_owner})

func process_mode(delta):
	.process_mode(delta)
	if state != MatchState.ACTIVE:
		return
	
	var players = []
	if is_instance_valid(game) and not game.dedicated_server and is_instance_valid(game.player):
		players.append(game.player)
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		for pid in game.network_session.remote_players.keys():
			players.append(game.network_session.remote_players[pid])
	if is_instance_valid(game) and game.has_node("BotManager"):
		for bot in game.get_node("BotManager").get_active_bots():
			if is_instance_valid(bot) and not bot.is_dead:
				players.append(bot)
	
	var allies_controlled = 0
	var axis_controlled = 0
	for pt in points:
		if not is_instance_valid(pt):
			continue
		var counts = pt.count_players_in_zone(players)
		pt.update_capture(counts[0], counts[1], delta)
		if pt.current_team == "Allies":
			allies_controlled += 1
		elif pt.current_team == "Axis":
			axis_controlled += 1
	
	# As in the original: the points held are the score, and holding all of them wins at once.
	if team_scores["Allies"] != allies_controlled or team_scores["Axis"] != axis_controlled:
		team_scores["Allies"] = allies_controlled
		team_scores["Axis"] = axis_controlled
		emit_signal("scores_updated", team_scores)
	check_win_conditions()

func check_win_conditions():
	if state != MatchState.ACTIVE or points.empty():
		return
	for team in ["Allies", "Axis"]:
		if team_scores[team] >= points.size():
			end_match(team)
			return
