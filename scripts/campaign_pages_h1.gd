extends Reference
# The pages of Medal of Honor Heroes, in the places its layout files give (480 x 272).
const Data = preload("res://scripts/campaign_data.gd")
const FLAGS = { # the flags on the three maps, in the order of our lists
	"italy": [Vector2(120, 62), Vector2(103, 137), Vector2(51, 185), Vector2(111, 129), Vector2(47, 118)],
	"netherlands": [Vector2(22, 218), Vector2(7, 156), Vector2(140, 86), Vector2(188, 160), Vector2(-5, 164)],
	"belgium": [Vector2(146, 91), Vector2(145, 170), Vector2(159, 84), Vector2(87, 222), Vector2(22, 110)]}
const COUNTRIES = {"italy": [201, 134, -6, -7, "ITALY"], "netherlands": [108, 96, -6, -7, "NETHERLANDS"], "belgium": [81, 119, -6, -9, "BELGIUM"]}
const NAMES = {"italy": "Operation Avalanche", "netherlands": "Operation Market Garden", "belgium": "Battle of the Bulge"}
const COLUMNS = [322.0, 392.0, 463.0]
# Pictures of the awards by our identifiers, from the game's own table; the last number is the outline shown until one is earned.
const AWARDS = {"a696": 54, "a697": 64, "a698": 55, "a699": 61, "a700": 58, "a701": 65, "a702": 56, "a703": 62, "a704": 59, "a705": 66, "a706": 57, "a707": 63, "a708": 60,
	"a715": 53, "a716": 50, "a717": 48, "a718": 46, "a719": 67, "a720": 68, "a721": 69, "a722": 70, "a723": 71, "a724": 72, "a725": 73, "a726": 74, "a727": 75, "a728": 51, "a729": 52, "a730": 47, "a731": 79,
	"a732": 78, "a733": 79, "a734": 46, "a735": 47, "a736": 48, "a737": 49, "a738": 76}

# The awards page lists the campaigns' awards by difficulty.
const ORDER = ["a698", "a699", "a700", "a702", "a703", "a704", "a706", "a707", "a708", "a697", "a701", "a705", "a696"]
static func in_order(awards):
	var by_id = {}
	for award in awards: by_id[award.id] = award
	var list = []
	for id in ORDER: if by_id.has(id): list.append(by_id[id])
	for award in awards: if not award.id in ORDER: list.append(award)
	return list

static func award_picture(id, have = true):
	var number = AWARDS.get(str(id), 54)
	if have: return "awrd%d" % number
	if number in [76, 77]: return "awrd80"
	if number >= 67 and number <= 75: return "awrd82"
	if number >= 55 and number <= 66: return "awrd%d" % [83, 84, 85][(number - 55) % 3]
	return "awrd81"

# What lies under the page (back) and what moves between the two (live).
static func draw_part(menu, pen, part):
	match menu.page:
		"game", "difficulty", "split", "seats":
			if part == "live": return
			pen.finish()
			menu.game.main_menu.draw_front(pen.canvas, 0)
			pen._plain()
		"globe":
			if part == "live": _globe_live(menu, pen)
			else: pen.draw("globe", 0, 0)
		"mission", "details":
			if part == "live": _mission_live(menu, pen)
			else: pen.draw("map_" + menu.order[menu.at].campaign, menu.pan.x, menu.pan.y)

static func draw(menu, pen):
	match menu.page:
		"game", "difficulty", "split": _card(menu, pen)
		"seats": _seats(menu, pen)
		"globe": _globe(menu, pen)
		"mission": _mission(menu, pen)
		"details":
			_mission(menu, pen, true)
			_details(menu, pen)
		"record": _record(menu, pen)
		"films": _films(menu, pen)
		_: _table(menu, pen)

# A thin line that fades out at both ends.
static func line(pen, x, y, w, alpha = 0.6):
	var half = w / 2.0
	pen.draw("line", x, y - 1.5, Color(1, 1, 1, alpha), half / 120.0)
	pen.draw("line", x + half, y - 1.5, Color(1, 1, 1, alpha), -half / 120.0)

static func gold_line(pen, y): pen.canvas.draw_line(Vector2(-200, y), Vector2(680, y), Color8(150, 115, 30), 0.75)

static func highlight(pen, x, y, w, h):
	pen.box(x, y, w, h, Color(1, 1, 1, 0.2))
	for corner in [[x - 2, y - 2, 1, 1], [x + w - 4, y - 2, -1, 1], [x - 2, y + h - 4, 1, -1], [x + w - 4, y + h - 4, -1, -1]]: pen.draw("bracket", corner[0], corner[1], Color.white, corner[2], corner[3])

# The dark window, stretched from its nine parts.
static func window(pen, x, y, w, h):
	var texture = pen.pic("window")
	var xs = [[0, 12, x, 12], [12, 32, x + 12, w - 24], [44, 12, x + w - 12, 12]]
	var ys = [[0, 32, y, 32], [32, 114, y + 32, h - 64], [146, 32, y + h - 32, 32]]
	for i in xs: for j in ys: pen.canvas.draw_texture_rect_region(texture, Rect2(i[2], j[2], i[3], j[3]), Rect2(i[0], j[0], i[1], j[1]))

static func _card(menu, pen):
	pen.cover(Color8(26, 30, 37, 200))
	window(pen, 48.5, 45.5, 377, 171)
	var card = menu.card()
	pen.words("moh_14", card.title, 56, 53, Color.white, 364, 2)
	for y in [71, 91, 113, 135, 157]: line(pen, 56, y, 362)
	for i in range(card.rows.size()):
		var y = 97 + i * 22
		if i == menu.selection: highlight(pen, 99, y - 5, 281, 20)
		pen.words("moh_10", card.rows[i][0], 136, y)
		pen.words("moh_10", card.rows[i][1], 286, y, Color.white, 77, 1)
		pen.spot(56, y - 6, 362, 22, "row", i)
	pen.paragraph("moh_10", card.note, 91, 168.8, Color.white, 298, 12, 2)
	pen.prompts([["SELECT", "accept"], ["BACK", "cancel"]])

# Who plays with which controller, before a split screen.
static func _seats(menu, pen):
	pen.cover(Color8(26, 30, 37, 200))
	window(pen, 48.5, 45.5, 377, 171)
	var card = menu.card()
	pen.words("moh_14", card.title, 56, 53, Color.white, 364, 2)
	for i in range(card.rows.size()):
		var y = 79 + i * 18
		if i > 0: line(pen, 56, y - 5, 362)
		if i == menu.selection: highlight(pen, 72, y - 4, 330, 16)
		var joined = i < menu.people.size() or i == menu.START_ROW
		var ink = Color.white if joined else Color(1, 1, 1, 0.45)
		if i == menu.START_ROW: pen.words("moh_10", card.rows[i][0], 56, y - 3, ink, 362, 2) # 3 up: level with the middle of its bar
		else:
			pen.words("moh_10", card.rows[i][0], 84, y - 3, ink)
			pen.words("moh_10", card.rows[i][1], 200, y - 3, ink, 190, 1)
		pen.spot(56, y - 5, 362, 18, "row", i)
	line(pen, 56, 164, 362)
	pen.paragraph("moh_10", card.note, 70, 172, Color.white, 334, 12, 2)
	pen.prompts([["SELECT", "accept"], ["BACK", "cancel"]])

static func _footer(menu, pen, label, name, name_x):
	pen.box(-200, 226, 880, 160, Color.black)
	pen.draw("footer", -200, 227, Color.white, 27.5)
	gold_line(pen, 225.5)
	pen.draw("rank%d" % menu.progress.rank("h1"), 34, 233)
	pen.words("moh_11", label, 75, 243, pen.GOLD)
	pen.words("moh_10", name, name_x, 242)

static func _campaign_medals(menu, pen, x, y):
	var i = 0
	for mission in menu.campaign_missions():
		pen.draw("smd%d" % menu.progress.medal(menu.order[mission].id, menu.difficulty), x + 18 * i, y)
		i += 1

static func _globe_live(menu, pen):
	var drift = fmod(menu.clock * 4.0, 560.0)
	pen.draw("bird", fposmod(172.0 + drift, 560.0) - 60, 35, Color(1, 1, 1, 0.4), 0.53, 0.53)
	pen.draw("bird", fposmod(30.0 + drift, 560.0) - 60, 52, Color(1, 1, 1, 0.2), 0.4, 0.4)
	var here = menu.order[menu.at].campaign
	pen.draw(here + "_glow", COUNTRIES[here][0] + COUNTRIES[here][2], COUNTRIES[here][1] + COUNTRIES[here][3], Color(1, 1, 1, 0.55 + 0.25 * sin(menu.clock * 3.0)))

static func _globe(menu, pen):
	var here = menu.order[menu.at].campaign
	var complete = true
	for mission in menu.campaign_missions(): complete = complete and menu.progress.medal(menu.order[mission].id, menu.difficulty) > 0
	if not complete: pen.draw("emblem", 84, 68)
	for name in COUNTRIES:
		var place = COUNTRIES[name]
		var size = pen.pic(name).get_size()
		if name != here: pen.spot(place[0], place[1], size.x, size.y, "at", menu._next(name))
	var place = COUNTRIES[here]
	pen.draw(here + "_on", place[0] - 2, place[1] - 2)
	var size = pen.pic(here).get_size()
	var middle = place[0] + size.x / 2.0
	pen.words("moh_18", place[4], middle + 1, place[1] + 20, Color(0.25, 0.12, 0, 0.9), 0, 2)
	pen.words("moh_18", place[4], middle, place[1] + 19, Color8(255, 176, 30), 0, 2)
	pen.spot(place[0], place[1], size.x, size.y, "accept")
	_footer(menu, pen, "CAMPAIGN", NAMES[here], 150)
	_campaign_medals(menu, pen, 335, 238)
	pen.prompts([["SELECT CAMPAIGN", "accept"], ["BACK", "cancel"]])

static func _flags(menu): return FLAGS.get(menu.order[menu.at].campaign, FLAGS.italy)

static func map_pan(menu):
	var flag = _flags(menu)[int(max(0, menu.campaign_missions().find(menu.at))) % 5]
	return Vector2(clamp(152 - flag.x, -40, 0), clamp(78 - flag.y, -86, 0))

# The nearest flag in a direction; without one the next in the list.
static func neighbour(menu, mine, way):
	var flags = _flags(menu)
	var here = mine.find(menu.at)
	var best = -1
	var nearest = INF
	for i in range(mine.size()):
		var away = flags[i] - flags[here]
		var along = away.dot(way)
		if i == here or along <= 0.0 or along < abs(away.dot(Vector2(way.y, way.x))) * 0.5: continue
		if away.length() < nearest:
			nearest = away.length()
			best = i
	return mine[best] if best >= 0 else menu.at

static func _mission_live(menu, pen):
	var mine = menu.campaign_missions()
	# Only the chosen mission's flag flies, as in the original.
	var i = int(max(0, mine.find(menu.at)))
	var base = _flags(menu)[i] + menu.pan
	pen.draw("center", base.x + 21, base.y + 10)
	for way in WAYS:
		if neighbour(menu, mine, way) == menu.at: continue
		if way.x != 0: pen.draw("arrow_side", base.x + (3 if way.x < 0 else 48), base.y + 9, Color.white, way.x)
		else: pen.draw("arrow_down" if way.y > 0 else "arrow_up", base.x + (18 if way.y > 0 else 21), base.y + (23 if way.y > 0 else -1))
	pen.draw("pole", base.x - 6, base.y - 48)
	var sheet = pen.pic("flag_allies" if menu.progress.medal(menu.order[menu.at].id, menu.difficulty) > 0 else "flag_nazi1")
	var frames = 10
	var size = Vector2(sheet.get_width() / frames, sheet.get_height())
	var frame = (int(menu.clock * 6.0) + i * 3) % frames
	pen.canvas.draw_texture_rect_region(sheet, Rect2(base + Vector2(27, -45), size), Rect2(Vector2(frame * size.x, 0), size))

const WAYS = [Vector2(-1, 0), Vector2(1, 0), Vector2(0, -1), Vector2(0, 1)]

static func _mission(menu, pen, behind = false):
	if not behind:
		var mine = menu.campaign_missions()
		var base = _flags(menu)[int(max(0, mine.find(menu.at)))] + menu.pan
		for way in WAYS: if neighbour(menu, mine, way) != menu.at: pen.spot(base.x + 32 + way.x * 27 - 13, base.y + 17 + way.y * 18 - 9, 26, 18, "way", way)
	_footer(menu, pen, "MISSION", str(menu.details.get("title", "")), 138)
	if behind: return
	var medal = menu.progress.medal(menu.order[menu.at].id, menu.difficulty)
	pen.draw("panel_done" if medal > 0 else "panel", 257, 52)
	pen.draw("lvmp" + str(menu.order[menu.at].id).split("_")[1], 277, 72)
	pen.words("moh_11", "Mission Status:", 276, 154, pen.GOLD)
	pen.words("moh_14", "Mission Complete" if medal > 0 else "Mission Incomplete", 276, 168)
	if medal > 0: pen.draw("lgmd%d" % medal, 398, 128)
	pen.spot(267, 62, 199, 150, "accept")
	pen.prompts([["ACCEPT MISSION", "accept"], ["MISSION DETAILS", "details"], ["BACK", "cancel"]])

static func objectives(pen, list, x, tops, step, width, states = null, right = 0.0):
	for part in range(2):
		var top = tops[part]
		pen.words("moh_11", "PRIMARY OBJECTIVES:" if part == 0 else "SECONDARY OBJECTIVES:", x, top, pen.GOLD)
		pen.draw("line", x + width / 2.0, top + 11, Color.white, -width / 240.0)
		pen.draw("line", x, top + 11, Color.white, width / 240.0)
		var y = top + step + 1.5
		for i in range(list.size()):
			if bool(list[i].primary) != (part == 0): continue
			var known = states == null or states[i] != 0
			if not known: continue
			pen.fitted("moh_10", list[i].text, x, y, Color.white, (right - x - 95) if right > 0 else 440)
			if right > 0:
				var done = states[i] == 2
				pen.words("moh_10", "COMPLETE" if done else "INCOMPLETE", right - 90, y, Color8(60, 200, 40) if done else Color8(225, 0, 0), 90, 1)
			y += step

static func _details(menu, pen):
	pen.cover(Color8(22, 26, 33, 225))
	var id = menu.order[menu.at].id
	pen.words("moh_14", str(menu.details.get("title", "")), 14, 12)
	pen.paragraph("moh_10", str(menu.details.get("briefing", "")), 14, 36, Color.white, 420, 12)
	objectives(pen, menu.details.get("objectives", []), 13, [84, 168], 12.3, 320)
	var medal = menu.progress.medal(id, menu.difficulty)
	pen.words("moh_11", "RANK STATUS:", 13, 236, pen.GOLD)
	pen.words("moh_10", "%d%%" % menu.progress.percent(id, menu.difficulty), 118, 235)
	line(pen, 0, 250, 445, 0.8)
	if medal > 0:
		pen.words("moh_10", Data.MEDALS[medal].to_upper() + " MEDAL AWARDED", 205, 235)
		pen.draw("lgmd%d" % medal, 394, 150)
	pen.prompts([["BACK", "cancel"]])

# --- the service record ---

static func _ground(menu, pen, title):
	pen.draw(menu.game.main_menu.settings_background, 0, 0)
	pen.words("moh_14", title, 14, 11)

static func _record(menu, pen):
	_ground(menu, pen, "SERVICE RECORD")
	var card = menu.card()
	line(pen, 60, 56, 370, 0.5)
	for i in range(card.rows.size()):
		var y = 56 + i * 18
		if i == menu.selection: highlight(pen, 99, y + 1, 280, 16)
		pen.words("moh_10", card.rows[i][0], 0, y + 2.5, Color.white, 480, 2)
		line(pen, 60, y + 18, 370, 0.5)
		pen.spot(60, y, 370, 18, "row", i)
	switch(menu, pen, 184, 159)
	pen.box(38, 188, 405, 39, Color(1, 1, 1, 0.13))
	pen.words("moh_10", card.note, 38, 201.5, Color.white, 405, 2)
	pen.prompts([["SELECT", "accept"], ["BACK", "cancel"]])

static func _films(menu, pen):
	_ground(menu, pen, TITLES.films[0])
	var rows = rows_of(menu)
	line(pen, 60, 84, 370, 0.5)
	for i in range(rows.size()):
		var y = 84 + i * 18
		if i == menu.selection: highlight(pen, 99, y + 1, 280, 16)
		pen.words("moh_10", rows[i][0], 0, y + 2.5, Color.white if rows[i][1][1] else Color(0.5, 0.5, 0.48), 480, 2)
		line(pen, 60, y + 18, 370, 0.5)
		pen.spot(60, y, 370, 18, "row", i)
	switch(menu, pen, 184, 188)
	pen.prompts([["SELECT", "accept"], ["BACK", "cancel"]])

# Everybody who played a mission together, after the results.
static func squad(pen, ground, rows, me):
	pen.draw(ground, 0, 0)
	pen.words("moh_14", "SQUAD", 14, 11)
	for column in [["NAME", 70, 0], ["KILLS", 250, 1], ["DEATHS", 310, 1], ["SCORE", 370, 1]]: pen.words("moh_11", column[0], column[1], 66, pen.GOLD, 50, column[2])
	line(pen, 60, 82, 370, 0.8)
	for i in range(rows.size()):
		var y = 84 + i * 18
		if int(rows[i].peer_id) == me: highlight(pen, 64, y + 1, 362, 16)
		pen.words("moh_10", str(rows[i].get("name", "")), 70, y + 2.5)
		for column in [["kills", 250], ["deaths", 310], ["score", 370]]: pen.words("moh_10", str(int(rows[i].get(column[0], 0))), column[1], y + 2.5, Color.white, 50, 1)
		line(pen, 60, y + 18, 370, 0.5)

# The button that changes between the two games' records; left, right, L and R do the same.
static func switch(menu, pen, x, y, face = "moh_8", on = Color8(235, 235, 235), on_ink = Color8(40, 40, 40), off = Color(0, 0, 0, 0.55), off_ink = Color.white):
	for i in range(2):
		var here = menu.which == ["h1", "h2"][i]
		var at = x + i * 56
		pen.box(at, y, 56, 13, on if here else off)
		pen.canvas.draw_rect(Rect2(at, y, 56, 13), on, false, 1.0)
		pen.words(face, ["HEROES", "HEROES 2"][i], at, y + 1.5, on_ink if here else off_ink, 56, 2)
		if not here: pen.spot(at, y - 5, 56, 23, "turn", 1)

const TITLES = {"stats": ["CAMPAIGN SERVICE RECORD", "Campaign Stats"], "multiplayer": ["MULTIPLAYER SERVICE RECORD", "Multiplayer Stats"], "ranks": ["SERVICE RECORD RANKS", "Ranks"], "awards": ["SERVICE RECORD AWARDS", "Special Awards"], "films": ["CAMPAIGN VIDEOS", ""]}

static func clock_text(seconds): return "%02d:%02d:%02d" % [int(seconds) / 3600, (int(seconds) / 60) % 60, int(seconds) % 60]

# The rows of a list page, for both games: [name, three values or one]
static func rows_of(menu):
	var key = menu.which + menu.page
	if not menu.row_cache.has(key): menu.row_cache[key] = _count_rows(menu)
	return menu.row_cache[key]

static func _count_rows(menu):
	var rows = []
	match menu.page:
		"films": for film in Data.FILMS[menu.which]: rows.append([film[1], [film[0], menu.progress.film_open(menu.which, film)]])
		"stats":
			var sums = []
			for level in range(1, 4): sums.append(menu.progress.summary(menu.which, level))
			for entry in [["Percentage Complete", 0], ["Time", "seconds"], ["Medals Earned", 4], ["  Bronze Medals", 1], ["  Silver Medals", 2], ["  Gold Medals", 3], ["Enemy Casualties", "kills"], ["Player Deaths", "deaths"], ["Shooting Accuracy", "hits"], ["Rounds Fired", "shots"]]:
				var values = []
				for level in range(1, 4):
					var sum = sums[level - 1]
					if entry[1] is String:
						var value = menu.progress.stat(menu.which, level, entry[1])
						if entry[1] == "seconds": values.append(clock_text(value))
						elif entry[1] == "hits": values.append("%d%%" % int(round(100.0 * value / max(1.0, menu.progress.stat(menu.which, level, "shots")))))
						else: values.append("%d" % value)
					elif entry[1] == 0: values.append("%d%%" % sum[0])
					else: values.append("%d" % (sum[1] + sum[2] + sum[3] if entry[1] == 4 else sum[entry[1]]))
				rows.append([entry[0], values])
		"multiplayer":
			var totals = menu.game.personal_stats.data.totals if menu.game.personal_stats != null else {}
			for entry in [["Matches", "matches"], ["Wins", "wins"], ["Losses", "losses"], ["Draws", "draws"], ["Kills", "kills"], ["Deaths", "deaths"], ["Headshots", "headshots"], ["Score", "score"]]: rows.append([entry[0], ["", "", "%d" % int(totals.get(entry[1], 0))]])
		"ranks":
			var levels = []
			for level in range(1, 4): levels.append(menu.progress.ranks(menu.which, level))
			for i in range(Data.RANKS.size()): rows.append([Data.RANKS[i], [levels[0][i], levels[1][i], levels[2][i]]])
		"awards":
			for award in menu.awards(): rows.append([award.name, award])
	return rows

static func list_box(menu):
	if menu.page == "films": return {}
	var awards = menu.page == "awards"
	var shown = 12 if awards else 10
	var top = 47.0 if awards else 60.0
	return {"area": Rect2(26, top, (256.0 if awards else 467.0) - 26, shown * 18), "step": 18.0, "count": rows_of(menu).size(), "shown": shown, "bar": Rect2(6, top, 18, shown * 18)}

static func table_row(menu, pen, rows, i, y):
	var awards = menu.page == "awards"
	var ranks = menu.page == "ranks"
	var right = 256.0 if awards else 467.0
	if i == menu.selection: pen.box(26, y + 1, right - 26, 16, Color(1, 1, 1, 0.2))
	var words = str(rows[i][0])
	var have = not awards or rows[i][1].id in menu.progress.data.awards
	var ink = Color.white if have else Color8(140, 140, 140)
	if ranks: pen.draw("rank%d" % i, 28, y, Color.white, 0.58, 0.55)
	pen.fitted("moh_8", words.strip_edges().to_upper(), 48 if ranks else (41 if words.begins_with("  ") else 31), y + 3, ink, 220 if awards else 160)
	if ranks:
		for k in range(3):
			var x = [210, 302, 390][k]
			pen.box(x, y + 5.5, 49, 7, Color8(48, 50, 48))
			pen.box(x, y + 5.5, 49 * rows[i][1][k], 7, Color8(108, 124, 96))
			pen.words("moh_8", "%d%%" % int(rows[i][1][k] * 100), [285, 378, 466][k] - 30, y + 3, Color.white, 30, 1)
	elif not awards:
		for k in range(3): pen.words("moh_8", rows[i][1][k], COLUMNS[k] - 70, y + 3, Color.white, 70, 1)
	line(pen, 26, y + 18, right - 26, 0.45)
	pen.spot(26, y, right - 26, 18, "row", i)

static func _table(menu, pen):
	_ground(menu, pen, TITLES[menu.page][0])
	switch(menu, pen, 26, 32 if menu.page == "awards" else 45)
	var rows = rows_of(menu)
	var awards = menu.page == "awards"
	var ranks = menu.page == "ranks"
	var shown = 12 if awards else 10
	var top = 47.0 if awards else 60.0
	var right = 256.0 if awards else 467.0
	if menu.page in ["stats", "ranks"]:
		for i in range(3): pen.words("moh_8", ["GREEN", "VETERAN", "HERO"][i], [255, 338, 412][i] if ranks else COLUMNS[i] - 60, 47, pen.YELLOW, 60 if not ranks else 0, 1 if not ranks else 1)
	pen.box(26, top, right - 26, shown * 18, Color(0, 0, 0, 0.4))
	line(pen, 26, top, (right - 26) * 1.0, 0.5)
	if rows.size() > shown:
		pen.box(13, top, 5, shown * 18, Color8(60, 60, 60))
		pen.box(13, top + shown * 18.0 * menu.list.place / rows.size(), 5, shown * 18.0 * shown / rows.size(), Color8(230, 165, 20))
	if awards and not rows.empty():
		var award = rows[menu.selection][1]
		var have = award.id in menu.progress.data.awards
		pen.box(257, top, 210, shown * 18, Color(0, 0, 0, 0.55))
		pen.canvas.draw_line(Vector2(256.5, top), Vector2(256.5, top + shown * 18), Color(1, 1, 1, 0.6), 0.75)
		var name = award_picture(award.id, have)
		pen.draw(name, 362 - pen.pic(name).get_width() / 2.0, 97 - pen.pic(name).get_height() / 2.0)
		pen.fitted("moh_10", award.name, 262, 151, pen.YELLOW, 200, 2)
		pen.paragraph("moh_8", str(award.text).to_upper(), 266, 164, Color.white, 192, 10, 2)
	pen.prompts([["BACK", "cancel"]])

# --- in the mission ---

static func pause(menu, pen, mode):
	pen.words("moh_14", "MISSION: " + str(mode.mission.title), 14, 11)
	objectives(pen, mode.mission.objectives, 27, [45, 129], 12.3, 430, _states(mode), 460)

# 0 not shown yet, 1 open, 2 done
static func _states(mode):
	var states = mode.objective_state.duplicate()
	while states.size() < mode.mission.objectives.size(): states.append(0)
	return states

const HEROES = {"italy": 0, "netherlands": 1, "belgium": 2}
static func campaign_of(id): return "italy" if str(id).begins_with("1_1") else ("netherlands" if str(id).begins_with("1_2") else "belgium")

# One after the other, the stars, the stamp and the medal fall on the page.
static func _drop(now, from): return clamp((now - from) / 0.25, 0.0, 1.0)

static func results(pen, mode):
	var result = mode.result
	pen.draw("results_won", 0, 0)
	pen.words("moh_14", "MISSION: " + str(mode.mission.title), 14, 6)
	objectives(pen, mode.mission.objectives, 13, [29, 113], 12.2, 430, _states(mode), 409)
	pen.words("moh_11", "MISSION STATISTICS:", 13, 183, pen.GOLD)
	line(pen, 0, 196.5, 445, 0.8)
	pen.words("moh_10", "Shooting Accuracy", 13, 199)
	pen.words("moh_10", "%d%%  (%d%%)" % [result.accuracy, result.accuracy_goal], 119, 199, Color.white, 80, 1)
	pen.words("moh_10", "Enemies Killed", 216, 199)
	pen.words("moh_10", "%d  (%d)" % [result.kills, result.kills_goal], 314, 199, Color.white, 70, 1)
	var medal = Data.medal(result)
	pen.words("moh_11", "RANK STATUS:", 13, 235, pen.GOLD)
	pen.words("moh_10", "%d%%" % Data.percent(result), 118, 235.5)
	pen.words("moh_10", Data.MEDALS[medal].to_upper() + " MEDAL AWARDED", 242, 235.5, Color.white, 167, 1)
	line(pen, 0, 248.5, 420, 0.8)

# What falls on the page after it opened.
static func results_marks(pen, mode, now):
	var result = mode.result
	var stars = [[37, true], [121, result.secondary_ok], [191, result.accuracy_ok and result.kills_ok]]
	for i in range(3):
		var fall = _drop(now, 0.3 + i * 0.25)
		if stars[i][1] and fall > 0.0: pen.draw("star", 398 - 6 * (3 - 2 * fall), stars[i][0] - 6 * (3 - 2 * fall), Color(1, 1, 1, fall), 3 - 2 * fall, 3 - 2 * fall)
	var fall = _drop(now, 1.1)
	if fall > 0.0:
		var size = 1.5 * (2.0 - fall)
		pen.draw("stamp_done", 441 - 30 * size, 74 - 30 * size, Color(1, 1, 1, fall), size, size)
	fall = _drop(now, 1.4)
	if fall > 0.0:
		var size = 2.0 - fall
		pen.draw("lgmd%d" % Data.medal(result), 441 - 31 * size, 215 - 45 * size, Color(1, 1, 1, fall), size, size)

static func new_award(pen, award, _now):
	pen.cover(Color(0, 0, 0, 0.6))
	pen.draw("page", 64, 27)
	pen.words("moh_14", "NEW AWARD", 87, 48, Color8(107, 25, 24))
	for x in [87, 147, 207, 267]: pen.draw("line", x, 64, Color(0.42, 0.1, 0.09, 0.8), 0.5)
	pen.fitted("moh_11", award.name, 87, 75, Color8(107, 25, 24), 230)
	pen.paragraph("moh_11", str(award.text), 87, 112, Color.black, 215, 13)
	var name = award_picture(award.id)
	pen.draw(name, 350 - pen.pic(name).get_width() / 2.0, 36, Color.white)
	pen.prompts([["CONTINUE", "accept"]])

# The soldier's file, closed with a stamp after the last mission of a campaign.
static func campaign_end_marks(pen, now):
	var fall = _drop(now, 0.8)
	if fall > 0.0: pen.draw("stamp", 335 - 40 * (2 - fall), 198 - 40 * (2 - fall), Color(1, 1, 1, fall), 2 - fall, 2 - fall)

static func campaign_end(pen, id):
	pen.draw("end%d" % HEROES[campaign_of(id)], 0, 0)
	pen.words("moh_14", NAMES[campaign_of(id)].to_upper() + " COMPLETE", 0, 246, Color.white, 480, 2)
