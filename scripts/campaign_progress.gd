extends Reference
# Medals and awards of this player, kept on this machine. Every player of a co-op mission writes the same mission result.
const Data = preload("res://scripts/campaign_data.gd")
const COUNTERS = ["kills", "headshots", "pistol", "smg", "lmg", "rifle", "sniper", "shotgun", "rocket", "grenade", "melee", "seconds"]
const H2_COUNTERS = ["kills", "headshots", "pistol", "smg", "lmg", "rifle", "sniper", "shotgun", "rocket", "grenade", "mounted", "melee"] # kept apart as h2_...
var path = "user://campaign.json"
var data = {}

func _init(save_path = "user://campaign.json"):
	path = save_path
	for candidate in [path, path + ".bak"]:
		var found = Data._json(candidate)
		if int(found.get("schema", 0)) == 1 and found.get("medals") is Dictionary and found.get("totals") is Dictionary and found.get("awards") is Array:
			data = found
			break
	if data.empty(): data = {"schema": 1, "medals": {}, "totals": {}, "awards": [], "last": ""}
	# Later additions: the percentage of every mission, and what was done at each difficulty of each game.
	for key in ["scores", "stats", "films"]: if not data.get(key) is Dictionary: data[key] = {}
	for key in COUNTERS: data.totals[key] = max(0, float(data.totals.get(key, 0)))
	for key in H2_COUNTERS: data.totals["h2_" + key] = max(0, float(data.totals.get("h2_" + key, 0)))

func save():
	var dir = Directory.new()
	var file = File.new()
	if file.open(path + ".tmp", File.WRITE) != OK: return false
	file.store_string(JSON.print(data))
	file.close()
	if dir.file_exists(path):
		dir.remove(path + ".bak")
		dir.rename(path, path + ".bak")
	return dir.rename(path + ".tmp", path) == OK

func medal(mission, difficulty):
	return int(data.medals.get(str(mission), {}).get(str(difficulty), 0))

const FROM_MEDAL = [0, 40, 60, 100]
func percent(mission, difficulty):
	return int(max(FROM_MEDAL[medal(mission, difficulty)], int(data.scores.get(str(mission), {}).get(str(difficulty), 0))))

func stat(game, difficulty, key): return float(data.stats.get("%s_%d" % [game, difficulty], {}).get(key, 0))

# Films seen, and difficulties of Heroes 2 on which a mission was started (its first film comes until then).
func saw(name):
	if data.films.has(name): return
	data.films[name] = true
	save()

func film_open(game, film):
	if data.films.has(film[0]): return true
	for entry in Data.order():
		if Data.game_of(entry.id) != game or best(entry.id) == 0: continue
		if film[2] == "end":
			if entry.id == Data.last_mission(game): return true
		elif film[2] == str(entry.campaign) or (game == "h2" and film[2] == Data.place(entry.id)): return true
	return false

func _missions(game):
	var ids = []
	for entry in Data.order(): if Data.game_of(entry.id) == game: ids.append(entry.id)
	return ids

# The columns of the service record: [finished missions in percent, bronze, silver, gold].
func summary(game, difficulty):
	var ids = _missions(game)
	var row = [0, 0, 0, 0]
	for id in ids: row[medal(id, difficulty)] += 1
	return [int(100.0 * (ids.size() - row[0]) / max(1, ids.size())), row[1], row[2], row[3]]

# The twelve promotions are equal shares of a whole campaign at 100 %: how far each rank is reached, 0-1.
func ranks(game, difficulty):
	var ids = _missions(game)
	var sum = 0.0
	for id in ids: sum += percent(id, difficulty)
	var reached = sum / max(1.0, ids.size() * 100.0) * (Data.RANKS.size() - 1)
	var row = [1.0]
	for i in range(1, Data.RANKS.size()): row.append(clamp(reached - (i - 1), 0.0, 1.0))
	return row

func rank(game):
	var highest = 0
	for difficulty in range(1, 4):
		var row = ranks(game, difficulty)
		for i in range(row.size()): if row[i] >= 0.999: highest = max(highest, i)
	return highest

func best(mission):
	var highest = 0
	for value in data.medals.get(str(mission), {}).values(): highest = max(highest, int(value))
	return highest

# The next mission without a medal at this difficulty, for the menu to stand on.
func next_mission(difficulty, game = ""):
	var order = []
	for entry in Data.order(): if game == "" or Data.game_of(entry.id) == game: order.append(entry)
	for entry in order:
		if medal(entry.id, difficulty) == 0: return entry.id
	return order[0].id if not order.empty() else ""

# result: what the mode sends everybody; own: this player's part of it. Gives the names of new awards.
func record(result, own):
	if str(result.get("game", "h1")) == "h2":
		for key in H2_COUNTERS: data.totals["h2_" + key] += max(0, float(own.get(key, 0)))
		data.totals.seconds += max(0, float(own.get("seconds", 0)))
	else:
		for key in COUNTERS: data.totals[key] += max(0, float(own.get(key, 0)))
	var part = "%s_%d" % [str(result.get("game", "h1")), int(result.difficulty)]
	var stats = data.stats.get(part, {})
	for key in ["seconds", "kills", "deaths", "shots", "hits"]: stats[key] = max(0, float(stats.get(key, 0))) + max(0, float(own.get(key, 0)))
	data.stats[part] = stats
	if result.get("won", false):
		var marks = data.scores.get(str(result.mission), {})
		marks[str(int(result.difficulty))] = max(int(marks.get(str(int(result.difficulty)), 0)), Data.percent(result))
		data.scores[str(result.mission)] = marks
		var row = data.medals.get(str(result.mission), {})
		var key = str(int(result.difficulty))
		row[key] = max(int(row.get(key, 0)), Data.medal(result))
		data.medals[str(result.mission)] = row
		data.last = str(result.mission)
	var fresh = _new_awards(result, own)
	save()
	return fresh

func _finished(ids, difficulty):
	for id in ids:
		# A harder difficulty counts for the easier ones too.
		var done = false
		for level in range(difficulty, 4):
			if medal(id, level) > 0: done = true
		if not done: return false
	return true

func _new_awards(result, own):
	var fresh = []
	for award in Data.award_list():
		if award.id in data.awards: continue
		var rule = award.rule
		# Each game has awards of its own; only the hours count for both.
		if str(rule.get("game", "h1")) != str(result.get("game", "h1")) and str(rule.get("key", "")) != "seconds": continue
		var earned = false
		match str(rule.kind):
			"total": earned = float(data.totals.get(rule.key, 0)) >= float(rule.value)
			"accuracy": earned = result.get("won", false) and int(own.get("shots", 0)) >= 10 and float(own.get("hits", 0)) >= float(own.get("shots", 0)) * float(rule.get("value", 100)) / 100.0
			"unhurt": earned = result.get("won", false) and int(own.get("wounds", 1)) == 0
			"undying": earned = result.get("won", false) and int(own.get("deaths", 1)) == 0 and int(result.difficulty) == int(rule.difficulty)
			"expert":
				earned = true
				for id in rule.ids: earned = earned and id in data.awards
			"each":
				earned = true
				for key in rule.keys: earned = earned and float(data.totals.get(key, 0)) >= 1.0
			"streak": earned = int(own.get("streak", 0)) >= 3 and int(result.difficulty) == int(rule.difficulty)
			"mission": earned = result.get("won", false) and str(result.kind) == str(rule.key)
			"campaign":
				var ids = []
				for campaign in Data.campaigns():
					if str(rule.key) == str(campaign.id) or (str(rule.key) == "all" and str(campaign.get("game", "h1")) == "h1"): ids += campaign.missions
				earned = _finished(ids, int(rule.difficulty))
		if earned:
			data.awards.append(award.id)
			fresh.append(award.name)
	return fresh
