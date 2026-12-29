extends Node

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")
const ModelTools = preload("res://scripts/model_tools.gd")
var character_clips = {}
var character_clip_order = []
const CHARACTER_CLIP_LIMIT = 48
var character_chunk_loads = 0
var bomb_mask_data = null

# Per-uniform TNT accessory surface masks (parsed once; actors used to re-parse the file).
func bomb_masks(uniform_id):
	if bomb_mask_data == null:
		bomb_mask_data = {}
		var file = File.new()
		if file.open("res://assets/objectives/original_bomb/character_masks.json", File.READ) == OK:
			var parsed = JSON.parse(file.get_as_text())
			file.close()
			if parsed.error == OK and parsed.result is Dictionary: bomb_mask_data = parsed.result
	return bomb_mask_data.get(str(uniform_id), {}).get("meshes", {})
var character_clips_prewarmed = false
var character_clip_cache_hits = 0

var animation_cache = {}
var animation_cache_order = []
const WEAPON_ANIMATION_CACHE_LIMIT = 3
var uniforms = []
var character_index = {}
var character_cache = {}
var character_cache_order = []

func _ready():
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("ASSET_LIB", "Loading character catalogs...")
	var file = File.new()
	file.open("res://assets/characters/catalog.json", File.READ)
	uniforms = JSON.parse(file.get_as_text()).result
	file.close()
	file.open("res://assets/characters/animation_libraries.json", File.READ)
	character_index = JSON.parse(file.get_as_text()).result
	file.close()
	if has_node("/root/DebugLogger"):
		get_node("/root/DebugLogger").log_event("ASSET_LIB", "Catalogs loaded: uniforms=%d, animation_clips=%d" % [uniforms.size(), character_index.size()])

# Which clips actors ask for (cache misses only), for building the bot animation set.
var requested_clips = {}

func character_animation(clip):
	requested_clips[clip] = int(requested_clips.get(clip, 0)) + 1
	if bot_pack.has(clip): return bot_pack[clip]
	if not character_index.has(clip):
		return null
	if character_clips.has(clip):
		character_clip_cache_hits += 1
		character_clip_order.erase(clip)
		character_clip_order.append(clip)
		return character_clips[clip]
	var path = character_index[clip]
	if not character_cache.has(path):
		# Godot 3 has a fixed pool-allocation limit; keep only two source chunks
		# resident. Actors retain the handful of animations they actually use.
		if not is_instance_valid(_runtime_profiler) and is_inside_tree():
			_runtime_profiler = get_node_or_null("/root/RuntimeProfiler")
		var start_us = OS.get_ticks_usec()
		character_chunk_loads += 1
		# Logged BEFORE the load: a crash inside it would otherwise leave no trace.
		if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("CLIP_CHUNK", "begin %s for clip %s" % [path.get_file(), clip])
		var scene = load(path).instance()
		var player = find_type(scene, "AnimationPlayer")
		var clips = {}
		for name in player.get_animation_list():
			clips[name] = player.get_animation(name)
		scene.free()
		if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("CLIP_CHUNK", "%s %d ms for clip %s" % [path.get_file(), (OS.get_ticks_usec() - start_us) / 1000, clip])
		character_cache[path] = clips
		if is_instance_valid(_runtime_profiler) and _runtime_profiler.enabled:
			_runtime_profiler.add_time("load.character_animation_chunk", OS.get_ticks_usec() - start_us)
		character_cache_order.append(path)
		while character_cache_order.size() > 2:
			character_cache.erase(character_cache_order.pop_front())
	character_cache_order.erase(path)
	character_cache_order.append(path)
	var animation = character_cache[path].get(clip, null)
	if animation != null:
		character_clips[clip] = animation
		character_clip_order.append(clip)
		while character_clip_order.size() > CHARACTER_CLIP_LIMIT:
			character_clips.erase(character_clip_order.pop_front())
	return animation

# Bots otherwise pull each state clip from a ~1.3 s Vita chunk load in mid-fight
# (two-chunk cache thrashes). Resolve the common rifle/SMG set once, grouped by
# chunk so every chunk loads a single time, while the loading screen is up.
# tools/make_bot_animation_pack.gd builds ONE file with every clip bots can request (88 clips from 18
# chunks, 1.5 MB). Loading it once beats pulling 1-2 s chunk files on demand in the middle of a fight.
const BOT_PACK = "res://assets/characters/bot_animations.scn"
var bot_pack = {}
var bot_pack_loaded = false

func load_bot_animation_pack():
	if bot_pack_loaded: return
	bot_pack_loaded = true
	if not ResourceLoader.exists(BOT_PACK): return
	var start_ms = OS.get_ticks_msec()
	var scene = load(BOT_PACK).instance()
	var player = find_type(scene, "AnimationPlayer")
	if player:
		for clip in player.get_animation_list(): bot_pack[clip] = player.get_animation(clip)
	scene.free()
	if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("CLIP_PACK", "%d clips loaded in %d ms" % [bot_pack.size(), OS.get_ticks_msec() - start_ms])

func prewarm_character_clips():
	if character_clips_prewarmed: return
	character_clips_prewarmed = true
	load_bot_animation_pack()
	if not bot_pack.empty(): return
	var wanted = []
	for prefix in ["rifle_ras_mp_", "rifle_rac_mp_", "smg_sas_mp_", "smg_sac_mp_"]:
		for suffix in ["idle", "mv_run_f", "mv_walk_f", "attack_shoot", "attack", "idle_reload", "idle_aim", "idle_aiming", "attack_melee", "idle_jump"]:
			for tail in ["", "_rifle"]:
				var clip = prefix + suffix + tail
				if character_index.has(clip): wanted.append(clip)
	if character_index.has("rac_xx_mv_run_aim_a_fwd"): wanted.append("rac_xx_mv_run_aim_a_fwd")
	wanted.sort_custom(self, "_clip_chunk_order")
	for clip in wanted: character_animation(clip)

func _clip_chunk_order(a, b):
	var pa = character_index[a]
	var pb = character_index[b]
	return pa < pb if pa != pb else a < b

func find_type(node, type_name):
	if node.is_class(type_name):
		return node
	for child in node.get_children():
		var found = find_type(child, type_name)
		if found:
			return found
	return null

func animations(path):
	if animation_cache.has(path):
		animation_cache_order.erase(path)
		animation_cache_order.append(path)
		return animation_cache[path]
	# tools/make_viewmodel_animations.gd: the same clips without the mesh and textures beside them.
	var slim = path.get_basename() + "_anims.scn"
	var scene = load(slim if ResourceLoader.exists(slim) else path).instance()
	var source = find_type(scene, "AnimationPlayer")
	var result = {}
	if source:
		for clip in source.get_animation_list():
			result[clip] = source.get_animation(clip)
	scene.free()
	animation_cache[path] = result
	animation_cache_order.append(path)
	while animation_cache_order.size() > WEAPON_ANIMATION_CACHE_LIMIT:
		animation_cache.erase(animation_cache_order.pop_front())
	return result

# Every first-person gun wears the same arms. Loading and rebuilding their mesh took about 580 ms of each gun's build on the
# Vita, so the scene and its finished meshes are kept for the uniform in use. Only where the finished material lives on the
# mesh: elsewhere each gun needs its own material copies (the spawn glow edits them).
var arms_path = ""
var arms_scene = null
var arms_meshes = {}

func viewmodel_arms(path):
	if arms_path != path:
		arms_path = path
		arms_scene = load(path)
		arms_meshes = {}
	var arms = arms_scene.instance()
	if arms_meshes.empty():
		ModelTools.prepare_materials(arms, true)
		if ModelTools.uses_vita_materials(): _collect_meshes(arms, arms, arms_meshes)
		return arms
	for node_path in arms_meshes:
		var node = arms.get_node(node_path)
		node.mesh = arms_meshes[node_path]
		node.software_skinning_transform_normals = false
		node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		for index in range(node.mesh.get_surface_count()): node.set_surface_material(index, node.mesh.surface_get_material(index))
	return arms

func _collect_meshes(root, node, found):
	if node is MeshInstance and node.mesh: found[root.get_path_to(node)] = node.mesh
	for child in node.get_children(): _collect_meshes(root, child, found)

func add_animations(root, path):
	var player = AnimationPlayer.new()
	root.add_child(player)
	var clips = animations(path)
	for name in clips:
		player.add_animation(name, clips[name])
	return player
