extends "res://scripts/game_mode.gd"

# Mode 2: Infiltration (Capture the Flag)
# Allies vs Axis. Infiltrate enemy base, steal flag, return to own base. First to 3 wins.

const FlagBaseScript = preload("res://scripts/objectives/flag_base.gd")

var allies_flag_base = null
var axis_flag_base = null
var placement_source = "prototype"

func source_layout(map_id):
	return preload("res://scripts/objectives/layouts.gd").source_ctf(map_id)

func source_vector(values):
	return Vector3(float(values[0]), float(values[1]), float(values[2]))

func apply_source_flag(actor, data, keep_position = false):
	if not keep_position:
		actor.translation = source_vector(data.base.position_godot)
	actor.flag_home_offset = source_vector(data.spawn.position_godot) - source_vector(data.base.position_godot)
	var matrix = data.spawn.transform_3x4_original
	# Source Z-up rotation about Z becomes Godot rotation about Y.
	actor.flag_home_yaw = atan2(float(matrix[1][0]), float(matrix[0][0]))

func _init():
	mode_id = "infiltration"
	mode_name = "Infiltration"
	team_based = true
	round_based = false
	allow_respawn = true
	respawn_delay = 12.0
	score_limit = 3 # 3 captures to win
	time_limit = 720.0 # 12 minutes

func setup_objectives(map_id):
	cleanup_round_entities()
	
	var center = game.recovered_map.spawn if is_instance_valid(game) and is_instance_valid(game.recovered_map) else Vector3.ZERO
	var positions = preload("res://scripts/objectives/layouts.gd").positions(mode_id, map_id, center)
	var allies_pos = positions[0][1]
	var axis_pos = positions[1][1]
	var layout = source_layout(map_id)
	placement_source = str(layout.get("source_map", "prototype"))

	allies_flag_base = Spatial.new()
	allies_flag_base.set_script(FlagBaseScript)
	allies_flag_base.team = "Allies"
	allies_flag_base.translation = allies_pos
	if not layout.empty():
		apply_source_flag(allies_flag_base, layout.teams.Allies, true)
	allies_flag_base.connect("flag_captured", self, "_on_flag_captured")
	game.add_child(allies_flag_base)
	objectives.append(allies_flag_base)

	axis_flag_base = Spatial.new()
	axis_flag_base.set_script(FlagBaseScript)
	axis_flag_base.team = "Axis"
	axis_flag_base.translation = axis_pos
	if not layout.empty():
		apply_source_flag(axis_flag_base, layout.teams.Axis, true)
	axis_flag_base.connect("flag_captured", self, "_on_flag_captured")
	game.add_child(axis_flag_base)
	objectives.append(axis_flag_base)
	
	print("[Infiltration] Bases initialized using %s: Allies %s, Axis %s" % [placement_source, str(allies_flag_base.translation), str(axis_flag_base.translation)])

func _on_flag_captured(scoring_team, carrier):
	if state != MatchState.ACTIVE:
		return
	team_scores[scoring_team] += 1
	emit_signal("scores_updated", team_scores)
	emit_signal("objective_event", "flag_captured", {"team": scoring_team, "carrier": carrier.name if is_instance_valid(carrier) else "Someone"})
	check_win_conditions()

func check_win_conditions():
	if state != MatchState.ACTIVE:
		return
	if team_scores["Allies"] >= score_limit:
		end_match("Allies")
	elif team_scores["Axis"] >= score_limit:
		end_match("Axis")

func process_mode(delta):
	.process_mode(delta)
	if state != MatchState.ACTIVE or not is_instance_valid(allies_flag_base) or not is_instance_valid(axis_flag_base):
		return
	
	# Check interactions for local player
	if is_instance_valid(game) and not game.dedicated_server and is_instance_valid(game.player):
		var p_team = get_player_team(1)
		allies_flag_base.check_interaction(game.player, p_team, axis_flag_base)
		axis_flag_base.check_interaction(game.player, p_team, allies_flag_base)

	# Check interactions for remote players
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		for pid in game.network_session.remote_players.keys():
			var remote = game.network_session.remote_players[pid]
			var r_team = str(game.network_session.scores.get(pid, {}).get("team", "Axis"))
			allies_flag_base.check_interaction(remote, r_team, axis_flag_base)
			axis_flag_base.check_interaction(remote, r_team, allies_flag_base)

	# Check interactions for bots
	if is_instance_valid(game) and game.has_node("BotManager"):
		for bot in game.get_node("BotManager").get_active_bots():
			if is_instance_valid(bot) and not bot.is_dead:
				allies_flag_base.check_interaction(bot, bot.team, axis_flag_base)
				axis_flag_base.check_interaction(bot, bot.team, allies_flag_base)
