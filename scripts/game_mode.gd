extends Node

# Base class for Medal of Honor Heroes Game Modes
# Handles match lifecycle, timers, round management, score validation, and objective events.

signal match_state_changed(new_state)
signal scores_updated(team_scores)
signal round_completed(winning_team, reason)
signal match_completed(winning_team)
signal objective_event(event_name, data)

enum MatchState {
	WARMUP,
	ACTIVE,
	ROUND_END,
	MATCH_END
}

var game = null
var local_record_id=preload("res://scripts/personal_stats.gd").new_id()
var mode_id = "dm"
var mode_name = "Deathmatch"
var team_based = false
var friendly_fire = false
var round_based = false
var allow_respawn = true
var respawn_delay = 12.0
var time_limit = 600.0 # 10 minutes default
var score_limit = 25 # Kills, captures, or points depending on mode
var round_limit = 5 # For round-based modes (best of 5 = first to 3)
var current_round = 1
var state = MatchState.WARMUP
var waiting_for_players = false
const WARMUP_SECONDS = 15.0
var state_timer = WARMUP_SECONDS
var time_remaining = 600.0
var thirty_second_announced = false

var team_scores = {"Allies": 0, "Axis": 0}
var round_wins = {"Allies": 0, "Axis": 0}
var winner = ""
var end_reason = ""
var objectives = []

func _init():
	pass

func initialize(parent_game):
	game = parent_game
	friendly_fire = game.friendly_fire
	time_remaining = time_limit
	thirty_second_announced = false
	if is_instance_valid(game) and "friendly_fire" in game:
		friendly_fire = bool(game.friendly_fire)
	var is_offline = not parent_game.multiplayer.has_network_peer()
	state = MatchState.ACTIVE if is_offline else MatchState.WARMUP
	state_timer = 0.0 if is_offline else WARMUP_SECONDS
	team_scores = {"Allies": 0, "Axis": 0}
	round_wins = {"Allies": 0, "Axis": 0}
	winner = ""
	end_reason = ""

func start_match():
	if waiting_for_opposition():
		state=MatchState.WARMUP
		waiting_for_players=true
		return
	waiting_for_players=false
	if game.network_session.active: game.network_session.begin_match_participants()
	respawn_all_players()
	state = MatchState.ACTIVE
	emit_signal("match_state_changed", state)
	print("[GameMode] Match started: %s (Time Limit: %.0fs, Score Limit: %d)" % [mode_name, time_limit, score_limit])

var last_round_winner = "" # what the display says between two rounds
func end_round(round_winner, reason = ""):
	if state == MatchState.MATCH_END or state == MatchState.ROUND_END:
		return
	state = MatchState.ROUND_END
	state_timer = 5.0
	end_reason = reason
	last_round_winner = str(round_winner)
	if round_winner in ["Allies", "Axis"]:
		round_wins[round_winner] += 1
	emit_signal("round_completed", round_winner, reason)
	print("[GameMode] Round %d ended. Winner: %s (%s). Current wins: Allies %d - %d Axis" % [current_round, round_winner, reason, round_wins["Allies"], round_wins["Axis"]])
	
	# Check overall match victory
	var win_threshold = int(ceil(float(round_limit) / 2.0))
	if round_wins["Allies"] >= win_threshold:
		end_match("Allies")
	elif round_wins["Axis"] >= win_threshold:
		end_match("Axis")
	elif current_round >= round_limit:
		if round_wins["Allies"] > round_wins["Axis"]:
			end_match("Allies")
		elif round_wins["Axis"] > round_wins["Allies"]:
			end_match("Axis")
		else:
			end_match("Draw")

func end_match(match_winner):
	state = MatchState.MATCH_END
	winner = match_winner
	state_timer = 10.0
	emit_signal("match_completed", winner)
	print("[GameMode] Match Concluded! Winner: %s" % winner)

func reset_round():
	current_round += 1
	state = MatchState.ACTIVE
	time_remaining = time_limit
	thirty_second_announced = false
	cleanup_round_entities()
	setup_objectives(game.recovered_map.map_id if is_instance_valid(game.recovered_map) else "2_285")
	respawn_all_players()
	if waiting_for_opposition():
		state=MatchState.WARMUP
		waiting_for_players=true
		state_timer=WARMUP_SECONDS
	emit_signal("match_state_changed", state)

func cleanup_round_entities():
	for obj in objectives:
		if is_instance_valid(obj):
			obj.queue_free()
	objectives.clear()

func respawn_all_players(staged = false):
	if not is_instance_valid(game):
		return
	if is_instance_valid(game.bot_manager) and (not game.multiplayer.has_network_peer() or game.multiplayer.is_network_server()):
		for bot in game.bot_manager.active_bots:
			if is_instance_valid(bot):
				bot.respawn()
				if staged: yield(get_tree(), "idle_frame")
	if not game.dedicated_server and is_instance_valid(game.player):
		var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
		var my_team = get_player_team(local_id)
		var spawn_pos = get_spawn_point(my_team, local_id)
		game.player.apply_server_spawn(spawn_pos[0], spawn_pos[1])
		if game.network_session.active and multiplayer.is_network_server():
			game.network_session.reset_player_life(local_id,spawn_pos[0],spawn_pos[1])
			game.network_session.rpc("receive_respawn",local_id,spawn_pos[0],spawn_pos[1])
			game.network_session.rpc("receive_player_health_sync",local_id,100,false)
	if is_instance_valid(game.network_session) and (not multiplayer.has_network_peer() or multiplayer.is_network_server()):
		for peer_id in game.network_session.remote_players.keys():
			var remote = game.network_session.remote_players[peer_id]
			var team = str(game.network_session.scores.get(peer_id, {}).get("team", "Allies"))
			var spawn_pos = get_spawn_point(team, peer_id)
			remote.respawn_at(spawn_pos[0], spawn_pos[1])
			if multiplayer.has_network_peer() and multiplayer.is_network_server():
				game.network_session.reset_player_life(peer_id,spawn_pos[0],spawn_pos[1])
				game.network_session.rpc("receive_respawn", int(peer_id), spawn_pos[0], spawn_pos[1])
				game.network_session.rpc("receive_player_health_sync",int(peer_id),100,false)

func get_player_team(peer_id):
	if is_instance_valid(game) and is_instance_valid(game.network_session):
		return str(game.network_session.scores.get(int(peer_id), {}).get("team", "Allies"))
	return "Allies"

func get_spawn_point(team, peer_id = 0):
	# Check for authentic map spawns first (safe from collision and occupied actors)
	if is_instance_valid(game) and is_instance_valid(game.recovered_map):
		var target_bias = "allies" if team == "Allies" else ("axis" if team == "Axis" else "all")
		if game.recovered_map.has_method("get_safe_spawn_point"):
			return game.recovered_map.get_safe_spawn_point(target_bias, null)

	# Default map spawn fallback
	var base_spawn = Vector3(6, 3.45, 10)
	var base_yaw = 0.0
	if is_instance_valid(game) and is_instance_valid(game.recovered_map):
		base_spawn = game.recovered_map.spawn
		base_yaw = game.recovered_map.metadata.get("spawn_yaw", 0.0)
	
	if not team_based or team == "DM":
		return [base_spawn, base_yaw]
	
	# Fallback dedicated team spawns on Holland Bridge (Z: -42 Allies North, +42 Axis South)
	if team == "Allies":
		return [Vector3(6, base_spawn.y, -42), 0.0]
	else:
		return [Vector3(6, base_spawn.y, 42), PI]

# Core game tick
func process_mode(delta):
	match state:
		MatchState.WARMUP:
			if waiting_for_opposition():
				waiting_for_players=true
				state_timer=WARMUP_SECONDS
				return
			waiting_for_players=false
			state_timer -= delta
			if state_timer <= 0.0:
				start_match()
		MatchState.ACTIVE:
			if time_remaining > 0.0:
				var before = time_remaining
				time_remaining -= delta
				if not thirty_second_announced and before >= 30.0 and time_remaining <= 30.0 and time_remaining > 0.0:
					thirty_second_announced = true
					announce_time_warning()
				if time_remaining <= 0.0:
					time_remaining = 0.0
					on_time_expired()
			check_win_conditions()
		MatchState.ROUND_END:
			state_timer -= delta
			if state_timer <= 0.0:
				reset_round()
		MatchState.MATCH_END:
			state_timer -= delta
			# Results screen returns participants to their lobby; no automatic rematch.
			state_timer = max(0.0, state_timer)

func reset_match():
	local_record_id=preload("res://scripts/personal_stats.gd").new_id()
	if is_instance_valid(game) and is_instance_valid(game.pickup_manager):
		game.pickup_manager.reload()
	current_round = 1
	state = MatchState.ACTIVE
	time_remaining = time_limit
	thirty_second_announced = false
	team_scores = {"Allies": 0, "Axis": 0}
	round_wins = {"Allies": 0, "Axis": 0}
	winner = ""
	end_reason = ""
	cleanup_round_entities()
	setup_objectives(game.recovered_map.map_id if is_instance_valid(game) and is_instance_valid(game.recovered_map) else "2_285")
	respawn_all_players()
	emit_signal("match_state_changed", state)

func on_time_expired():
	if round_based:
		end_round("Draw", "Time Expired")
	else:
		if team_based:
			if team_scores["Allies"] > team_scores["Axis"]:
				end_match("Allies")
			elif team_scores["Axis"] > team_scores["Allies"]:
				end_match("Axis")
			else:
				end_match("Draw")
		else:
			# DM: Highest individual score wins
			var best_peer = 0
			var highest = -9999
			if is_instance_valid(game) and is_instance_valid(game.network_session):
				for pid in game.network_session.scores.keys():
					var s = int(game.network_session.scores[pid].get("score", 0))
					if s > highest:
						highest = s
						best_peer = pid
			end_match(str(best_peer))

# Virtual callbacks to override in specific modes
func setup_objectives(_map_id):
	pass

func on_player_killed(_killer_id, _victim_id, _headshot):
	pass

func on_player_spawn(_peer_id, _player_node):
	pass

func on_interact(_peer_id, _player_node):
	return false

func check_win_conditions():
	pass

func get_hud_data():
	return {
		"mode_name": mode_name,
		"state": state,
		"time_remaining": time_remaining,
		"team_scores": team_scores,
		"round_wins": round_wins,
		"current_round": current_round,
		"score_limit": score_limit,
		"winner": winner,
		"end_reason": end_reason
	}

func get_network_sync_state():
	var objective_states = []
	for objective in objectives:
		if is_instance_valid(objective): objective_states.append(preload("res://scripts/objectives/network_state.gd").capture(game,objective))
	var mode_state = {}
	match mode_id:
		"hold_the_line": mode_state = {"hold_times":get("hold_times").duplicate(true)}
		"battlelines": mode_state = {"score_tick_timer":get("score_tick_timer")}
	return {
		"mode_id": mode_id,
		"match_id":game.network_session.match_id if is_instance_valid(game) and is_instance_valid(game.network_session) else "",
		"limits":{"score_limit":int(get("target_hold_time")) if mode_id=="hold_the_line" else score_limit,"time_limit":int(time_limit),"round_limit":round_limit},
		"waiting_for_players":waiting_for_players,
		"state": state,
		"time_remaining": time_remaining,
		"team_scores": team_scores.duplicate(true),
		"round_wins": round_wins.duplicate(true),
		"current_round": current_round,
		"winner": winner,
		"end_reason": end_reason,
		"last_round_winner": last_round_winner,
		"state_timer":state_timer,
		"objectives":objective_states,
		"mode_state":mode_state
	}

func apply_network_sync_state(data):
	if not data is Dictionary:
		return
	if data.has("limits"): preload("res://scripts/match_rules.gd").apply(self,data.limits,false)
	if data.has("match_id") and is_instance_valid(game) and is_instance_valid(game.network_session): game.network_session.match_id=str(data.match_id)
	waiting_for_players=bool(data.get("waiting_for_players",false))
	state = int(data.get("state", state))
	time_remaining = float(data.get("time_remaining", time_remaining))
	if data.has("team_scores"):
		team_scores = data["team_scores"].duplicate(true)
	if data.has("round_wins"):
		round_wins = data["round_wins"].duplicate(true)
	current_round = int(data.get("current_round", current_round))
	winner = str(data.get("winner", ""))
	end_reason = str(data.get("end_reason", ""))
	last_round_winner = str(data.get("last_round_winner", ""))
	state_timer = float(data.get("state_timer",state_timer))
	for objective_data in data.get("objectives",[]):
		for objective in objectives:
			if is_instance_valid(objective) and preload("res://scripts/objectives/network_state.gd").key(objective) == str(objective_data.get("id","")):
				preload("res://scripts/objectives/network_state.gd").apply(game,objective,objective_data)
	var mode_state = data.get("mode_state",{})
	match mode_id:
		"hold_the_line":
			if mode_state.has("hold_times"): set("hold_times",mode_state.hold_times.duplicate(true))
		"battlelines": set("score_tick_timer",float(mode_state.get("score_tick_timer",0.0)))

func announce_time_warning():
	if not is_instance_valid(game) or not is_instance_valid(game.hud):
		return
	var message = "30 seconds remaining!"
	game.hud.add_feed_message(message)
	if multiplayer.has_network_peer() and multiplayer.is_network_server():
		game.network_session.rpc("receive_feed_message", message)

func waiting_for_opposition():
	return is_instance_valid(game) and is_instance_valid(game.network_session) and game.network_session.active and game.network_session.match_running and not game.network_session.has_match_opposition()
