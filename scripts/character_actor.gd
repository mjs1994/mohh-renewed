extends Spatial

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const ModelTools = preload("res://scripts/model_tools.gd")
const MuzzleFlashScript = preload("res://scripts/muzzle_flash.gd")
var uniform = {}
var weapon = {}
var model
var skeleton
var animation
var attachment
var muzzle_attachment
var muzzle_flash
var gun_animation
var moving = false
var sprinting = false
var action = ""
var current_clip = ""
var available = []
var automated = false
var crouched = false
var lean_amount = 0.0
var aiming = false
var death_locked = false setget set_death_locked
var look_pitch = 0.0
var cached_guns = {}
var lod_meshes = {}
var current_lod = 1
var _lod_step_counter = 0
var _lod_accum_delta = 0.0
var debug_lod_overlay = false
var _debug_lod_materials = {}
var invulnerable_flash = false
var _flash_timer = 0.0
var carrying_bomb = false setget set_carrying_bomb
var bomb_surfaces = []
var throttle_hidden_animation = OS.get_name() in ["Vita", "PSVita"] or OS.get_environment("MOHH_FORCE_VITA_MODELS") == "1"
var gun_far_hidden = false
var loaded_clip_order = []
var fog_dirty = true
var fog_gun_only = false # only the held gun is new: the body already has the map's fog
var fog_settings = {}
var fog_source
var clip_cache = {}
var clip_resolutions = 0
var pose_updates = 0
var pose_elapsed = 0.0
var root_bone = -1
var posture_bones = []
var vita_animation_hz = 20
var budget_culling = OS.get_name() in ["Vita","PSVita"]
var budget_culled = false

func _mark_world_fog_dirty():
	fog_dirty = true
	fog_gun_only = false
	idle_left = 0.0

func _sync_world_fog():
	if not is_instance_valid(fog_source):
		fog_source = get_parent()
		while is_instance_valid(fog_source) and not "recovered_map" in fog_source:
			fog_source = fog_source.get_parent()
		if is_instance_valid(fog_source):
			if fog_source.has_signal("world_fog_changed") and not fog_source.is_connected("world_fog_changed", self, "_mark_world_fog_dirty"):
				fog_source.connect("world_fog_changed", self, "_mark_world_fog_dirty")
		fog_dirty = true
		fog_gun_only = false
	if not fog_dirty: return
	var game = fog_source
	var settings = {}
	if is_instance_valid(game) and game.map_active and is_instance_valid(game.recovered_map):
		settings = game.recovered_map.metadata.get("sky_profile", {}).get("fog", {})
	fog_dirty = false
	if fog_gun_only and settings == fog_settings:
		var gun = cached_guns.get(weapon.get("id", ""))
		if is_instance_valid(gun): ModelTools.apply_actor_fog(gun, settings)
		return
	fog_settings = settings
	if is_instance_valid(model): ModelTools.apply_actor_fog(model, settings)
	_flash_applied = false
	if _flash_pass_mat != null: ModelTools.set_fog_parameters(_flash_pass_mat, settings)

func set_carrying_bomb(value):
	carrying_bomb = bool(value)
	for surface in bomb_surfaces:
		if not is_instance_valid(surface[0]): continue
		var wanted = surface[2] if carrying_bomb and not death_locked else surface[3]
		# Setting a material makes the engine rebuild the whole skinned body, even when it is the same one.
		if surface[0].get_surface_material(surface[1]) != wanted: surface[0].set_surface_material(surface[1], wanted)

# Which surfaces of this mesh the TNT accessory mask addresses (empty if none).
func _bomb_mask_surfaces(node, masks):
	var surfaces = masks.get(node.mesh.resource_name, masks.get(node.name, {}))
	if surfaces.empty():
		for key in masks.keys():
			if node.mesh.resource_name.ends_with(str(key).replace(".", "")):
				return masks[key]
	return surfaces

# Surfaces the TNT mask addresses stay separate when ModelTools merges identical materials.
func protected_surfaces(node):
	var result = []
	var masks = get_node("/root/AssetLibrary").bomb_masks(uniform.get("id", ""))
	if masks.empty() or not node.mesh: return result
	for key in _bomb_mask_surfaces(node, masks).keys(): result.append(int(key))
	return result

const SHARED = {}
# One shader for every body: a new one per spawn was compiled again for each bot.
static func _hidden_shader():
	if not SHARED.has("hidden"):
		var shader = Shader.new()
		shader.code = "shader_type spatial; render_mode unshaded; void fragment() { discard; }"
		SHARED["hidden"] = shader
	return SHARED["hidden"]

func _configure_bomb_surfaces():
	bomb_surfaces.clear()
	var masks = get_node("/root/AssetLibrary").bomb_masks(uniform.get("id", ""))
	var hidden = ShaderMaterial.new()
	hidden.shader = _hidden_shader()
	var stack = [model]
	while not stack.empty():
		var node = stack.pop_back()
		if node is MeshInstance and node.mesh:
			var surfaces = _bomb_mask_surfaces(node, masks)
			for index in surfaces.keys():
				var i = int(index)
				if node.mesh.has_meta("surface_map"): i = int(node.mesh.get_meta("surface_map").get(i, -1))
				if i < 0 or i >= node.mesh.get_surface_count(): continue
				bomb_surfaces.append([node, i, node.get_active_material(i), hidden])
		for child in node.get_children():
			stack.append(child)
	set_carrying_bomb(carrying_bomb)

func _ready():
	add_to_group("character_actors")
	var settings = get_tree().get_nodes_in_group("combat_effects_settings")
	if not settings.empty():
		vita_animation_hz=settings[0].animation_hz
		budget_culling=settings[0].actor_culling
	load_uniform(uniform)

func set_death_locked(value):
	death_locked = value
	idle_left = 0.0
	set_carrying_bomb(carrying_bomb)
	if is_instance_valid(attachment):
		attachment.visible = not death_locked and not gun_far_hidden

func load_uniform(selected):
	uniform = selected
	if not (uniform is Dictionary) or not uniform.has("path") or str(uniform.path).empty():
		return
	if not ResourceLoader.exists(str(uniform.path)):
		return
	# Cached guns belong to the old model/attachment and cannot survive a uniform swap.
	cached_guns.clear()
	gun_animation = null
	muzzle_attachment = null
	muzzle_flash = null
	if is_instance_valid(model):
		remove_child(model)
		model.queue_free()
	var library = get_node("/root/AssetLibrary")
	model = load(ModelTools.third_person_body_path(uniform.path)).instance()
	budget_culled=false
	ModelTools.reduce_vita_character_mesh(model)
	# Merging identical-material surfaces (Vita/Android) cuts ~6 draws per body; the TNT
	# accessory surface is protected and its index remapped (surface_map meta).
	ModelTools.prepare_materials(model, false, null, self)
	add_child(model)
	skeleton = library.find_type(model, "Skeleton")
	clip_cache.clear()
	root_bone = skeleton.find_bone("character_root")
	posture_bones.clear()
	for bone_name in ["JO_lumbar1", "JO_thoracic", "JO_neck"]:
		var index = skeleton.find_bone(bone_name)
		if index >= 0: posture_bones.append(index)
	_setup_lod_meshes()
	_configure_bomb_surfaces()
	loaded_clip_order.clear()
	animation = AnimationPlayer.new()
	animation.playback_process_mode = AnimationPlayer.ANIMATION_PROCESS_MANUAL
	model.add_child(animation)
	available = library.character_index.keys()
	available.sort()
	attachment = BoneAttachment.new()
	attachment.visible = not death_locked and not gun_far_hidden
	attachment.bone_name = "JO_object_R"
	skeleton.add_child(attachment)
	fog_dirty = true
	fog_gun_only = false
	set_weapon(weapon)
	if death_locked: # a rebuilt body lies where it was
		play_clip(DEATH_CLIP, false)
		if animation.is_playing(): animation.seek(animation.current_animation_length, true)
	else:
		play_state("idle")

func set_weapon(selected):
	if not fog_dirty:
		fog_dirty = true
		fog_gun_only = true
		idle_left = 0.0
	weapon = selected
	if not is_instance_valid(attachment):
		return
	for child in attachment.get_children():
		child.visible = false
	var wid = weapon.get("id", "")
	if cached_guns.has(wid) and is_instance_valid(cached_guns[wid]):
		var gun = cached_guns[wid]
		gun.visible = true
		gun_animation = get_node("/root/AssetLibrary").find_type(gun, "AnimationPlayer")
		if gun_animation and gun_animation.has_animation("idle"):
			gun_animation.play("idle")
		_hold_gun_pose()
		muzzle_attachment = gun.get_node_or_null("MuzzleAttachment")
		muzzle_flash = gun.get_node_or_null("MuzzleFlash")
		_refresh_gun_animation_activity()
		return
	if weapon.has("gun_animations"):
		var gun = load(ModelTools.third_person_gun_path(weapon.gun_animations)).instance()
		ModelTools.prepare_materials(gun, false, null, true)
		attachment.add_child(gun)
		cached_guns[wid] = gun
		gun_animation = get_node("/root/AssetLibrary").find_type(gun, "AnimationPlayer")
		if gun_animation and gun_animation.has_animation("idle"):
			gun_animation.play("idle")
		_hold_gun_pose()
		var gun_skeleton = get_node("/root/AssetLibrary").find_type(gun, "Skeleton")
		if gun_skeleton and gun_skeleton.find_bone("JO_fire") != -1:
			muzzle_attachment = BoneAttachment.new()
			muzzle_attachment.name = "MuzzleAttachment"
			muzzle_attachment.bone_name = "JO_fire"
			gun_skeleton.add_child(muzzle_attachment)
			muzzle_flash = MuzzleFlashScript.new()
			muzzle_flash.name = "MuzzleFlash"
			muzzle_attachment.add_child(muzzle_flash)
		elif not weapon.get("id", "").begins_with("grenade"):
			muzzle_flash = MuzzleFlashScript.new()
			muzzle_flash.name = "MuzzleFlash"
			muzzle_flash.translation = Vector3(0, 0.04, -0.45)
			gun.add_child(muzzle_flash)
	_refresh_gun_animation_activity()

func _notification(what):
	if what == NOTIFICATION_VISIBILITY_CHANGED and throttle_hidden_animation:
		_refresh_gun_animation_activity()

# The held gun's looping "idle" clip is a static pose, yet in the engine's default process mode it
# re-poses and re-skins the gun mesh every frame for every bot. On console-class platforms the gun is
# driven manually: pose set once, advanced only while a non-idle clip (reload) plays.
func _hold_gun_pose():
	if not throttle_hidden_animation or not is_instance_valid(gun_animation): return
	gun_animation.playback_process_mode = AnimationPlayer.ANIMATION_PROCESS_MANUAL
	gun_animation.advance(0.0)

func _advance_gun_animation(step):
	if throttle_hidden_animation and is_instance_valid(gun_animation) and gun_animation.is_playing() and gun_animation.current_animation != "idle":
		gun_animation.advance(step)

func _refresh_gun_animation_activity():
	if not throttle_hidden_animation or not is_inside_tree(): return
	var library = get_node("/root/AssetLibrary")
	for id in cached_guns:
		var gun = cached_guns[id]
		if not is_instance_valid(gun): continue
		var active = is_visible_in_tree() and id == weapon.get("id", "")
		gun.visible = active
		var player = library.find_type(gun, "AnimationPlayer")
		if is_instance_valid(player): player.set_active(active and gun.is_inside_tree())

func get_muzzle_position():
	if is_instance_valid(muzzle_attachment):
		return muzzle_attachment.global_transform.origin
	if is_instance_valid(muzzle_flash):
		return muzzle_flash.global_transform.origin
	return Vector3.ZERO

func state_clip(state):
	var side = sign(lean_amount) if abs(lean_amount)>0.2 and not moving else 0
	var key = str([state,weapon.get("id",""),crouched,aiming,side])
	if clip_cache.has(key): return clip_cache[key]
	clip_resolutions += 1
	var clip = _resolve_state_clip(state)
	if clip_cache.size()>=64: clip_cache.clear()
	clip_cache[key] = clip
	return clip

func _resolve_state_clip(state):
	var stance = "c" if crouched else "s"
	var prefix = ("smg_sa" + stance + "_mp_") if (weapon.get("id", "").begins_with("smg") or weapon.get("id", "").begins_with("mg_")) else ("rifle_ra" + stance + "_mp_")
	var id = weapon.get("id","").to_lower()
	if id.begins_with("pistol"):
		prefix = "pistol_pa" + stance + "_mp_"
	elif id.begins_with("misc"):
		prefix = "bazooka_ba" + stance + "_mp_"
	elif id.begins_with("grenade"):
		prefix = "grenade_ga" + stance + "_mp_"
	var lean_side = ""
	if abs(lean_amount) > 0.2 and not moving:
		lean_side = "right" if lean_amount > 0.0 else "left"
	var suffix = {"idle":"idle", "walk":"mv_run_f", "run":"mv_run_f", "fire":"attack_shoot", "reload":"idle_reload", "melee":"attack_melee", "jump":"idle_jump"}.get(state, "idle")
	if prefix.begins_with("grenade") and state == "fire":
		suffix = "attack_throw"
	if aiming and state == "idle" and not prefix.begins_with("grenade"):
		suffix = "idle_aim" if crouched or prefix.begins_with("smg") or prefix.begins_with("grenade") or prefix.begins_with("bazooka") else "idle_aiming"
		if prefix.begins_with("pistol"):
			suffix = "idle_aim"
	if lean_side != "":
		if state == "idle":
			suffix = "idle_lean_" + lean_side
		elif state == "fire":
			suffix = "attack_shoot_lean_" + lean_side
	var choices = [prefix + suffix, prefix + suffix + "_rifle", "rifle_ra" + stance + "_mp_" + suffix, "rifle_ra" + stance + "_mp_" + suffix + "_rifle", "smg_sa" + stance + "_mp_" + suffix]
	if aiming and not crouched and not prefix.begins_with("pistol") and not prefix.begins_with("grenade") and (state == "walk" or state == "run"):
		choices.push_front("rac_xx_mv_run_aim_a_fwd")
	if lean_side != "":
		choices.push_front(prefix + "attack_lean_" + lean_side)
		choices.push_front(prefix + "attack_lean_" + lean_side + "_rifle")
		choices.push_front("rifle_ra" + stance + "_mp_attack_lean_" + lean_side + "_rifle")
		choices.push_front(prefix + "idle_lean_" + lean_side)
	if state == "fire":
		choices.push_front(prefix+"attack")
	if state == "walk" or (crouched and state == "run"):
		choices.push_front("rifle_ra" + stance + "_mp_mv_walk_f")
		choices.push_front(prefix+"mv_walk_f")
	for clip in choices:
		if clip in available:
			return clip
	return "rifle_ras_mp_idle"

const DEATH_CLIP = "ras_xx_dth_chest_01"

# The dead play nothing but their death: a late shot, throw or new uniform used to stand the body up.
func play_state(state):
	if not is_instance_valid(animation) or death_locked:
		return
	if state == "fire" and not str(weapon.get("id", "")).begins_with("grenade") and is_instance_valid(muzzle_flash):
		muzzle_flash.flash(0.32 if str(weapon.get("id", "")).to_lower().begins_with("pistol") else 0.80 if str(weapon.get("id", "")).begins_with("smg") else 1.0)
	var clip = state_clip(state)
	if clip == current_clip and animation.is_playing():
		return
	current_clip = clip
	idle_left = 0.0
	ensure_clip(clip)
	animation.get_animation(clip).loop = state in ["idle", "walk", "run"]
	animation.play(clip, 0.06)
	if state == "reload" and is_instance_valid(gun_animation):
		var gun_clip = "reload_mp" if gun_animation.has_animation("reload_mp") else "reload"
		if gun_animation.has_animation(gun_clip):
			gun_animation.play(gun_clip, 0.06)
	action = state if not state in ["idle", "walk", "run"] else ""

func play_clip(clip, looping = true):
	if death_locked and clip != DEATH_CLIP: return
	if clip in available:
		idle_left = 0.0
		ensure_clip(clip)
		animation.get_animation(clip).loop = looping
		animation.play(clip, 0.08)
		current_clip = clip
		action = "preview" if looping else "reaction"

func ensure_clip(clip):
	if not is_instance_valid(animation):
		return
	if animation.has_animation(clip):
		loaded_clip_order.erase(clip)
		loaded_clip_order.append(clip)
		return
	var resume_clip = ""
	var resume_position = 0.0
	if animation.get_animation_list().size() >= 12:
		resume_clip = animation.current_animation
		if not resume_clip.empty(): resume_position = animation.current_animation_position
		# Evict one unused clip; clearing the whole player caused repeated chunk loads.
		for old in loaded_clip_order:
			if old != resume_clip:
				animation.remove_animation(old)
				loaded_clip_order.erase(old)
				break
	var resource = get_node("/root/AssetLibrary").character_animation(clip)
	if resource:
		animation.add_animation(clip, resource)
		loaded_clip_order.append(clip)
	# Godot 3 remove_animation() stops playback even when removing another clip.
	if not resume_clip.empty() and animation.has_animation(resume_clip):
		animation.play(resume_clip, 0.0)
		animation.seek(resume_position, false)

# On the Vita most frames have nothing to do for a soldier: the next pose or visibility check is not due yet.
# With 31 soldiers even finding that out is expensive, so the time until then is worked out once and simply counted down.
var idle_left = 0.0
var idle_elapsed = 0.0
var camera_distance_squared = 0.0

func _process(delta):
	if throttle_hidden_animation:
		idle_elapsed += delta
		idle_left -= delta
		if idle_left > 0.00001: return
		delta = idle_elapsed
		idle_elapsed = 0.0
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.actors.process", OS.get_ticks_usec() - profiler_start_us)

# Camera culling and the pose period depend on distance, which changes slowly: 10 Hz (staggered per
# actor) instead of every frame saved ~0.5 ms of script per bot on Vita.
var cull_timer = randf() * 0.1
var pose_period_timer = 0.0
var cached_pose_period = 0.05
var period_action = ""
const POSE_LOAD = {"frame": -1, "poses": 0} # shared by all soldiers
const POSES_PER_FRAME = 6
var frame_time_smooth = 0.0166 # smoothed real frame time: pose rates are expressed in frames once the game runs slower than the Hz targets

func _profile_body_process(delta):
	cull_timer -= delta
	if cull_timer <= 0.0 or not throttle_hidden_animation:
		cull_timer = 0.1
		update_budget_culling()
	if throttle_hidden_animation and not is_visible_in_tree():
		idle_left = cull_timer
		return
	if fog_dirty or not is_instance_valid(fog_source): _sync_world_fog()
	if automated:
		return
	if throttle_hidden_animation:
		frame_time_smooth = lerp(frame_time_smooth, clamp(get_process_delta_time(), 0.008, 0.25), 0.1)
		pose_elapsed += delta
		pose_period_timer -= delta
		if pose_period_timer <= 0.0 or action != period_action:
			pose_period_timer = 0.1
			period_action = action
			cached_pose_period = vita_pose_period(get_viewport().get_camera())
		# Frames are never exactly 33.3 ms: half a frame of slack keeps "every frame" from now and then becoming every second one.
		var period = cached_pose_period
		var slack = frame_time_smooth * 0.5
		if pose_elapsed + slack < period:
			idle_left = min(period - pose_elapsed - slack, cull_timer)
			return
		# Many soldiers due at once are spread over the next frames; nobody waits longer than one extra period.
		var frame = Engine.get_idle_frames()
		if POSE_LOAD.frame != frame:
			POSE_LOAD.frame = frame
			POSE_LOAD.poses = 0
		if POSE_LOAD.poses >= POSES_PER_FRAME and pose_elapsed < period * 2.0 and camera_distance_squared > 100.0: return
		POSE_LOAD.poses += 1
		idle_left = min(period - slack, cull_timer)
		delta = pose_elapsed
		pose_elapsed = 0.0
		pose_updates += 1
	if death_locked:
		if is_instance_valid(animation) and animation.is_playing():
			animation.advance(delta)
			remove_horizontal_root_motion() # not deferred: that posed and skinned the whole body twice
		return
	if action == "" or not animation.is_playing():
		play_state("run" if sprinting else ("walk" if moving else "idle"))

	# Distance-based Skeletal Animation & Mesh LOD:
	# Close (< 12m): Step every frame (full rate), LOD1 (full fidelity mesh)
	# Medium (12m - 28m): Step every 2nd frame (15 fps), LOD2 (50% poly mesh)
	# Far (> 28m): Step every 4th frame (~8 fps), LOD3 (25% poly mesh)
	# Immediate combat actions (reaction, fire) step immediately.
	var interval = 1
	var target_lod = 1
	var cam = get_viewport().get_camera() if get_viewport() else null
	if is_instance_valid(cam):
		var dist_sq = global_transform.origin.distance_squared_to(cam.global_transform.origin)
		if dist_sq > 784.0:
			interval = 4
			target_lod = 3
		elif dist_sq > 144.0:
			interval = 2
			target_lod = 2

	# Vita software-skins on the CPU. Use the existing reduced meshes even
	# nearby, keeping full skeleton/animation, weapon and hit detection.
	if throttle_hidden_animation:
		# Elapsed-time budget above replaces frame skipping. At 10 FPS an
		# every-fourth-frame rule reduced distant poses to only 2.5 FPS.
		interval = 1
		target_lod = max(2, target_lod)
		if is_instance_valid(cam) and global_transform.origin.distance_squared_to(cam.global_transform.origin) > 144.0:
			target_lod = 3

	if target_lod != current_lod:
		_apply_lod(target_lod)

	# The held gun is as heavy as the whole body (~3.5k indices); at 50 m+ it is a few
	# pixels on Vita, so skip drawing it there.
	if throttle_hidden_animation and is_instance_valid(cam) and is_instance_valid(attachment):
		var far_gun = global_transform.origin.distance_squared_to(cam.global_transform.origin) > 2500.0
		if far_gun != gun_far_hidden:
			gun_far_hidden = far_gun
			attachment.visible = not death_locked and not gun_far_hidden

	_update_invulnerable_flash(delta)

	if not is_instance_valid(animation):
		return

	if action in ["reaction", "fire"] or interval == 1:
		_lod_step_counter = 0
		var step = delta + _lod_accum_delta
		_lod_accum_delta = 0.0
		if animation.playback_process_mode == AnimationPlayer.ANIMATION_PROCESS_MANUAL:
			animation.advance(step)
		_advance_gun_animation(step)
		remove_horizontal_root_motion()
	else:
		_lod_accum_delta += delta
		_lod_step_counter += 1
		if _lod_step_counter % interval == 0:
			var step = _lod_accum_delta
			_lod_accum_delta = 0.0
			if animation.playback_process_mode == AnimationPlayer.ANIMATION_PROCESS_MANUAL:
				animation.advance(step)
			remove_horizontal_root_motion()

func remove_horizontal_root_motion():
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_remove_horizontal_root_motion()
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_remove_horizontal_root_motion()
	_runtime_profiler.add_time("animation.root_motion", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_remove_horizontal_root_motion():
	if not is_instance_valid(skeleton):
		return
	var index = root_bone
	if index >= 0:
		var pose = skeleton.get_bone_pose(index)
		pose.origin.x = 0
		pose.origin.z = 0
		skeleton.set_bone_pose(index, pose)
	if moving and abs(lean_amount) > 0.05:
		apply_movement_lean()
	if abs(look_pitch) > 0.01:
		for bone in posture_bones:
			if bone >= 0:
				var pose = skeleton.get_bone_pose(bone)
				pose.basis = pose.basis * Basis(Vector3.RIGHT, clamp(look_pitch, -0.8, 0.8) * 0.18)
				skeleton.set_bone_pose(bone, pose)

func apply_movement_lean():
	var lean_angle = lean_amount * 0.28
	for b_idx in posture_bones:
		if b_idx >= 0:
			var pose = skeleton.get_bone_pose(b_idx)
			var roll = Basis(Vector3.FORWARD, lean_angle * 0.5)
			pose.basis = pose.basis * roll
			skeleton.set_bone_pose(b_idx, pose)

func vita_pose_period(camera):
	var cap = 1.0/max(1,vita_animation_hz)
	if not is_instance_valid(camera): return max(cap,1.0/15.0)
	var offset = global_transform.origin + Vector3(0,0.8,0) - camera.global_transform.origin
	# Conservative 3 m actor sphere. Only reject objects entirely behind the
	# camera here; native frustum culling still decides rendered geometry.
	camera_distance_squared = offset.length_squared()
	# Outside the view in any direction nobody sees the pose; the held gun still follows closely enough for its shots.
	if budget_culled or offset.dot(-camera.global_transform.basis.z)<-3.0: return max(cap,1.0/3.0)
	# Skinning runs on its own core since v26, so a pose costs the game about a quarter of a millisecond instead of two: every
	# frame up close, every 2nd at mid range, every 3rd far away (30/15/10 a second at 30 FPS).
	var frames = 1.0
	if camera_distance_squared > 1225.0: frames = 3.0
	elif camera_distance_squared > 225.0: frames = 2.0
	# Shots, hits, melee and reloads are what the player watches for.
	if action in ["reaction","fire","melee","reload"]: frames = max(1.0, frames - 1.0)
	# When frames run late, poses give way before the frame rate does.
	if frame_time_smooth > 0.036: frames += 1.0
	return max(cap,max(frames/30.0,frame_time_smooth*frames))

func _setup_lod_meshes():
	lod_meshes.clear()
	current_lod = 1
	if not is_instance_valid(skeleton):
		return
	for child in skeleton.get_children():
		if child is MeshInstance:
			var n = child.name.to_lower()
			if "lod3" in n:
				lod_meshes[3] = child
			elif "lod2" in n:
				lod_meshes[2] = child
			elif "lod1" in n:
				lod_meshes[1] = child
	if lod_meshes.empty():
		for child in skeleton.get_children():
			if child is MeshInstance:
				lod_meshes[1] = child
				break
	_apply_lod(1)

const CAMERA_VIEW = {} # shared by all soldiers
func update_budget_culling():
	if not is_instance_valid(model): return
	var hide=false
	if budget_culling:
		var camera=get_viewport().get_camera()
		if is_instance_valid(camera):
			var view=CAMERA_VIEW
			var frame=Engine.get_idle_frames()
			if view.get("frame")!=frame or view.camera!=camera:
				# Worked out once per frame for all soldiers.
				view.frame=frame
				view.camera=camera
				view.far=camera.far+3.0
				view.perspective=camera.projection==Camera.PROJECTION_PERSPECTIVE
				var size=get_viewport().get_visible_rect().size
				var aspect=size.x/max(1.0,size.y)
				# Use the wider FOV for BOTH axes, expanded by a 3 m sphere:
				# conservative for either Camera keep-aspect setting and scopes.
				view.tangent=tan(deg2rad(camera.fov*.5))*max(1.0,max(aspect,1.0/aspect))
				view.margin=3.0*sqrt(1.0+view.tangent*view.tangent)
			var eye=camera.global_transform
			var local=eye.basis.xform_inv(global_transform.origin+Vector3(0,.8,0)-eye.origin)
			var depth=-local.z
			hide=depth < -3.0 or depth>view.far
			if not hide and view.perspective:
				var bound=depth*view.tangent+view.margin
				hide=abs(local.x)>bound or abs(local.y)>bound
	if hide!=budget_culled:
		budget_culled=hide
		model.visible=not hide

func set_debug_lod_overlay(enabled: bool):
	debug_lod_overlay = enabled
	_apply_lod(current_lod)

func _get_lod_debug_material(lod_level: int) -> Material:
	if _debug_lod_materials.has(lod_level):
		return _debug_lod_materials[lod_level]
	var mat = SpatialMaterial.new()
	mat.flags_unshaded = true
	match lod_level:
		1:
			mat.albedo_color = Color(0.1, 0.9, 0.2, 1.0) # Green = LOD1 (< 12m)
		2:
			mat.albedo_color = Color(0.95, 0.85, 0.1, 1.0) # Yellow = LOD2 (12m - 28m)
		3:
			mat.albedo_color = Color(0.95, 0.15, 0.15, 1.0) # Red = LOD3 (> 28m)
		_:
			mat.albedo_color = Color(0.5, 0.5, 0.5, 1.0)
	_debug_lod_materials[lod_level] = mat
	return mat

func _apply_lod(target_lod):
	current_lod = target_lod
	if lod_meshes.empty():
		return
	var active_mesh = lod_meshes.get(current_lod)
	if not active_mesh:
		if current_lod == 3 and lod_meshes.has(2):
			active_mesh = lod_meshes[2]
		else:
			active_mesh = lod_meshes.get(1)
	for lvl in lod_meshes:
		var m = lod_meshes[lvl]
		if is_instance_valid(m):
			m.visible = (m == active_mesh)
			if m == active_mesh:
				if debug_lod_overlay:
					m.material_override = _get_lod_debug_material(current_lod)
				else:
					m.material_override = null

var _flash_pass_mat: ShaderMaterial = null
var _flash_applied: bool = false

func _get_flash_pass_material() -> ShaderMaterial:
	if _flash_pass_mat == null:
		_flash_pass_mat = ShaderMaterial.new()
		_flash_pass_mat.shader = preload("res://shaders/character_flash.shader")
		ModelTools.set_fog_parameters(_flash_pass_mat, fog_settings)
	return _flash_pass_mat

# The flash is a second additive pass over the whole body (Godot draws every next_pass as another
# draw of the mesh: +~3.5k vertices per body). On console-class platforms only bodies within
# FLASH_RANGE metres of the camera flash; beyond that the glow is a few pixels anyway.
const FLASH_RANGE_SQ = 144.0
var flash_range_limited = ModelTools.uses_light_models()

func _flash_visible():
	if not invulnerable_flash: return false
	if not flash_range_limited: return true
	var camera = get_viewport().get_camera() if get_viewport() else null
	if not is_instance_valid(camera): return true
	return global_transform.origin.distance_squared_to(camera.global_transform.origin) <= FLASH_RANGE_SQ

func _update_invulnerable_flash(delta):
	if not _flash_visible():
		if _flash_applied or _flash_timer > 0.0:
			_set_material_emission(false)
			_flash_timer = 0.0
			_flash_applied = false
		return
	_flash_timer += delta
	# Smooth sinusoidal breathing pulse (0.9s period) with 25% reduced peak brightness (0.26 max)
	var pulse = 0.5 + 0.5 * sin(_flash_timer * (PI * 2.0 / 0.9))
	var brightness = pulse * 0.26
	var flash_mat = _get_flash_pass_material()
	flash_mat.set_shader_param("brightness", brightness)
	if not _flash_applied:
		_set_material_emission(true)
		_flash_applied = true

func _set_material_emission(active: bool):
	var flash_mat = _get_flash_pass_material() if active else null
	var meshes_to_update = []
	for lvl in lod_meshes:
		if is_instance_valid(lod_meshes[lvl]):
			meshes_to_update.append(lod_meshes[lvl])
	if meshes_to_update.empty() and is_instance_valid(model):
		var stack = [model]
		while not stack.empty():
			var n = stack.pop_back()
			if n is MeshInstance:
				meshes_to_update.append(n)
			for ch in n.get_children():
				stack.append(ch)
	for m in meshes_to_update:
		for s in range(m.get_surface_material_count()):
			var mat = m.get_surface_material(s)
			if mat == null:
				mat = m.get_active_material(s)
			if mat is SpatialMaterial or (mat is ShaderMaterial and mat.shader == preload("res://shaders/source_fog.shader")):
				mat.next_pass = flash_mat
