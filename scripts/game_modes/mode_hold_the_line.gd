extends "res://scripts/game_mode.gd"

# Mode 4: Hold the Line
# Asymmetric defense/attack: One team defends a key fortified position while the other attempts to overrun it.
# The team that holds the position longest wins.

const CapturePointScript = preload("res://scripts/objectives/capture_point.gd")

var fortified_zone = null
var defending_team = "Axis"
var attacking_team = "Allies"
var hold_times = {"Allies": 0.0, "Axis": 0.0}
var target_hold_time = 200.0 # seconds, one point each

func _init():
	mode_id = "hold_the_line"
	mode_name = "Hold the Line"
	team_based = true
	round_based = false
	allow_respawn = true
	respawn_delay = 12.0
	time_limit = 480.0 # 8 minutes

func setup_objectives(map_id):
	cleanup_round_entities()
	hold_times = {"Allies": 0.0, "Axis": 0.0}
	
	var center = game.recovered_map.spawn if is_instance_valid(game) and is_instance_valid(game.recovered_map) else Vector3.ZERO
	var positions = preload("res://scripts/objectives/layouts.gd").positions(mode_id, map_id, center)
	var pos = positions[0][1]

	fortified_zone = Spatial.new()
	fortified_zone.set_script(CapturePointScript)
	fortified_zone.point_id = "Line"
	fortified_zone.capture_radius = 8.5
	fortified_zone.translation = pos
	fortified_zone.set_ownership("Neutral", 0.0)
	game.add_child(fortified_zone)
	objectives.append(fortified_zone)
	
	print("[HoldTheLine] Fortified zone established at center: %s" % str(pos))

func process_mode(delta):
	.process_mode(delta)
	if state != MatchState.ACTIVE or not is_instance_valid(fortified_zone):
		return
	
	# Gather all players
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
	
	var counts = fortified_zone.count_players_in_zone(players)
	var allies_count = counts[0]
	var axis_count = counts[1]
	
	fortified_zone.update_capture(allies_count, axis_count, delta)
	
	# If holding uncontested or dominating presence:
	if not fortified_zone.contested and fortified_zone.current_team in ["Allies", "Axis"]:
		hold_times[fortified_zone.current_team] += delta
		team_scores[fortified_zone.current_team] = int(hold_times[fortified_zone.current_team])
		emit_signal("scores_updated", team_scores)
	
	check_win_conditions()

func check_win_conditions():
	if state != MatchState.ACTIVE:
		return
	if hold_times["Allies"] >= target_hold_time:
		end_match("Allies")
	elif hold_times["Axis"] >= target_hold_time:
		end_match("Axis")

func on_time_expired():
	if hold_times["Allies"] > hold_times["Axis"]:
		end_match("Allies")
	elif hold_times["Axis"] > hold_times["Allies"]:
		end_match("Axis")
	else:
		end_match("Draw")
