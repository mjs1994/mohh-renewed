extends Reference
# The pages of Medal of Honor Heroes 2, in the places its layout files give (480 x 272).
const Data = preload("res://scripts/campaign_data.gd")
const First = preload("res://scripts/campaign_pages_h1.gd")
const GREY = Color8(120, 120, 120)
# place in the mission numbers: [picture, x, y, name's middle and top]
const REGIONS = {"7": ["beach", 303, 64, 347, 80], "1": ["port", 247, 60, 283, 97], "2": ["city", 208, 111, 236, 136], "3": ["sewers", 186, 150, 235, 186], "5": ["monastery", 251, 96, 305, 141], "4": ["village", 320, 88, 361, 110], "6": ["base", 355, 122, 393, 157]}

static func rows_of(menu): return First.rows_of(menu)

static func draw_part(menu, pen, part):
	if part == "live" or not menu.page in ["game", "difficulty", "split", "seats"]: return
	pen.finish()
	menu.game.main_menu.draw_front(pen.canvas, 1)
	pen._plain()

static func draw(menu, pen):
	match menu.page:
		"game", "difficulty", "split", "seats": _card(menu, pen)
		"record": _card(menu, pen)
		"films": _films(menu, pen)
		"mission": _mission(menu, pen)
		"details":
			_mission(menu, pen, true)
			_details(menu, pen)
		_: _table(menu, pen)

static func card_box(pen, x, y, w, h):
	var texture = pen.pic("card")
	var xs = [[0, 48, x, 48], [48, 156, x + 48, w - 96], [204, 48, x + w - 48, 48]]
	var ys = [[0, 30, y, 30], [30, 92, y + 30, h - 60], [122, 30, y + h - 30, 30]]
	for i in xs: for j in ys: pen.canvas.draw_texture_rect_region(texture, Rect2(i[2], j[2], i[3], j[3]), Rect2(i[0], j[0], i[1], j[1]))

static func dashes(pen, x, y, w, colour = Color(0.45, 0.47, 0.42, 0.8)):
	var from = x
	while from < x + w:
		pen.box(from, y, min(3.5, x + w - from), 1, colour)
		from += 5.5

static func dots(pen, x, y, w, colour = Color(0.45, 0.47, 0.42, 0.8)):
	var from = x
	while from < x + w:
		pen.box(from, y, 1.5, 1, colour)
		from += 3.0

# A card with a green head over the darkened page.
static func card(pen, title, rows, chosen, note, top = 59, note_first = false):
	pen.cover(Color(0, 0, 0, 0.5))
	var height = 86 + rows.size() * 16 + (10 if rows.size() == 3 else 14)
	card_box(pen, 114, top, 244, height)
	pen.draw("card_stamp", 288, top + height - 80)
	pen.words("stencil_12", title, 130, top + 9)
	pen.draw("stars", 307, top + 9.5)
	var y = top + 35
	if note_first:
		pen.paragraph("typewriter_13", note, 132, y, pen.DARK, 214, 14.7)
		y += 44
		dashes(pen, 126, y - 5, 222)
	for i in range(rows.size()):
		if i == chosen:
			pen.draw("highlight", 116, y - 11.5, Color.black, 0.97, 1.0)
			pen.words("typewriter_16", rows[i][0], 131, y - 2)
			pen.words("typewriter_16", rows[i][1], 236, y - 2, Color.white, 103, 1)
		else:
			pen.words("typewriter_13", rows[i][0], 131, y, pen.DARK)
			pen.words("typewriter_13", rows[i][1], 236, y, pen.DARK, 103, 1)
		pen.spot(118, y - 2, 236, 16, "row", i)
		y += 16
	if not note_first:
		dashes(pen, 118, y + 4, 230)
		pen.paragraph("typewriter_13", note, 131, y + 8, pen.DARK, 196, 14.7)

static func _card(menu, pen):
	var it = menu.card()
	if menu.page == "record":
		pen.draw("grass", 0, 0)
		pen.cover(Color(0, 0, 0, 0.25))
		card_box(pen, 107, 62, 282, 157)
		pen.draw("card_stamp", 319, 141)
		pen.words("stencil_16", it.title, 118, 72)
		pen.draw("stars", 347, 75)
		for i in range(it.rows.size()):
			var y = 95 + i * 16
			if i == menu.selection: pen.draw("highlight", 111, y - 12, Color.black, 1.07, 1.0)
			pen.words("typewriter_16" if i == menu.selection else "typewriter_13", it.rows[i][0], 125, y - (2 if i == menu.selection else 0), Color.white if i == menu.selection else pen.DARK)
			pen.spot(112, y - 2, 270, 16, "row", i)
		dashes(pen, 120, 177, 256)
		pen.words("typewriter_13", it.note, 120, 182, pen.DARK)
		_switch(menu, pen, 120, 196)
		pen.prompts([["BACK", "cancel"], ["SELECT", "accept"]])
		return
	card(pen, it.title, it.rows, menu.selection, it.note, 34 if menu.page == "seats" else 59)
	# The original's card has no prompts; a mouse or a finger needs them.
	if pen.Prompts.mouse_ui(menu) or pen.Prompts.touch_prompts(): pen.prompts([["SELECT", "accept"], ["BACK", "cancel"]], 217)

static func _switch(menu, pen, x, y):
	First.switch(menu, pen, x, y, "futura_11", pen.RED, Color.white, Color(1, 1, 1, 0.35), pen.DARK)

static func _films(menu, pen):
	pen.draw("grass", 0, 0)
	pen.cover(Color(0, 0, 0, 0.25))
	card_box(pen, 119, 33, 249, 186)
	pen.draw("card_stamp", 297, 138)
	pen.words("stencil_12", First.TITLES.films[0], 131, 42)
	pen.draw("stars", 319, 43)
	var rows = rows_of(menu)
	for i in range(rows.size()):
		var y = 70 + i * 15
		var here = i == menu.selection
		if here: pen.draw("highlight", 121, y - 11.5, Color.black, 0.97, 1.0)
		pen.words("typewriter_16" if here else "typewriter_13", rows[i][0], 131, y - (2 if here else 0), Color.white if here else (pen.DARK if rows[i][1][1] else Color(0.58, 0.58, 0.56)))
		if not rows[i][1][1]: pen.draw("lock", 350, y + 1)
		pen.spot(122, y - 1, 240, 15, "row", i)
	_switch(menu, pen, 131, 196)
	pen.prompts([["BACK", "cancel"], ["SELECT", "accept"]])

static func _parts(menu):
	var found = []
	for i in menu.campaign_missions(): if Data.place(menu.order[i].id) == Data.place(menu.order[menu.at].id): found.append(i)
	return found

static func title_of(details):
	var words = str(details.get("title", ""))
	return words.left(words.length() - 4) if words.length() > 4 and words[words.length() - 2] == "/" else words

static func _mission(menu, pen, behind = false):
	pen.draw("map", 0, 0)
	pen.draw("map_front", 0, 0)
	var now = Data.place(menu.order[menu.at].id)
	var level = menu.difficulty
	for name in REGIONS:
		if name != now: _region(menu, pen, name, false, behind)
	_region(menu, pen, now, true, behind)
	pen.words("stencil_16", "MISSION SELECT", 32, 32, pen.RED)
	pen.words("futura_11", "MISSION:", 32, 59, pen.RED)
	pen.words("typewriter_13", title_of(menu.details), 32, 69, Color.black)
	var parts = _parts(menu)
	var medal = menu.progress.medal(menu.order[menu.at].id, level)
	var y = 88
	pen.words("futura_11", "STATUS:", 32, y, pen.RED)
	pen.words("typewriter_13", "Mission Complete" if medal > 0 else "Mission Incomplete", 32, y + 10, Color.black)
	if parts.size() > 1:
		pen.words("futura_11", "PART:", 32, y + 27, pen.RED)
		for i in range(parts.size()):
			var x = 72 + i * 20
			var here = parts[i] == menu.at
			if here: pen.draw("highlight", x - 5, y + 24, Color.black, 0.08, 0.5)
			pen.words("typewriter_16" if here else "typewriter_13", str(i + 1), x - 4, y + (25 if here else 26), Color.white if here else Color.black, 17, 2)
			if not behind: pen.spot(x - 6, y + 20, 20, 20, "at", parts[i])
	if medal > 0:
		pen.draw("medal_brush", 480 - pen.pic("medal_brush").get_width(), 236 - pen.pic("medal_brush").get_height() / 2.0)
		pen.draw("lgmd%d" % medal, 427, 180, Color.white, 0.55, 0.55)
		pen.words("stencil_12", "%s: %d%%" % [Data.MEDALS[medal].to_upper(), menu.progress.percent(menu.order[menu.at].id, level)], 330, 229, Color.white, 96, 1)
	if not behind: pen.prompts([["SELECT", "accept"], ["MISSION DETAILS", "details"], ["BACK", "cancel"]])

static func _region(menu, pen, name, on, behind):
	var region = REGIONS[name]
	var picture = pen.pic(region[0])
	if on: pen.draw(region[0] + "_on", region[1] - 1, region[2] - 1)
	else: pen.draw(region[0], region[1], region[2], Color(0.82, 0.82, 0.82))
	if on:
		for d in [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1)]: pen.words("futura_11", region[0].to_upper(), region[3] + d.x, region[4] - 1 + d.y, Color.black, 0, 2, 1.25)
		pen.words("futura_11", region[0].to_upper(), region[3], region[4] - 1, Color.white, 0, 2, 1.25)
	else: pen.words("futura_11", region[0].to_upper(), region[3], region[4], GREY, 0, 2)
	# every part done: the red stamp
	var all = true
	var first = -1
	for i in menu.campaign_missions():
		if Data.place(menu.order[i].id) != name: continue
		if first < 0: first = i
		all = all and menu.progress.medal(menu.order[i].id, menu.difficulty) > 0
	if all: pen.draw("map_stamp", region[3] - pen.pic("map_stamp").get_width() * 0.2, region[4] - 12, Color(1, 1, 1, 0.8), 0.4, 0.4)
	if not behind: pen.spot(region[1] + 4, region[2] + 4, picture.get_width() - 8, picture.get_height() - 8, "at", menu.at if on else first)

static func _details(menu, pen):
	pen.cover(Color(0, 0, 0, 0.45))
	pen.draw("details", 0, 0)
	var parts = _parts(menu)
	pen.words("stencil_16", title_of(menu.details).to_upper() + ("" if parts.size() < 2 else " %d/%d" % [parts.find(menu.at) + 1, parts.size()]), 76, 9, pen.DARK, 326, 2)
	var y = 40.0
	var list = menu.details.get("objectives", [])
	var count = list.size()
	var step = 21.0 if count <= 5 else 16.5
	for part in [true, false]:
		var head = false
		for item in list:
			if bool(item.primary) != part: continue
			if not head:
				pen.words("futura_11", "PRIMARY OBJECTIVES:" if part else "SECONDARY OBJECTIVES:", 63, y, pen.DARK)
				y += 15 if count <= 5 else 13
				head = true
			else: dots(pen, 64, y - (4.5 if count <= 5 else 2), 355)
			pen.fitted("typewriter_13", item.text, 64, y, pen.DARK, 350)
			y += step
	var id = menu.order[menu.at].id
	var medal = menu.progress.medal(id, menu.difficulty)
	if medal < 3 and y < 192: pen.words("futura_11", "NOT ALL BONUS OBJECTIVES HAVE BEEN COMPLETED", 63, 195, pen.DARK)
	pen.words("stencil_16", ("" if medal == 0 else Data.MEDALS[medal].to_upper() + ": ") + "%d%%" % menu.progress.percent(id, menu.difficulty), 39, 217, Color.white, 406, 2)
	pen.prompts([["CLOSE", "cancel"]], 261, Color.white, 6)

static func list_box(menu):
	if menu.page == "films": return {}
	var awards = menu.page == "awards"
	var shown = 5 if awards else 6
	var step = 15.0 if awards else 16.0
	var top = 99.0 if awards else 120.0
	return {"area": Rect2(60, top, 210, shown * step) if awards else Rect2(52, top, 361, shown * step), "step": step, "count": rows_of(menu).size(), "shown": shown,
		"bar": Rect2(270 if awards else 413, top, 18, shown * step)}

static func table_row(menu, pen, rows, i, y):
	var awards = menu.page == "awards"
	var step = 15.0 if awards else 16.0
	var words = str(rows[i][0])
	var here = i == menu.selection
	if i % 2 == 0 and not awards: pen.box(52, y + 1, 361, step - 2, Color(0.75, 0.76, 0.68, 0.55))
	if awards and here: pen.draw("highlight", 70, y - 6, Color.black, 0.81, 0.72)
	pen.fitted("typewriter_13" if awards else "futura_11", words.strip_edges(), 78 if awards else (65 if words.begins_with("  ") else 55), y + 1, Color.white if awards and here else pen.RED, 152 if awards else 150, 0, 1.0 if awards else 1.05)
	dots(pen, 77 if awards else 52, y + step - 1, 186 if awards else 361)
	if menu.page == "ranks":
		for k in range(3):
			var x = [219, 294, 367][k]
			pen.canvas.draw_rect(Rect2(x, y + 5, 39, 7), pen.DARK, false, 0.75)
			pen.box(x + 1.5, y + 6.5, 36 * rows[i][1][k], 4, pen.DARK)
	elif awards:
		pen.canvas.draw_rect(Rect2(250, y + 4, 7, 7), Color.white if here else pen.DARK, false, 0.75)
		if rows[i][1].id in menu.progress.data.awards: pen.draw("red_tick", 249, y + 1)
	else:
		for k in range(3): pen.words("typewriter_13", rows[i][1][k], [245, 326, 407][k] - 80, y + 1, pen.DARK, 80, 1)
	pen.spot(77 if awards else 52, y, 186 if awards else 361, step, "row", i)

static func _table(menu, pen):
	pen.cover(Color(0, 0, 0, 0.35))
	pen.draw("record_grass", 0, 0)
	pen.draw("record", 0, 0)
	var title = First.TITLES[menu.page]
	var awards = menu.page == "awards"
	pen.words("stencil_16", title[0], 100, 49, pen.DARK, 285, 2)
	for x in [66, 369]: pen.draw("stars", x, 50.5, Color.black, 1.12, 1.12)
	var wide = 206.0 if awards else 377.0
	var bar = 69.0 if awards else 43.0
	var high = 71.0 if awards else 72.0
	pen.draw("highlight_long", bar, high - (10 if awards else 0), Color8(150, 10, 15) if awards else Color.black, wide / 426.0, 0.92)
	pen.words("typewriter_13", title[1], bar, high + (2.5 if awards else 8), Color.white, wide, 2)
	var middle = bar + wide / 2.0
	_switch(menu, pen, 60 if awards else 52, 178 if awards else 101)
	var rows = rows_of(menu)
	var shown = 5 if awards else 6
	var step = 15.0 if awards else 16.0
	var top = 99.0 if awards else 120.0
	if menu.page in ["stats", "ranks"]:
		for i in range(3): pen.words("futura_11", ["GREEN", "VETERAN", "HERO"][i], [245, 326, 407][i] - 80, 104, pen.RED, 80, 1, 1.05)
	if rows.size() > shown:
		var x = 278.0 if awards else 421.0
		var tall = shown * step
		pen.box(x - 1.5, top + 4, 3, tall - 8, Color.black)
		pen.draw("scroll_arrow", x - pen.pic("scroll_arrow").get_width() / 2.0, top - 5)
		pen.draw("scroll_arrow", x - pen.pic("scroll_arrow").get_width() / 2.0, top + tall, Color.white, 1.0, -1.0)
		var knob = pen.pic("knob")
		pen.draw("knob", x - knob.get_width() / 2.0, top + 2 + (tall - 4 - knob.get_height()) * menu.list.place / max(1, rows.size() - shown))
	if awards and not rows.empty():
		var award = rows[menu.selection][1]
		var have = award.id in menu.progress.data.awards
		var number = int(menu.selection) + 1
		var burst = pen.pic("burst")
		pen.draw("burst", 362 - burst.get_width() / 2.0, 126 - burst.get_height() / 2.0)
		var name = "awrd%d" % number
		if pen.pic(name) != null: pen.draw(name, 362 - pen.pic(name).get_width() / 2.0, 124 - pen.pic(name).get_height() / 2.0, Color.white if have else Color(0.3, 0.3, 0.3, 0.55))
		pen.paragraph("typewriter_13", award.text, 64, 194, pen.DARK, 350, 14.7, 2)
	pen.prompts([["BACK", "cancel"]])

# --- in the mission ---

static func pause(menu, pen, mode):
	pen.words("stencil_16", title_of(mode.mission).to_upper(), 50, 5, Color.white, 373, 2)
	pen.draw("pause_frame", 0, 0)
	pen.words("futura_11", "PRIMARY OBJECTIVES:", 39, 29.5)
	pen.words("futura_11", "SECONDARY OBJECTIVES:", 244, 29.5)
	_checks(pen, mode, [38, 244], 47, 184, Color.white, "pause_check", "pause_tick")

# Both lists with their boxes; what is done is ticked.
static func _checks(pen, mode, lefts, top, width, ink, box, tick):
	var ys = [top, top]
	for i in range(mode.mission.objectives.size()):
		var state = mode.objective_state[i] if i < mode.objective_state.size() else 0
		if state == 0: continue
		var part = 0 if mode.mission.objectives[i].primary else 1
		pen.draw(box, lefts[part], ys[part] + 1.5)
		if state == 2: pen.draw(tick, lefts[part] - 1, ys[part] - 3)
		ys[part] = pen.paragraph("typewriter_13", mode.mission.objectives[i].text, lefts[part] + 14, ys[part], ink, width, 11.5) + 3.5

static func results(pen, mode):
	pen.draw("results", 0, 0)
	pen.words("stencil_16", title_of(mode.mission).to_upper(), 78, 5, pen.DARK, 325, 2)
	pen.words("futura_11", "PRIMARY OBJECTIVES:", 64, 35.5, pen.DARK)
	pen.words("futura_11", "SECONDARY OBJECTIVES:", 246, 35.5, pen.DARK)
	_checks(pen, mode, [64, 248], 54, 158, pen.DARK, "check", "tick")

static func results_marks(pen, mode, now):
	var result = mode.result
	var medal = Data.medal(result)
	var fall = First._drop(now, 0.6)
	if fall > 0.0:
		pen.draw("results_brush", 215, 205, Color(1, 1, 1, fall), 1.06, 1.06)
		pen.words("stencil_16", "%s: %d%%" % [Data.MEDALS[medal].to_upper(), Data.percent(result)], 249, 229, Color(0.92, 0.92, 0.92, fall))
	fall = First._drop(now, 0.9)
	if fall > 0.0:
		pen.draw("splat", 355, 137, Color(1, 1, 1, fall))
		var size = 0.9 * (2.0 - fall)
		pen.draw("lgmd%d" % medal, 413 - 50 * size, 212 - 68 * size, Color(1, 1, 1, fall), size, size)

# The card with the figures, after the page with the objectives.
static func statistics(pen, mode, _now):
	var result = mode.result
	pen.cover(Color(0, 0, 0, 0.6))
	var height = 172
	card_box(pen, 104, 44, 272, height)
	pen.draw("card_stamp", 306, 44 + height - 76)
	pen.words("stencil_12", "MISSION STATISTICS", 120, 53)
	pen.draw("stars", 322, 53.5)
	var y = 82
	for row in [["Difficulty", Data.DIFFICULTIES[int(result.difficulty)]], ["Time", First.clock_text(result.seconds)], ["Bonus Objectives", "%d/%d" % [result.secondary, result.secondary_total]], ["Shooting Accuracy", "%d%% (%d%%)" % [result.accuracy, result.accuracy_goal]], ["Enemies Killed", "%d (%d)" % [result.kills, result.kills_goal]], ["Medal", Data.MEDALS[Data.medal(result)]]]:
		pen.words("typewriter_13", row[0], 120, y, pen.DARK)
		pen.words("typewriter_13", row[1], 236, y, pen.DARK, 124, 1)
		dots(pen, 120, y + 15, 240)
		y += 20

# Everybody who played a mission together, after the figures.
static func squad(pen, rows, me):
	pen.cover(Color(0, 0, 0, 0.6))
	var height = 66 + rows.size() * 20
	card_box(pen, 104, 44, 272, height)
	pen.words("stencil_12", "SQUAD", 120, 53)
	pen.draw("stars", 322, 53.5)
	for column in [["Kills", 224], ["Deaths", 270], ["Score", 316]]: pen.words("typewriter_13", column[0], column[1], 80, pen.DARK, 40, 1)
	dots(pen, 120, 95, 240)
	for i in range(rows.size()):
		var y = 100 + i * 20
		var ink = pen.DARK if int(rows[i].peer_id) != me else Color(0.45, 0.12, 0.08)
		pen.words("typewriter_13", str(rows[i].get("name", "")), 120, y, ink)
		for column in [["kills", 224], ["deaths", 270], ["score", 316]]: pen.words("typewriter_13", str(int(rows[i].get(column[0], 0))), column[1], y, ink, 40, 1)
		dots(pen, 120, y + 15, 240)

static func new_award(pen, award, _now):
	pen.cover(Color(0, 0, 0, 0.6))
	pen.draw("award", 0, 0)
	pen.words("stencil_16", "NEW AWARD", 90, 117, Color.white, 300, 2)
	var number = 0
	for entry in Data.award_list():
		if str(entry.rule.get("game", "h1")) != "h2": continue
		number += 1
		if entry.id == award.id: break
	var name = "awrd%d" % number
	if pen.pic(name) != null: pen.draw(name, 240 - pen.pic(name).get_width() * 0.42, 6, Color.white, 0.84, 0.84)
	pen.fitted("stencil_12", award.name, 110, 150, pen.DARK, 260, 2)
	pen.paragraph("typewriter_13", award.text, 118, 168, pen.DARK, 244, 14.7, 2)
