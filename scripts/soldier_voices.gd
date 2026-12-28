extends Node
# What the soldiers shout to one another, in the originals' own recordings (tools/export_voices.py). The names of the lines are the
# originals': ESPT enemy spotted, RLOD reloading, MCIN cover me, MCRS go, FITH fire in the hole, GRNR look out: grenade, EKLD he's down,
# ALKE got him, GDST good shot, AKLD man down, RALY we've got them on the run, REGN get patched up, LDMG keep your head down.
# The machine that moves the soldiers decides who says what; the others are told which recording to play.
const SIDES = {"Allies": "US_OFC_", "Axis": "GE_OFC_"}
const WHEEL = {"Move Out": "Move_out", "Enemy Spotted": "Enemy_spotted", "Need Backup": "Need_backup", "Hold Position": "Hold_position", "Retreat": "Fall_back", "Affirmative": "Affirmative", "Yes!": "Affirmative", "Negative": "Negative", "No!": "Negative"}
const USED = ["ESPT", "MESP", "MCIN", "MCRS", "RLOD", "FITH", "GRNR", "EKLD", "ALKE", "GDST", "AKLD", "RALY", "REGN", "LDMG", "DETH", "HITS"]
const TAKES = 8 # of one line, enough; every one of them is loaded before the match
const REACH = 45.0
const TEAM_REST = 3500 # milliseconds between two lines of one side
const SOLDIER_REST = 8000
const LINE_REST = 9000 # before the same kind of line comes again
const RUN_KILLS = 3 # that many of the enemy down within
const RUN_TIME = 12000 # this time: they are on the run
var game
var players = []
var waiting = [] # [when, soldier, team, line]
var rested = {} # who or what -> when it may speak again
var spoken = {} # cue -> the recording heard last
var downed = {"Allies": [], "Axis": []} # when each side brought somebody down
var care = 0.0
var said = [] # for tests

func _ready():
	for _i in range(4):
		var voice = AudioStreamPlayer3D.new()
		voice.bus = "MOH SFX"
		voice.unit_size = 12.0
		voice.max_distance = REACH + 15.0
		voice.attenuation_filter_db = 0.0
		voice.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(voice)
		players.append(voice)

func decides():
	var net = game.network_session
	return not net.active or (multiplayer.has_network_peer() and multiplayer.is_network_server())

func _h2(): return game.game_mode_manager.current_mode_id == "campaign" and bool(game.game_mode_manager.current_mode.h2)

func recordings(cue):
	var cues = game.audio_manager.recovered_catalog.get("cues", {})
	var all = cues.get(cue, [])
	return all if all.size() <= TAKES else all.slice(0, TAKES - 1)

# Heroes 2 has recordings of its own for the same lines.
func cue_of(name):
	var own = "H2_" + name
	return own if _h2() and not recordings(own).empty() else name

func _process(delta):
	if waiting.empty() and care > 0.0 and care < 2.0:
		care += delta
		return
	if not decides():
		waiting.clear()
		return
	var now = OS.get_ticks_msec()
	for i in range(waiting.size() - 1, -1, -1):
		if waiting[i][0] > now: continue
		var item = waiting[i]
		waiting.remove(i)
		if _alive(item[1]): _say(item[1], item[2], item[3])
	care += delta
	if care >= 2.0:
		care = 0.001
		_look_after(now)

func _alive(soldier): return is_instance_valid(soldier) and soldier.is_inside_tree() and int(soldier.health) > 0

# A soldier says a line, by the given chance and after a moment to take in what happened.
func shout(soldier, line, chance = 1.0, after = 0.0):
	if not decides() or not _alive(soldier) or not SIDES.has(str(soldier.team)): return
	if chance < 1.0 and randf() > chance: return
	if after > 0.0: waiting.append([OS.get_ticks_msec() + int(after * 1000), soldier, str(soldier.team), line])
	else: _say(soldier, str(soldier.team), line)

func _say(soldier, team, line):
	var now = OS.get_ticks_msec()
	var one = "s%d" % soldier.get_instance_id()
	for key in [team, one, team + line]:
		if now < rested.get(key, 0) and (line != "RALY" or key == team + line): return # worth interrupting for
	var name = SIDES[team] + line if line.length() == 4 else line + ("_GRM" if team == "Axis" else "")
	if not _speak(soldier.global_transform.origin, name): return
	rested[team] = now + TEAM_REST
	rested[one] = now + SOLDIER_REST
	rested[team + line] = now + LINE_REST

# Pain and death wait for nobody.
func cry(soldier, line, chance = 1.0):
	if not decides() or not SIDES.has(str(soldier.team)) or randf() > chance: return
	var now = OS.get_ticks_msec()
	if now < rested.get("cry", 0): return
	if _speak(soldier.global_transform.origin, SIDES[str(soldier.team)] + line): rested["cry"] = now + 250

func _speak(position, name):
	var cue = cue_of(name)
	var count = recordings(cue).size()
	if count == 0 or not _heard_at(position): return false
	var pick = randi() % count
	if count > 1 and spoken.get(cue, -1) == pick: pick = (pick + 1) % count
	spoken[cue] = pick
	said.append(cue)
	if said.size() > 60: said.pop_front()
	play(cue, pick, position)
	if game.network_session.active and not multiplayer.get_network_connected_peers().empty(): game.network_session.rpc_unreliable("receive_shout", cue, pick, position)
	return true

func _people():
	var people = []
	if is_instance_valid(game.player): people.append(game.player)
	if game.network_session.active:
		for other in game.network_session.remote_players.values():
			if is_instance_valid(other): people.append(other)
	return people

func _heard_at(position):
	for person in _people():
		if person.global_transform.origin.distance_to(position) < REACH: return true
	return false

func play(cue, pick, position):
	if game.dedicated_server: return
	var list = recordings(str(cue))
	if int(pick) < 0 or int(pick) >= list.size(): return
	var stream = game.audio_manager.get_stream(str(list[int(pick)].path))
	if stream == null: return
	var voice = players[0]
	for one in players:
		if not one.playing: voice = one
	players.erase(voice)
	players.append(voice) # the oldest is first
	voice.stream = stream
	voice.global_transform.origin = position
	voice.play()

# The wheel's commands are spoken too.
func command(index, team, position):
	var words = preload("res://scripts/quick_communication.gd").command_list()
	if index < 0 or index >= words.size(): return
	var name = WHEEL.get(words[index], "")
	if words[index] == "Cover me!": name = "GE_OFC_MCIN" if team == "Axis" else "US_OFC_MCIN"
	elif words[index] == "Follow me!": name = "Need_backup"
	if name == "": return
	if team == "Axis" and not name.begins_with("GE_"): name += "_GRM"
	var count = recordings(name).size()
	if count > 0: play(name, 2 if name == "Need_backup" and words[index] != "Follow me!" else randi() % (2 if words[index] == "Follow me!" else count), position)

func _friends(team, position, reach, not_this = null):
	var best = null
	for bot in game.bot_manager.active_bots:
		if bot == not_this or not _alive(bot) or str(bot.team) != team: continue
		var far = bot.global_transform.origin.distance_to(position)
		if far < reach:
			reach = far
			best = bot
	return best

func team_of(somebody):
	if somebody == game.player: return str(game.network_session.get_local_team() if game.network_session.active else game.player.get_team())
	return str(somebody.team) if "team" in somebody else ""

# Somebody fell. `victim` may be a player or a soldier.
func fell(victim, by):
	if not decides() or not is_instance_valid(victim): return
	var place = victim.global_transform.origin
	var side = team_of(victim)
	if victim != game.player and victim in game.bot_manager.active_bots: cry(victim, "DETH")
	if not SIDES.has(side): return
	var comrade = _friends(side, place, 20.0, victim)
	if comrade != null: shout(comrade, "AKLD", 0.6, 0.9)
	if not is_instance_valid(by) or by == victim: return
	var other = team_of(by)
	if not SIDES.has(other) or other == side: return
	var now = OS.get_ticks_msec()
	var list = downed[other]
	list.append(now)
	while not list.empty() and now - list[0] > RUN_TIME: list.pop_front()
	var from = by.global_transform.origin
	if list.size() >= RUN_KILLS:
		var witness = _friends(other, from, 30.0)
		if witness != null and not recordings(cue_of(SIDES[other] + "RALY")).empty():
			list.clear()
			shout(witness, "RALY", 1.0, 1.0)
			return
	if by in game.bot_manager.active_bots: shout(by, "ALKE" if other == "Allies" and randf() < 0.7 else "EKLD", 0.6, 0.7)
	else:
		var near = _friends(other, from, 25.0)
		if near != null: shout(near, "GDST" if randf() < 0.7 else "EKLD", 0.6, 0.8)

# A grenade came down: the nearest soldier of either side warns.
func grenade_down(position):
	if not decides(): return
	for side in SIDES:
		var near = _friends(side, position, 9.0)
		if near != null: shout(near, "GRNR", 0.8, 0.25)

# To the players, whoever is nearest: something of the mission is done, or new.
func to_players(line, team = "Allies"):
	if not decides(): return
	for person in _people():
		var near = _friends(team, person.global_transform.origin, 30.0)
		if near != null:
			shout(near, line, 1.0, 1.5)
			return

func _look_after(now):
	for person in _people():
		if int(person.health) <= 0 or int(person.health) >= 40: continue
		var key = "r%d" % person.get_instance_id()
		if now < rested.get(key, 0): continue
		var near = _friends(team_of(person), person.global_transform.origin, 18.0)
		if near == null: continue
		rested[key] = now + 25000
		shout(near, "REGN")

# Before the match: a first shout must not wait for the card. The wheel's lines are loaded when they are first used.
func paths():
	var found = []
	for side in SIDES.values():
		for line in USED:
			for entry in recordings(cue_of(side + line)): found.append(str(entry.path))
	return found
