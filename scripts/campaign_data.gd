extends Reference
# The original Heroes campaign as exported by tools/export_campaign.py: missions, order, medals and the awards of locks.xml.
const FOLDER = "res://assets/campaign/"
const DIFFICULTIES = ["", "Green", "Veteran", "Hero"]
const MEDALS = ["", "Bronze", "Silver", "Gold"]

static func _json(path):
	var file = File.new()
	if file.open(path, File.READ) != OK: return {}
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	return parsed.result if parsed.error == OK and parsed.result is Dictionary else {}

# The list of campaigns and awards, read once: the menus ask for it many times in every picture, and a Vita needs long to read it.
static func book():
	if not Engine.has_meta("campaign_book"):
		var data = _json(FOLDER + "campaign.json")
		data["order"] = []
		for campaign in data.get("campaigns", []):
			for id in campaign.missions: data.order.append({"campaign": campaign.id, "title": campaign.title, "id": id})
		Engine.set_meta("campaign_book", data)
	return Engine.get_meta("campaign_book")

static func campaigns(): return book().get("campaigns", [])
static func award_list(): return book().get("awards", [])

const KINDS = ["relays", "scripts", "objects", "beads", "stations", "switches", "checkpoints", "blasts"] # only in Heroes 2 missions

static func mission(id):
	var data = _json(FOLDER + "missions/" + str(id) + ".json")
	if data.empty(): return data
	for kind in KINDS:
		if not data.has(kind): data[kind] = []
	if not data.has("game"): data["game"] = "h1"
	return data

static func routes(id):
	return _json(FOLDER + "routes/" + str(id) + ".json")

# Campaign level 1_101 and multiplayer map 2_181 are the same place; the levels of Heroes 2 have maps of their own.
static func mission_for_map(map_id):
	if str(map_id).begins_with("h2_1_"): return str(map_id) if ResourceLoader.exists(FOLDER + "missions/" + str(map_id) + ".json") or File.new().file_exists(FOLDER + "missions/" + str(map_id) + ".json") else ""
	var parts = str(map_id).split("_")
	if parts.size() != 2 or parts[0] != "2": return ""
	var id = "1_%d" % (int(parts[1]) - 80)
	return id if ResourceLoader.exists(FOLDER + "missions/" + id + ".json") or File.new().file_exists(FOLDER + "missions/" + id + ".json") else ""

static func map_for_mission(id):
	if str(id).begins_with("h2_"): return str(id)
	return "2_%d" % (int(str(id).split("_")[1]) + 80)

# Every mission in playing order: [{campaign, title, id}]
static func order(): return book().order

static func maps():
	var result = []
	for entry in order(): result.append(map_for_mission(entry.id))
	return result

# Finishing is worth bronze; the original's three demands (secondary objectives, accuracy, kills) make it silver and, all met, gold.
static func medal(result):
	if not result.get("won", false): return 0
	var met = 0
	for key in ["secondary_ok", "accuracy_ok", "kills_ok"]:
		if result.get(key, false): met += 1
	return 3 if met == 3 else (2 if met > 0 else 1)

# How well, in percent: finishing is 40, each demand met another 20.
static func percent(result):
	if not result.get("won", false): return 0
	var sum = 40
	for key in ["secondary_ok", "accuracy_ok", "kills_ok"]:
		if result.get(key, false): sum += 20
	return sum

const RANKS = ["Private", "Private First Class", "Specialist", "Corporal", "Sergeant", "Staff Sergeant", "Sergeant First Class", "Master Sergeant", "Sergeant Major", "Command Sgt. Major", "Second Lieutenant", "First Lieutenant", "Captain"]
# Heroes 2 plays the levels of one place in a row; here each can be chosen.

# The films: [name, title, what opens it on the list: a campaign, a place of Heroes 2 or a mission]
const FILMS = {
	"h1": [["h1_0", "Italy Campaign Video", "italy"], ["h1_1", "Netherlands Campaign Video", "netherlands"], ["h1_2", "Belgium Campaign Video", "belgium"], ["h1_3", "Campaign Finale Video", "end"]],
	"h2": [["h2_intro", "Campaign Start Video", "h2"], ["h2_0", "Beach Attack Video", "7"], ["h2_1", "Sink U-boats Video", "1"], ["h2_2", "Destroy the Guns Video", "2"], ["h2_4", "Monastery Assault Video", "5"], ["h2_5", "Destroy Train Video", "4"], ["h2_6", "Base Demolition Video", "6"], ["h2_end", "Campaign Finale Video", "end"]]}
# The film before a campaign of Heroes or a place of Heroes 2, "" without one (the sewers).
static func film_for(key):
	for game in FILMS: for film in FILMS[game]: if film[2] == str(key) and film[2] != "end": return film[0]
	return ""
static func last_mission(game):
	var last = ""
	for entry in order(): if game_of(entry.id) == game: last = entry.id
	return last

# The films before a mission: the campaign's own, and in Heroes 2 that of the place before its first part.
static func films_before(id):
	if str(id) == "": return []
	var campaign = ""
	var before = ""
	for entry in order():
		if entry.id == id:
			campaign = str(entry.campaign)
			break
		before = entry.id
	if game_of(id) == "h1": return [film_for(campaign)] if film_for(campaign) != "" else []
	var found = [film_for("h2")]
	if first_part(id, before) and film_for(place(id)) != "": found.append(film_for(place(id)))
	return found
static func first_part(id, before): return before == "" or game_of(before) != "h2" or place(before) != place(id)
static func opens_campaign(film): return film == "h2_intro" or film in ["h1_0", "h1_1", "h1_2"]
static func finale(result):
	if not result.get("won", false) or str(result.mission) != last_mission(str(result.game)): return ""
	return {"h1": "h1_3", "h2": "h2_end"}[str(result.game)]

# The campaign in layers, to choose from: [[name, [missions]], ...]: the countries of Heroes, the operations of Heroes 2.
static func theatres(game):
	if not Engine.has_meta("campaign_theatres"): Engine.set_meta("campaign_theatres", {"h1": _theatres("h1"), "h2": _theatres("h2")})
	return Engine.get_meta("campaign_theatres")[game]

static func title(id): # menus ask for it with every picture
	if not Engine.has_meta("campaign_titles"): Engine.set_meta("campaign_titles", {})
	var known = Engine.get_meta("campaign_titles")
	if not known.has(str(id)): known[str(id)] = str(mission(id).get("title", ""))
	return known[str(id)]

static func _theatres(game):
	var found = []
	for entry in order():
		if game_of(entry.id) != game: continue
		var name = str(entry.campaign).capitalize() if game == "h1" else _operation(title(entry.id))
		if found.empty() or found.back()[0] != name: found.append([name, []])
		found.back()[1].append(entry.id)
	return found

static func _operation(title):
	var cut = title.find_last(" ")
	return title.substr(0, cut) if "/" in title.substr(cut) else title

static func game_of(id): return "h2" if str(id).begins_with("h2_") else "h1"
static func place(id): return str(id).substr(5, 1) # of a Heroes 2 mission
static func letter(id):
	var all = _json(FOLDER + "letters.json")
	return all.get("h2_" + place(id) if game_of(id) == "h2" else str(id), [])

# Who the player is in a campaign: the soldier his own squad and his sleeves in the original show. The gun is the mission's.
const SOLDIERS = {"1_1": "MAjoeGriffen", "1_2": "MAinfantry", "1_3": "MAparatrooper", "h2_": "MAranger"}

# [uniform, weapon] as places in the game's lists
static func kit(game, id):
	var found = [0, 0]
	var soldier = SOLDIERS.get(str(id).substr(0, 3), "MAinfantry")
	for i in range(game.player.uniforms.size()): if str(game.player.uniforms[i].get("id", "")) == soldier: found[0] = i
	var gun = str(mission(id).get("start", {}).get("primary", "smg_thompson_gun_geo"))
	for i in range(game.weapons.size()): if str(game.weapons[i].id) == gun: found[1] = i
	return found
