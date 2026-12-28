extends "res://scripts/game_mode.gd"

# Mode 5: Battlelines
# Both teams fight over multiple control points. Controlling more points earns more score. First to score limit wins.

const CapturePointScript = preload("res://scripts/objectives/capture_point.gd")

var points = []
var score_tick_timer = 0.0
const SCORE_TICK_INTERVAL = 2.0

func _init():
	mode_id = "battlelines"
	mode_name = "Battlelines"
	team_based = true
	round_based = false
	allow_respawn = true
	respawn_delay = 12.0
	score_limit = 200 # the original's
	time_limit = 600.0 # 10 minutes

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
	
	print("[Battlelines] %d control points positioned across map." % points.size())

func _on_point_captured(point_id, new_owner):
	emit_signal("objective_event", "point_captured", {"point": point_id, "owner": new_owner})

func process_mode(delta):
	.process_mode(delta)
	if state != MatchState.ACTIVE:
		return
	
	# Gather players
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
	
	# Update capture presence on all points
	var allies_controlled = 0
	var axis_controlled = 0
	for pt in points:
		if not is_instance_valid(pt):
			continue
		var counts = pt.count_players_in_zone(players)
		pt.update_capture(counts[0], counts[1], delta)
		if pt.current_team == "Allies" and not pt.contested:
			allies_controlled += 1
		elif pt.current_team == "Axis" and not pt.contested:
			axis_controlled += 1

	# Score tick every 2 seconds
	score_tick_timer += delta
	if score_tick_timer >= SCORE_TICK_INTERVAL:
		score_tick_timer = 0.0
		# Controlling more of the map yields scaled points
		if allies_controlled > 0:
			team_scores["Allies"] += allies_controlled * (2 if allies_controlled >= 3 else 1)
		if axis_controlled > 0:
			team_scores["Axis"] += axis_controlled * (2 if axis_controlled >= 3 else 1)
		emit_signal("scores_updated", team_scores)
		check_win_conditions()

func check_win_conditions():
	if state != MatchState.ACTIVE:
		return
	if team_scores["Allies"] >= score_limit:
		end_match("Allies")
	elif team_scores["Axis"] >= score_limit:
		end_match("Axis")
