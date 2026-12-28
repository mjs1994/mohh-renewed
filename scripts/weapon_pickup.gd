extends Spatial



const ModelTools = preload("res://scripts/model_tools.gd")

var game

var drop_id = -1

var weapon_index = 0

var weapon_name = "Weapon"



func configure(owner, id, index, position):

	game = owner

	drop_id = int(id)

	weapon_index = clamp(int(index), 0, game.weapons.size() - 1)

	weapon_name = game.weapons[weapon_index].get("name", "Weapon")

	translation = position

	var from = position + Vector3(0, 2.0, 0)

	var to = position - Vector3(0, 20.0, 0)

	var excluded = [game.player, game.practice_bot]

	if is_instance_valid(game.network_session):

		excluded += game.network_session.remote_players.values()

	var ground = get_world().direct_space_state.intersect_ray(from, to, excluded, 1 | 2)

	if ground:

		translation.y = ground.position.y + 0.025

	var visual = game.weapon_model_copy(game.weapons[weapon_index].path)

	if visual:

		visual.name = "DroppedWeapon"

		visual.scale = Vector3.ONE

		visual.rotation_degrees.x = 0

		add_child(visual)

		var bounds = ModelTools.gather_bounds(visual)

		if bounds[1]:

			visual.translation.y -= bounds[0].position.y

	var glow = preload("res://scripts/pickup_glow.gd").new()
	glow.tint = Color.white
	glow.radius = 0.65
	add_child(glow)
	glow.translation.y = -0.01
	add_to_group("weapon_pickups")



var lifetime = 60.0



func _process(delta):

	rotation.y += delta * 0.45

	lifetime -= delta

	if lifetime <= 0.0:

		if is_instance_valid(game) and game.has_method("remove_weapon_pickup"):

			game.remove_weapon_pickup(drop_id)

		else:

			queue_free()

	elif lifetime <= 5.0:

		visible = fmod(lifetime, 0.4) > 0.15

