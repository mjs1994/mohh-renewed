extends Spatial

var arms_animation
var gun_animation
var arms_skeleton
var gun_skeleton
var attachment
var aiming = false
var moving = false
var automated = false

func find_type(node, type_name):
	if node.is_class(type_name):
		return node
	for child in node.get_children():
		var result = find_type(child, type_name)
		if result:
			return result
	return null

func _ready():
	var arms = load("res://assets/animated/thompson/arms.glb").instance()
	add_child(arms)
	arms_skeleton = find_type(arms, "Skeleton")
	arms_animation = find_type(arms, "AnimationPlayer")
	attachment = BoneAttachment.new()
	attachment.bone_name = "JO_object_R"
	arms_skeleton.add_child(attachment)
	var gun = load("res://assets/animated/thompson/gun.glb").instance()
	attachment.add_child(gun)
	gun_skeleton = find_type(gun, "Skeleton")
	gun_animation = find_type(gun, "AnimationPlayer")
	for clip in ["idle", "aim_idle", "run"]:
		arms_animation.get_animation(clip).loop = true
	arms_animation.play("idle")
	arms_animation.advance(0)
	gun_animation.play("idle")
	gun_animation.advance(0)
	# Source arm rig is in character space, with eyes about 1.62 m above origin.
	translation = Vector3(0, -1.57, 0)

func fire():
	if not can_fire():
		return
	arms_animation.play("aim_fire" if aiming else "fire")
	arms_animation.advance(0)
	gun_animation.play("fire")
	gun_animation.advance(0)

func can_fire():
	return arms_animation.current_animation != "reload" and arms_animation.current_animation != "melee"

func reload():
	if not can_fire():
		return
	arms_animation.play("reload")
	gun_animation.play("reload")
	arms_animation.advance(0)
	gun_animation.advance(0)

func melee():
	if can_fire():
		arms_animation.play("melee")

func fidget():
	if can_fire():
		arms_animation.play("fidget")
		gun_animation.play("fidget")

func set_aiming(value):
	if aiming == value:
		return
	aiming = value
	if can_fire():
		arms_animation.play("sightsin" if aiming else "sightsout")

func set_moving(value):
	moving = value

func _process(_delta):
	if automated:
		return
	var idle_clip = "aim_idle" if aiming else ("run" if moving else "idle")
	if not arms_animation.is_playing() or arms_animation.current_animation in ["idle", "aim_idle", "run"]:
		if arms_animation.current_animation != idle_clip or not arms_animation.is_playing():
			arms_animation.play(idle_clip, 0.06)
	if not gun_animation.is_playing():
		gun_animation.play("idle")
