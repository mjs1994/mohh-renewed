extends Control

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

var hud
var ally_dot
var axis_dot
var goal_arrow
var goal_star
var extra_arrow # the original's own blue signs for secondary objectives
var extra_star
var grenade_dot
var name_tags
# The compass and everything on it, drawn with north up and turned as a whole every frame: turning stays smooth although the consoles
# redraw the contents only about 15 times a second.
var dial
var dots # the marks on the dial; slides under the player between two redraws
var dots_origin = Vector3.ZERO
const RADAR_RANGE = 40.0
const RADAR_RADIUS = 61.0
const FIRING_REVEAL_SECONDS = 3.0
var firing_until = {}

func note_firing(subject):
	if is_instance_valid(subject): firing_until[subject.get_instance_id()] = OS.get_ticks_msec()/1000.0 + FIRING_REVEAL_SECONDS

func firing_visible(subject,now=-1.0):
	if not is_instance_valid(subject) or subject.health<=0: return false
	if now<0: now=OS.get_ticks_msec()/1000.0
	return float(firing_until.get(subject.get_instance_id(),0.0))>now

func view_angle():
	if not is_instance_valid(hud) or not is_instance_valid(hud.player): return 0.0
	if hud.player.is_dead or hud.player.health <= 0: return hud.player.camera.global_transform.basis.get_euler().y
	return hud.player.rotation.y

func _process(_delta):
	var angle = view_angle()
	if dial.rotation != angle: dial.rotation = angle
	if is_instance_valid(hud) and is_instance_valid(hud.player):
		var walked = radar_origin() - dots_origin
		dots.position = Vector2(-walked.x, -walked.z).clamped(RADAR_RANGE) / RADAR_RANGE * (_radius() - 5.0)
	var now=OS.get_ticks_msec()/1000.0
	for id in firing_until.keys():
		if firing_until[id]<=now: firing_until.erase(id)

func radar_teammate(team, local_team):
	var mode = hud.player.get_parent().game_mode_manager.current_mode
	return is_instance_valid(mode) and mode.team_based and team == local_team and team in ["Allies","Axis"]

func radar_origin():
	if hud.player.is_dead or hud.player.health <= 0:
		for target in hud.player._targets_this_frame():
			if int(target.id) == hud.player.spectate_peer_id:
				var actor = target.node.get("actor")
				return actor.global_transform.origin + Vector3(0,0.8,0) if is_instance_valid(actor) else target.node.global_transform.origin
	# The camera moves with every picture; the body only with the physics.
	return hud.player.camera.global_transform.origin if is_instance_valid(hud.player.camera) else hud.player.global_transform.origin

const Style = preload("res://scripts/hud_style.gd")
var h2 = {}

func _radius(): return Style.PLACES[hud.style].radar_radius if is_instance_valid(hud) else RADAR_RADIUS

func radar_offset(relative, objective = false, icon_radius = 5.0):
	var horizontal = Vector2(relative.x,relative.z)
	if not objective and horizontal.length() > RADAR_RANGE: return null
	var point = horizontal / RADAR_RANGE * (_radius()-icon_radius)
	return point.clamped(_radius()-icon_radius)

# The one who carries the enemy flag stands out blue among the green comrades.
func _carries_flag(subject):
	for flag in get_tree().get_nodes_in_group("flag_bases"):
		if flag.carrier == subject: return true
	return false

func _shown_at(subject):
	return subject.actor.global_transform.origin if is_instance_valid(subject.get("actor")) else subject.global_transform.origin

func name_anchor(subject):
	# Match the rendered/interpolated actor, not the physics target or a
	# locomotion clip's moving head/root bone. Actor origin is at the feet.
	if is_instance_valid(subject.actor):
		return subject.actor.global_transform.xform(Vector3(0,1.34 if subject.actor.crouched else 1.70,0))
	return subject.global_transform.origin+Vector3(0,0.9,0)

func _ready():
	dial = Node2D.new()
	dial.name = "RadarDial"
	dial.show_behind_parent = true
	dial.connect("draw", self, "_draw_dial")
	add_child(dial)
	dots = Node2D.new()
	dots.name = "RadarDots"
	dots.connect("draw", self, "_draw_dots")
	dial.add_child(dots)
	mode_hud = preload("res://scripts/mode_hud.gd").new()
	mode_hud.hud = hud
	add_child(mode_hud)
	name_tags = preload("res://scripts/player_name_tags.gd").new()
	name_tags.hud = hud
	add_child(name_tags)
	ally_dot = load("res://assets/ui/hud/comp_a60cf64d.png")
	axis_dot = load("res://assets/ui/hud/comp_d88fadfb.png")
	grenade_dot = load("res://assets/ui/hud/comp_1d843e3d.png")
	goal_arrow = load("res://assets/ui/hud/comp_27f1605d.png")
	goal_star = load("res://assets/ui/hud/comp_826d8087.png")
	extra_arrow = load("res://assets/ui/hud/comp_87c99d9a.png")
	extra_star = load("res://assets/ui/hud/comp_5c14f7eb.png")
	for id in ["crosshair_curve", "compass_center", "compass_outline", "team", "opponent", "grenade_dot", "primary", "secondary", "grenade_incoming", "grenade_arrow"]: h2[id] = Style.art(id)

func _draw():
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_draw()
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_draw()
	_stage("end")
	if OS.get_ticks_usec() - profiler_start_us > 50000:
		# One draw of these few marks once took about 0.4 s on the Vita: say which part it was.
		print("HUD_MARKS_SLOW start=%d stages=%s" % [profiler_start_us, str(_stage_times)])
	_runtime_profiler.add_time("script.hud_marks.draw", OS.get_ticks_usec() - profiler_start_us)

var _stage_times = []
func _stage(what):
	_stage_times.append([what, OS.get_ticks_usec()])

func _profile_body_draw():
	_stage_times.clear()
	if hud and is_instance_valid(hud.scoreboard) and hud.scoreboard.visible:
		return
	var viewport = preload("res://scripts/display_layout.gd").DESIGN
	var center = viewport * 0.5
	var aiming = hud.player and hud.player.aim_held
	var scoped_aiming = hud.is_scoped_aiming
	var weapon_id = ""
	if hud.player and hud.player.weapons.size() > hud.player.current_weapon:
		weapon_id = hud.player.weapons[hud.player.current_weapon].id

	var hardcore = hud.player and hud.player.get_parent().hardcore
	var is_dead = hud.player and (hud.player.is_dead or hud.player.health <= 0)
	if not hardcore and not is_dead and not aiming and not scoped_aiming and not weapon_id.begins_with("grenade"):
		var arc = hud.crosshair
		var bloom = hud.crosshair_bloom * 12.0 - (4.0 if hud.player and hud.player.crouched else 0.0)
		if hud.style == Style.HEROES2:
			var colour = Color(0.18, 0.78, 0.16, 0.9) if _comrade_ahead() else Color(0.95, 0.95, 0.9, 0.7)
			for i in range(4):
				draw_set_transform(center, i * PI / 2, Vector2(1, 1))
				draw_texture_rect(h2.crosshair_curve, Rect2(12 + bloom, -64 - bloom, 52, 52), false, colour)
		else:
			for i in range(4):
				draw_set_transform(center, i * PI / 2, Vector2(1, 1))
				draw_texture_rect(arc, Rect2(29 + bloom, -18, 12, 36), false, Color(0.95, 0.95, 0.9, 0.85))
		draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

	if not is_dead and hud.marker_time > 0:
		for offset in [Vector2(-1, -1), Vector2(-1, 1), Vector2(1, -1), Vector2(1, 1)]:
			draw_line(center + offset * 5, center + offset * 12, Color(0.9, 0.7, 0.5), 2)

	_stage("crosshair")
	dial.visible = not hardcore
	var radar = Style.PLACES[hud.style].radar
	dial.position = radar.position + radar.size * 0.5 + hud.touch_shift
	if hud.style == Style.HEROES2:
		if not hardcore: draw_texture_rect(h2.compass_outline, Rect2(radar.position + hud.touch_shift, radar.size), false)
		if not is_dead and not hardcore: _grenade_warning(center)
	dial.rotation = view_angle()
	mode_hud.update()
	objective_dots.clear()
	if hud.player:
		var origin = radar_origin()
		for pt in get_tree().get_nodes_in_group("capture_points"):
			var delta = pt.global_transform.origin - origin
			var col = Color(0.85, 0.85, 0.80)
			if pt.contested:
				col = Color(1.0, 0.85, 0.20)
			elif pt.current_team == "Allies":
				col = Color(0.28, 1.0, 0.32)
			elif pt.current_team == "Axis":
				col = Color(1.0, 0.16, 0.12)
			objective_dots.append([delta, 3.8, col])

		for site in get_tree().get_nodes_in_group("bomb_sites"):
			var delta = site.global_transform.origin - origin
			var s_col = Color(0.85, 0.65, 0.20)
			if site.state == 2 or site.state == 3:
				s_col = Color(1.0, 0.15, 0.10)
			elif site.state == 5:
				s_col = Color(0.28, 1.0, 0.32)
			objective_dots.append([delta, 3.5, s_col])
		var campaign = hud.player.get_parent().game_mode_manager.current_mode
		if is_instance_valid(campaign) and campaign.mode_id == "campaign":
			for goal in campaign.goals(): objective_dots.append([goal[0] - origin, 3.5, Color(1, 1, 1), goal[1]])
	_stage("objectives")
	dial.update()
	dots.update()

var mode_hud
var objective_dots = [] # [offset from the player, radius, colour], collected by _draw

# Icons stay upright on screen while the dial turns.
func _dial_icon(texture, point, size, upright):
	dots.draw_set_transform(point, upright, Vector2.ONE)
	dots.draw_texture_rect(texture, Rect2(size * -0.5, size), false)
	dots.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

# North is up in here (world x and z are the dial's x and y); the dial's own rotation does the turning.
func _draw_dial():
	if not is_instance_valid(hud): return
	if hud.style == Style.HEROES2: dial.draw_texture_rect(h2.compass_center, Rect2(-90, -90, 180, 180), false)
	elif hud.radar_texture: dial.draw_texture_rect(hud.radar_texture, Rect2(-82, -82, 164, 164), false)

func _draw_dots():
	if not is_instance_valid(hud): return
	var origin = radar_origin() if hud.player else Vector3.ZERO
	dots_origin = origin
	dots.position = Vector2.ZERO
	var upright = -view_angle()
	if hud.player:
		var game = hud.player.get_parent()
		var net = null
		var local_id = 0
		if game.has_node("NetworkSession") and game.network_session.active:
			net = game.network_session
			local_id = multiplayer.get_network_unique_id()
			var local_team = str(net.scores.get(local_id, {}).get("team", "DM"))
			for peer_id in net.remote_players.keys():
				var remote = net.remote_players[peer_id]
				if remote.health<=0: continue
				var delta = _shown_at(remote) - origin
				var distance = Vector2(delta.x,delta.z).length()
				if distance > RADAR_RANGE:
					continue
				var row = net.scores.get(peer_id, {})
				var team = str(row.get("team", remote.team))
				var color = Color(0.95, 0.92, 0.82, 1.0)
				if team == "Allies":
					color = Color(0.28, 1.0, 0.32, 1.0)
				elif team == "Axis":
					color = Color(1.0, 0.16, 0.12, 1.0)
				if hud.style == Style.HEROES2 and (radar_teammate(team,local_team) or firing_visible(remote)):
					_dial_icon(h2.team if radar_teammate(team,local_team) else h2.opponent, radar_offset(delta), Vector2(16, 16), upright)
				elif radar_teammate(team,local_team):
					var point = radar_offset(delta)
					if local_team == "Allies":
						if _carries_flag(remote): _dial_icon(ally_dot, point, Vector2(22, 20), upright)
						else: dots.draw_circle(point, 3.0, color)
					elif axis_dot:
						_dial_icon(axis_dot, point, Vector2(10, 10), upright)
				elif firing_visible(remote):
					dots.draw_circle(radar_offset(delta),3.5,Color(1.0,0.16,0.12))
		if is_instance_valid(game) and game.has_node("BotManager"):
			var bm = game.get_node("BotManager")
			var local_team = game.game_mode_manager.current_mode.get_player_team(1)
			if is_instance_valid(net) and net.active:
				local_team = str(net.scores.get(local_id, {}).get("team", "DM"))
			var radar_bots=bm.get_active_bots().duplicate()
			if is_instance_valid(net): radar_bots+=net.remote_bots.values()
			for bot in radar_bots:
				if not is_instance_valid(bot) or bot.health<=0:
					continue
				var delta = _shown_at(bot) - origin
				var distance = Vector2(delta.x,delta.z).length()
				if distance > RADAR_RANGE:
					continue
				var team = bot.team
				var color = Color(0.95, 0.92, 0.82, 1.0)
				if team == "Allies":
					color = Color(0.28, 1.0, 0.32, 1.0)
				elif team == "Axis":
					color = Color(1.0, 0.16, 0.12, 1.0)
				if hud.style == Style.HEROES2 and (radar_teammate(team,local_team) or firing_visible(bot)):
					_dial_icon(h2.team if radar_teammate(team,local_team) else h2.opponent, radar_offset(delta), Vector2(16, 16), upright)
				elif radar_teammate(team,local_team):
					var point = radar_offset(delta)
					if team == "Allies":
						if _carries_flag(bot): _dial_icon(ally_dot, point, Vector2(22, 20), upright)
						else: dots.draw_circle(point, 3.0, Color(0.28, 1.0, 0.32, 1.0))
					elif axis_dot:
						_dial_icon(axis_dot, point, Vector2(10, 10), upright)
					else:
						dots.draw_circle(point, 3.0, Color(1.0, 0.16, 0.12, 1.0))
				elif firing_visible(bot):
					dots.draw_circle(radar_offset(delta),3.5,Color(1.0,0.16,0.12))
		for grenade in get_tree().get_nodes_in_group("active_grenades"):
			var delta = grenade.global_transform.origin - origin
			if Vector2(delta.x,delta.z).length() <= RADAR_RANGE:
				var point = radar_offset(delta)
				if hud.style == Style.HEROES2: _dial_icon(h2.grenade_dot, point, Vector2(22, 22), upright)
				elif grenade_dot:
					_dial_icon(grenade_dot, point, Vector2(14, 14), upright) # 7 PSP pixels, two of ours each
	for dot in objective_dots:
		# The original's yellow arrow at the rim, or a star once the place is on the dial.
		var extra = dot.size() > 3 and not dot[3]
		if hud.style == Style.HEROES2: # one sign, which stays at the rim while the place is farther away
			var sign_picture = h2.secondary if extra else h2.primary
			_dial_icon(sign_picture, radar_offset(dot[0], true, 11.0), sign_picture.get_size() * 2.0, upright)
			continue
		var place = radar_offset(dot[0], true)
		if Vector2(dot[0].x, dot[0].z).length() > RADAR_RANGE:
			dots.draw_set_transform(place, place.angle() + PI / 2, Vector2.ONE)
			dots.draw_texture_rect(extra_arrow if extra else goal_arrow, Rect2(-9, -10, 18, 20) if extra else Rect2(-13, -14, 26, 28), false)
			dots.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
		else: _dial_icon(extra_star if extra else goal_star, place, Vector2(20, 20) if extra else Vector2(22, 20), upright)

# Heroes 2: the crosshair turns green over one's own people.
func _comrade_ahead():
	var game = hud.player.get_parent()
	var mode = game.game_mode_manager.current_mode if is_instance_valid(game.game_mode_manager) else null
	if not is_instance_valid(mode) or not mode.team_based: return false
	var eye = hud.player.camera.global_transform
	var hit = hud.player.get_world().direct_space_state.intersect_ray(eye.origin, eye.origin - eye.basis.z * 60.0, [hud.player], 1 | 2)
	if hit.empty() or not is_instance_valid(hit.collider): return false
	var team = hit.collider.get("team")
	return team != null and str(team) in ["Allies", "Axis"] and str(team) == str(mode.get_player_team(multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1))

const GRENADE_WARNING_REACH = 6.0 # metres; ours, a little more than the blast

# Heroes 2: a red grenade under the crosshair, with an arrow to the live one that is near.
func _grenade_warning(center):
	var origin = hud.player.global_transform.origin
	var nearest = null
	var reach = GRENADE_WARNING_REACH
	for grenade in get_tree().get_nodes_in_group("active_grenades"):
		var away = grenade.global_transform.origin.distance_to(origin)
		if away < reach:
			reach = away
			nearest = grenade
	if nearest == null: return
	var middle = center + Vector2(-3, 162)
	draw_texture_rect(h2.grenade_incoming, Rect2(middle - Vector2(39, 44), Vector2(78, 88)), false)
	var towards = hud.player.global_transform.basis.xform_inv(nearest.global_transform.origin - origin)
	var angle = atan2(towards.x, -towards.z)
	draw_set_transform(middle + Vector2(0, -68).rotated(angle), angle, Vector2.ONE)
	draw_texture_rect(h2.grenade_arrow, Rect2(-24, -23, 48, 46), false)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
