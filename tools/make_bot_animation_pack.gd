extends SceneTree
# Builds assets/characters/bot_animations.scn: every character clip bots/remote players can ask for,
# in ONE file, so console builds load it once (during the loading screen) instead of pulling 1-2 s
# animation chunk files in the middle of a fight (a 150 s PC match touched 17 of the 33 chunks).
#
# Run: godot --path . --no-window --script res://tools/make_bot_animation_pack.gd
# The clip set comes from the real code paths: CharacterActor._resolve_state_clip over every weapon,
# stance, aim, lean and state, plus the clip names bot_agent.gd/player.gd hard-code, plus a recorded
# match (logs/clip_usage.json) when present. Source chunk files are never modified.
const EXTRA_CLIPS = [
	"rifle_ras_mp_hitchest", "rifle_ras_mp_hitright", "rifle_ras_mp_hitstomach", "rifle_ras_mp_hitarmlft",
	"rifle_ras_mp_hitarmrht", "rifle_ras_mp_hitback", "rifle_ras_mp_hitleglft",
	"ras_xx_mv_run_a_fwd", "ras_xx_mv_run_a_fwd_helmetgrab", "ras_xx_mv_run_a_fwd_duck", "rac_xx_mv_run_aim_a_fwd",
	"ras_xx_dth_chest_01", "rifle_ras_mp_idle"]
const OUTPUT = "res://assets/characters/bot_animations.scn"
const LIST_OUTPUT = "res://assets/characters/bot_animation_clips.json"
var failures = []

func _init(): call_deferred("run")

func run():
	get_root().size = Vector2(960, 544)
	var library = get_root().get_node("AssetLibrary")
	var weapons_file = File.new()
	weapons_file.open("res://assets/weapons/catalog.json", File.READ)
	var catalog = JSON.parse(weapons_file.get_as_text()).result
	weapons_file.close()
	var weapons = catalog if catalog is Array else catalog.get("weapons", [])
	var actor = load("res://scripts/character_actor.gd").new()
	var uniform = library.uniforms[0]
	actor.uniform = uniform
	actor.weapon = weapons[0]
	get_root().add_child(actor)
	yield(self, "idle_frame")
	var clips = {}
	for clip in EXTRA_CLIPS: clips[clip] = true
	for weapon in weapons:
		actor.weapon = weapon
		for crouched in [false, true]:
			for aiming in [false, true]:
				for lean in [-1.0, 0.0, 1.0]:
					for moving in [false, true]:
						actor.crouched = crouched
						actor.aiming = aiming
						actor.lean_amount = lean
						actor.moving = moving
						actor.clip_cache.clear()
						for state in ["idle", "walk", "run", "fire", "reload", "melee", "jump"]:
							clips[actor._resolve_state_clip(state)] = true
	var usage = File.new()
	if usage.open("res://logs/clip_usage.json", File.READ) == OK:
		var recorded = JSON.parse(usage.get_as_text()).result
		usage.close()
		if recorded is Dictionary:
			for clip in recorded: clips[clip] = true
	actor.queue_free()
	var names = clips.keys()
	names.sort()
	var root = Node.new()
	root.name = "BotAnimations"
	var player = AnimationPlayer.new()
	player.name = "AnimationPlayer"
	root.add_child(player)
	player.owner = root
	var missing = []
	var chunks = {}
	for clip in names:
		if not library.character_index.has(clip):
			missing.append(clip)
			continue
		chunks[library.character_index[clip]] = true
		var animation = library.character_animation(clip)
		if animation == null:
			missing.append(clip)
			continue
		# A detached copy: saving the imported sub-resource would make the pack depend on its chunk scene.
		player.add_animation(clip, animation.duplicate())
	var scene = PackedScene.new()
	var error = scene.pack(root)
	if error == OK: error = ResourceSaver.save(OUTPUT, scene, ResourceSaver.FLAG_COMPRESS)
	var list = File.new()
	list.open(LIST_OUTPUT, File.WRITE)
	list.store_string(JSON.print({"clips": player.get_animation_list(), "source_chunks": chunks.keys().size(), "missing": missing}, "  "))
	list.close()
	var size = 0
	var file = File.new()
	if file.open(OUTPUT, File.READ) == OK:
		size = file.get_len()
		file.close()
	print("BOTPACK clips ", player.get_animation_list().size(), " of ", names.size(), " requested, chunks ", chunks.keys().size(), " bytes ", size, " save_error ", error, " missing ", missing)
	root.free()
	quit(0 if error == OK and missing.empty() else 1)
