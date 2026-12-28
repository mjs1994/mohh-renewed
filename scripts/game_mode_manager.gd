extends Node

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

# Orchestrates active game mode, objective setup, and network replication.

signal mode_changed(new_mode)

const MODES = {
	"dm": preload("res://scripts/game_modes/mode_deathmatch.gd"),
	"tdm": preload("res://scripts/game_modes/mode_team_deathmatch.gd"),
	"infiltration": preload("res://scripts/game_modes/mode_infiltration.gd"),
	"demolition": preload("res://scripts/game_modes/mode_demolition.gd"),
	"hold_the_line": preload("res://scripts/game_modes/mode_hold_the_line.gd"),
	"battlelines": preload("res://scripts/game_modes/mode_battlelines.gd"),
	"domination": preload("res://scripts/game_modes/mode_domination.gd"),
	"campaign": preload("res://scripts/game_modes/mode_campaign.gd")
}

const MODE_ORDER = ["dm", "infiltration", "demolition", "hold_the_line", "battlelines", "domination", "tdm"]
const MODE_NAMES = {
	"dm": "Deathmatch",
	"tdm": "Team Deathmatch",
	"infiltration": "Infiltration",
	"demolition": "Demolition",
	"hold_the_line": "Hold the Line",
	"battlelines": "Battlelines",
	"domination": "Domination",
	"campaign": "Campaign"
}

var game = null
var current_mode = null
var results
var communication
var current_mode_id = "dm"
var network_sync_timer = 0.0
var sync_sequence = 0
var received_sync_sequence = -1
var received_sync_epoch = -1
const SYNC_INTERVAL = 0.1 # 10 Hz game mode state replication

func _ready():
	name = "GameModeManager"

func initialize(parent_game, initial_mode = "dm"):
	game = parent_game
	var layer = CanvasLayer.new()
	layer.layer = 30
	add_child(layer)
	results = preload("res://scripts/match_results.gd").new()
	results.game = game
	layer.add_child(results)
	communication = preload("res://scripts/quick_communication.gd").new()
	communication.game = game
	layer.add_child(communication)
	set_mode(initial_mode)

func get_mode_name(id):
	return MODE_NAMES.get(id, id.capitalize())

func cycle_mode(direction = 1):
	var idx = MODE_ORDER.find(current_mode_id)
	if idx == -1:
		idx = 0
	var next_idx = posmod(idx + direction, MODE_ORDER.size())
	set_mode(MODE_ORDER[next_idx])

func set_mode(mode_id):
	if not MODES.has(mode_id):
		push_error("[GameModeManager] Unknown mode: " + str(mode_id))
		return false
	
	if is_instance_valid(current_mode):
		current_mode.cleanup_round_entities()
		remove_child(current_mode)
		current_mode.queue_free()
		current_mode = null
	
	current_mode_id = mode_id
	var mode_script = MODES[mode_id]
	current_mode = mode_script.new()
	current_mode.name = "ActiveMode_" + mode_id
	add_child(current_mode)
	current_mode.initialize(game)
	if is_instance_valid(game.network_session): game.network_session.reconcile_mode_teams(mode_id)
	current_mode.connect("match_completed", self, "_on_match_completed", [current_mode])
	
	# Setup map objectives if map is active
	var map_id = game.recovered_map.map_id if is_instance_valid(game) and is_instance_valid(game.recovered_map) else "2_285"
	current_mode.setup_objectives(map_id)
	if mode_id != "campaign" and is_instance_valid(game) and is_instance_valid(game.bot_manager) and game.bot_manager.nav_routes_id != "": game.bot_manager.build_navigation_graph()
	
	emit_signal("mode_changed", current_mode)
	print("[GameModeManager] Active game mode set to: %s (%s)" % [current_mode.mode_name, current_mode_id])
	return true

# Console: score, timer and objective checks run 15 times a second with the time that passed, not every frame.
var script_budget = OS.get_name() in ["Vita", "PSVita", "Switch"] or OS.get_environment("MOHH_FORCE_VITA_MODELS") == "1"
var _script_accumulator = 0.0
var regen = preload("res://scripts/health_regen.gd").new() # Heroes 2 multiplayer

func _process(delta):
	if script_budget:
		_script_accumulator += delta
		if _script_accumulator < 0.06: return
		delta = _script_accumulator
		_script_accumulator = 0.0
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.modes.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if is_instance_valid(game) and is_instance_valid(game.loading_screen) and game.loading_screen.is_active: return
	if is_instance_valid(game) and is_instance_valid(game.main_menu) and game.main_menu.visible:
		return
	# The match that was left would start anew behind the campaign's, skirmish's or multiplayer's pages.
	if is_instance_valid(game) and not game.network_session.active and game.in_frontend(): return
	if not is_instance_valid(current_mode):
		return
	if game.network_session.active and not game.network_session.match_running: return
	
	# Only host/server or offline client drives authoritative match state
	var is_server = not multiplayer.has_network_peer() or multiplayer.is_network_server()
	if is_server:
		if current_mode.state==current_mode.MatchState.WARMUP and current_mode.waiting_for_opposition():
			current_mode.waiting_for_players=true
			current_mode.state_timer=current_mode.WARMUP_SECONDS
		else:
			current_mode.waiting_for_players=false
			current_mode.process_mode(delta)
			if current_mode_id != "campaign": regen.process(game, delta) # the campaign heals its own
		
		# Broadcast state to peers
		if is_instance_valid(game.network_session) and game.network_session.active:
			network_sync_timer += delta
			if network_sync_timer >= SYNC_INTERVAL:
				network_sync_timer = 0.0
				var sync_data = current_mode.get_network_sync_state()
				sync_sequence += 1
				rpc_unreliable("receive_game_mode_sync", sync_data, sync_sequence, game.network_session.match_epoch)

# Client RPC receiver
func _on_match_completed(_winner, completed_mode):
	game.network_session.publish_match_results(completed_mode)
	if game.dedicated_server:
		game.server_controller.complete_match(completed_mode)
		return
	if is_instance_valid(results): results.start(completed_mode)

puppet func receive_game_mode_sync(data,sequence = -1,epoch = -1):
	if not is_instance_valid(current_mode) or not data is Dictionary:
		return
	if game.network_session.loading_match: return
	if epoch >= 0 and epoch != game.network_session.match_epoch: return
	if received_sync_epoch != epoch:
		received_sync_epoch = epoch
		received_sync_sequence = -1
	if sequence >= 0:
		if sequence <= received_sync_sequence: return
		received_sync_sequence = sequence
	var incoming_mode_id = str(data.get("mode_id", current_mode_id))
	if incoming_mode_id != current_mode_id:
		set_mode(incoming_mode_id)
	current_mode.apply_network_sync_state(data)
	if current_mode.state == current_mode.MatchState.MATCH_END and is_instance_valid(results):
		results.start(current_mode)

# Event Passthroughs
func on_player_killed(killer_id, victim_id, headshot):
	if is_instance_valid(current_mode):
		current_mode.on_player_killed(killer_id, victim_id, headshot)

func on_player_spawn(peer_id, player_node):
	if is_instance_valid(current_mode):
		current_mode.on_player_spawn(peer_id, player_node)

func get_hud_data():
	if is_instance_valid(current_mode):
		return current_mode.get_hud_data()
	return {}

func is_team_mode(id):
	return MODES.has(id) and id != "dm"
