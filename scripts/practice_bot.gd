extends KinematicBody

const CharacterActor = preload("res://scripts/character_actor.gd")

var actor
var collider
var max_health = 100
var health = 100
var is_dead = false
var reset_timer = 0.0
var hit_reactions = ["rifle_ras_mp_hitchest", "rifle_ras_mp_hitright", "rifle_ras_mp_hitstomach", "rifle_ras_mp_hitarmlft"]
var reaction_index = 0

func _ready():
	name = "PracticeBot"
	collision_layer = 1 | 4 # Layer 1: Movement, Layer 3: Hitbox / Weapon Raycast
	collision_mask = 1

	collider = CollisionShape.new()
	var capsule = CapsuleShape.new()
	capsule.radius = 0.32
	capsule.height = 1.0
	collider.shape = capsule
	collider.rotation_degrees.x = 90
	collider.translation.y = 0.0
	add_child(collider)

	var library = get_node("/root/AssetLibrary")
	var uniforms = library.uniforms
	var chosen_uniform = uniforms[0]
	for u in uniforms:
		if u.get("id") == "MGgermanInfantry":
			chosen_uniform = u
			break

	var chosen_weapon = {}
	var file = File.new()
	if file.open("res://assets/weapons/catalog.json", File.READ) == OK:
		var weapons = JSON.parse(file.get_as_text()).result
		file.close()
		for w in weapons:
			if w.get("id") == "rifle_karabiner_gun_geo":
				chosen_weapon = w
				break

	actor = Spatial.new()
	actor.set_script(CharacterActor)
	actor.uniform = chosen_uniform
	actor.weapon = chosen_weapon
	actor.translation.y = -0.8
	add_child(actor)

func take_hit(amount = 34, attacker = null):
	if is_dead:
		return false
	health -= amount
	if health <= 0:
		is_dead = true
		reset_timer = 3.5
		collision_layer = 0
		collision_mask = 0
		if is_instance_valid(collider):
			collider.set_deferred("disabled", true)
		actor.play_clip("ras_xx_dth_chest_01", false)

		var game = get_parent()
		if is_instance_valid(game):
			var killer_id = 0
			if is_instance_valid(attacker):
				if attacker == game.player:
					killer_id = 1
				elif "bot_id" in attacker:
					killer_id = int(attacker.bot_id)

			var is_dm = false
			if is_instance_valid(game.get("game_mode_manager")) and is_instance_valid(game.game_mode_manager.current_mode):
				var gm = game.game_mode_manager.current_mode
				is_dm = (gm.mode_id == "dm")
				if gm.has_method("on_player_killed"):
					gm.on_player_killed(killer_id, 0, false)

			if not is_dm and is_instance_valid(game.network_session):
				if killer_id != 0:
					game.network_session.ensure_score(killer_id)
					game.network_session.scores[killer_id]["kills"] = game.network_session.scores[killer_id].get("kills", 0) + 1
					game.network_session.scores[killer_id]["score"] = game.network_session.scores[killer_id].get("score", 0) + 100
				game.network_session.broadcast_scores()
	else:
		var clip = hit_reactions[reaction_index % hit_reactions.size()]
		reaction_index += 1
		actor.play_clip(clip, false)
	return true

func _process(delta):
	if is_dead:
		reset_timer -= delta
		if reset_timer <= 0.0:
			is_dead = false
			health = max_health
			collision_layer = 1 | 4
			collision_mask = 1
			if is_instance_valid(collider):
				collider.set_deferred("disabled", false)
			actor.play_state("idle")
