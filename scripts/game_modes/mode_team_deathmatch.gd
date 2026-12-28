extends "res://scripts/game_mode.gd"

func _init():
	mode_id = "tdm"
	mode_name = "Team Deathmatch"
	team_based = true
	round_based = false
	allow_respawn = true
	respawn_delay = 12.0
	score_limit = 50
	time_limit = 600.0

func on_player_killed(killer_id, victim_id, _headshot):
	if state != MatchState.ACTIVE: return
	if multiplayer.has_network_peer() and not multiplayer.is_network_server(): return
	var net = game.network_session
	var victim = int(victim_id)
	var killer = int(killer_id)
	if victim <= 0: return
	net.ensure_score(victim)
	var victim_team = str(net.scores[victim].team)
	net.scores[victim].deaths = int(net.scores[victim].deaths)+1
	var scoring_id = victim if killer <= 0 or killer == victim else killer
	net.ensure_score(scoring_id)
	var scoring_team = str(net.scores[scoring_id].team)
	if not scoring_team in ["Allies","Axis"]: return
	var enemy_kill = scoring_id != victim and victim_team in ["Allies","Axis"] and scoring_team != victim_team
	var points = 1 if enemy_kill else -1
	if enemy_kill: net.scores[scoring_id].kills = int(net.scores[scoring_id].kills)+1
	net.scores[scoring_id].score = int(net.scores[scoring_id].score)+points
	team_scores[scoring_team] += points
	emit_signal("scores_updated",team_scores)
	net.broadcast_scores()
	check_win_conditions()

func check_win_conditions():
	if state != MatchState.ACTIVE: return
	for team in ["Allies","Axis"]:
		if int(team_scores[team]) >= score_limit:
			end_match(team)
			return
