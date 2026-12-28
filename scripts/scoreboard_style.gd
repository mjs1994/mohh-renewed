extends Reference

static func entry_is_dead(canvas, entry):
	if entry.has("dead"):
		return bool(entry.dead)
	var game = canvas.game
	if not is_instance_valid(game) or not is_instance_valid(game.get("player")):
		return false
	var id = int(entry.get("peer_id", -1))
	var local_id = canvas.multiplayer.get_network_unique_id() if canvas.multiplayer.has_network_peer() else 1
	if id == local_id:
		return game.player.is_dead
	if is_instance_valid(game.get("bot_manager")):
		for bot in game.bot_manager.active_bots:
			if is_instance_valid(bot) and bot.bot_id == id:
				return bot.health <= 0
	if is_instance_valid(game.get("network_session")):
		for actors in [game.network_session.remote_players, game.network_session.remote_bots]:
			if actors.has(id) and is_instance_valid(actors[id]):
				return actors[id].health <= 0
	return false

# In a game with players on other machines: {peer: milliseconds to the host}. Otherwise empty, and there is no such column.
static func pings(canvas):
	var game = canvas.get("game")
	if not is_instance_valid(game) or not is_instance_valid(game.get("network_session")) or not game.network_session.active: return {}
	return game.network_session.pings

static func ping_text(list, entry):
	var id = int(entry.get("peer_id", -1))
	return str(min(999, int(list[id]))) if list.has(id) else ""

static func draw_name(canvas, font, entry, position, available_width):
	var dead = entry_is_dead(canvas, entry)
	var name = str(entry.get("name", "Player"))
	var limit = available_width - (19 if dead else 0)
	while name.length() > 0 and font.get_string_size(name).x > limit:
		name = name.substr(0, name.length() - 1)
	canvas.draw_string(font, position, name, Color(0.94, 0.93, 0.90))
	if dead:
		# Small grey skull after the name, matching scoreboard_death.png.
		var pixels = ["001111100", "011111110", "111111111", "110010011", "110010011", "111111111", "011010110", "001111100", "001010100"]
		var origin = Vector2(position.x + font.get_string_size(name).x + 5, position.y - 14)
		for y in range(pixels.size()):
			for x in range(pixels[y].length()):
				if pixels[y].substr(x, 1) == "1":
					canvas.draw_rect(Rect2(origin + Vector2(x, y) * 1.4, Vector2(1.4, 1.4)), Color(0.64, 0.65, 0.62))

static func draw_team(canvas, font, entries, label, local_id, page, x):
	var accent = Color(0.31, 0.52, 0.32) if label == "Allies" else Color(0.85, 0.02, 0.015)
	var stripe = Color(0.04, 0.20, 0.045, 0.40) if label == "Allies" else Color(0.19, 0.045, 0.025, 0.40)
	var white = Color(0.94, 0.93, 0.90)
	var pages = max(1, int(ceil(entries.size() / 16.0)))
	var start = posmod(page, pages) * 16
	var count = min(16, entries.size() - start)
	var row_h = 264.0 / max(12, count)
	canvas.draw_rect(Rect2(x, 76, 420, 312), Color(0.015, 0.01, 0.008, 0.34))
	canvas.draw_rect(Rect2(x, 76, 420, 24), stripe)
	for y in [76, 100, 364, 388]:
		canvas.draw_line(Vector2(x, y), Vector2(x + 420, y), Color(accent.r, accent.g, accent.b, 0.7))
	canvas.draw_string(font, Vector2(x + 4, 98), label, accent)
	var pings = pings(canvas)
	var ends = [220, 306, 414] if pings.empty() else [196, 260, 344, 414]
	for col in ends.size():
		var head = ["Score", "Kills", "Deaths", "Ping"][col]
		canvas.draw_string(font, Vector2(x + ends[col] - font.get_string_size(head).x, 98), head, white)
	var totals = [0, 0, 0]
	for entry in entries:
		totals[0] += int(entry.get("score", 0))
		totals[1] += int(entry.get("kills", 0))
		totals[2] += int(entry.get("deaths", 0))
	for i in range(max(12, count)):
		var box = Rect2(x, 100 + i * row_h, 420, row_h)
		if i % 2 == 1:
			canvas.draw_rect(box, stripe)
		if i >= count:
			continue
		var entry = entries[start + i]
		if int(entry.get("peer_id", -1)) == local_id:
			canvas.draw_rect(box, Color(0.45, 0.50, 0.27, 0.55))
		var baseline = box.position.y + row_h / 2 + 9.5
		draw_name(canvas, font, entry, Vector2(x + 4, baseline), 160 if pings.empty() else 136)
		var values = [int(entry.get("score", 0)), int(entry.get("kills", 0)), int(entry.get("deaths", 0)), ping_text(pings, entry)]
		for col in ends.size():
			var text = str(values[col])
			canvas.draw_string(font, Vector2(x + ends[col] - font.get_string_size(text).x, baseline), text, white)
	canvas.draw_string(font, Vector2(x + 4, 386), "Total", accent)
	for col in range(3):
		var text = str(totals[col])
		canvas.draw_string(font, Vector2(x + ends[col] - font.get_string_size(text).x, 386), text, white)
	var game = canvas.get("game")
	if is_instance_valid(game) and is_instance_valid(game.game_mode_manager) and is_instance_valid(game.game_mode_manager.current_mode):
		var line = preload("res://scripts/mode_hud.gd").summary(game.game_mode_manager.current_mode, label)
		if line != "": canvas.draw_string(font, Vector2(x + round((420 - font.get_string_size(line).x) / 2), 416), line, accent)
	if pages > 1:
		canvas.draw_string(font, Vector2(x, 440), "UP / DOWN: PAGE %d / %d" % [posmod(page, pages) + 1, pages], white)

# H1 capture 20261105_001950_728343, 27.5 seconds, at 960x544.
# Shared by pause and Tab so their DM presentation cannot drift apart.
static func draw_dm(canvas, font, entries, local_id, page):
	var rect = Rect2(186, 76, 610, 334)
	var pages = max(1, int(ceil(entries.size() / 16.0)))
	var current = posmod(page, pages)
	var start = current * 16
	var count = min(16, entries.size() - start)
	var row_h = 310.0 / max(14, count)
	var white = Color(0.94, 0.93, 0.90)
	canvas.draw_rect(rect, Color(0.02, 0.015, 0.012, 0.25))
	canvas.draw_rect(Rect2(186, 76, 610, 24), Color(0.65, 0.63, 0.60, 0.22))
	canvas.draw_line(Vector2(186, 76), Vector2(796, 76), Color(0.82, 0.80, 0.76, 0.55))
	canvas.draw_line(Vector2(186, 100), Vector2(796, 100), Color(0.82, 0.80, 0.76, 0.55))
	var pings = pings(canvas)
	var ends = [536, 662, 788] if pings.empty() else [490, 594, 704, 788]
	for col in ends.size():
		var head = ["Score", "Kills", "Deaths", "Ping"][col]
		canvas.draw_string(font, Vector2(ends[col] - font.get_string_size(head).x, 98), head, white)
	for i in range(max(14, count)):
		var top = 100 + i * row_h
		var box = Rect2(186, top, 610, row_h)
		if i % 2 == 1:
			canvas.draw_rect(box, Color(0.74, 0.72, 0.69, 0.26))
		if i >= count:
			continue
		var row = entries[start + i]
		if int(row.get("peer_id", -1)) == local_id:
			canvas.draw_rect(box, Color(0.83, 0.82, 0.79, 0.30))
		var y = top + row_h * 0.5 + 9.5
		draw_name(canvas, font, row, Vector2(190, y), 285 if pings.empty() else 238)
		var values = [int(row.get("score", 0)), int(row.get("kills", 0)), int(row.get("deaths", 0)), ping_text(pings, row)]
		for c in ends.size():
			var text = str(values[c])
			canvas.draw_string(font, Vector2(ends[c] - font.get_string_size(text).x, y), text, white)
	canvas.draw_line(Vector2(186, 410), Vector2(796, 410), Color(0.82, 0.80, 0.76, 0.55))
	if pages > 1:
		canvas.draw_string(font, Vector2(186, 440), "UP / DOWN: PAGE %d / %d" % [current + 1, pages], white)
