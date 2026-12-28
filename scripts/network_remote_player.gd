extends KinematicBody

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const CharacterActor = preload("res://scripts/character_actor.gd")
const ServerActor = preload("res://scripts/server_actor.gd")
var actor
var bot_replica = false
var bot_run_clip = ""
var collider = null
var health = 100
var max_health = 100
var target_position = Vector3.ZERO
var target_yaw = 0.0
var target_pitch = 0.0
var target_moving = false
var target_sprinting = false
var target_aiming = false
var peer_id = 0
var grenade_phase=""
var stance_shape_updates=0
var game
var uniform_index = -1
var weapon_index = -1
var death_timer = 0.0
var team = "DM"
var spawn_position = Vector3.ZERO
var spawn_yaw = 0.0
var snapshot_buffer = []
var footstep_distance = 0.0
const INTERPOLATION_DELAY_MSEC = 100
const MAX_BUFFER_SIZE = 25

func configure(id, uniform, weapon, initial_state):
	uniform_index=int(initial_state.get("uniform",0))
	weapon_index=int(initial_state.get("visual_weapon",initial_state.get("weapon",0)))
	peer_id = id
	name = "RemotePlayer_%d" % id
	collision_layer = 4
	collision_mask = 1
	var capsule = CapsuleShape.new()
	capsule.radius = 0.36
	capsule.height = 1.0
	var shape = CollisionShape.new()
	shape.shape = capsule
	collider = shape
	shape.rotation_degrees.x = 90
	add_child(shape)
	actor = Spatial.new()
	actor.set_script(ServerActor if is_instance_valid(game) and game.dedicated_server else CharacterActor)
	actor.uniform = uniform
	actor.weapon = weapon
	actor.translation.y = -0.8
	add_child(actor)
	throttled = actor.get("throttle_hidden_animation") == true
	spawn_position = initial_state.get("position", Vector3.ZERO)
	spawn_yaw = float(initial_state.get("yaw", 0.0))
	apply_state(initial_state, true)

func apply_state(state, immediate = false):
	apply_values(state.get("position", translation), float(state.get("yaw", rotation.y)), float(state.get("pitch", 0.0)), float(state.get("lean", 0.0)),
		bool(state.get("moving", false)), bool(state.get("sprinting", false)), bool(state.get("aiming", false)), bool(state.get("crouched", false)),
		int(state.get("uniform", uniform_index if uniform_index >= 0 else 0)), int(state.get("visual_weapon", state.get("weapon", weapon_index if weapon_index >= 0 else 0))),
		str(state.get("team", team)), str(state.get("run_clip", "")), str(state.get("grenade_phase", "")), immediate)

# Runs 20 times a second for every other soldier in the match.
func apply_values(pos, yaw, pitch, lean, moving, sprinting, aiming, crouched, next_uniform, next_weapon, next_team, next_clip, next_phase, immediate):
	if next_uniform != uniform_index and is_instance_valid(game):
		uniform_index = clamp(next_uniform, 0, game.player.uniforms.size()-1)
		actor.load_uniform(game.player.uniforms[uniform_index])
	if next_weapon != weapon_index and is_instance_valid(game):
		weapon_index = clamp(next_weapon, 0, game.weapons.size()-1)
		actor.set_weapon(game.weapons[weapon_index])
		seen_action = "?"
	if bot_replica and next_clip != bot_run_clip:
		bot_run_clip = next_clip
		seen_action = "?"
	target_position = pos
	target_yaw = yaw
	team = next_team
	# With two snapshots waiting, playback applies all of this at the right moment; until then use the newest directly.
	if immediate or snapshot_buffer.size() < 2:
		target_pitch = pitch
		target_moving = moving
		target_sprinting = sprinting
		target_aiming = aiming
		actor.crouched = crouched
		actor.lean_amount = lean
		actor.aiming = aiming and not _holds_grenade()
		actor.look_pitch = pitch
		seen_action = "?"
	if crouched != shape_crouched:
		shape_crouched = crouched
		collider.shape.height = 0.4 if crouched else 1.0
		collider.translation.y = -0.3 if crouched else 0.0
		stance_shape_updates += 1

	if immediate:
		snapshot_buffer.clear()
		pair_b = null
		translation = pos
		rotation.y = yaw
		actor.moving = moving
		actor.sprinting = sprinting
		_play_locomotion("walk" if moving and not sprinting else ("run" if sprinting else "idle"))
	else:
		# Played snapshots are filled in again: building 600 new ones a second is expensive on the Vita.
		var entry = spare_snapshot
		spare_snapshot = null
		if entry == null: entry = {}
		entry.time = OS.get_ticks_msec()
		entry.pos = pos
		entry.yaw = yaw
		entry.pitch = pitch
		entry.moving = moving
		entry.sprinting = sprinting
		entry.aiming = aiming
		entry.crouched = crouched
		entry.lean = lean
		snapshot_buffer.append(entry)
		if snapshot_buffer.size() > MAX_BUFFER_SIZE: _drop_oldest_snapshot()

	if bot_replica and next_phase != grenade_phase:
		grenade_phase = next_phase
		if grenade_phase == "throw" or grenade_phase == "recover": actor.play_state("fire")
		elif grenade_phase == "windup": actor.play_state("idle")

func _holds_grenade():
	return str(actor.weapon.get("id", "")).begins_with("grenade")

func _drop_oldest_snapshot():
	spare_snapshot = snapshot_buffer.pop_front()
	pair_b = null # the pair being played may be the one that is about to be reused

func take_hit(amount, attacker = null):
	if health <= 0:
		return false
	if is_instance_valid(attacker) and is_instance_valid(game) and game.game_mode_manager.current_mode_id == "campaign": amount = game.game_mode_manager.current_mode.soften(amount)
	health = max(0, health - int(amount))
	if health == 0:
		death_timer = 12.0
		collision_layer = 0
		collision_mask = 0
		if is_instance_valid(collider):
			collider.set_deferred("disabled", true)
		actor.death_locked = true
		actor.play_clip("ras_xx_dth_chest_01", false)
	else:
		actor.play_clip("rifle_ras_mp_hitchest", false)
	return true

func get_network_peer_id():
	return peer_id

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var started = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.remote_actor.process", OS.get_ticks_usec()-started)

# The pair of snapshots being played back, unpacked once: most frames only move between the same two.
var pair_a = null
var pair_b = null
var pair_start = 0
var pair_end = 0
var pair_span = 1.0
var pair_velocity = null
var pair_from = Vector3.ZERO
var pair_to = Vector3.ZERO
var pair_yaw = 0.0
var pair_turn = 0.0
var pair_looks_still = false # pitch and lean are the same in both
var pair_same = false
var pair_still = false # nothing changes between the two and they have been applied
var seen_action = "?"
var frames_waited = 0
var throttled = false
var shape_crouched = false
var spare_snapshot = null

func _use_pair(s0, s1):
	pair_a = s0
	pair_b = s1
	pair_start = s0.time
	pair_end = s1.time
	pair_span = max(1.0, float(s1.time - s0.time))
	pair_velocity = null # only needed when the next snapshot is late
	pair_from = s0.pos
	pair_to = s1.pos
	pair_yaw = s0.yaw
	pair_turn = lerp_angle(pair_yaw, s1.yaw, 1.0) - pair_yaw
	pair_looks_still = s0.pitch == s1.pitch and s0.lean == s1.lean
	pair_same = pair_looks_still and pair_from == pair_to and pair_yaw == s1.yaw
	if pair_looks_still:
		target_pitch = s1.pitch
		actor.look_pitch = target_pitch
		actor.lean_amount = s1.lean
	pair_still = false
	if actor.crouched != s1.crouched: actor.crouched = s1.crouched
	if target_moving != s1.moving or target_sprinting != s1.sprinting or target_aiming != s1.aiming: seen_action = "?"
	target_moving = s1.moving
	target_sprinting = s1.sprinting
	target_aiming = s1.aiming

func _profile_body_process(delta):
	if health <= 0:
		death_timer -= delta
		return
	if throttled:
		# Playback follows the clock, so a soldier who is off screen or a few pixels tall can skip frames without falling behind.
		frames_waited += 1
		if frames_waited < (3 if actor.budget_culled else (2 if actor.camera_distance_squared > 1600.0 else 1)): return
		frames_waited = 0
	var render_time = OS.get_ticks_msec() - INTERPOLATION_DELAY_MSEC
	while snapshot_buffer.size() > 2 and snapshot_buffer[1].time < render_time: _drop_oldest_snapshot()

	var prior_position = translation
	var interpolated = false
	if snapshot_buffer.size() >= 2:
		if pair_b != snapshot_buffer[1] or pair_a != snapshot_buffer[0]: _use_pair(snapshot_buffer[0], snapshot_buffer[1])
		if render_time >= pair_start:
			interpolated = true
			if not pair_still:
				if render_time <= pair_end:
					var alpha = float(render_time - pair_start) / pair_span
					transform = Transform(Basis(Vector3.UP, pair_yaw + pair_turn * alpha), pair_from.linear_interpolate(pair_to, alpha))
					if not pair_looks_still:
						target_pitch = lerp(pair_a.pitch, pair_b.pitch, alpha)
						actor.look_pitch = target_pitch
						actor.lean_amount = lerp(pair_a.lean, pair_b.lean, alpha)
				else:
					# Keep the newest pair for bounded extrapolation, then hold during
					# packet gaps instead of running away or easing backwards.
					if pair_velocity == null:
						pair_velocity = (pair_to - pair_from) / (pair_span * 0.001)
						if pair_velocity.length_squared() > 81.0: pair_velocity = pair_velocity.normalized() * 9.0
					set_replica_pose(pair_to + pair_velocity * min(float(render_time - pair_end), 120.0) * 0.001, pair_b.yaw)
					target_pitch = pair_b.pitch
					actor.look_pitch = target_pitch
					actor.lean_amount = pair_b.lean
				pair_still = pair_same

	if not interpolated:
		set_replica_pose(translation.linear_interpolate(target_position,1.0-exp(-delta*14.0)),lerp_angle(rotation.y,target_yaw,1.0-exp(-delta*14.0)))
		actor.look_pitch = target_pitch
		seen_action = "?"

	if actor.action != seen_action or not actor.animation.is_playing():
		actor.moving = target_moving
		actor.sprinting = target_sprinting
		actor.aiming = target_aiming and not _holds_grenade()
		if actor.action in ["", "preview"] or not actor.animation.is_playing():
			_play_locomotion("walk" if target_moving and not target_sprinting else ("run" if target_sprinting else "idle"))
		seen_action = actor.action
	if target_moving and is_instance_valid(game) and is_instance_valid(game.audio_manager):
		footstep_distance += Vector2(translation.x - prior_position.x, translation.z - prior_position.z).length()
		var step_length = 0.98 if target_sprinting else 0.76
		if footstep_distance >= step_length:
			footstep_distance = fmod(footstep_distance, step_length)
			var surface = game.recovered_map.metadata.get("footstep_surface", "concrete") if game.map_active else "concrete"
			game.audio_manager.play_footstep(surface, global_transform.origin, false, target_sprinting)
	else:
		footstep_distance = 0.0

func respawn_at(position, yaw):
	health = max_health
	death_timer = 0.0
	collision_layer = 4
	collision_mask = 1
	if is_instance_valid(collider):
		collider.set_deferred("disabled", false)
	translation = position
	rotation.y = yaw
	target_position = position
	target_yaw = yaw
	snapshot_buffer.clear()
	pair_b = null
	seen_action = "?"
	actor.death_locked = false
	actor.action = ""
	actor.play_state("idle")

func _play_locomotion(state):
	if bot_replica and target_moving and bot_run_clip in actor.available:
		if actor.current_clip != bot_run_clip or not actor.animation.is_playing():
			actor.play_clip(bot_run_clip, true)
	else:
		actor.play_state(state)

func set_replica_pose(position,yaw):
	# Reassigning identical transforms dirties the native skeleton/physics
	# hierarchy even when a remote player is standing still or packets stop.
	if translation.distance_squared_to(position)>0.00000001 or abs(rotation.y-yaw)>0.00001:
		transform = Transform(Basis(Vector3.UP, yaw), position)
