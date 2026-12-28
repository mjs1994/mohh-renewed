extends Reference
# The mission's part of the display, drawn on mode_hud.gd's canvas: the originals' message with a star for every objective added or
# completed (the whole list is on the scoreboard), the points of a place being held, the clock while explosives are placed.
const NOTICE_SECONDS = 5.0
const Style = preload("res://scripts/hud_style.gd")
const Ink = preload("res://scripts/comms_text.gd")

static func people_only(scores):
	var people = {}
	for id in scores:
		if not scores[id].get("is_bot", false): people[id] = scores[id]
	return people

static func draw(canvas, mode):
	if mode.mission.empty() or mode.state == mode.MatchState.MATCH_END: return
	var hud = canvas.hud
	_notice(canvas, mode)
	_tally(canvas, mode)
	if hud.player.health <= 0: return
	var near = mode.charge_near(hud.player.global_transform.origin)
	if near != null and near[1] > 0.0: canvas._stopwatch(near[1])
	for charge in mode.charges:
		if int(charge[0]) == mode.Charge.ARMED: canvas._score("%d" % int(ceil(charge[2])), 5, Color8(186, 32, 37), 476)
	var held = mode.hold_progress()
	if not held.empty():
		canvas._picture("shield_green", 459, 23)
		canvas._score("%d/%d" % held, 27, Color.white, 458)

# "3/16" at the top after every step of something that is counted.
const TALLY_SECONDS = 5.0
static func _tally(canvas, mode):
	if mode.tally.empty(): return
	var left = TALLY_SECONDS - (OS.get_ticks_msec() - mode.tally.since) / 1000.0
	if left <= 0.0: return
	var font = canvas.hud.font
	var size = canvas.hud.font_scale * 1.5
	var words = "%d/%d" % [mode.tally.now, mode.tally.goal]
	var y = 36 + (30 if canvas.hud.timer_label.text != "" else 0) + (72 if not mode.notices.empty() else 0) # clear of the clock and a message
	_text(canvas, font, Vector2(480 - font.get_string_size(words).x * size / 2.0, y), words, Color(1.0, 0.86, 0.35, clamp(left / 0.5, 0.0, 1.0)), size)

# One message after the other: gold star for a primary objective, blue for a secondary one.
static func _notice(canvas, mode):
	if mode.notices.empty(): return
	var now = OS.get_ticks_msec()
	var item = mode.notices[0]
	if item.since < 0:
		item.since = now
		if abs(item.at - mode.sounded_at) > 500: mode.game.audio_manager.play_objective() # several at once are one piece of news
		mode.sounded_at = item.at
	var left = (NOTICE_SECONDS if mode.notices.size() == 1 else NOTICE_SECONDS * 0.6) - (now - item.since) / 1000.0
	if left <= 0.0:
		mode.notices.pop_front()
		return
	var hud = canvas.hud
	var places = Style.PLACES[hud.style]
	var alpha = clamp(left / 0.5, 0.0, 1.0)
	# Clear of the mission's clock, where there is one.
	var down = Vector2(0, 30 if hud.timer_label.text != "" else 0)
	canvas.draw_texture_rect(STAR_GOLD if item.primary else STAR_BLUE, Rect2(places.star.position + down, places.star.size), false, Color(1, 1, 1, alpha))
	_text(canvas, hud.font, places.message + down, item.heading, Color(1, 1, 1, alpha), hud.font_scale)
	_text(canvas, hud.font, places.message + down + Vector2(0, 32), item.words, Color(1, 1, 1, alpha), hud.font_scale)

const STAR_GOLD = preload("res://assets/ui/hud/csa__71313734.png")
const STAR_BLUE = preload("res://assets/ui/hud/csa__9a2b4994.png")

# Primary objectives first, then the secondary ones; what is done is ticked off and grey.
static func list(canvas, mode, at, size, alpha = 1.0, font = null):
	if font == null: font = canvas.hud.font
	var y = at.y
	for primary in [true, false]:
		var heading = false
		for i in range(mode.objective_state.size()):
			if bool(mode.mission.objectives[i].primary) != primary or mode.objective_state[i] == mode.HIDDEN: continue
			if not heading:
				heading = true
				_text(canvas, font, Vector2(at.x, y), "Primary Objectives" if primary else "Secondary Objectives", Color(1.0, 0.86, 0.35, alpha) if primary else Color(0.55, 0.75, 1.0, alpha), size)
				y += 19 * size
			var done = mode.objective_state[i] == mode.DONE
			var middle = Vector2(at.x + 5 * size, y)
			canvas.draw_rect(Rect2(middle - Vector2(3.5, 3.5) * size, Vector2(7, 7) * size), Color(0.9, 0.9, 0.85, alpha), false, 1.5)
			if done:
				canvas.draw_line(middle + Vector2(-2.5, 0) * size, middle + Vector2(-0.5, 2.5) * size, Color(0.4, 0.95, 0.4, alpha), 2.5)
				canvas.draw_line(middle + Vector2(-0.5, 2.5) * size, middle + Vector2(4, -4) * size, Color(0.4, 0.95, 0.4, alpha), 2.5)
			_text(canvas, font, Vector2(at.x + 15 * size, y), mode.objective_text[i], Color(0.7, 0.7, 0.66, alpha) if done else Color(1, 1, 1, alpha), size)
			y += 18 * size
		if heading: y += 5 * size
	return y

# at: the left end, half way up the capitals
static func _text(canvas, font, at, words, colour, size):
	var base = Vector2(0, Ink.offset(font, "H").y)
	canvas.draw_set_transform(at, 0, Vector2.ONE * size)
	canvas.draw_string(font, base + Vector2(1, 1), words, Color(0, 0, 0, 0.8 * colour.a))
	canvas.draw_string(font, base, words, colour)
	canvas.draw_set_transform(Vector2.ZERO, 0, Vector2.ONE)
