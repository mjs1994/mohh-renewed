extends Spatial

var preview_only = false

# Infiltration (Capture the Flag) Base and Flag Actor
# Handles flag state machine (AT_BASE, CARRIED, DROPPED), attachments to players, and capture triggers.

signal flag_taken(team, carrier)
signal flag_dropped(team, position)
signal flag_returned(team)
signal flag_captured(scoring_team, carrier)

enum FlagState {
	HOME,
	CARRIED,
	DROPPED
}

export var team = "Allies" # "Allies" or "Axis"
var state = FlagState.HOME
var carrier = null
var drop_timer = 0.0
const DROP_TIMEOUT = 30.0 # Flag returns home after 30s unattended

var flag_node = null
var flag_model = null
var home_position = Vector3.ZERO
var flag_home_offset = Vector3.ZERO
var flag_home_yaw = 0.0

const ORIGINAL_ALLIES = preload("res://assets/objectives/original_flags/ctf_blue.glb")
const ORIGINAL_AXIS = preload("res://assets/objectives/original_flags/ctf_red.glb")

func _ready():
	name = "FlagBase_" + team
	if not preview_only:
		add_to_group("flag_bases")
	home_position = global_transform.origin
	_build_visuals()

func _build_visuals():
	flag_node = Spatial.new()
	flag_node.name = "Flag_" + team
	add_child(flag_node)
	flag_node.translation = flag_home_offset
	flag_node.rotation.y = flag_home_yaw
	# Original CTF pole, cloth and insignia at source scale/origin. No added
	# pedestal, plain-colour banner or beacon. Smaller source variants are
	# recovered separately; their original gameplay role remains unverified.
	flag_model = (ORIGINAL_ALLIES if team == "Allies" else ORIGINAL_AXIS).instance()
	flag_model.name = "OriginalFlagModel"
	flag_node.add_child(flag_model)
	preload("res://scripts/texture_policy.gd").apply(flag_model)

func get_audio():
	var p = get_parent()
	if is_instance_valid(p) and "audio_manager" in p and is_instance_valid(p.audio_manager):
		return p.audio_manager
	return null

func return_to_base():
	if state == FlagState.CARRIED and is_instance_valid(carrier):
		detach_from_carrier()
	state = FlagState.HOME
	carrier = null
	drop_timer = 0.0
	flag_node.visible = true
	flag_node.translation = flag_home_offset
	flag_node.rotation = Vector3(0, flag_home_yaw, 0)
	var audio = get_audio()
	if audio:
		audio.play_ui("confirm")
	emit_signal("flag_returned", team)
	print("[Infiltration] %s flag has returned to base!" % team)

func grab_flag(new_carrier):
	if state == FlagState.CARRIED and carrier == new_carrier:
		return
	if is_instance_valid(carrier):
		detach_from_carrier()
	state = FlagState.CARRIED
	carrier = new_carrier
	drop_timer = 0.0
	flag_node.visible = true
	var audio = get_audio()
	if audio:
		audio.play_ui("select")
	emit_signal("flag_taken", team, carrier)
	print("[Infiltration] %s flag taken by %s!" % [team, carrier.name])

func drop_flag(drop_position):
	if state != FlagState.CARRIED:
		return
	detach_from_carrier()
	state = FlagState.DROPPED
	carrier = null
	drop_timer = DROP_TIMEOUT
	flag_node.visible = true
	flag_node.global_transform.origin = drop_position + Vector3(0, 0.05, 0)
	flag_node.rotation = Vector3.ZERO
	emit_signal("flag_dropped", team, drop_position)
	print("[Infiltration] %s flag dropped at %s!" % [team, str(drop_position)])

func detach_from_carrier():
	carrier = null

func _process(delta):
	if preview_only:
		return
	if multiplayer.has_network_peer() and not multiplayer.is_network_server():
		if state == FlagState.CARRIED and is_instance_valid(carrier):
			flag_node.global_transform.origin = carrier.global_transform.origin+carrier.global_transform.basis.xform(Vector3(0,-0.40,0.24))
			flag_node.rotation = Vector3(0,carrier.rotation.y+deg2rad(15),deg2rad(-10))
		elif state == FlagState.DROPPED: flag_node.rotate_y(delta*1.5)
		return
	if state == FlagState.CARRIED:
		if not is_instance_valid(carrier) or int(carrier.get("health")) <= 0:
			var drop_pos = carrier.global_transform.origin if is_instance_valid(carrier) else flag_node.global_transform.origin
			drop_flag(drop_pos)
		else:
			# Attach flag firmly behind carrier's torso
			var back_offset = carrier.global_transform.basis.xform(Vector3(0, -0.40, 0.24))
			flag_node.global_transform.origin = carrier.global_transform.origin + back_offset
			flag_node.rotation = Vector3(0, carrier.rotation.y + deg2rad(15), deg2rad(-10))
	elif state == FlagState.DROPPED:
		drop_timer -= delta
		# Subtle vertical floating bob / beacon rotation
		flag_node.rotate_y(delta * 1.5)
		if drop_timer <= 0.0:
			return_to_base()

func check_interaction(player_node, player_team, enemy_flag_base):
	if not is_instance_valid(player_node) or int(player_node.get("health")) <= 0:
		return
	
	var player_pos = player_node.global_transform.origin
	var flag_pos = flag_node.global_transform.origin
	var base_pos = global_transform.origin
	
	# Touch radius
	var touch_radius = 2.2
	
	# Case 1: Enemy player touches this flag (at base or dropped) -> Pickup!
	if player_team != team and state != FlagState.CARRIED:
		var dist_to_flag = Vector2(player_pos.x - flag_pos.x, player_pos.z - flag_pos.z).length()
		if dist_to_flag < touch_radius and abs(player_pos.y - flag_pos.y) < 2.5:
			grab_flag(player_node)
			return
	
	# Case 2: Friendly player touches dropped flag -> Return home!
	if player_team == team and state == FlagState.DROPPED:
		var dist_to_dropped = Vector2(player_pos.x - flag_pos.x, player_pos.z - flag_pos.z).length()
		if dist_to_dropped < touch_radius and abs(player_pos.y - flag_pos.y) < 2.5:
			return_to_base()
			return
	
	# Case 3: Player carries enemy flag to this base while this flag is HOME -> CAPTURE!
	if player_team == team and state == FlagState.HOME and is_instance_valid(enemy_flag_base):
		if enemy_flag_base.carrier == player_node:
			var dist_to_home = Vector2(player_pos.x - base_pos.x, player_pos.z - base_pos.z).length()
			if dist_to_home < touch_radius + 0.5:
				# Capture scored!
				enemy_flag_base.return_to_base()
				var audio = get_audio()
				if audio:
					audio.play_ui("fanfare")
				emit_signal("flag_captured", team, player_node)
				print("[Infiltration] %s captured the enemy flag!" % team)
