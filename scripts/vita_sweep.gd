extends Node
# Automatic Vita bottleneck sweep. The benchmark-only VPK starts this directly:
# it loads one map, changes ONE variable per stage in a frozen scene, and shows
# the answer on screen. Core stages run forward then reverse to expose drift; each
# HUD element is then hidden on its own to find the expensive one.
# State is saved before every stage; if the console crashes, relaunching resumes,
# records the crashing setting as a result, and skips it.
# Resolution is NOT swept: resizing the render target at runtime crashes the Vita.
# Edit render_percent in this app's settings.cfg to compare resolutions between runs.
const WARMUP = 1.5
const MEASURE = 4.0
const STATE_PATH = "user://profiling/vita_sweep_state.json"
const CORE = [
	{"name": "baseline"},
	{"name": "look at sky", "pitch": 1.2},
	{"name": "look at ground", "pitch": -1.2},
	{"name": "world hidden", "world": false},
	{"name": "HUD hidden", "hud": false},
	{"name": "weapon hidden", "viewmodel": false},
	{"name": "rain 72", "rain": 72},
	{"name": "rain 144", "rain": 144},
	{"name": "rain 288", "rain": 288},
	{"name": "arms hidden", "arms": false},
	{"name": "gun hidden", "gun": false},
	{"name": "pose frozen", "anim": false},
]
var base = {"render": 75, "view": 60, "textures": true, "pitch": 0.0, "world": true, "hud": true, "viewmodel": true, "rain": 0,
	"arms": true, "gun": true, "anim": true, "hud_hide": -1, "bots": 0, "bots_view": false, "bots_mod": "", "spot": -1, "cut": 0, "vf": 0, "vm_mat": 0}
var stages = []
var hud_visible_at_start = []
var spots = [] # [position, yaw] viewpoints chosen from the map's own spawn data
var home_spot = []
var bots_now = 0
var game
var label
var order = []
var step = 0
var elapsed = 0.0
var frames = 0
var frame_ms = []
var results = []
var crashed = []
var note = ""
var running = false
var finished = false

func start(p_game):
	game = p_game
	var layer = CanvasLayer.new()
	layer.layer = 200
	add_child(layer)
	var shade = ColorRect.new()
	shade.color = Color(0, 0, 0, 0.55)
	shade.rect_position = Vector2(0, 0)
	shade.rect_size = Vector2(430, 544)
	layer.add_child(shade)
	label = Label.new()
	label.rect_position = Vector2(10, 8)
	label.rect_size = Vector2(420, 530)
	layer.add_child(label)
	say("Loading map...")
	yield(get_tree(), "idle_frame")
	game.main_menu.close_menu()
	if not game.is_map_loaded:
		var loading = game.load_map_by_id("2_285", false)
		if loading is GDScriptFunctionState: yield(loading, "completed")
	game.bot_manager.set_bot_count(0)
	game.player.menu_open = false
	game.player.automated = true
	game.player.set_physics_process(false)
	game.player.invulnerable_timer = 99999.0
	game.hud.get_child(0).visible = true
	game.performance_options.uncapped_benchmark = true
	base.render = game.performance_options.render_percent # whatever the settings say
	home_spot = [game.player.translation, game.player.rotation.y]
	build_stages()
	resume_state()
	begin_stage()

func build_stages():
	stages = CORE.duplicate()
	var core_count = stages.size()
	# Draw-distance cost depends on where you stand, so measure three viewpoints that
	# look along the map's long axis, at three distances each.
	var meta = game.recovered_map.metadata
	var allies = meta.get("allies_spawns", [])
	var axis = meta.get("axis_spawns", [])
	if not allies.empty() and not axis.empty():
		var a = Vector3(allies[0][0], allies[0][1], allies[0][2])
		var b = Vector3(axis[0][0], axis[0][1], axis[0][2])
		var c = Vector3(home_spot[0].x, home_spot[0].y, home_spot[0].z)
		spots = [[a, look_yaw(a, b)], [b, look_yaw(b, a)], [c, look_yaw(c, Vector3((a.x + b.x) * 0.5, 0, (a.z + b.z) * 0.5))]]
		var letters = ["A", "B", "C"]
		for i in range(spots.size()):
			# Nothing exists beyond 125 m on this map, so 250 m only repeated 125 m.
			stages.append({"name": "%s far 60m" % letters[i], "spot": i, "view": 60})
			stages.append({"name": "%s far 125m" % letters[i], "spot": i, "view": 125})
			stages.append({"name": "%s 125m small cut 60" % letters[i], "spot": i, "view": 125, "cut": 60})
			stages.append({"name": "%s 125m small cut 40" % letters[i], "spot": i, "view": 125, "cut": 40})
	# Where does the ~20 ms that remains with the world hidden go, and what does the
	# weapon really cost? Each stage changes one thing; compare with its neighbours.
	stages.append({"name": "floor: world+weapon hidden", "world": false, "viewmodel": false})
	stages.append({"name": "floor: +HUD hidden", "world": false, "viewmodel": false, "hud": false})
	stages.append({"name": "world hidden, pose frozen", "world": false, "anim": false})
	# Measured on device 21 Nov: textures off and stripped vertex formats changed nothing.
	# Weapon shader test below keeps culling OFF (these models are double-sided; back-face
	# culling left holes) and never builds a new Shader (the Vita cannot compile one at run
	# time and crashes).
	stages.append({"name": "weapon: simple unshaded material", "vm_mat": 1})
	var children = game.hud.root.get_children()
	hud_visible_at_start = []
	for child in children: hud_visible_at_start.append(child is CanvasItem and child.visible)
	for i in range(children.size()):
		if children[i] is CanvasItem and children[i].visible:
			stages.append({"name": "HUD " + describe(children[i]), "hud_hide": i})
	order = []
	for i in range(stages.size()): order.append(i)
	for i in range(core_count - 1, -1, -1): order.append(i)
	# Bot stages run LAST so a crash there cannot lose the other results. "in view" freezes the bots'
	# AI and parks them 8-30 m ahead of the camera, which isolates what visible bots cost to render and
	# animate; "live" lets them walk and fight.
	# The "mod" stages split a visible bot's cost: pose frozen (no animation/skinning updates), guns
	# hidden, all bot meshes hidden (scripts and animation still run).
	for item in [["bots 4 in view", 4, true, ""], ["bots 4 pose frozen", 4, true, "frozen"], ["bots 4 guns hidden", 4, true, "no_guns"],
			["bots 4 meshes hidden", 4, true, "no_meshes"], ["bots 8 in view", 8, true, ""], ["bots 4 live", 4, false, ""], ["bots 8 live", 8, false, ""]]:
		stages.append({"name": item[0], "bots": item[1], "bots_view": item[2], "bots_mod": item[3], "warmup": 4.0})
		order.append(stages.size() - 1)

# Park (and freeze) the bots in front of the camera, or let them loose again.
func arrange_bots(in_view, mod = ""):
	var camera = game.player.camera
	var origin = camera.global_transform.origin
	var forward = -camera.global_transform.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length() > 0.01 else Vector3(0, 0, -1)
	var right = forward.cross(Vector3.UP)
	var bots = game.bot_manager.active_bots
	for i in range(bots.size()):
		var bot = bots[i]
		if not is_instance_valid(bot): continue
		bot.set_physics_process(not in_view)
		bot.set_process(not in_view)
		apply_bot_mod(bot, mod if in_view else "")
		if not in_view: continue
		var distance = 8.0 + (i % 4) * 7.0 + (i / 4) * 3.0
		var lateral = (float(i % 3) - 1.0) * distance * 0.35
		var position = origin + forward * distance + right * lateral + Vector3(0, -1.4, 0)
		bot.global_transform.origin = position
		bot.previous_position = position
		bot.current_position = position
		bot.invulnerable_timer = 0.0
		if is_instance_valid(bot.actor):
			bot.actor.invulnerable_flash = false
			bot.actor._update_invulnerable_flash(0.0)

func apply_bot_mod(bot, mod):
	var actor = bot.actor
	if not is_instance_valid(actor): return
	actor.automated = mod == "frozen"
	if is_instance_valid(actor.attachment): actor.attachment.visible = mod != "no_guns" and not actor.death_locked and not actor.gun_far_hidden
	var stack = [actor]
	while not stack.empty():
		var node = stack.pop_back()
		if node is MeshInstance: node.visible = mod != "no_meshes"
		for child in node.get_children(): stack.append(child)

func look_yaw(from, to):
	var d = to - from
	return atan2(-d.x, -d.z)

func describe(node):
	# Auto-named nodes are useless in a report; say what each one is.
	var text = str(node.name)
	if text.begins_with("@"):
		text = node.get_class()
		if node.get_script() != null: text = str(node.get_script().resource_path).get_file().get_basename()
	if node is Label and str(node.text) != "": text += " '" + str(node.text).left(6) + "'"
	elif node is TextureRect and node.texture != null: text += " " + str(node.texture.resource_path).get_file().get_basename()
	return text

func say(text):
	if is_instance_valid(label): label.text = text
	print("SWEEP ", text.replace("\n", " | "))

func read_state():
	var file = File.new()
	if file.open(STATE_PATH, File.READ) != OK: return {}
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	return parsed.result if parsed.error == OK and parsed.result is Dictionary else {}

func write_state(in_progress, done = false):
	Directory.new().make_dir_recursive("user://profiling")
	var file = File.new()
	if file.open(STATE_PATH, File.WRITE) == OK:
		file.store_string(JSON.print({"step": step, "in_progress": in_progress, "finished": done, "results": results, "crashed": crashed, "stage_count": stages.size()}))
		file.close()

func resume_state():
	var state = read_state()
	if state.empty() or bool(state.get("finished", false)) or int(state.get("step", 0)) >= order.size(): return
	if int(state.get("stage_count", -1)) != stages.size(): return # different build; start over
	step = int(state.step)
	results = state.get("results", [])
	crashed = []
	for index in state.get("crashed", []): crashed.append(int(index))
	if bool(state.get("in_progress", false)):
		var index = order[step]
		if not index in crashed: crashed.append(index)
		note = "Previous run CRASHED during: %s\n(recorded; skipping it)\n" % stages[index].name
		step += 1
	else:
		note = "Resuming at stage %d/%d\n" % [step + 1, order.size()]

func stage_config(index):
	var config = base.duplicate()
	for key in stages[index]: config[key] = stages[index][key]
	return config

var vm_saved = {}
const VM_PARAMS = ["source_texture", "source_color", "use_texture", "use_vertex_color", "uv_scale", "uv_offset", "alpha_cutoff"]

# 0 = as shipped, 1 = plain unshaded SpatialMaterial (no discard/fog maths),
# (variant 2, back-face culling, was removed: it left holes and crashed the Vita)
func apply_weapon_material(variant):
	var model = game.player.weapon_model
	if not is_instance_valid(model): return
	var stack = [model]
	while not stack.empty():
		var node = stack.pop_back()
		for child in node.get_children(): stack.append(child)
		if not node is MeshInstance or node.mesh == null: continue
		var id = node.get_instance_id()
		for i in range(node.mesh.get_surface_count()):
			var key = [id, i]
			if not vm_saved.has(key): vm_saved[key] = node.get_surface_material(i)
			var original = vm_saved[key]
			var replacement = original
			if variant != 0 and original is ShaderMaterial:
				if variant == 1:
					var simple = SpatialMaterial.new()
					simple.flags_unshaded = true
					simple.params_cull_mode = SpatialMaterial.CULL_DISABLED
					simple.albedo_texture = original.get_shader_param("source_texture")
					simple.albedo_color = original.get_shader_param("source_color")
					replacement = simple
			node.set_surface_material(i, replacement)

func apply_viewmodel(config):
	var model = game.player.weapon_model
	if not is_instance_valid(model): return
	if "arms_skeleton" in model and is_instance_valid(model.arms_skeleton):
		for child in model.arms_skeleton.get_children():
			if child is MeshInstance: child.visible = bool(config.arms)
	if "grenade_visual" in model and is_instance_valid(model.grenade_visual): model.grenade_visual.visible = bool(config.gun)
	if "arms_animation" in model and is_instance_valid(model.arms_animation): model.arms_animation.set_active(bool(config.anim))
	if "gun_animation" in model and is_instance_valid(model.gun_animation): model.gun_animation.set_active(bool(config.anim))

func begin_stage():
	running = false
	while step < order.size() and order[step] in crashed: step += 1
	if step >= order.size():
		finish()
		return
	var index = order[step]
	write_state(true)
	# Same clock as the engine's render_profile.txt (t_ms), so tools/read_render_profile.py can split per stage.
	if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("SWEEP_STAGE", "t_ms=%d stage=%s" % [OS.get_ticks_msec(), str(stages[index].name)])
	var config = stage_config(index)
	var options = game.performance_options
	options.view_distance = int(config.view)
	options.world_textures = bool(config.textures)
	options.show_viewmodel = bool(config.viewmodel)
	options.rain_count = int(config.rain)
	options.apply_settings()
	game.player.update_weapon_guard()
	if is_instance_valid(game.recovered_map.visibility_controller):
		game.recovered_map.visibility_controller.set_small_chunk_cutoff(float(config.cut))
		game.recovered_map.visibility_controller.set_vertex_variant(int(config.vf))
	apply_weapon_material(int(config.vm_mat))
	apply_viewmodel(config)
	var spot = home_spot if int(config.spot) < 0 else spots[int(config.spot)]
	var position = spot[0] if int(config.spot) < 0 else spot[0] + Vector3(0, 1.1, 0)
	game.player.translation = position
	game.player.previous_position = position
	game.player.current_position = position
	game.player.rotation.y = float(spot[1])
	# The player's own update skips the camera while automated, so place it explicitly.
	game.player.camera.global_transform.origin = position + Vector3(0, 0.6, 0)
	if int(config.bots) != bots_now:
		bots_now = int(config.bots)
		var spawning = game.bot_manager.set_bot_count(bots_now)
		if spawning is GDScriptFunctionState: yield(spawning, "completed")
		if bots_now > 0:
			for _i in range(30): yield(get_tree(), "idle_frame") # let spawned bots settle
	arrange_bots(bool(config.bots_view), str(config.bots_mod))
	game.player.pitch = float(config.pitch)
	game.player.camera.rotation.x = float(config.pitch)
	game.recovered_map.visible = bool(config.world)
	var hud_children = game.hud.root.get_children()
	for i in range(hud_children.size()):
		# Respect each element's normal state; hidden ones (scoreboard, diagnostics) stay hidden.
		if hud_children[i] is CanvasItem: hud_children[i].visible = hud_visible_at_start[i] and bool(config.hud) and i != int(config.hud_hide)
	elapsed = 0.0
	frames = 0
	frame_ms = []
	running = true
	say("%sStage %d/%d: %s\nDo not touch the console.\n\n%s" % [note, step + 1, order.size(), stages[index].name, summary_text()])

func _process(delta):
	if finished or not running: return
	var before = elapsed
	elapsed += delta
	var warm = float(stages[order[step]].get("warmup", WARMUP))
	if before >= warm:
		frames += 1
		frame_ms.append(delta * 1000.0)
	if elapsed < warm + MEASURE: return
	var index = order[step]
	frame_ms.sort()
	var total = 0.0
	for ms in frame_ms: total += ms
	results.append({
		"stage": stages[index].name, "index": index, "pass": 1 if step < stages.size() else 2,
		"frames": frames, "fps": frames / max(0.0001, total / 1000.0),
		"mean_ms": total / max(1, frames), "p95_ms": frame_ms[int(frame_ms.size() * 0.95)] if not frame_ms.empty() else 0.0,
		"max_ms": frame_ms[frame_ms.size() - 1] if not frame_ms.empty() else 0.0,
		"draw_calls": Performance.get_monitor(Performance.RENDER_DRAW_CALLS_IN_FRAME),
		"vertices": Performance.get_monitor(Performance.RENDER_VERTICES_IN_FRAME),
		"objects": Performance.get_monitor(Performance.RENDER_OBJECTS_IN_FRAME)})
	running = false
	step += 1
	write_state(false)
	save_results()
	if step >= order.size(): finish()
	else: begin_stage()

func average_for(index):
	var fps = 0.0
	var count = 0
	var calls = 0.0
	var verts = 0.0
	for row in results:
		if int(row.index) == index:
			fps += row.fps
			calls += row.draw_calls
			verts += row.vertices
			count += 1
	if count == 0: return null
	return {"fps": fps / count, "ms": 1000.0 * count / max(0.0001, fps), "calls": calls / count, "verts": verts / count}

func summary_text():
	var reference = average_for(0)
	var lines = []
	for index in range(stages.size()):
		var row = average_for(index)
		if row == null: continue
		var delta_text = ""
		if reference != null and index != 0: delta_text = " %+.1f" % (row.ms - reference.ms)
		lines.append("%-17s %4.1ffps %5.1fms%s" % [str(stages[index].name).left(17), row.fps, row.ms, delta_text])
	for index in crashed: lines.append("%-17s CRASHED" % str(stages[index].name).left(17))
	return PoolStringArray(lines).join("\n")

func save_results():
	var file = File.new()
	Directory.new().make_dir_recursive("user://profiling")
	if file.open("user://profiling/vita_sweep.json", File.WRITE) != OK: return false
	file.store_string(JSON.print({"platform": OS.get_name(), "map": "2_285", "warmup": WARMUP, "measure": MEASURE, "base": base, "results": results,
		"crashed_stages": crashed, "summary": summary_text()}, "  "))
	file.close()
	return true

func finish():
	running = false
	finished = true
	game.performance_options.uncapped_benchmark = false
	game.performance_options.apply_frame_cap()
	game.recovered_map.visible = true
	var saved = save_results()
	write_state(false, true)
	say("DONE (render %d%%) saved: %s\n\n%s\n\nms = frame time; last number = change vs baseline.\nPress X or Start to exit." % [int(base.render), "yes" if saved else "NO", summary_text()])

func _input(event):
	if not finished: return
	if (event is InputEventJoypadButton and event.pressed) or (event is InputEventKey and event.pressed):
		get_tree().quit()
