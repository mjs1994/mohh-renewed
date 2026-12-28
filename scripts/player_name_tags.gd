extends Node
# Names over nearby soldiers. Each one is a Node2D placed with the final camera of the frame,
# at fractions of a pixel, in a smoothly filtered copy of the original small font: snapping to whole pixels made them jump, and
# the unfiltered font crawled in between. They fade instead of popping, and a soldier who crouches takes the name down gradually.
var hud
var labels = {} # key -> Label; its parent is the anchor
var tags = {} # key -> {"alpha", "clear", "check", "height", "used"}
var name_font
var last_us = 0
const REACH = 11.2
const FADE_FROM = 9.7
const FADE_SECONDS = 0.14
const LOOK_AGAIN = 0.1 # seconds between two checks of whether a wall is in between

func _ready():
	name_font = smooth_font("res://assets/ui/original/moh_14.fnt")
	set_process(false)
	VisualServer.connect("frame_pre_draw", self, "_render_update")

static func smooth_font(path):
	var source = load(path)
	var font = BitmapFont.new()
	font.height = source.height
	font.ascent = source.ascent
	var textures = []
	for i in range(source.get_texture_count()):
		var texture = ImageTexture.new()
		texture.create_from_image(source.get_texture(i).get_data(), Texture.FLAG_FILTER)
		textures.append(texture)
	font.textures = textures
	font.chars = source.chars
	font.kernings = source.kernings
	return font

func _render_update():
	if is_instance_valid(hud) and is_instance_valid(hud.player):
		hud.player._update_spectator_render_camera()
	_process(0.0)

func _exit_tree():
	for label in labels.values():
		if is_instance_valid(label): label.get_parent().queue_free()
	labels.clear()
	tags.clear()

func _remove_label(key):
	tags.erase(key)
	if labels.has(key):
		if is_instance_valid(labels[key]): labels[key].get_parent().queue_free()
		labels.erase(key)

func _process(delta):
	if delta <= 0.0:
		var now = OS.get_ticks_usec()
		delta = clamp((now - last_us) / 1000000.0, 0.0, 0.1)
		last_us = now
	for tag in tags.values(): tag.used = false
	_place_all(delta)
	for key in tags.keys():
		if not is_instance_valid(labels.get(key)):
			_remove_label(key)
			continue
		var tag = tags[key]
		if not tag.used: tag.alpha = 0.0
		labels[key].visible = tag.alpha > 0.0

func _place_all(delta):
	if not is_instance_valid(hud) or not is_instance_valid(hud.player) or not hud.marks.is_visible_in_tree() or hud.scoreboard.visible: return
	var game = hud.player.get_parent()
	if game.dedicated_server: return
	if is_instance_valid(game.performance_options) and not game.performance_options.show_name_tags: return
	var net = game.network_session
	if net.active:
		for id in net.remote_players:
			var subject = net.remote_players[id]
			if is_instance_valid(subject):
				var row = net.scores.get(id,{})
				_show(subject,str(row.get("name","Player %d" % int(id))),str(row.get("team",subject.team)),delta)
		# On a client the bots are copies of the host's, not the bot manager's.
		if game.game_mode_manager.current_mode_id != "campaign":
			for id in net.remote_bots:
				var subject = net.remote_bots[id]
				if is_instance_valid(subject):
					var row = net.scores.get(id,{})
					_show(subject,str(row.get("name","Bot")),str(row.get("team",subject.team)),delta)
	# In the campaign only the other players carry a name.
	if is_instance_valid(game.bot_manager) and game.game_mode_manager.current_mode_id != "campaign":
		for subject in game.bot_manager.get_active_bots():
			if is_instance_valid(subject): _show(subject,str(subject.bot_name),str(subject.team),delta)

func _label(key):
	if labels.has(key) and is_instance_valid(labels[key]): return labels[key]
	var label = Label.new()
	label.name = "PlayerNameTag"
	label.align = Label.ALIGN_CENTER
	label.add_font_override("font",name_font)
	label.add_color_override("font_color",Color.white)
	label.add_color_override("font_color_shadow",Color(0,0,0,0.9))
	label.add_constant_override("shadow_offset_x",1)
	label.add_constant_override("shadow_offset_y",1)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# A Control rounds its own position; the Node2D around it does not.
	var anchor = Node2D.new()
	anchor.name = "PlayerNameAnchor"
	hud.marks.add_child(anchor)
	anchor.add_child(label)
	labels[key] = label
	tags[key] = {"alpha": 0.0, "clear": false, "check": 0.0, "height": 1.70, "used": false}
	return label

func _write(label,text):
	if label.text == text: return
	label.text = text
	label.rect_size = label.get_minimum_size()
	label.rect_position = Vector2(-round(label.rect_size.x*0.5),-name_font.get_ascent())

func _on_canvas(world):
	return hud.marks.get_global_transform_with_canvas().affine_inverse().xform(hud.player.camera.unproject_position(world))

func _show(subject,text,team,delta):
	if subject.health <= 0 or not is_instance_valid(subject.actor): return
	var actor = subject.actor
	var camera = hud.player.camera
	# Most soldiers are out of reach and done here.
	if camera.global_transform.origin.distance_squared_to(actor.global_transform.origin) > 170.0: return
	var key = subject.get_instance_id()
	var fresh = not tags.has(key)
	var label = _label(key)
	if fresh: subject.connect("tree_exiting",self,"_remove_label",[key])
	var tag = tags[key]
	var height = 1.34 if actor.crouched else 1.70
	tag.height = height if tag.alpha <= 0.0 else lerp(height,tag.height,exp(-delta*12.0))
	var anchor = actor.global_transform.xform(Vector3(0,tag.height,0))
	var distance = camera.global_transform.origin.distance_to(anchor)
	if distance > REACH or camera.is_position_behind(anchor): return
	tag.used = true
	tag.check -= delta
	if tag.check <= 0.0 or tag.alpha <= 0.0:
		tag.check = LOOK_AGAIN
		tag.clear = hud.player.get_world().direct_space_state.intersect_ray(camera.global_transform.origin,anchor,[hud.player,subject],1|2).empty()
	var wanted = clamp((REACH-distance)/(REACH-FADE_FROM),0.0,1.0) if tag.clear else 0.0
	tag.alpha = move_toward(tag.alpha,wanted,delta/FADE_SECONDS)
	_write(label,text)
	label.get_parent().position = _on_canvas(anchor)
	var mode = hud.player.get_parent().game_mode_manager.current_mode
	var colour = Color(0.95,0.92,0.86)
	if is_instance_valid(mode) and mode.team_based:
		colour = Color(0.28,1.0,0.32) if team=="Allies" else (Color(1.0,0.16,0.12) if team=="Axis" else Color(0.95,0.92,0.86))
	colour.a = tag.alpha
	label.modulate = colour
