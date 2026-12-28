extends Spatial

var preview_only = false

# Demolition Bomb Site & Bomb Actor
# Handles bomb planting (Allies), defusal (Axis), 45-second ticking fuse countdown, and explosion.

signal bomb_planted(site_id, planter)
signal bomb_defused(site_id, defuser)
signal bomb_detonated(site_id)

enum SiteState {
	IDLE,
	PLANTING,
	ARMED,
	DEFUSING,
	DETONATED,
	DEFUSED
}

export var site_id = "A"
export var arm_radius = 3.8
export var plant_duration = 3.0
export var defuse_duration = 4.0
export var fuse_duration = 45.0

var state = SiteState.IDLE
var fuse_time_left = 45.0
var interaction_progress = 0.0
var active_actor = null

var target_mesh = null
var bomb_mesh = null
var beacon_light = null
var pulse_timer = 0.0

const COLOR_ARMED = Color(1.0, 0.15, 0.10, 1.0)
const COLOR_DEFUSED = Color(0.20, 0.85, 0.30, 1.0)

func _ready():
	name = "BombSite_" + site_id
	if not preview_only:
		add_to_group("bomb_sites")
	_build_visuals()

func _build_visuals():
	# Demolition Target Ordnance Crate
	var crate = MeshInstance.new()
	var cube = CubeMesh.new()
	cube.size = Vector3(1.6, 1.1, 1.2)
	crate.mesh = cube
	crate.translation = Vector3(0, 0.55, 0)
	var crate_mat = SpatialMaterial.new()
	crate_mat.albedo_color = Color(0.32, 0.28, 0.22)
	crate_mat.roughness = 0.9
	crate.material_override = crate_mat
	add_child(crate)
	target_mesh = crate

	# Bomb Mesh (hidden until planted)
	bomb_mesh = Spatial.new()
	bomb_mesh.name = "PlantedBomb"
	bomb_mesh.translation = Vector3(0, 1.1, 0)
	var pack = load("res://assets/objectives/original_bomb/tnt.glb").instance()
	preload("res://scripts/model_tools.gd").prepare_materials(pack)
	pack.scale = Vector3.ONE * 1.8
	bomb_mesh.add_child(pack)

	# Blinking Beacon Light
	beacon_light = OmniLight.new()
	beacon_light.light_color = COLOR_ARMED
	beacon_light.light_energy = 2.0
	beacon_light.omni_range = 6.0
	beacon_light.translation = Vector3(0, 0.3, 0)
	beacon_light.visible = false
	bomb_mesh.add_child(beacon_light)

	bomb_mesh.visible = false
	add_child(bomb_mesh)

func plant_bomb(planter):
	state = SiteState.ARMED
	fuse_time_left = fuse_duration
	interaction_progress = 0.0
	active_actor = null
	bomb_mesh.visible = true
	beacon_light.visible = true
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("confirm")
	emit_signal("bomb_planted", site_id, planter)
	print("[Demolition] Bomb planted at Site %s by %s! 45s to detonation!" % [site_id, planter.name])

func defuse_bomb(defuser):
	state = SiteState.DEFUSED
	interaction_progress = 0.0
	active_actor = null
	beacon_light.light_color = COLOR_DEFUSED
	beacon_light.visible = true
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_ui("fanfare")
	emit_signal("bomb_defused", site_id, defuser)
	print("[Demolition] Bomb at Site %s defused by %s! Axis win round!" % [site_id, defuser.name])

func detonate():
	state = SiteState.DETONATED
	beacon_light.visible = false
	bomb_mesh.visible = false
	var game = get_parent()
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_explosion(global_transform.origin)
	emit_signal("bomb_detonated", site_id)
	print("[Demolition] BOMB DETONATED at Site %s! Allies win round!" % site_id)

func _process(delta):
	if preview_only:
		return
	if state == SiteState.ARMED or state == SiteState.DEFUSING:
		fuse_time_left -= delta
		var prev_pulse = pulse_timer
		pulse_timer += delta
		# Ticking pulse frequency accelerates as fuse runs low
		var pulse_interval = 1.0 if fuse_time_left > 20.0 else (0.5 if fuse_time_left > 8.0 else 0.2)
		beacon_light.visible = fmod(pulse_timer, pulse_interval) < (pulse_interval * 0.5)
		if int(prev_pulse / pulse_interval) != int(pulse_timer / pulse_interval):
			var game = get_parent()
			if is_instance_valid(game) and is_instance_valid(game.audio_manager):
				game.audio_manager.play_bomb_tick(global_transform.origin)
		
		if fuse_time_left <= 0.0 and (not multiplayer.has_network_peer() or multiplayer.is_network_server()):
			fuse_time_left = 0.0
			detonate()

func update_interaction(player_node, is_holding_use, delta):
	if interaction_progress > 0.0 and (not is_instance_valid(active_actor) or int(active_actor.get("health")) <= 0):
		active_actor = null
		interaction_progress = 0.0
		if state == SiteState.DEFUSING: state = SiteState.ARMED
	if not is_instance_valid(player_node) or int(player_node.get("health")) <= 0:
		if active_actor == player_node:
			active_actor = null
			interaction_progress = 0.0
			if state == SiteState.DEFUSING: state = SiteState.ARMED
		return
	
	var p_pos = player_node.global_transform.origin
	var center = global_transform.origin
	var dist = Vector2(p_pos.x - center.x, p_pos.z - center.z).length()
	
	if dist > arm_radius or abs(p_pos.y - center.y) > 2.5:
		if active_actor == player_node:
			active_actor = null
			interaction_progress = 0.0
			if state == SiteState.DEFUSING: state = SiteState.ARMED
		return
	# One actor owns the hold. Nearby players cannot add progress once each
	# per frame or inherit a different player's unfinished action.
	if is_instance_valid(active_actor) and active_actor != player_node: return
	
	var team = str(player_node.get("team")) if player_node.get("team") else ("Allies" if player_node.name == "Player" else "Axis")
	var game = get_parent()
	if is_instance_valid(game) and player_node == game.player:
		var id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
		team = game.game_mode_manager.current_mode.get_player_team(id)
	elif player_node.has_method("get_network_peer_id"):
		team = game.game_mode_manager.current_mode.get_player_team(player_node.get_network_peer_id())
	
	# Allies plant at IDLE site
	if team == "Allies" and state == SiteState.IDLE:
		if is_holding_use:
			active_actor = player_node
			interaction_progress += delta
			if interaction_progress >= plant_duration:
				plant_bomb(player_node)
		else:
			if active_actor == player_node:
				interaction_progress = 0.0
				active_actor = null
	
	# Axis defuse at ARMED site
	elif team == "Axis" and (state == SiteState.ARMED or state == SiteState.DEFUSING):
		if is_holding_use:
			active_actor = player_node
			state = SiteState.DEFUSING
			interaction_progress += delta
			if interaction_progress >= defuse_duration:
				defuse_bomb(player_node)
		else:
			if active_actor == player_node:
				interaction_progress = 0.0
				state = SiteState.ARMED
				active_actor = null
