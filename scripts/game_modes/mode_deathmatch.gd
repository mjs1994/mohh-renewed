extends "res://scripts/game_mode.gd"

# Mode 1: Deathmatch (Free-for-all)
# Scoreboard score is kills minus deaths; the match limit counts kills.

func _init():
	mode_id = "dm"
	mode_name = "Deathmatch"
	team_based = false
	round_based = false
	allow_respawn = true
	respawn_delay = 12.0
	score_limit = 30
	time_limit = 600.0

func on_player_killed(killer_id, victim_id, _headshot):
	if state != MatchState.ACTIVE:
		return
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		var net = game.network_session
		var k_id = int(killer_id)
		var v_id = int(victim_id)
		if k_id != 0 and k_id != v_id:
			net.ensure_score(k_id)
			var k = int(net.scores[k_id].get("kills", 0)) + 1
			var d = int(net.scores[k_id].get("deaths", 0))
			net.scores[k_id]["kills"] = k
			net.scores[k_id]["score"] = k - d # score = kills - deaths
		if v_id != 0:
			net.ensure_score(v_id)
			var k = int(net.scores[v_id].get("kills", 0))
			var d = int(net.scores[v_id].get("deaths", 0)) + 1
			net.scores[v_id]["deaths"] = d
			net.scores[v_id]["score"] = k - d
		net.broadcast_scores()
	check_win_conditions()

func check_win_conditions():
	if state != MatchState.ACTIVE:
		return
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		for pid in game.network_session.scores.keys():
			if int(pid) == 0:
				continue
			var s = int(game.network_session.scores[pid].get("kills", 0))
			if s >= score_limit:
				end_match(_standings_winner())
				return

func on_time_expired():
	end_match(_standings_winner())

func _standings_winner():
	# Use the same score/deaths ranking as the displayed scoreboard. A high
	# kill count can still be third place after subtracting that player's deaths.
	var highest = -2147483648
	var fewest_deaths = 2147483647
	var leaders = []
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		for pid in game.network_session.scores.keys():
			if int(pid) == 0:
				continue
			var entry = game.network_session.scores[pid]
			var deaths = int(entry.get("deaths",0))
			var score = int(entry.get("score",int(entry.get("kills",0))-deaths))
			if score > highest or (score == highest and deaths < fewest_deaths):
				highest = score
				fewest_deaths = deaths
				leaders.clear()
			if score == highest and deaths == fewest_deaths:
				leaders.append(str(entry.get("name", "Player %d" % int(pid))))
	return leaders[0] if leaders.size() == 1 else "Draw"
