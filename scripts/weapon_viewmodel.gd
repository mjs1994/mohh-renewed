extends Spatial

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

signal grenade_released(position)
signal reload_audio_event(weapon_id, phase)

const ModelTools = preload("res://scripts/model_tools.gd")
const MuzzleFlashScript = preload("res://scripts/muzzle_flash.gd")
var empty_clip_plates
var sleep_unequipped = OS.get_name() in ["Vita", "PSVita", "Switch"]
var equipped = true
var dormant = false
var dormant_animation_activity = []
var weapon = {}
var uniform = {}
var arms_animation
var gun_animation
var arms_skeleton
var gun_skeleton
var attachment
var muzzle_attachment
var muzzle_flash
var aiming = false
var moving = false
var sprinting = false
var automated = false
var pose_offset = Vector3(0.08, -0.12, 0)
var fidget_timer = 0.0
var firing_timer = 0.0
const FIDGET_INTERVAL = 30.0
const VIEWMODEL_SCALE = 0.35
var crouched = false
var procedural_crouch = 0.0
var fire_audio_cursor = -1
const SHOTGUN_PUMP_TIMES = [0.35, 0.56]
var custom_ads_offset = Vector3.ZERO
var ads_walk_phase = 0.0
var ads_sway_weight = 0.0
var grenade_state = "idle"
var grenade_throw_requested = false
var grenade_did_release = false
var grenade_underhand = false
var grenade_visual
var reload_audio_cursor = -1
var reload_audio_events = []
var shotgun_close_pending = false
var shotgun_close_cursor = 0
var shotgun_insert_pending = false
const RELOAD_FRACTIONS = {
	"smg_thompson_gun_geo": [[0.0, "0"], [0.18, "1"], [0.40, "2"], [0.64, "3"], [0.82, "4"]],
	"rifle_m1_gun_geo": [[0.0, "0"], [0.16, "1"], [0.40, "2"], [0.65, "3"], [0.82, "4"]],
	"rifle_karabiner_gun_geo": [[0.02, "Bolt_Open"], [0.62, "Bullet_Lock"], [0.84, "Bolt_Closed"]],
	"rifle_gewehrScoped_gun_geo": [[0.0, "Clip_Out"], [0.42, "Clip_In"], [0.64, "Bolt_Back"], [0.82, "Bolt_Forward"]],
	"rifle_enfieldScoped_gun_geo": [[0.0, "0"], [0.18, "1"], [0.40, "2"], [0.65, "3"], [0.82, "4"]],
	"pistol_p08_gun_geo": [[0.0, "01"], [0.35, "02"], [0.60, "03"], [0.82, "04"]]
}
# Provisional markers from recovered magazine/bolt motion, not original audio metadata.
# Provisional clip markers; Colt event spacing is supported by the supplied
# recording (0.57 / 1.24 / 1.405 after its first mechanical cue).
const RELOAD_EVENTS = {
	"smg_mp40_gun_geo": [[0.0, "0"], [0.55, "1"], [1.10, "2"], [2.10, "3"], [2.50, "4"]],
	"mg_bar_gun_geo": [[0.08, "1"], [0.48, "2"], [0.95, "3"], [1.55, "4"], [1.90, "5"]],
	"mg_stg_gun_geo": [[0.12, "clipout"], [1.00, "clipin"], [1.62, "Bolt"]],
	"PISTOL_45auto_gun_geo": [[0.12, "01"], [0.69, "02"], [1.36, "03"], [1.525, "04"]]
}
# Console CPU skinning re-runs for every pose update (about 4.6 ms/frame on Vita), so
# steady idle/locomotion loops are advanced at a lower rate. Firing, reloading,
# aiming transitions and every other clip still update every frame.
var pose_budget = OS.get_name() in ["Vita", "PSVita"]
var pose_accumulator = 0.0
var pose_last_clip = ""
var pose_updates = 0
const POSE_PERIODS = {"idle": 0.06, "aim_idle": 0.06} # every second frame at 30 FPS; everything else every frame
var shotgun_reload = false
var shotgun_looping = false
var shotgun_loop_queued = false
var shotgun_last_position = 0.0

func find_type(node, type_name):
	return get_node("/root/AssetLibrary").find_type(node, type_name)

func _ready():
	var timing_start = OS.get_ticks_msec()
	var library = get_node("/root/AssetLibrary")
	var arms = library.viewmodel_arms(uniform.arms_path)
	add_child(arms)
	var timing_arms = OS.get_ticks_msec()
	arms_skeleton = find_type(arms, "Skeleton")
	arms_animation = library.add_animations(arms, weapon.arms_animations)
	var timing_animations = OS.get_ticks_msec()
	attachment = BoneAttachment.new()
	attachment.bone_name = "JO_object_R"
	arms_skeleton.add_child(attachment)
	var gun = load(weapon.gun_animations).instance()
	grenade_visual = gun
	ModelTools.prepare_materials(gun, true)
	attachment.add_child(gun)
	gun_skeleton = find_type(gun, "Skeleton")
	gun_animation = find_type(gun, "AnimationPlayer")
	if gun_skeleton and gun_skeleton.find_bone("JO_fire") != -1:
		muzzle_attachment = BoneAttachment.new()
		muzzle_attachment.name = "MuzzleAttachment"
		muzzle_attachment.bone_name = "JO_fire"
		gun_skeleton.add_child(muzzle_attachment)
		muzzle_flash = MuzzleFlashScript.new()
		muzzle_flash.first_person = true
		muzzle_attachment.add_child(muzzle_flash)
	elif not weapon.get("id", "").begins_with("grenade"):
		muzzle_flash = MuzzleFlashScript.new()
		muzzle_flash.first_person = true
		muzzle_flash.translation = Vector3(0, 0.04, -0.45)
		gun.add_child(muzzle_flash)
	for clip in ["idle", "aim_idle", "run", "primed_idle", "primed_run"]:
		for candidate in [clip, clip + "_mp"]:
			if arms_animation.has_animation(candidate):
				arms_animation.get_animation(candidate).loop = true
	_stabilize_m1_held_aim()
	play_action("idle")
	arms_animation.advance(0)
	if pose_budget: set_pose_budget(true)
	scale = Vector3.ONE * VIEWMODEL_SCALE
	pose_offset = Vector3(0.08, -0.12, 0) * VIEWMODEL_SCALE
	translation = Vector3(0, -1.57 * VIEWMODEL_SCALE, 0) + pose_offset
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("VIEWMODEL", "%s built in %d ms (arms %d, animations %d, gun+rest %d)" % [str(weapon.get("id", "")), OS.get_ticks_msec() - timing_start, timing_arms - timing_start, timing_animations - timing_arms, OS.get_ticks_msec() - timing_animations])

func set_pose_budget(enabled):
	pose_budget = enabled
	var mode = AnimationPlayer.ANIMATION_PROCESS_MANUAL if enabled else AnimationPlayer.ANIMATION_PROCESS_IDLE
	for player in [arms_animation, gun_animation]:
		if is_instance_valid(player): player.playback_process_mode = mode
	pose_accumulator = 0.0
	pose_last_clip = ""

func _advance_poses(delta):
	pose_accumulator += delta
	var clip = arms_animation.current_animation
	var period = float(POSE_PERIODS.get(clip, 0.0)) if arms_animation.is_playing() else 0.0
	# A clip change, or any animation not in the steady list, updates immediately.
	if clip == pose_last_clip and pose_accumulator < period: return
	pose_last_clip = clip
	var step = pose_accumulator
	pose_accumulator = 0.0
	pose_updates += 1
	arms_animation.advance(step)
	if is_instance_valid(gun_animation): gun_animation.advance(step)

func _stabilize_m1_held_aim():
	if weapon.get("id", "") != "rifle_m1_gun_geo" or not arms_animation.has_animation("aim_idle"):
		return
	# The recovered held clip drifts to a different support-arm pose at its end.
	# Use its original starting grip as a stable held pose; preserve all actions.
	var held = arms_animation.get_animation("aim_idle").duplicate(true)
	for track in range(held.get_track_count()):
		for key in range(held.track_get_key_count(track)-1, 0, -1):
			held.track_remove_key(track, key)
	held.length = 0.2
	held.loop = true
	arms_animation.add_animation("aim_idle", held)

func action_clip(player, action):
	if player.has_animation(action + "_mp"):
		return action + "_mp"
	if player.has_animation(action):
		return action
	return ""

func play_action(action, blend = 0.0, pose_arms = true):
	if is_instance_valid(empty_clip_plates): empty_clip_plates.visible=false
	var a = action_clip(arms_animation, action)
	if a != "":
		arms_animation.playback_speed = 1.0
		arms_animation.play(a, blend)
		arms_animation.seek(0, pose_arms)
	var g = action_clip(gun_animation, action)
	if g != "":
		gun_animation.playback_speed = 1.0
		gun_animation.play(g, blend)
		gun_animation.seek(0, true)
	# Both already stand at the start of the same clip: syncing would only pose the gun again.
	if a == "" or a != g: _sync_gun_animation()

func _sync_gun_animation():
	if not is_instance_valid(gun_animation) or not is_instance_valid(arms_animation):
		return
	if arms_animation.is_playing() and gun_animation.has_animation(arms_animation.current_animation):
		gun_animation.playback_speed = arms_animation.playback_speed
		if gun_animation.current_animation != arms_animation.current_animation:
			gun_animation.play(arms_animation.current_animation, 0.02)
		gun_animation.seek(arms_animation.current_animation_position, true)

func is_reloading():
	return (arms_animation.is_playing() and arms_animation.current_animation.begins_with("reload")) or (is_instance_valid(gun_animation) and gun_animation.is_playing() and gun_animation.current_animation.begins_with("reload"))

func is_fidgeting():
	return arms_animation.is_playing() and arms_animation.current_animation.begins_with("fidget")

func cancel_fidget():
	if is_fidgeting():
		var idle_clip = action_clip(arms_animation, "aim_idle" if aiming else ("run" if moving else "idle"))
		if not arms_animation.has_animation(idle_clip):
			idle_clip = "idle"
		arms_animation.play(idle_clip, 0.08)
		if is_instance_valid(gun_animation) and gun_animation.has_animation("idle"):
			gun_animation.play("idle", 0.08)

func can_fire():
	if is_instance_valid(gun_animation) and gun_animation.is_playing() and gun_animation.current_animation=="empty_fire": return false
	if grenade_state != "idle":
		return false
	return not is_reloading() and not (arms_animation.is_playing() and arms_animation.current_animation in ["melee", "in", "out"])

func get_flash_scale():
	var id = weapon.get("id", "")
	if id.begins_with("pistol") or id.begins_with("PISTOL"):
		return 0.32
	elif id.begins_with("smg"):
		return 0.80
	elif id.begins_with("rifle"):
		if "shotgun" in id:
			return 1.60
		return 1.30
	elif id.begins_with("mg_") or id.begins_with("mmg_"):
		return 1.45
	elif id.begins_with("misc"):
		return 2.20
	return 1.00

func get_muzzle_position():
	if is_instance_valid(muzzle_attachment):
		return muzzle_attachment.global_transform.origin
	if is_instance_valid(gun_skeleton):
		var bone = gun_skeleton.find_bone("JO_fire")
		if bone != -1:
			return gun_skeleton.global_transform.xform(gun_skeleton.get_bone_global_pose(bone).origin)
	if is_instance_valid(muzzle_flash):
		return muzzle_flash.global_transform.origin
	return Vector3.ZERO

func begin_grenade_prime():
	if grenade_state != "idle":
		return
	grenade_state = "priming"
	grenade_throw_requested = false
	grenade_did_release = false
	grenade_visual.visible = true
	play_action("prime")

func cancel_grenade():
	if grenade_state == "idle":
		return
	grenade_state = "idle"
	grenade_throw_requested = false
	grenade_did_release = false
	grenade_visual.visible = true
	play_action("idle")

func request_grenade_throw(underhand = false):
	grenade_underhand = bool(underhand)
	if grenade_state == "idle":
		begin_grenade_prime()
	grenade_throw_requested = true
	if grenade_state == "holding":
		_start_grenade_throw()

func _start_grenade_throw():
	grenade_state = "throwing"
	play_action("fire_soft" if grenade_underhand else "fire")

func _process_grenade():
	# Prime completes at its own clip boundary, never an independent hold timer.
	if grenade_state == "priming" and not arms_animation.is_playing():
		grenade_state = "holding"
		play_action("primed_idle", 0.06)
	if grenade_state == "holding" and grenade_throw_requested:
		_start_grenade_throw()
	if grenade_state == "throwing":
		# Both recovered overarm clips reach forward extension around frame two.
		# Provisional release marker; keep one visible grenade at this handoff.
		if not grenade_did_release and arms_animation.current_animation_position >= 2.0 / 30.0:
			grenade_did_release = true
			var bone = arms_skeleton.find_bone("JO_object_R")
			var origin = arms_skeleton.global_transform.xform(arms_skeleton.get_bone_global_pose(bone).origin)
			grenade_visual.visible = false
			emit_signal("grenade_released", origin)
		if not arms_animation.is_playing() and not gun_animation.is_playing():
			grenade_state = "idle"
			grenade_throw_requested = false
			grenade_visual.visible = true
			play_action("idle", 0.06)

func _advance_mp40_reload_audio(position):
	if reload_audio_cursor < 0:
		return
	var events = reload_audio_events
	while reload_audio_cursor < events.size() and position >= float(events[reload_audio_cursor][0]):
		emit_signal("reload_audio_event", weapon.id, str(events[reload_audio_cursor][1]))
		reload_audio_cursor += 1

func has_timed_reload_audio():
	return weapon.get("id", "") != "rifle_shotgun_gun_geo" and action_clip(arms_animation, "reload") != ""

func _prepare_reload_audio():
	reload_audio_events.clear()
	var id = weapon.get("id", "")
	var length = arms_animation.get_animation(action_clip(arms_animation, "reload")).length
	if RELOAD_EVENTS.has(id):
		for event in RELOAD_EVENTS[id]: reload_audio_events.append([event[0], "stage_" + str(event[1])])
	elif RELOAD_FRACTIONS.has(id):
		for event in RELOAD_FRACTIONS[id]: reload_audio_events.append([event[0] * length, "stage_" + str(event[1])])
	else:
		reload_audio_events = [[0.0, "timed_start"], [length * 0.82, "timed_finish"]]
	reload_audio_cursor = 0
	_advance_mp40_reload_audio(0.0)

func fire():
	if is_fidgeting():
		cancel_fidget()
	if can_fire():
		firing_timer = 0.16
		play_action("aim_fire" if aiming and weapon.get("id", "") != "misc_panzerschrek_gun_geo" and action_clip(arms_animation, "aim_fire") != "" else "fire", 0.02, not pose_budget) # consoles pose the arms once, in this frame's own update
		fire_audio_cursor = 0 if weapon.get("id", "") == "rifle_shotgun_gun_geo" else -1
		var g = action_clip(gun_animation, "fire")
		# play_action has usually just started this clip on the gun as well.
		if g != "" and (gun_animation.current_animation != g or gun_animation.current_animation_position > 0.0):
			gun_animation.playback_speed = 1.0
			gun_animation.play(g)
			gun_animation.seek(0, true)
		if is_instance_valid(muzzle_flash):
			muzzle_flash.flash(get_flash_scale())
		_eject_case()

# Two notched side plates of the empty Garand clip, in gun space. They use the gun's own material (a plain dark texel), so
# no new shader has to be compiled on the consoles.
func _build_empty_clip_plates():
	if is_instance_valid(empty_clip_plates): return true
	if not is_instance_valid(gun_skeleton): return false
	var source=null
	for child in gun_skeleton.get_children():
		if child is MeshInstance and child.mesh: source=child
	if source==null: return false
	var surface=0
	for i in range(source.mesh.get_surface_count()):
		if source.mesh.surface_get_array_len(i)>source.mesh.surface_get_array_len(surface): surface=i
	var points=PoolVector3Array()
	var normals=PoolVector3Array()
	var uvs=PoolVector2Array()
	# Plate outline as rectangles in plate units: the body and four corner tabs.
	var parts=[Rect2(-.5,-.41,1,.82),Rect2(-.5,.41,.27,.09),Rect2(.16,.41,.34,.09),Rect2(-.5,-.5,.36,.09),Rect2(.2,-.5,.3,.09)]
	for plate in [[Vector3(.044,.052,-.147),-.04,1.0],[Vector3(.078,.047,-.147),.2,.86]]:
		var basis=Basis(Vector3(0,0,1),plate[1]).scaled(Vector3.ONE*plate[2])
		for part in parts:
			var a=part.position
			var b=part.end
			for corner in [a,Vector2(b.x,a.y),b,a,b,Vector2(a.x,b.y)]:
				points.append(plate[0]+basis.xform(Vector3(corner.x*.028,corner.y*.044,0)))
				normals.append(Vector3(0,0,1))
				uvs.append(Vector2(.789,.3516))
	var arrays=[]
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX]=points
	arrays[Mesh.ARRAY_NORMAL]=normals
	arrays[Mesh.ARRAY_TEX_UV]=uvs
	var mesh=ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	empty_clip_plates=MeshInstance.new()
	empty_clip_plates.name="EmptyClipPlates"
	empty_clip_plates.skeleton=NodePath("") # rigid: must not be skinned by the parent skeleton
	empty_clip_plates.mesh=mesh
	empty_clip_plates.material_override=source.get_active_material(surface)
	empty_clip_plates.cast_shadow=GeometryInstance.SHADOW_CASTING_SETTING_OFF
	empty_clip_plates.visible=false
	gun_skeleton.add_child(empty_clip_plates)
	return true

func eject_empty_clip():
	if str(weapon.get("id",""))!="rifle_m1_gun_geo" or not is_instance_valid(gun_animation): return false
	if not gun_animation.has_animation("empty_fire"):
		# The recovered fire clips leave JO_Clip stationary. Add its last-round
		# flight to a private copy; the original asset/normal shots stay intact.
		var source=action_clip(gun_animation,"fire")
		if source.empty(): return false
		var clip=gun_animation.get_animation(source).duplicate(true)
		clip.length=max(clip.length,0.6)
		clip.loop=false
		var found=false
		for track in range(clip.get_track_count()):
			if str(clip.track_get_path(track)).ends_with(":JO_Ammo") and clip.track_get_type(track)==Animation.TYPE_TRANSFORM and clip.track_get_key_count(track)>0:
				# The cartridge stack is parented to the clip. The last-round
				# ejection must throw an EMPTY clip, not eight fresh cartridges.
				var ammo_pose=clip.track_get_key_value(track,0)
				for key in range(clip.track_get_key_count(track)-1,-1,-1): clip.track_remove_key(track,key)
				clip.transform_track_insert_key(track,0,ammo_pose.location,ammo_pose.rotation,Vector3.ZERO)
				continue
			if not str(clip.track_get_path(track)).ends_with(":JO_Clip") or clip.track_get_type(track)!=Animation.TYPE_TRANSFORM: continue
			if clip.track_get_key_count(track)==0: continue
			var pose=clip.track_get_key_value(track,0)
			for key in range(clip.track_get_key_count(track)-1,-1,-1): clip.track_remove_key(track,key)
			clip.transform_track_insert_key(track,0,pose.location,pose.rotation,pose.scale)
			# PSP footage: about 0.07 s after the shot the clip's two side plates show beside the receiver at sight
			# height, and are gone two frames later. The bone's own mesh is a closed box, so it is hidden instead.
			clip.transform_track_insert_key(track,.03,pose.location,pose.rotation,pose.scale)
			clip.transform_track_insert_key(track,.05,pose.location,pose.rotation,Vector3.ZERO)
			var plates_path=str(clip.track_get_path(track)).get_slice(":",0)+"/EmptyClipPlates"
			if _build_empty_clip_plates():
				var shown=clip.add_track(Animation.TYPE_VALUE)
				clip.track_set_path(shown,plates_path+":visible")
				clip.value_track_set_update_mode(shown,Animation.UPDATE_DISCRETE)
				for key in [[0.0,false],[0.07,true],[0.135,false]]: clip.track_insert_key(shown,key[0],key[1])
				var flight=clip.add_track(Animation.TYPE_TRANSFORM)
				clip.track_set_path(flight,plates_path)
				clip.transform_track_insert_key(flight,.07,Vector3(0,0,0),Quat(),Vector3.ONE)
				clip.transform_track_insert_key(flight,.135,Vector3(.03,.006,0),Quat(),Vector3.ONE)
			found=true
		if not found: return false
		gun_animation.add_animation("empty_fire",clip)
	gun_animation.play("empty_fire")
	gun_animation.seek(0,true)
	return true

func _eject_case():
	if is_instance_valid(muzzle_flash) and not muzzle_flash.effects_enabled: return
	var id = weapon.get("id", "")
	if id.begins_with("grenade") or id.begins_with("misc") or "shotgun" in id:
		return
	if not is_instance_valid(gun_skeleton):
		return
	var bone = gun_skeleton.find_bone("JO_shell")
	if bone < 0:
		return
	# Garand reference video: the original case is a big, fast brass shell that vanishes within ~0.5 s.
	var big = id.begins_with("rifle_m1")
	var origin = gun_skeleton.global_transform.xform(gun_skeleton.get_bone_global_pose(bone).origin)
	# The MP40 ejection bone sits inside the receiver, so nudge the case out to the right to clear the mesh.
	if id == "smg_mp40_gun_geo": origin += gun_skeleton.global_transform.basis.xform(Vector3(0.045, 0.02, 0.0))
	# Velocity in m/s (the old impulse numbers gave ~40 m/s and the case left the screen instantly).
	var velocity = get_parent().get_parent().global_transform.basis.xform(Vector3(rand_range(1.6, 2.6), rand_range(1.2, 2.2), rand_range(-0.6, 0.4)) * (1.4 if big else 1.0))
	var spin = Vector3(rand_range(-20, 20), rand_range(-20, 20), rand_range(-20, 20))
	var pools = get_tree().get_nodes_in_group("console_casings")
	if not pools.empty():
		pools[0].eject(origin, velocity, spin, 0.9 if big else 1.2)
		_play_casing_sound(origin)
		return
	var casing = RigidBody.new()
	casing.set_script(preload("res://scripts/ejected_casing.gd"))
	var shell_mesh = MeshInstance.new()
	var cylinder = CylinderMesh.new()
	var k = 0.5
	cylinder.top_radius = 0.006 * k
	cylinder.bottom_radius = 0.009 * k
	cylinder.height = 0.032 * k
	shell_mesh.mesh = cylinder
	var brass = SpatialMaterial.new()
	brass.albedo_color = Color(0.72, 0.48, 0.16)
	brass.metallic = 0.62
	brass.roughness = 0.32
	shell_mesh.material_override = brass
	casing.add_child(shell_mesh)
	var collision = CollisionShape.new()
	var shape = CylinderShape.new()
	shape.radius = 0.009
	shape.height = 0.032
	collision.shape = shape
	casing.add_child(collision)
	casing.mass = 0.012
	if big: casing.life = 0.9
	casing.collision_layer = 0
	casing.collision_mask = 1 | 2
	var root = _game()
	root.add_child(casing)
	casing.global_transform.origin = origin
	casing.linear_velocity = velocity
	casing.angular_velocity = spin
	_play_casing_sound(origin)

func _game(): # the game this gun is in: in split screen there are several
	var node = get_parent()
	while node != null and not "audio_manager" in node: node = node.get_parent()
	return node if node != null else get_tree().current_scene

func _play_casing_sound(origin):
	var root = _game()
	if is_instance_valid(root) and "audio_manager" in root and is_instance_valid(root.audio_manager):
		root.audio_manager.play_casing(origin)

func reload():
	if is_fidgeting():
		cancel_fidget()
	if not can_fire():
		return
	firing_timer = 0.0
	if has_timed_reload_audio(): _prepare_reload_audio()
	shotgun_reload = weapon.get("id", "") == "rifle_shotgun_gun_geo" and action_clip(arms_animation, "reload_start") != ""
	shotgun_looping = false
	shotgun_loop_queued = false
	shotgun_last_position = 0.0
	arms_animation.playback_speed = 1.0
	if is_instance_valid(gun_animation):
		gun_animation.playback_speed = 1.0
	if shotgun_reload:
		var start_clip = action_clip(arms_animation, "reload_start")
		arms_animation.get_animation(start_clip).loop = false
		play_action("reload_start")
	elif action_clip(arms_animation, "reload") != "":
		play_action("reload")

func finish_shotgun_reload(can_insert):
	if not shotgun_reload or arms_animation.is_playing():
		return false
	var loop_clip = action_clip(arms_animation, "reload_loop")
	if loop_clip == "":
		return false
	if arms_animation.assigned_animation == action_clip(arms_animation, "reload_start"):
		arms_animation.get_animation(loop_clip).loop = false
		play_action("reload_loop")
		shotgun_insert_pending = true
		return false
	if arms_animation.assigned_animation == loop_clip:
		if can_insert:
			play_action("reload_loop")
			shotgun_insert_pending = true
		return true # Exactly one finished insertion, then a fresh clip.
	return false

func end_shotgun_reload():
	shotgun_reload = false
	shotgun_looping = false
	shotgun_loop_queued = false
	var end_clip = action_clip(arms_animation, "reload_end")
	if end_clip != "":
		shotgun_close_pending = true
		shotgun_close_cursor = 0
		shotgun_insert_pending = false
		play_action("reload_end")
	else:
		play_action("idle")

func cancel_reload():
	shotgun_close_pending = false
	shotgun_insert_pending = false
	reload_audio_cursor = -1
	shotgun_reload = false
	shotgun_looping = false
	shotgun_loop_queued = false
	shotgun_last_position = 0.0
	if is_instance_valid(arms_animation):
		arms_animation.stop()
	if is_instance_valid(gun_animation):
		gun_animation.stop()
	play_action("aim_idle" if aiming and action_clip(arms_animation, "aim_idle") != "" else "idle")

func interrupt_shotgun_reload():
	if not shotgun_reload:
		return
	shotgun_reload = false
	shotgun_looping = false
	shotgun_loop_queued = false
	play_action("fire" if action_clip(arms_animation, "fire") != "" else "idle")

func melee():
	if is_fidgeting():
		cancel_fidget()
	if can_fire():
		play_action("melee")

func fidget():
	fidget_timer = 0.0
	if can_fire() and not moving and not aiming:
		play_action("fidget")

func set_aiming(value):
	if aiming == value:
		return
	aiming = value
	if is_fidgeting():
		cancel_fidget()
	if can_fire():
		if weapon.get("id", "") == "misc_panzerschrek_gun_geo":
			# Restore the authored skeletal transition in place; suppress only
			# the additional root shift/scale/sway for this scoped launcher.
			play_action("sightsin" if aiming else "sightsout", 0.08)
		elif weapon.get("id", "") == "rifle_m1_gun_geo":
			# Its recovered sights-in elbow/wrist endpoint differs from aim_idle.
			# Blend the original held poses instead of playing the mismatched join.
			var next = "aim_idle" if aiming else ("run" if moving else "idle")
			arms_animation.play(action_clip(arms_animation, next), 0.20)
			var gun_clip = action_clip(gun_animation, next)
			if gun_clip != "": gun_animation.play(gun_clip, 0.20)
		else:
			play_action("sightsin" if aiming else "sightsout")

func set_moving(value, sprint = false):
	moving = value
	sprinting = sprint
	if moving and is_fidgeting():
		cancel_fidget()

func set_equipped(value):
	equipped = bool(value)
	if equipped:
		_set_dormant(false)
	else:
		_try_sleep_unequipped()

func _try_sleep_unequipped():
	if not sleep_unequipped or equipped: return false
	if grenade_state != "idle" or is_reloading() or reload_audio_cursor >= 0 or fire_audio_cursor >= 0 or shotgun_close_pending:
		return false
	_set_dormant(true)
	return true

func _set_dormant(value):
	if dormant == value: return
	dormant = value
	if dormant:
		dormant_animation_activity = [arms_animation.is_active(), gun_animation.is_active()]
		arms_animation.set_active(false)
		gun_animation.set_active(false)
	else:
		arms_animation.set_active(dormant_animation_activity[0])
		gun_animation.set_active(dormant_animation_activity[1])
	if is_instance_valid(muzzle_flash):
		if dormant: muzzle_flash.clear_effects()
		muzzle_flash.set_process(not dormant)
	set_process(not dormant)

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.viewmodels.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if _try_sleep_unequipped(): return
	if pose_budget: _advance_poses(delta)
	if shotgun_insert_pending:
		if not shotgun_reload or not arms_animation.assigned_animation.begins_with("reload_loop"):
			shotgun_insert_pending = false
		elif arms_animation.current_animation_position >= arms_animation.get_animation(arms_animation.assigned_animation).length*0.45:
			emit_signal("reload_audio_event",weapon.id,"timed_insert")
			shotgun_insert_pending = false
	if shotgun_close_pending:
		if not equipped or not arms_animation.assigned_animation.begins_with("reload_end"):
			shotgun_close_pending = false
		else:
			var close_events = [[0.18,"stage_6"],[0.42,"stage_4"],[0.72,"stage_5"]]
			var close_length = arms_animation.get_animation(arms_animation.assigned_animation).length
			while shotgun_close_cursor < close_events.size() and arms_animation.current_animation_position >= close_length*close_events[shotgun_close_cursor][0]:
				emit_signal("reload_audio_event",weapon.id,close_events[shotgun_close_cursor][1])
				shotgun_close_cursor += 1
			if shotgun_close_cursor >= close_events.size():shotgun_close_pending = false
	if fire_audio_cursor >= 0:
		if not is_visible_in_tree() or not arms_animation.assigned_animation in ["fire", "fire_mp", "aim_fire", "aim_fire_mp"]:
			fire_audio_cursor = -1
		else:
			while fire_audio_cursor < SHOTGUN_PUMP_TIMES.size() and arms_animation.current_animation_position >= SHOTGUN_PUMP_TIMES[fire_audio_cursor]:
				emit_signal("reload_audio_event", weapon.id, "stage_" + str(4 + fire_audio_cursor))
				fire_audio_cursor += 1
	if reload_audio_cursor >= 0:
		if arms_animation.assigned_animation.begins_with("reload"):
			_advance_mp40_reload_audio(arms_animation.current_animation_position)
		else:
			reload_audio_cursor = -1
	if grenade_state != "idle":
		_process_grenade()
		return
	if automated:
		return
	if firing_timer > 0.0:
		firing_timer = max(0.0, firing_timer - delta)
	if not moving and not aiming and not is_reloading() and not is_fidgeting() and arms_animation.current_animation == "idle":
		fidget_timer += delta
		if fidget_timer >= FIDGET_INTERVAL:
			fidget_timer = 0.0
			fidget()
	elif moving or aiming or is_reloading():
		fidget_timer = 0.0
		if is_fidgeting():
			cancel_fidget()
	var static_scope = weapon.get("id", "") == "misc_panzerschrek_gun_geo"
	var idle_clip = action_clip(arms_animation, "aim_idle" if aiming else ("run" if moving else "idle"))
	if not arms_animation.has_animation(idle_clip):
		idle_clip = "idle"
	# The bank has one locomotion arm cycle. Walk plays it more slowly than run.
	# While reloading, playback speed MUST stay locked at 1.0 to preserve magazine bone synchronization.
	if is_reloading():
		arms_animation.playback_speed = 1.0
		if is_instance_valid(gun_animation):
			gun_animation.playback_speed = 1.0
	elif crouched and idle_clip == "run":
		arms_animation.playback_speed = 0.45
	elif idle_clip == "run" and not sprinting:
		arms_animation.playback_speed = 0.65
	else:
		arms_animation.playback_speed = 1.0
	if firing_timer > 0.0:
		# Maintain firing stance during automatic bursts; do not interrupt with locomotion between bullets.
		pass
	elif not shotgun_reload and (not arms_animation.is_playing() or arms_animation.current_animation in ["idle", "aim_idle", "run"]):
		if arms_animation.current_animation != idle_clip or not arms_animation.is_playing():
			arms_animation.play(idle_clip, 0.08)
	if not gun_animation.is_playing() and gun_animation.has_animation("idle"):
		gun_animation.play("idle")
	if arms_animation.is_playing() and gun_animation.has_animation(arms_animation.current_animation) and not (gun_animation.is_playing() and gun_animation.current_animation=="empty_fire"):
		if gun_animation.current_animation != arms_animation.current_animation:
			gun_animation.play(arms_animation.current_animation, 0.02)
		gun_animation.playback_speed = arms_animation.playback_speed
		if abs(gun_animation.current_animation_position - arms_animation.current_animation_position) > 0.06:
			gun_animation.seek(arms_animation.current_animation_position, true)

	var target_sway_weight = 1.0 if (aiming and not static_scope and moving and not is_reloading()) else 0.0
	var crouch_target = 1.0 if crouched and not aiming and not is_reloading() else 0.0
	procedural_crouch = lerp(procedural_crouch, crouch_target, 1.0 - exp(-delta * 10.0))
	var crouch_transition = 4.0 * procedural_crouch * (1.0 - procedural_crouch)
	ads_sway_weight = lerp(ads_sway_weight, target_sway_weight, min(delta * 5.0, 1.0))
	var ads_offset = Vector3.ZERO
	if ads_sway_weight > 0.001:
		ads_walk_phase += delta * 3.8
		var sway_x = sin(ads_walk_phase) * 0.0014 * VIEWMODEL_SCALE
		var sway_y = sin(ads_walk_phase * 2.0) * 0.00064 * VIEWMODEL_SCALE
		ads_offset = Vector3(sway_x, sway_y, 0) * ads_sway_weight
		rotation.z = -sin(ads_walk_phase) * 0.0014 * ads_sway_weight
		rotation.x = cos(ads_walk_phase * 2.0) * 0.00072 * ads_sway_weight
	else:
		rotation.z = lerp(rotation.z, -0.035 * crouch_transition, min(delta * 10.0, 1.0))
		rotation.x = lerp(rotation.x, 0.055 * procedural_crouch - 0.10 * crouch_transition, min(delta * 10.0, 1.0))

	# Keep weapon in hip position during reload instead of shifting to center.
	# The extracted camera arms have no crouch-specific animation clip; apply
	# the same low, compact pose used by the original crouch view instead.
	var crouch_offset = Vector3(0.005, -0.045, 0.025) * procedural_crouch + Vector3(0, -0.065, 0.02) * crouch_transition
	var weapon_ads_offset = Vector3.ZERO
	if aiming and not static_scope and not is_reloading():
		match weapon.get("id", ""):
			"rifle_m1_gun_geo": weapon_ads_offset = Vector3(0.0, 0.073, -0.055)
			"mg_bar_gun_geo": weapon_ads_offset = Vector3(-0.001, 0.080, -0.01)
			"rifle_shotgun_gun_geo": weapon_ads_offset = Vector3(0.0010, 0.080, -0.02)
			"misc_M1bazooka_gun_geo": weapon_ads_offset = Vector3(0.006, 0.299, -0.02)
			"misc_panzerschrek_gun_geo": weapon_ads_offset = Vector3(-0.09, 0.32, -0.02)
	var target = ((Vector3(0, -0.065, 0) if (aiming and not static_scope and not is_reloading()) else Vector3(0.08, -0.12, 0)) + crouch_offset + weapon_ads_offset) * VIEWMODEL_SCALE
	if arms_animation.current_animation == "melee":
		target = Vector3.ZERO
	pose_offset = pose_offset.linear_interpolate(target + ads_offset + (custom_ads_offset * VIEWMODEL_SCALE if aiming and not is_reloading() else Vector3.ZERO), min(delta * 14.0, 1.0))
	translation = Vector3(0, -1.57 * VIEWMODEL_SCALE, 0) + pose_offset
	var target_scale = 0.82 if aiming and weapon.get("id", "") == "misc_M1bazooka_gun_geo" else 1.0
	scale = Vector3.ONE * VIEWMODEL_SCALE * target_scale
