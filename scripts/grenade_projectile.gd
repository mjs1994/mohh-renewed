extends RigidBody

const ModelTools = preload("res://scripts/model_tools.gd")
const Throw = preload("res://scripts/grenade_throw.gd")
var game
var grenade_id = -1
var owner_peer_id = 0
var has_landed=false
var weapon_index = 0
var fuse = 3.2
var detonated = false
var cooked_in_hand = false
var bot_owned = false
var source_bot = null
const MAX_SPIN = 2.0
var bounce_cooldown = 0.0
var warned = false # somebody shouted
var flight_velocity = Vector3.ZERO # before the physics step that may hit something
var sweep_shape = SphereShape.new()
var previous_physics_position = Vector3.ZERO
var sweep_ready = false
var back = 0.35 # of the speed into a surface
var started = false

func configure(owner, id, owner_id, index, position, launch_velocity):
	game = owner
	grenade_id = int(id)
	owner_peer_id = int(owner_id)
	weapon_index = int(index)
	translation = position
	previous_physics_position = position
	sweep_shape.radius = 0.10
	sweep_ready = true
	var visual = game.weapon_model_copy(game.weapons[weapon_index].path)
	if visual:
		visual.scale = Vector3.ONE
		add_child(visual)
	var collision = CollisionShape.new()
	var sphere = SphereShape.new()
	sphere.radius = 0.10
	collision.shape = sphere
	add_child(collision)
	mass = 0.45
	gravity_scale = Throw.GRAVITY / float(ProjectSettings.get_setting("physics/3d/default_gravity"))
	linear_damp = 0.0
	continuous_cd = true
	angular_damp = 1.2
	collision_layer = 0
	# Layer 1 is movement collision (including invisible windows/aircraft
	# blockers). Layer 2 follows the rendered scenery triangles.
	collision_mask = 2
	contacts_reported = 4
	contact_monitor = true
	var mat = PhysicsMaterial.new()
	back = Throw.bounce(game.weapons[weapon_index].get("id", ""))
	mat.bounce = back
	mat.friction = Throw.SLIDE
	physics_material_override = mat
	connect("body_entered", self, "_on_body_entered")
	add_to_group("active_grenades")
	linear_velocity = launch_velocity
	angular_velocity = Vector3(rand_range(-1, 1), rand_range(-1, 1), rand_range(-1, 1)).normalized() * rand_range(0.8, 1.4)

func _integrate_forces(state):
	for index in range(state.get_contact_count()):
		if state.get_contact_local_normal(index).y>0.5: has_landed=true
	if not started: # half a step of gravity back, or a console's long steps would shorten the throw
		started = true
		state.linear_velocity -= state.total_gravity * state.step * 0.5
	# Recover a missed contact, then check the next step before Bullet moves.
	if sweep_ready:
		_sweep_motion(state, previous_physics_position, state.transform.origin - previous_physics_position)
		_sweep_motion(state, state.transform.origin, (state.linear_velocity + state.total_gravity * state.step) * state.step)
	previous_physics_position = state.transform.origin
	if state.angular_velocity.length_squared() > MAX_SPIN * MAX_SPIN:
		state.angular_velocity = state.angular_velocity.normalized() * MAX_SPIN
	flight_velocity = state.linear_velocity

func _sweep_motion(state, start, motion):
	if motion.length_squared() < 0.000001: return
	var query = PhysicsShapeQueryParameters.new()
	query.set_shape(sweep_shape)
	query.transform = Transform(Basis(), start)
	query.collision_mask = collision_mask
	query.exclude = get_collision_exceptions() + [self]
	var space = state.get_space_state()
	var travel = space.cast_motion(query, motion)
	if travel.size() != 2 or travel[0] >= 1.0: return
	query.transform.origin = start + motion * travel[1]
	query.margin = 0.005
	var contact = space.get_rest_info(query)
	var normal = -motion.normalized() if contact.empty() else contact.normal
	var corrected = state.transform
	corrected.origin = start + motion * travel[0] + normal * 0.005
	state.transform = corrected
	if state.linear_velocity.dot(normal) < 0.0:
		var body = instance_from_id(contact.collider_id) if contact.has("collider_id") else null
		_play_bounce(body, corrected.origin, abs(state.linear_velocity.dot(normal)))
		state.linear_velocity = Throw.rebound(state.linear_velocity, normal, back)

func _process(delta):
	if detonated:
		return
	if bounce_cooldown > 0.0:
		bounce_cooldown -= delta
	fuse -= delta
	if fuse <= 0.0:
		detonated = true
		if game.network_session.active:
			if multiplayer.is_network_server():
				game.network_session.detonate_grenade(self)
			else:
				game.network_session.grenade_expired(self)
		else:
			game.detonate_local_grenade(self)

func _on_body_entered(body):
	# The hit's strength is how much it changed the flight (1.5 times the speed into the surface), not how fast the grenade rolls on.
	_play_bounce(body, global_transform.origin, (linear_velocity - flight_velocity).length() / 1.5)

func _play_bounce(body, position, impact_speed):
	if detonated or bounce_cooldown > 0.0:
		return
	if impact_speed < 0.8:
		return
	bounce_cooldown = 0.12
	if not warned and is_instance_valid(game) and is_instance_valid(game.get("voices")):
		warned = true
		game.voices.grenade_down(position)
	var surface = "concrete"
	if is_instance_valid(body):
		if body.has_meta("impact_surface"):
			surface = str(body.get_meta("impact_surface"))
		elif body.has_method("get_surface_type"):
			surface = body.get_surface_type()
		elif "surface_type" in body:
			surface = body.surface_type
	if is_instance_valid(game) and is_instance_valid(game.audio_manager):
		game.audio_manager.play_grenade_bounce(position, surface, impact_speed)
