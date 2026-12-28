extends Node2D
# What the original shows in the team modes, at the places its own files give (data/hud/mp/*.xml and shared/hud2.xml, in
# PSP pixels, two of ours each): a ball per capture point, flags or shields with the score, the control meter while standing
# at a point, the carried flag or bomb beside the stance, the stopwatch while arming, and its messages.
const ART = "res://assets/ui/hud/modes/"
var hud
const Style = preload("res://scripts/hud_style.gd")
var arts = [{}, {}] # by HUD style
var art setget , _art
func _art(): return arts[hud.style if is_instance_valid(hud) else 0]
var stopwatch_h2
var stopwatch
var hand
var seen = {} # last known state of flags, bomb and round, for the messages

func _init():
	name = "ModeHud"
	for id in ["logo_neutral", "logo_allies", "logo_allies_alert", "logo_axis", "logo_axis_alert", "flag_allies", "flag_allies_taken", "flag_axis", "flag_axis_taken", "shield_green", "shield_red", "user_has_flag", "bomb_icon", "control_back", "control_flag", "control_green", "control_red"]:
		arts[0][id] = load(ART + id + ".png")
		arts[1][id] = Style.art(id)
	stopwatch_h2 = Style.art("timer_back")
	stopwatch = load("res://assets/ui/hud/time_7c1a3044.png")
	hand = load("res://assets/ui/hud/time_d314a883.png")

func _mode():
	if not is_instance_valid(hud) or not is_instance_valid(hud.player): return null
	var manager = hud.player.get_parent().get("game_mode_manager")
	return manager.current_mode if is_instance_valid(manager) and is_instance_valid(manager.current_mode) else null

func _local_id():
	return multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1

static func capture_points(mode):
	if mode.mode_id == "hold_the_line": return [mode.fortified_zone] if is_instance_valid(mode.fortified_zone) else []
	var result = []
	if mode.mode_id in ["domination", "battlelines", "campaign"]:
		for point in mode.flags if mode.mode_id == "campaign" else mode.points:
			if is_instance_valid(point): result.append(point)
	return result

# The line under each team's table on the scoreboard.
static func summary(mode, team):
	match mode.mode_id:
		"domination": return "%s: %d/%d Capture Points" % [team, int(mode.team_scores.get(team, 0)), 3 if mode.points.empty() else mode.points.size()]
		"battlelines", "hold_the_line": return "%s: %s Points" % [team, points(mode, team, limit(mode) > 0)]
	return ""

# On a PSP server the display has the points alone, as on the PSP: many servers play without a limit, and most never say.
static func points(mode, team, with_limit):
	var value = int(mode.team_scores.get(team, 0))
	return "%d/%d" % [value, limit(mode)] if with_limit else str(value)

static func on_psp_server(mode): return mode.has_meta("psp_goal")

static func limit(mode):
	if on_psp_server(mode): return int(mode.get_meta("psp_goal"))
	return int(mode.target_hold_time) if mode.mode_id == "hold_the_line" else int(mode.score_limit)

func _process(_delta):
	var mode = _mode()
	if mode == null: return
	_watch(mode)

func _say(line):
	hud.add_feed_message(line)

func _changed(key, value):
	var before = seen.get(key, value)
	seen[key] = value
	return before != value

func _watch(mode):
	if _changed("mode", mode.get_instance_id()):
		seen = {"mode": mode.get_instance_id()}
	var state_before = seen.get("state", mode.state)
	if _changed("state", mode.state) and mode.state == 1 and state_before == 0 and mode.team_based and mode.mode_id != "campaign": _say("Game has started!")
	var mine = str(mode.get_player_team(_local_id()))
	if mode.mode_id == "infiltration":
		for flag in [mode.allies_flag_base, mode.axis_flag_base]:
			if not is_instance_valid(flag): continue
			var before = seen.get(flag.team, flag.state)
			if not _changed(flag.team, flag.state): continue
			if flag.state == flag.FlagState.CARRIED:
				_say("You picked up the enemy's flag" if flag.carrier == hud.player else ("The enemy has taken your flag!" if flag.team == mine else "Your team has taken the enemy flag!"))
			elif flag.state == flag.FlagState.HOME and mode.state == 1:
				var other = "Axis" if flag.team == "Allies" else "Allies"
				if before == flag.FlagState.CARRIED: _say("Your team captured the flag" if other == mine else other + " captured the flag")
				else: _say(flag.team + " flag returned")
	elif mode.mode_id == "demolition":
		if _changed("bomb", mode.bomb_carrier_id == _local_id()) and mode.bomb_carrier_id == _local_id(): _say("You now have the bomb!")

func _picture(id, x, y):
	var texture = self.art[id]
	draw_texture_rect(texture, Rect2(Vector2(x, y) * 2, texture.get_size() * 2), false)

func _score(value, y, colour = Color(1, 1, 1), right = 459):
	var font = hud.font
	var size = hud.font_scale
	var at = Vector2(right * 2 - font.get_string_size(value).x * size, y * 2 + font.get_ascent() * size)
	draw_set_transform(at, 0, Vector2.ONE * size)
	draw_string(font, Vector2(1, 1), value, Color(0, 0, 0, 0.8 * colour.a))
	draw_string(font, Vector2.ZERO, value, colour)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _draw():
	var mode = _mode()
	if mode == null or hud.scoreboard.visible: return
	if mode.mode_id == "campaign": preload("res://scripts/campaign_hud.gd").draw(self, mode)
	var points = capture_points(mode)
	for i in range(points.size()):
		var point = points[i]
		var logo = {"Allies": "logo_allies", "Axis": "logo_axis"}.get(point.current_team, "logo_neutral")
		# An enemy at work on a point somebody holds makes it blink.
		if logo != "logo_neutral" and (point.contested or point.progress < 0.99) and OS.get_ticks_msec() % 600 < 300: logo += "_alert"
		_picture(logo, 456 - i * 24, 0)
	match mode.mode_id:
		"battlelines", "hold_the_line":
			_picture("shield_green", 459, 23)
			_picture("shield_red", 459, 43)
			_score(points(mode, "Allies", not on_psp_server(mode)), 27, Color.white, 458)
			_score(points(mode, "Axis", not on_psp_server(mode)), 47, Color.white, 458)
		"infiltration":
			var y = 0
			for flag in [mode.allies_flag_base, mode.axis_flag_base]:
				if is_instance_valid(flag):
					var h2 = hud.style == Style.HEROES2
					_picture("flag_" + flag.team.to_lower() + ("" if flag.state == flag.FlagState.HOME else "_taken"), 463 if h2 else 459, y + (6 if h2 else 0))
					_score(points(mode, flag.team, not on_psp_server(mode)), y + 5)
					if flag.carrier == hud.player and flag.state == flag.FlagState.CARRIED: _beside_stance("user_has_flag", 113, 220)
				y += 15
		"demolition":
			if mode.bomb_carrier_id == _local_id() and mode.bomb_planted_site == null and hud.player.health > 0: _beside_stance("bomb_icon", 113, 213)
			for site in [mode.site_a, mode.site_b]:
				if not is_instance_valid(site): continue
				if site.state in [site.SiteState.ARMED, site.SiteState.DEFUSING]: _score("%d" % int(ceil(site.fuse_time_left)), 5, Color8(186, 32, 37), 476)
				if site.interaction_progress > 0.0 and _near(site, site.arm_radius, 2.5):
					_stopwatch(site.interaction_progress / (site.defuse_duration if site.state == site.SiteState.DEFUSING else site.plant_duration))
	if hud.player.health > 0:
		for point in points:
			if _near(point, point.capture_radius, 3.5):
				_control_meter(point, mode)
				break

func _beside_stance(id, x, y):
	if hud.touch_shift == Vector2.ZERO and hud.style == Style.HEROES2:
		if id == "user_has_flag": _picture(id, 40, 160)
		else: _picture(id, 130, 230)
	elif hud.touch_shift == Vector2.ZERO: _picture(id, x, y)
	else: draw_texture_rect(self.art[id], Rect2(Vector2(196, 415) + hud.touch_shift, self.art[id].get_size() * 2), false)

func _near(place, radius, height):
	var away = hud.player.global_transform.origin - place.global_transform.origin
	return Vector2(away.x, away.z).length() <= radius and abs(away.y) < height

func _control_meter(point, mode):
	_picture("control_back", 192, 20)
	var team = point.current_team
	# A neutral point fills for whoever stands there; if both do, nothing moves.
	if team == "Neutral": team = str(point.get("capturing_team")) if point.get("capturing_team") else str(mode.get_player_team(_local_id()))
	var length = 172.0 * clamp(point.progress, 0.0, 1.0)
	if team == "Allies": draw_texture_rect(self.art.control_green, Rect2(394, 50, length, 24), false)
	else: draw_texture_rect(self.art.control_red, Rect2(566 - length, 50, length, 24), false)
	_picture("control_flag", 232, 22)

func _stopwatch(done):
	if hud.style == Style.HEROES2: # in the corner, filling with red, without a hand
		draw_texture_rect(stopwatch_h2, Rect2(846, 10, 100, 132), false)
		_fan(Vector2(896, 91), 38, done, Color(0.75, 0.05, 0.04, 0.8))
		return
	var middle = Vector2(480, 272)
	draw_texture_rect(stopwatch, Rect2(middle - stopwatch.get_size(), stopwatch.get_size() * 2), false)
	var fan = PoolVector2Array([middle + Vector2(0, 6)])
	var steps = int(ceil(32 * clamp(done, 0.02, 1.0)))
	for i in range(steps + 1): fan.append(middle + Vector2(0, 6) + Vector2(0, -54).rotated(TAU * clamp(done, 0.02, 1.0) * i / steps))
	draw_colored_polygon(fan, Color(0.75, 0.05, 0.04, 0.55))
	draw_set_transform(middle + Vector2(0, 6), TAU * clamp(done, 0.0, 1.0), Vector2.ONE)
	draw_texture_rect(hand, Rect2(-6, -58, 12, 74), false)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)

func _fan(middle, radius, done, colour):
	var fan = PoolVector2Array([middle])
	var steps = int(ceil(32 * clamp(done, 0.02, 1.0)))
	for i in range(steps + 1): fan.append(middle + Vector2(0, -radius).rotated(TAU * clamp(done, 0.02, 1.0) * i / steps))
	draw_colored_polygon(fan, colour)
