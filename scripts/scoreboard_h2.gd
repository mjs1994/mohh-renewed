extends Reference
# The multiplayer scores as Heroes 2 shows them (gui/pause.big, ScrPauseResultsMP), in its 480 x 272 units: for the Tab key, the
# pause menu and the end of a match while HUD Style is Heroes 2. The original has seven rows a team; with more of them they move together.
const Rows = preload("res://scripts/scoreboard_style.gd")
const INK = Color8(237, 237, 237)
const FAINT = Color(1, 1, 1, 0.2)
const PAGE = 16

static func ground(pen, dark = 0.74):
	pen.cover(Color(0.13, 0.12, 0.07, dark))
	for x in range(-1, 3): for y in range(2): pen.draw("scratches", x * 256, y * 256, Color(1, 1, 1, 0.35))

static func frame(pen, left, top, right, bottom):
	for y in [top, bottom]: pen.draw("mp_line", left, y - 1.5, Color.white, (right - left) / 89.0)
	for x in [left, right]: pen.draw("mp_side", x - 1.5, top, Color.white, 1.0, (bottom - top) / 89.0)

static func title(pen, words, beside_buttons = false):
	if beside_buttons: return pen.fitted("stencil_16", words, 34, 12, Color.white, 258)
	pen.fitted("stencil_16", words, 101, 7, Color.white, 264, 2)
	for x in [48, 376]: pen.draw("mp_stars", x, 12)

# entries: rows of the score list, already sorted. Returns the lower end.
static func draw(canvas, pen, heading, entries, mode, local_id, page, beside_buttons = false):
	title(pen, heading, beside_buttons)
	if not mode.team_based: return _all(canvas, pen, entries, local_id, page)
	var pings = Rows.pings(canvas)
	var sides = {"Allies": [], "Axis": []}
	for entry in entries: if sides.has(str(entry.get("team", ""))): sides[str(entry.team)].append(entry)
	var most = max(sides.Allies.size(), sides.Axis.size())
	var pages = int(max(1, ceil(most / float(PAGE))))
	var from = posmod(page, pages) * PAGE
	var count = int(clamp(most - from, 7, PAGE))
	var step = min(14.0, 126.0 / count)
	var total = 57.0 + count * step
	frame(pen, 34, 38, 444, total + 19)
	pen.draw("mp_side", 237.5, 38, Color.white, 1.0, (total - 19) / 89.0)
	var below = []
	for team in ["Allies", "Axis"]:
		var line = preload("res://scripts/mode_hud.gd").summary(mode, team)
		if line != "": below.append([line, team, ""])
		if mode.round_based: below.append(["Team Wins", team, mode.round_wins.get(team, 0)])
	var low = total + 19
	if not below.empty():
		low = total + 25 + 6 * below.size()
		frame(pen, 34, total + 21, 444, low)
	for team in ["Allies", "Axis"]:
		var right = team == "Axis"
		var list = sides[team]
		var name = 246 if right else 39
		var ends = [374, 405, 434] if right else [169, 197, 227]
		if not pings.empty(): ends = [342, 372, 404, 435] if right else [135, 165, 197, 229]
		pen.words("futura_11", team, name, 39.5, INK)
		for k in ends.size(): pen.words("futura_11", ["Kills", "Deaths", "Score", "Ping"][k], ends[k] - 40, 41, INK, 40, 1, 0.72 if pings.empty() else 0.58)
		var sums = [0, 0, 0]
		for entry in list: for k in range(3): sums[k] += int(entry.get(["kills", "deaths", "score"][k], 0))
		for i in range(count):
			var y = 57.0 + i * step
			if i % 2 == 0: pen.draw("mp_row", 232 if right else 26, y + step * 0.5 - 13, FAINT, 0.86, 0.65)
			if from + i < list.size(): _row(canvas, pen, list[from + i], y, step, name - 1, ends, 110 if pings.empty() else 84, local_id, 233 if right else 26, 0.5, pings)
		pen.words("typewriter_13", "Total", name - 1, total + 1, INK)
		for k in range(3): pen.fitted("typewriter_13", sums[k], ends[k] - 26, total + 1, INK, 26, 1)
		var y = total + 21
		for line in below:
			if line[1] != team: continue
			pen.fitted("typewriter_13", line[0], name - 1, y, INK, 185)
			pen.words("typewriter_13", line[2], ends[2] - 40, y, INK, 40, 1)
			y += 12
	_pages(pen, page, pages)
	return low

static func _all(canvas, pen, entries, local_id, page):
	var pings = Rows.pings(canvas)
	var ends = [301, 371, 432] if pings.empty() else [262, 326, 384, 434]
	var pages = int(max(1, ceil(entries.size() / float(PAGE))))
	var from = posmod(page, pages) * PAGE
	var count = int(clamp(entries.size() - from, 10, PAGE))
	var step = min(14.0, 160.0 / count)
	var bottom = 57.0 + count * step + 7
	frame(pen, 32, 37, 442, bottom)
	pen.words("futura_11", "Player", 41, 39, INK)
	for k in ends.size(): pen.words("futura_11", ["Kills", "Deaths", "Score", "Ping"][k], ends[k] - 49, 39, INK, 50, 1)
	for i in range(count):
		var y = 57.0 + i * step
		if i % 2 == 0: pen.draw("mp_row", -13, y + step * 0.5 - 13, FAINT, 2.01, 0.65)
		if from + i < entries.size(): _row(canvas, pen, entries[from + i], y, step, 41, ends, 170, local_id, 24, 1.0, pings)
	_pages(pen, page, pages)
	return bottom

static func _pages(pen, page, pages):
	if pages > 1: pen.words("futura_11", "UP / DOWN: PAGE %d / %d" % [posmod(page, pages) + 1, pages], 34, 25, INK)

static func _row(canvas, pen, entry, y, step, left, ends, width, local_id, mark, wide, pings = {}):
	var size = min(1.0, step / 14.0 * 1.12)
	var down = y + (step - 14.0 * size) / 2.0
	if int(entry.get("peer_id", -1)) == local_id: pen.draw("mp_mark", mark, y + step / 2.0 - 15, Color(1, 1, 1, 0.6), wide, 0.75)
	var name = str(entry.get("name", "Player"))
	var room = width - 13
	var small = size * clamp(room / max(1.0, pen.wide("typewriter_13", name, size)), 0.8, 1.0)
	while name.length() > 1 and pen.wide("typewriter_13", name, small) > room: name = name.substr(0, name.length() - 1)
	pen.words("typewriter_13", name, left, y + (step - 14.0 * small) / 2.0, INK, 0, 0, small)
	if Rows.entry_is_dead(canvas, entry): pen.draw("mp_dead", left + pen.wide("typewriter_13", name, small) + 2, y + step / 2.0 - 5.5 * size, Color.white, 0.85 * size, 0.85 * size)
	for k in range(3): pen.words("typewriter_13", int(entry.get(["kills", "deaths", "score"][k], 0)), ends[k] - 45, down, INK, 45, 1, size)
	if ends.size() > 3: pen.words("typewriter_13", Rows.ping_text(pings, entry), ends[3] - 45, down, INK, 45, 1, size)

# Who won, on a stroke of the brush with the side's badge.
static func winner(pen, words, y):
	var wide = max(1.0, (pen.wide("stencil_16", words) + 46.0) / 172.0)
	pen.draw("brush", 240 - 86 * wide, y, Color.white, wide, 1.0)
	var badge = "mp_allies" if "Allie" in words else ("mp_axis" if "Axis" in words else "")
	pen.words("stencil_16", words, 0, y + 10, pen.RED, 480, 2)
	if badge != "": pen.draw(badge, 240 - 86 * wide - 30, y - 3, Color.white, 0.95, 0.95)
