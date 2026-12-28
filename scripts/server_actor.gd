extends "res://scripts/character_actor.gd"

# Gameplay metadata without meshes, skeleton attachments or animation tracks.
# Native headless rendering backends cannot evaluate the visual actor pipeline.
func _ready():
	add_to_group("character_actors")
	animation=AnimationPlayer.new()
	add_child(animation)
	available=get_node("/root/AssetLibrary").character_index.keys()

func load_uniform(selected):
	uniform=selected

func set_weapon(selected):
	weapon=selected

func play_state(state):
	current_clip=state_clip(state)
	action="" if state in ["idle","walk","run"] else state

func play_clip(clip,_looping=true):
	current_clip=clip
	action="preview"

func get_muzzle_position():
	return get_parent().global_transform.origin+Vector3(0,0.25 if crouched else 0.45,0)

func _process(_delta):
	pass
