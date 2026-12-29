extends CanvasLayer

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

const TexturePolicy = preload("res://scripts/texture_policy.gd")
var player
var root
var scope_overlay
var marks
var crosshair
var ammo_label
var grenade_label
var timer_label
var location_label
var status_label
var fps_label
var hits = 0
var shots = 0
var marker_time = 0.0
var elapsed = 0.0
var font
var record_label
var radar_texture
var stance_icon
var stance_stand
var stance_crouch
var stamina_bar
var radar_frame
const Style = preload("res://scripts/hud_style.gd")
var style = Style.HEROES1
var font_scale = Style.PLACES[Style.HEROES1].font_scale
var wounds # Heroes 2: the edges of the picture
var radar_hurt # Heroes 2: the compass glass turns brown with the wounds
var _stance_shown = "" # and since when, for the standing figure that fades in Heroes 2
var _stance_time = 0.0
const TOUCH_SHIFT = Vector2(0, -352)
var touch_shift = Vector2.ZERO
var health_frame
var ammo_icon
var grenade_icon
var is_scoped_aiming = false
var crosshair_bloom = 0.0
var feedback
var scoreboard
var scoreboard_hidden = {}
var health_bar
var out_of_ammo_label
var context_prompt_label
var pickup_icon
var spectator_label
var chat_label
var chat_input
var kill_feed_label
var mode_banner_label
var objective_status_label
var round_notification_label
var shot_feedback_label
var shot_feedback_timer = 0.0
var chat_messages = []
var kill_feed_messages = []
var out_of_ammo_timer = 0.0
var chat_active = false
var chat_team_only = false
var _hud_redraw_timer := 0.0
# Consoles pay roughly 0.3 ms per 2D draw. The static HUD is therefore drawn into one
# texture ten times a second and shown as a single quad; hit feedback, the scope
# overlay, the scoreboard and chat entry stay live in the main HUD root.
var cache_static = OS.get_name() in ["Vita", "PSVita"]
var static_cache
var static_root
var static_view
var _static_timer := 0.0
# Console: HUD logic (labels, prompts, pickup lookup) runs at 20 Hz; timers get the elapsed time.
var script_budget = OS.get_name() in ["Vita", "PSVita"]
var _script_accumulator := 0.0
const SCRIPT_PERIOD := 0.05
const SLOW_PERIOD := 0.2 # 5 Hz: things that change rarely (grenade count, clock, pickup prompt, game-mode banners); ammo/health/stance stay at full HUD rate
var _slow_accum := 0.0
var _fallback_timer_text := "30:00"
const STATIC_CACHE_INTERVAL := 0.1
const _HUD_REDRAW_INTERVAL := 0.0667  # ~15 Hz
var _chat_dirty := false
var _killfeed_dirty := false
var _diag_timer := 0.25  # Pre-charged so the first visible frame updates immediately
const _DIAG_INTERVAL := 0.25  # 4 Hz for diagnostics

func use_binding_text():
	if OS.get_name() in ["Vita","PSVita","Switch"]: return "D-PAD UP"
	if preload("res://scripts/menu_prompts.gd").touch_prompts(): return "HAND" # the button on the glass
	if get_viewport().has_meta("pad"): return "D-PAD UP" if get_viewport().get_meta("pad") else "F"
	if not Engine.has_meta("menu_pad"): return "F / D-PAD UP"
	return "D-PAD UP" if Engine.get_meta("menu_pad") else "F"

func text(value, position, scale_factor=1.5):
	var label = Label.new()
	label.text = value
	label.rect_position = position
	label.rect_scale = Vector2(scale_factor,scale_factor)
	label.add_font_override("font",font)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(label)
	return label

func picture(path, position, size):
	var node = TextureRect.new()
	node.texture = load("res://assets/ui/hud/"+path+".png")
	node.rect_position = position
	node.rect_size = size
	node.expand = true
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(node)
	return node

func _ready():
	font = load("res://assets/ui/original/moh_18.fnt")
	TexturePolicy.nearest(font)
	radar_texture = load("res://assets/ui/hud/comp_9272354c.png")
	radar_texture.flags |= Texture.FLAG_FILTER # it turns: unfiltered, its lines crawl
	stance_stand = load("res://assets/ui/hud/stan_916ee72e.png")
	stance_crouch = load("res://assets/ui/hud/stan_955268c9.png")
	TexturePolicy.nearest(stance_stand)
	TexturePolicy.nearest(stance_crouch)
	root = Control.new()
	root.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.modulate = Color(1.0, 1.0, 1.0, 0.92)
	add_child(root)
	scope_overlay = Control.new()
	scope_overlay.set_script(preload("res://scripts/hud_scope.gd"))
	scope_overlay.hud = self
	scope_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(scope_overlay)
	var pad_seat = get_viewport().has_meta("pad") and get_viewport().get_meta("pad") # split screen: a controller's picture keeps its own places
	touch_shift = TOUCH_SHIFT if preload("res://scripts/menu_prompts.gd").touch_device() and not pad_seat else Vector2.ZERO
	wounds = preload("res://scripts/hud_wounds.gd").new()
	wounds.hud = self
	root.add_child(wounds)
	radar_frame = picture("comp_44bcba66",Vector2(),Vector2(164,164))
	radar_hurt = picture("h2/compass_glass_hurt",Vector2(),Vector2(180,180))
	radar_hurt.visible = false
	stance_icon = picture("stan_916ee72e",Vector2(),Vector2(36,64))
	health_frame = Control.new()
	root.add_child(health_frame)
	health_bar = Control.new()
	health_bar.set_script(preload("res://scripts/health_fill.gd"))
	health_bar.rect_size = Vector2(162,46)
	root.add_child(health_bar)
	stamina_bar = Control.new()
	stamina_bar.set_script(preload("res://scripts/stamina_fill.gd"))
	stamina_bar.rect_size = Vector2(130,6)
	stamina_bar.embedded = true
	health_bar.stamina = stamina_bar
	root.add_child(stamina_bar)
	ammo_icon = picture("ammo_a07ac121",Vector2(844,505),Vector2(25,34))
	grenade_icon = picture("gren_5f421210",Vector2(926,506),Vector2(23,34))
	ammo_label = text("20/120",Vector2())
	ammo_label.align = Label.ALIGN_RIGHT
	grenade_label = text("4",Vector2())
	grenade_label.align = Label.ALIGN_RIGHT
	timer_label = text("30:00",Vector2())
	timer_label.align = Label.ALIGN_CENTER
	record_label = text("Best Record 0",Vector2(699,6),1.2)
	record_label.rect_size.x = 250 / 1.2
	record_label.align = Label.ALIGN_RIGHT
	location_label = text("",Vector2(15,8),0.6)
	location_label.modulate = Color(0.8,0.8,0.76,0.65)
	location_label.visible = false
	fps_label = text("30 FPS", Vector2(850, 8), 0.7)
	fps_label.visible = false
	fps_label.align = Label.ALIGN_RIGHT
	fps_label.modulate = Color(0.65, 0.95, 0.65, 0.85)
	status_label = Label.new()
	status_label.rect_position = Vector2(16,34)
	status_label.rect_size = Vector2(928,155)
	var diagnostic_style = StyleBoxFlat.new()
	diagnostic_style.bg_color = Color(0.025,0.035,0.025,0.94)
	diagnostic_style.content_margin_left = 8
	diagnostic_style.content_margin_top = 6
	status_label.add_stylebox_override("normal",diagnostic_style)
	status_label.visible = false
	root.add_child(status_label)
	crosshair = load("res://assets/ui/hud/cros_29e6b28b.png")
	TexturePolicy.nearest(crosshair)
	marks = Control.new()
	marks.set_script(preload("res://scripts/hud_marks.gd"))
	marks.hud = self
	marks.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(marks)
	feedback = Control.new()
	feedback.set_script(preload("res://scripts/hud_feedback.gd"))
	root.add_child(feedback)
	scoreboard = Control.new()
	scoreboard.set_script(preload("res://scripts/scoreboard.gd"))
	scoreboard.game = get_parent()
	root.add_child(scoreboard)
	out_of_ammo_label = text("Out of Ammo!", Vector2(355, 230), 1.0)
	out_of_ammo_label.rect_size = Vector2(250, 28)
	out_of_ammo_label.align = Label.ALIGN_CENTER
	out_of_ammo_label.add_color_override("font_color_shadow", Color(0.04, 0.04, 0.04, 0.95))
	out_of_ammo_label.add_constant_override("shadow_offset_x", 1)
	out_of_ammo_label.add_constant_override("shadow_offset_y", 1)
	out_of_ammo_label.visible = false
	context_prompt_label = text("", Vector2(0, 395), 1.1)
	context_prompt_label.rect_size = Vector2(960, 30)
	context_prompt_label.align = Label.ALIGN_CENTER
	context_prompt_label.add_color_override("font_color_shadow", Color(0.04, 0.04, 0.04, 0.95))
	context_prompt_label.add_constant_override("shadow_offset_x", 1)
	context_prompt_label.add_constant_override("shadow_offset_y", 1)
	context_prompt_label.visible = false
	pickup_icon = Control.new()
	pickup_icon.set_script(preload("res://scripts/generic_pickup_icon.gd"))
	pickup_icon.rect_position = Vector2(458, 428)
	pickup_icon.rect_size = Vector2(44, 32)
	pickup_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pickup_icon.visible = false
	root.add_child(pickup_icon)
	spectator_label = text("", Vector2(0, 447), 1.0)
	spectator_label.rect_size = Vector2(960, 44)
	spectator_label.align = Label.ALIGN_CENTER
	spectator_label.visible = false
	mode_banner_label = text("", Vector2(0, 30), 0.72)
	mode_banner_label.rect_size = Vector2(960 / 0.72, 20)
	mode_banner_label.align = Label.ALIGN_CENTER
	mode_banner_label.modulate = Color(0.92, 0.90, 0.78, 0.9)
	objective_status_label = text("", Vector2(0, 48), 0.7)
	objective_status_label.rect_size = Vector2(960 / 0.7, 20)
	objective_status_label.align = Label.ALIGN_CENTER
	objective_status_label.modulate = Color(1.0, 1.0, 1.0, 0.95)
	round_notification_label = text("", Vector2(0, 124), 1.3)
	round_notification_label.rect_size = Vector2(960 / 1.3, 50)
	round_notification_label.align = Label.ALIGN_CENTER
	round_notification_label.visible = false
	shot_feedback_label = text("", Vector2(0, 355), 0.85)
	shot_feedback_label.rect_size = Vector2(960 / 0.85, 24)
	shot_feedback_label.align = Label.ALIGN_CENTER
	shot_feedback_label.add_color_override("font_color_shadow", Color(0.04, 0.04, 0.04, 0.95))
	shot_feedback_label.add_constant_override("shadow_offset_x", 1)
	shot_feedback_label.add_constant_override("shadow_offset_y", 1)
	shot_feedback_label.visible = false
	chat_label = Control.new()
	chat_label.set_script(preload("res://scripts/compact_chat.gd"))
	root.add_child(chat_label)
	chat_label.rect_position = Vector2(10, 38) + (Vector2(0, 160) if touch_shift != Vector2.ZERO else Vector2.ZERO)
	chat_label.rect_size = Vector2(390, 90)
	chat_label.visible = false
	kill_feed_label = text("", Vector2())
	kill_feed_label.align = Label.ALIGN_RIGHT
	kill_feed_label.valign = Label.VALIGN_BOTTOM
	chat_input = LineEdit.new()
	chat_input.rect_position = Vector2(12, 178)
	chat_input.rect_size = Vector2(390, 28)
	chat_input.visible = false
	chat_input.connect("text_entered", self, "_on_chat_text_entered")
	root.add_child(chat_input)
	set_style(style)
	TexturePolicy.apply(root)
	if cache_static:
		# Escape hatch if a console misbehaves: set hud_cache=false under [performance].
		var settings = ConfigFile.new()
		settings.load("user://settings.cfg")
		cache_static = bool(settings.get_value("performance", "hud_cache", true))
	if cache_static: build_static_cache()

# Everything about the display that differs between the two games: art, places, type.
func set_style(value):
	style = int(clamp(value, 0, Style.PLACES.size() - 1))
	var places = Style.PLACES[style]
	var h2 = style == Style.HEROES2
	font = load(places.font)
	TexturePolicy.nearest(font)
	font_scale = places.font_scale
	if touch_shift != Vector2.ZERO: touch_shift = Vector2(10, 17) - places.radar.position
	radar_frame.texture = Style.art("compass_glass") if h2 else load("res://assets/ui/hud/comp_44bcba66.png")
	radar_frame.modulate.a = 1.0
	for node in [radar_frame, radar_hurt]:
		node.rect_position = places.radar.position + touch_shift
		node.rect_size = places.radar.size
	radar_hurt.visible = false
	health_bar.style = style
	health_bar.rect_position = places.health + touch_shift
	health_bar.update()
	stamina_bar.rect_position = Vector2(198, 524) + touch_shift
	stance_stand = Style.art("stance_stand") if h2 else load("res://assets/ui/hud/stan_916ee72e.png")
	stance_crouch = Style.art("stance_crouch") if h2 else load("res://assets/ui/hud/stan_955268c9.png")
	stance_sprint = Style.art("stance_sprint") if h2 else stance_stand
	for picture in [stance_stand, stance_crouch, stance_sprint, radar_frame.texture]: TexturePolicy.nearest(picture)
	_stance_shown = ""
	ammo_icon.texture = Style.art("ammo") if h2 else load("res://assets/ui/hud/ammo_a07ac121.png")
	grenade_icon.texture = Style.art("grenade") if h2 else load("res://assets/ui/hud/gren_5f421210.png")
	for pair in [[ammo_icon, places.ammo], [grenade_icon, places.grenade], [pickup_icon, places.pickup]]:
		pair[0].rect_position = pair[1].position
		pair[0].rect_size = pair[1].size
	pickup_icon.style = style
	pickup_icon.update()
	feedback.style = style
	feedback.update()
	_set_type(ammo_label, Rect2(places.ammo.position.x - 204, places.count_y, 200, 0))
	_set_type(grenade_label, Rect2(places.grenade.position.x - 64, places.count_y, 60, 0))
	_set_type(timer_label, Rect2(0, places.timer_y, 960, 0))
	_set_type(context_prompt_label, Rect2(0, places.prompt_y, 960, 0))
	_set_type(out_of_ammo_label, Rect2(0, places.no_ammo_y, 960, 0))
	_set_type(kill_feed_label, Rect2(252, places.feed_bottom - 130, 700, 130))
	kill_feed_label.add_constant_override("line_spacing", places.feed_spacing)
	# Our own lines, which neither game has: the same type, in their old size and place.
	_set_type(spectator_label, Rect2(0, 447, 960, 44), 1.0 / 1.375)
	_set_type(round_notification_label, Rect2(0, 124, 960, 65), 1.3 / 1.375)
	touch_bases.clear()
	if is_instance_valid(marks): marks.update()
	wounds.update()

func _set_type(label, box, part = 1.0):
	var size = font_scale * part
	label.add_font_override("font", font)
	label.rect_scale = Vector2.ONE * size
	label.rect_position = box.position
	label.rect_size = box.size / size
	if Style.PLACES[style].outline:
		label.add_color_override("font_color_shadow", Color(0.05, 0.08, 0.08, 0.55))
		label.add_constant_override("shadow_as_outline", 1)
	else:
		label.add_color_override("font_color_shadow", Color(0.04, 0.04, 0.04, 0.95) if label in [context_prompt_label, out_of_ammo_label] else Color(0, 0, 0, 0))
		label.add_constant_override("shadow_as_outline", 0)

var stance_sprint

func _show_stance(delta):
	var now = "crouch" if player.crouched else ("sprint" if player.is_sprinting else "stand")
	if now != _stance_shown:
		_stance_shown = now
		_stance_time = 0.0
		stance_icon.texture = {"crouch": stance_crouch, "sprint": stance_sprint, "stand": stance_stand}[now]
		var place = Style.PLACES[style].stance
		# The other figures are drawn in the standing one's scale, on the same ground.
		var size = stance_icon.texture.get_size() * place.size.y / stance_stand.get_size().y
		if style == Style.HEROES2: size.x = stance_icon.texture.get_width() * place.size.x / stance_stand.get_width()
		stance_icon.rect_size = size
		if touch_shift == Vector2.ZERO: stance_icon.rect_position = place.position + Vector2(0, place.size.y - size.y)
	_stance_time += delta
	stance_icon.modulate.a = clamp((3.0 - _stance_time) * 2.0, 0.0, 1.0) if style == Style.HEROES2 and now == "stand" else 1.0

func build_static_cache():
	if is_instance_valid(static_cache): return
	static_cache = Viewport.new()
	static_cache.name = "StaticHudCache"
	static_cache.transparent_bg = true
	static_cache.usage = Viewport.USAGE_2D_NO_SAMPLING # no spare copy of a screen-sized picture
	static_cache.disable_3d = true
	static_cache.render_target_v_flip = true
	static_cache.render_target_update_mode = Viewport.UPDATE_ONCE
	add_child(static_cache)
	static_root = Control.new()
	static_root.name = "StaticHud"
	static_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	static_cache.add_child(static_root)
	# The radar, crosshair and name tags move with every picture: in the cache they moved ten times a second.
	var live = [scope_overlay, wounds, marks, feedback, scoreboard, chat_input, status_label]
	for child in root.get_children():
		if child in live or not child is CanvasItem: continue
		root.remove_child(child)
		static_root.add_child(child)
	static_view = TextureRect.new()
	static_view.name = "StaticHudView"
	static_view.texture = static_cache.get_texture()
	static_view.expand = true
	static_view.stretch_mode = TextureRect.STRETCH_SCALE
	static_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	static_view.rect_position = Vector2.ZERO
	static_view.rect_size = Vector2(960, 544)
	root.add_child(static_view)
	root.move_child(scope_overlay, 0)
	root.move_child(wounds, 1)
	root.move_child(static_view, 2) # over the scope: the original keeps health, ammunition and radar in view
	refresh_cache_size()

func refresh_cache_size():
	if not is_instance_valid(static_cache): return
	# Render the 960x544 design at the same pixel density as the main framebuffer.
	var logical = get_viewport().get_visible_rect().size
	var actual = get_viewport().size
	var density = actual.x / max(1.0, logical.x)
	static_cache.size = Vector2(max(1, round(960.0 * density)), max(1, round(544.0 * density)))
	static_cache.set_size_override(true, Vector2(960, 544))
	static_cache.set_size_override_stretch(true)
	static_cache.render_target_update_mode = Viewport.UPDATE_ONCE
	_static_timer = 0.0

func set_weapon(_index, _weapons):
	pass

func set_location(value):
	if is_instance_valid(location_label):
		location_label.text = value
		location_label.visible = false

func on_shot(hit):
	shots += 1
	crosshair_bloom = 1.0
	if hit:
		hits += 1
		marker_time = 0.15
		feedback.show_hitmarker()

func update_scoreboard(scores, local_peer_id):
	var game = player.get_parent() if is_instance_valid(player) else null
	if is_instance_valid(game) and is_instance_valid(game.game_mode_manager) and game.game_mode_manager.current_mode_id == "campaign": scores = preload("res://scripts/campaign_hud.gd").people_only(scores)
	scoreboard.set_scores(scores, local_peer_id)

func show_scoreboard(value):
	if value and scoreboard_hidden.empty():
		for child in root.get_children():
			if child is CanvasItem and child != scoreboard:
				scoreboard_hidden[child] = child.visible
	elif not value:
		for child in scoreboard_hidden.keys():
			if is_instance_valid(child):
				child.visible = scoreboard_hidden[child]
		scoreboard_hidden.clear()
		# What was showing when it opened may be long over (the warmup's line): say it anew at once.
		scoreboard.visible = false
		if is_instance_valid(player): _update_game_mode(0.0, player.get_parent())
	if is_instance_valid(player):
		player.update_weapon_guard()
		if player.is_dead: player.weapon_pivot.visible=false
	scoreboard.visible = value
	if value and is_instance_valid(player):
		var game = player.get_parent()
		if is_instance_valid(game):
			if game.get("recovered_map") and is_instance_valid(game.recovered_map) and game.recovered_map.get("metadata"):
				scoreboard.map_name = game.recovered_map.metadata.get("label", "Holland Bridge")
			elif game.has_method("get_map_label") and game.get("available_maps") and game.get("current_map_idx") != null:
				scoreboard.map_name = game.get_map_label(game.available_maps[game.current_map_idx])
			if game.get("game_mode_manager") and game.game_mode_manager.current_mode:
				scoreboard.mode_name = game.game_mode_manager.current_mode.mode_name
				scoreboard.team_based = game.game_mode_manager.current_mode.team_based
	# Authentic PSP HUD cleanly suspends gameplay HUD blips/labels while scoreboard is open
	radar_hurt.visible = false
	var hud_elements = [timer_label, record_label, ammo_label, grenade_label, stance_icon, health_bar, stamina_bar, mode_banner_label, objective_status_label, round_notification_label, radar_frame, health_frame, ammo_icon, grenade_icon]
	for elem in hud_elements:
		if is_instance_valid(elem):
			elem.visible = not value
	for elem in [record_label,mode_banner_label,objective_status_label]: elem.visible = false
	scoreboard.update()

func show_hitmarker(lethal=false):
	feedback.show_hitmarker(lethal)

func show_headshot():
	feedback.show_headshot()
	if is_instance_valid(player) and is_instance_valid(player.get_parent().audio_manager):
		player.get_parent().audio_manager.play_headshot()

func show_damage_direction(attacker_position):
	if is_instance_valid(player):
		feedback.show_damage_direction(attacker_position, player)

func show_out_of_ammo():
	out_of_ammo_timer = 0.0
	out_of_ammo_label.visible = true

func set_spectator_status(countdown, player_name):
	if scoreboard_hidden.has(spectator_label):
		scoreboard_hidden[spectator_label] = not countdown.empty()
	if countdown.empty():
		spectator_label.text = ""
		spectator_label.visible = false
		return
	spectator_label.text = str(countdown)
	spectator_label.visible = not scoreboard.visible

func reset_match_ui():
	if is_instance_valid(marks): marks.firing_until.clear()
	feedback.hit_time = 0.0
	feedback.damage_time = 0.0
	feedback.hits.clear()
	feedback.headshot_time = 0.0
	feedback.update()
	show_scoreboard(false)
	set_spectator_status("", "")
	close_chat()
	chat_messages.clear()
	kill_feed_messages.clear()
	_refresh_chat()
	_refresh_kill_feed()
	elapsed = 0.0
	hits = 0
	mode_banner_label.text = ""
	objective_status_label.text = ""
	round_notification_label.text = ""
	round_notification_label.visible = false
	shot_feedback_label.visible = false
	out_of_ammo_label.visible = false

func add_chat_message(value):
	chat_messages.append({"text": str(value), "time": 10.0})
	while chat_messages.size() > 5:
		chat_messages.pop_front()
	_chat_dirty = true

func _refresh_chat():
	var lines = []
	for item in chat_messages:
		lines.append(item.text)
	chat_label.set_lines(lines)
	chat_label.visible = true

func add_kill_feed(killer, victim, headshot = false, teamkill = false):
	var k_str = str(killer).strip_edges()
	var v_str = str(victim).strip_edges()
	var game = player.get_parent() if is_instance_valid(player) else null
	if game != null and game.game_mode_manager.current_mode_id == "campaign":
		# No list of kills in a mission: only which of the players fell, and nothing at all for one alone.
		var net = game.network_session
		if not net.active: return
		if _local_player_name(v_str): return add_feed_message("You were killed")
		for id in net.scores:
			if str(net.scores[id].get("name", "")) == v_str and not net.scores[id].get("is_bot", false): return add_feed_message("%s was killed" % v_str)
		return
	var line = ""
	if k_str.empty() or k_str == v_str or k_str.to_lower() in ["themselves", "suicide", "world", "none", "null"]:
		if _local_player_name(v_str):
			line = "You killed yourself"
		else:
			line = "%s killed themself!" % [v_str]
	elif teamkill:
		line = "You teamkilled %s!" % v_str if _local_player_name(k_str) else "%s teamkilled %s!" % [k_str,v_str]
	else:
		line = "%s killed %s" % ["You" if _local_player_name(k_str) else k_str, "You" if _local_player_name(v_str) else v_str]
	add_feed_message(line)

func add_feed_message(line):
	kill_feed_messages.append({"text": str(line), "time": 5.0})
	while kill_feed_messages.size() > 5:
		kill_feed_messages.pop_front()
	_killfeed_dirty = true

func _refresh_kill_feed():
	var lines = []
	for item in kill_feed_messages.slice(max(0, kill_feed_messages.size() - Style.FEED_LINES), kill_feed_messages.size() - 1) if not kill_feed_messages.empty() else []:
		lines.append(item.text)
	kill_feed_label.text = PoolStringArray(lines).join("\n")
	kill_feed_label.visible = not lines.empty()

func open_chat(team_only = false):
	chat_team_only = team_only
	chat_active = true
	player.clear_typing_gameplay_input()
	chat_input.text = ""
	chat_input.visible = true
	chat_input.grab_focus()

func close_chat():
	chat_active = false
	chat_input.release_focus()
	chat_input.visible = false
	var wheel = player.get_parent().game_mode_manager.communication
	if is_instance_valid(wheel.typing) and wheel.typing.active: wheel.typing.close()

func _on_chat_text_entered(value):
	close_chat()
	send_chat(value)

func send_chat(value):
	var message = value.strip_edges()
	if message.empty():
		return
	var game = player.get_parent()
	if is_instance_valid(game.network_session) and game.network_session.active:
		game.network_session.request_chat(message, chat_team_only)
	else:
		add_chat_message("You: " + message)

func _process(delta):
	if script_budget:
		_script_accumulator += delta
		if _script_accumulator < SCRIPT_PERIOD: return
		delta = _script_accumulator
		_script_accumulator = 0.0
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.hud.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	var game_root = player.get_parent() if is_instance_valid(player) else null
	if is_instance_valid(game_root) and is_instance_valid(game_root.loading_screen) and game_root.loading_screen.is_active: return
	if OS.get_name() in ["Vita", "PSVita"]: status_label.visible = false
	if shot_feedback_timer > 0.0:
		shot_feedback_timer -= delta
		if shot_feedback_timer <= 0.0 and is_instance_valid(shot_feedback_label):
			shot_feedback_label.visible = false
	var live_chat = []
	for item in chat_messages:
		item.time -= delta
		if item.time > 0.0:
			live_chat.append(item)
		else:
			_chat_dirty = true  # Item expired; refresh to remove it
	chat_messages = live_chat
	if _chat_dirty:
		_refresh_chat()
		_chat_dirty = false
	chat_label.visible = not live_chat.empty()
	chat_label.modulate.a = min(1.0, float(live_chat[-1].time) / 1.5) if not live_chat.empty() else 0.0
	out_of_ammo_timer = max(0.0, out_of_ammo_timer - delta)
	var live_feed = []
	for item in kill_feed_messages:
		item.time -= delta
		if item.time > 0.0:
			live_feed.append(item)
		else:
			_killfeed_dirty = true  # Item expired; refresh to remove it
	kill_feed_messages = live_feed
	if _killfeed_dirty:
		_refresh_kill_feed()
		_killfeed_dirty = false
	marker_time = max(0.0,marker_time-delta)
	crosshair_bloom = lerp(crosshair_bloom, 0.0, min(delta * 12.0, 1.0))
	if player and not player.menu_open:
		elapsed += delta
	_slow_accum += delta
	var slow_tick = _slow_accum >= SLOW_PERIOD
	if slow_tick: _slow_accum = 0.0
	if slow_tick:
		# One write per slow tick: this label used to be written twice per tick with different texts (fallback clock, then the
		# mode clock), which re-laid-out and redrew it every time.
		var seconds = max(0,int(1800-elapsed))
		_fallback_timer_text = "%02d:%02d" % [seconds/60,seconds%60]
	if player:
		var move_bloom = 0.0
		if not player.is_on_floor():
			move_bloom = 1.3
		elif player.is_sprinting:
			move_bloom = 1.0
		elif Vector2(player.velocity.x, player.velocity.z).length() > 0.5:
			move_bloom = 0.35
		crosshair_bloom = max(crosshair_bloom, move_bloom)
		var health_ratio = clamp(float(player.health) / float(player.max_health), 0.0, 1.0)
		var health_changed = health_bar.health_ratio != health_ratio
		health_bar.health_ratio = health_ratio
		is_scoped_aiming = player.has_method("is_scoped_aiming") and player.is_scoped_aiming()
		_show_stance(delta)
		if style == Style.HEROES2:
			radar_frame.modulate.a = health_ratio
			radar_hurt.modulate.a = 1.0 - health_ratio
		# With a grenade in the hand or at a gun there is no ammunition to count.
		var counts_ammo = player.mounted == null and not str(player.weapons[player.current_weapon].id).begins_with("grenade") and not scoreboard.visible
		ammo_icon.visible = counts_ammo
		var stamina_ratio = clamp(player.stamina / player.MAX_STAMINA, 0.0, 1.0)
		# Stamina refills and drains continuously, and every change redraws the bar (~1 ms on the Vita): redraw per 2% step (and at the
		# empty/full ends) instead of per tick; the difference is a pixel or two on a 130 px bar.
		var stamina_moved = abs(stamina_bar.stamina_ratio - stamina_ratio) >= 0.02 or ((stamina_ratio <= 0.0 or stamina_ratio >= 1.0) and stamina_bar.stamina_ratio != stamina_ratio)
		var stamina_changed = stamina_moved or stamina_bar.visible != (not scoreboard.visible)
		if stamina_bar.rect_size.x != 130.0: stamina_bar.rect_size.x = 130.0
		if stamina_moved: stamina_bar.stamina_ratio = stamina_ratio
		stamina_bar.visible = not scoreboard.visible
		if health_changed or stamina_changed:
			health_bar.update()
			if not stamina_bar.embedded: stamina_bar.update()
		var ammo = player.ammunition.get(player.weapons[player.current_weapon].id,{"loaded":0,"reserve":0})
		ammo_label.text = "%d/%d" % [ammo.loaded,ammo.reserve] if player.mounted == null and not str(player.weapons[player.current_weapon].id).begins_with("grenade") else ""
		out_of_ammo_label.visible = player.health > 0 and int(ammo.loaded) <= 0 and int(ammo.reserve) <= 0
		var game = player.get_parent()
		if slow_tick:
			grenade_label.text = str(player.ammunition.get("grenade_frag_gun_geo",{"loaded":4}).loaded)
			context_prompt_label.visible = false
			pickup_icon.visible = false
			_update_game_mode(delta, game)
			if not context_prompt_label.visible and is_instance_valid(game) and game.has_method("get_nearby_weapon_pickup"):
				var pickup = game.get_nearby_weapon_pickup()
				context_prompt_label.text = "Press ["+use_binding_text()+"] to pick up " + pickup.weapon_name if pickup else ""
				context_prompt_label.visible = player.health > 0 and pickup != null
				pickup_icon.visible = player.health > 0 and pickup != null
				if pickup: pickup_icon.weapon_id = player.weapons[pickup.weapon_index].id
		if status_label.visible:
			_diag_timer += delta
			if _diag_timer >= _DIAG_INTERVAL:
				_diag_timer = 0.0
				var axes = []
				for i in range(6):
					axes.append("%d: %.2f" % [i,Input.get_joy_axis(0,i)])
				var buttons = []
				for i in range(16):
					if Input.is_joy_button_pressed(0,i):
						buttons.append(str(i))
				var arm_rig_info = "static"
				if is_instance_valid(player.weapon_model):
					if "arms_skeleton" in player.weapon_model and is_instance_valid(player.weapon_model.arms_skeleton):
						arm_rig_info = str(player.weapon_model.arms_skeleton.get_bone_count())
					elif player.weapon_model.has_method("play_action"):
						arm_rig_info = "animated"
				status_label.text = "ROSTER + CONTROLS\n%s | %d FPS | joypads: %s\nPosition: %.2f, %.2f, %.2f | floor: %s\nMap: %s | scenery: %s | collision: %d triangles\nWeapon: %s | arm rig: %s\nAxes: %s\nButtons: %s" % [OS.get_name(),Engine.get_frames_per_second(),str(Input.get_connected_joypads()),player.translation.x,player.translation.y,player.translation.z,str(player.is_on_floor()),"Holland Bridge" if game.map_active else "Range",str(is_instance_valid(game.recovered_map.scenery)),game.recovered_map.triangle_count,player.weapons[player.current_weapon].name,arm_rig_info,PoolStringArray(axes).join("  "),PoolStringArray(buttons).join(", ")]
	record_label.visible = false # the user asked for the timer alone at the top (17 November 2026)
	radar_frame.visible = not player.get_parent().hardcore and not scoreboard.visible
	radar_hurt.visible = style == Style.HEROES2 and radar_frame.visible
	var is_console = OS.get_name() in ["Vita", "PSVita", "Switch"]
	if is_instance_valid(static_cache):
		_static_timer += delta
		if _static_timer >= STATIC_CACHE_INTERVAL and root.is_visible_in_tree():
			_static_timer = 0.0
			static_cache.render_target_update_mode = Viewport.UPDATE_ONCE
	_hud_redraw_timer += delta
	if not is_console or _hud_redraw_timer >= _HUD_REDRAW_INTERVAL:
		_hud_redraw_timer = 0.0
		scope_overlay.update()
		marks.update()
	if scoreboard.visible:
		for child in root.get_children():
			if child is CanvasItem and child != scoreboard:
				child.visible = false

func _update_game_mode(_delta, game):
	if not is_instance_valid(game) or not is_instance_valid(game.game_mode_manager) or not is_instance_valid(game.game_mode_manager.current_mode):
		mode_banner_label.text = ""
		objective_status_label.text = ""
		round_notification_label.visible = false
		timer_label.text = _fallback_timer_text
		return
	
	var mode = game.game_mode_manager.current_mode
	var time_sec = max(0, int(ceil(mode.time_remaining)))
	timer_label.text = "%02d:%02d" % [time_sec / 60, time_sec % 60] if mode.time_limit>0 else ("" if mode.mode_id=="campaign" else "--:--")

	match mode.state:
		0: # WARMUP
			round_notification_label.text = ("Waiting for other team" if mode.team_based else "Waiting for another player") if mode.waiting_for_players else "WARMUP - MATCH STARTING IN %d..." % int(ceil(mode.state_timer))
			round_notification_label.visible = true
		2: # ROUND_END
			var end_txt = "%s Win" % mode.get("last_round_winner") if mode.get("last_round_winner") in ["Allies", "Axis"] else "Draw"
			if not mode.end_reason.empty():
				end_txt += "\n" + mode.end_reason
			if mode.mode_id=="campaign": end_txt = mode.end_reason + "\n" + mode.notice
			round_notification_label.text = end_txt
			round_notification_label.visible = true
		3: # MATCH_END
			round_notification_label.text = "MISSION COMPLETE" if mode.mode_id=="campaign" else "MATCH COMPLETE\nVICTORY: %s!" % mode.winner.to_upper()
			round_notification_label.visible = true
		_:
			round_notification_label.visible = false
	if scoreboard.visible:
		round_notification_label.visible = false
		objective_status_label.visible = false

	match mode.mode_id:
		"campaign":
			var charge = mode.charge_near(player.global_transform.origin) if is_instance_valid(player) and player.health > 0 and mode.state == 1 else null
			if charge != null:
				context_prompt_label.text = "" if charge[1] > 0.0 else "Press and Hold ["+use_binding_text()+"] to Place the Explosives"
				context_prompt_label.visible = true
			elif is_instance_valid(player) and player.health > 0 and mode.state == 1:
				var offer = mode.use_offer(player.global_transform.origin)
				if offer != "":
					context_prompt_label.text = "Press ["+use_binding_text()+"] to " + offer
					context_prompt_label.visible = true
		"dm":
			mode_banner_label.visible = false
			objective_status_label.visible = false
			mode_banner_label.text = ""
			objective_status_label.text = ""
		"tdm":
			mode_banner_label.visible = not scoreboard.visible
			objective_status_label.visible = not scoreboard.visible
			mode_banner_label.text = "TEAM DEATHMATCH  -  FIRST TO %d" % mode.score_limit
			objective_status_label.text = "ALLIES: %d   |   AXIS: %d" % [mode.team_scores.Allies,mode.team_scores.Axis]
		"infiltration":
			mode_banner_label.text = "INFILTRATION  -  CAPTURE THE FLAG (FIRST TO %d)" % mode.score_limit
			var a_st = "BASE"
			var x_st = "BASE"
			if is_instance_valid(mode.allies_flag_base):
				a_st = "CARRIED" if mode.allies_flag_base.state == 1 else ("DROPPED" if mode.allies_flag_base.state == 2 else "BASE")
			if is_instance_valid(mode.axis_flag_base):
				x_st = "CARRIED" if mode.axis_flag_base.state == 1 else ("DROPPED" if mode.axis_flag_base.state == 2 else "BASE")
			objective_status_label.text = "ALLIES: %d [%s]       |       AXIS: %d [%s]" % [mode.team_scores["Allies"], a_st, mode.team_scores["Axis"], x_st]
		"demolition":
			mode_banner_label.text = "DEMOLITION  -  ROUND %d / %d (BEST OF %d)" % [mode.current_round, mode.round_limit, mode.round_limit]
			var a_txt = "SECURE"
			var b_txt = "SECURE"
			if is_instance_valid(mode.site_a):
				if mode.site_a.state == 2 or mode.site_a.state == 3:
					a_txt = "ARMED (%ds)" % int(ceil(mode.site_a.fuse_time_left))
				elif mode.site_a.state == 4:
					a_txt = "DESTROYED"
				elif mode.site_a.state == 5:
					a_txt = "DEFUSED"
			if is_instance_valid(mode.site_b):
				if mode.site_b.state == 2 or mode.site_b.state == 3:
					b_txt = "ARMED (%ds)" % int(ceil(mode.site_b.fuse_time_left))
				elif mode.site_b.state == 4:
					b_txt = "DESTROYED"
				elif mode.site_b.state == 5:
					b_txt = "DEFUSED"
			objective_status_label.text = "SITE A: %s   |   SITE B: %s   (ROUNDS: ALLIES %d - %d AXIS)" % [a_txt, b_txt, mode.round_wins["Allies"], mode.round_wins["Axis"]]
			
			if is_instance_valid(player) and player.health > 0:
				var p_team = mode.get_player_team(multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1)
				for site in [mode.site_a, mode.site_b]:
					if is_instance_valid(site):
						var d = Vector2(player.global_transform.origin.x - site.global_transform.origin.x, player.global_transform.origin.z - site.global_transform.origin.z).length()
						if d <= site.arm_radius and abs(player.global_transform.origin.y - site.global_transform.origin.y) < 2.5:
							if p_team == "Allies" and site.state <= 1:
								if site.active_actor == player:
									context_prompt_label.text = ""
								else:
									context_prompt_label.text = "Press and Hold ["+use_binding_text()+"] to Arm the Bomb"
								context_prompt_label.visible = true
							elif p_team == "Axis" and (site.state == 2 or site.state == 3):
								if site.active_actor == player:
									context_prompt_label.text = ""
								else:
									context_prompt_label.text = "Press and Hold ["+use_binding_text()+"] to Disarm the Bomb"
								context_prompt_label.visible = true
		"hold_the_line":
			mode_banner_label.text = "HOLD THE LINE  -  FORTIFIED BRIDGE TOWER"
			var al_sec = int(mode.hold_times["Allies"])
			var ax_sec = int(mode.hold_times["Axis"])
			var zone_st = "UNCONTESTED"
			if is_instance_valid(mode.fortified_zone):
				if mode.fortified_zone.contested:
					zone_st = "CONTESTED"
				elif mode.fortified_zone.current_team != "Neutral":
					zone_st = mode.fortified_zone.current_team.to_upper() + " HOLDING"
			objective_status_label.text = "ALLIES: %02d:%02d   |   AXIS: %02d:%02d   [%s]" % [al_sec / 60, al_sec % 60, ax_sec / 60, ax_sec % 60, zone_st]
		"battlelines":
			mode_banner_label.text = "BATTLELINES  -  SECURE OBJECTIVES (TARGET %d)" % mode.score_limit
			var pts = ""
			for pt in mode.points:
				if is_instance_valid(pt):
					pts += "[%s: %s] " % [pt.point_id, pt.current_team.left(3).to_upper()]
			objective_status_label.text = "ALLIES: %d   |   AXIS: %d   %s" % [mode.team_scores["Allies"], mode.team_scores["Axis"], pts]
		"domination":
			mode_banner_label.text = "DOMINATION  -  CAPTURE ALL CONTROL AREAS"

	# The top match display is timer-only in every mode.
	mode_banner_label.text = ""
	objective_status_label.text = ""
	mode_banner_label.visible = false
	objective_status_label.visible = false

func show_shot_feedback(message: String, color: Color = Color(1.0, 0.88, 0.2)):
	if is_instance_valid(shot_feedback_label):
		shot_feedback_label.text = message
		shot_feedback_label.modulate = color
		shot_feedback_label.visible = true
		shot_feedback_timer = 1.8

func _local_player_name(value):
	if str(value).to_lower() == "you":
		return true
	if is_instance_valid(player):
		var net = player.get_parent().network_session
		if is_instance_valid(net) and net.active:
			var id = multiplayer.get_network_unique_id()
			return str(value) == str(net.scores.get(id, {}).get("name", net.get_callsign()))
	return str(value).to_lower() == "player"

var touch_bases = {}

func apply_touch_layout(offset):
	# Touch devices anchor the HUD to the real screen edges: radar + health + stamina top-left, ammo/grenade bottom-right.
	# (The HUD design box is centred, so wide/tall screens would otherwise leave a gap.) Stance moved onto the crouch button.
	if touch_shift == Vector2.ZERO: return
	if touch_bases.empty():
		for node in [ammo_label, ammo_icon, grenade_label, grenade_icon]: touch_bases[node] = node.rect_position
	for node in touch_bases: node.rect_position = touch_bases[node] + offset
	var corner = Vector2(10, 10) - offset
	var places = Style.PLACES[style]
	radar_frame.rect_position = corner
	radar_hurt.rect_position = corner
	touch_shift = corner - places.radar.position
	health_bar.rect_position = corner + Vector2(174, 0) if style == Style.HEROES1 else places.health + touch_shift
	stamina_bar.rect_position = health_bar.rect_position + Vector2(20, 28)
	stance_icon.rect_position = Vector2(-1000, -1000)
	chat_label.rect_position = corner + Vector2(0, 175)
	if marks: marks.update()

