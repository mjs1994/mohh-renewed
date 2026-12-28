extends Node
# The campaign films of a co-op room. They play in the room, before the mission loads and after the last mission, on every machine at
# once. A film ends when everybody still there has pressed skip or seen it to its end; whoever holds the session only counts.
const Data = preload("res://scripts/campaign_data.gd")
const Film = preload("res://scripts/film.gd")
const ANSWER = 8.0 # a machine that has not even begun by then (another version, no films) is not waited for
const LONGEST = 125.0 # the longest film has 102 seconds
const RESULTS = 45.0 # the finale waits this long for those still reading their results
var net
var film # what this machine shows
var film_name = ""
var number = 0 # of the film, so that a late answer never counts for the next one
var generation = -1
# Only kept where the session is held:
var voters = {} # peer -> "" (told), "open", "skip" or "done"
var list = []
var clock = 0.0
var next = null # [object, method, arguments] once the films are over
var shown = {} # the films that open a campaign come once in a room
var finale = ""
var finale_clock = 0.0
var back = {}

func holds(): return net.active and multiplayer.has_network_peer() and multiplayer.is_network_server()
func busy(): return not voters.empty()
func people():
	var found = Array(multiplayer.get_network_connected_peers())
	if not net.dedicated: found.append(1)
	return found

func clear():
	voters.clear()
	list.clear()
	next = null
	finale = ""
	back.clear()
	_close()

# --- where the session is held ---

# True when films come first: `then` is called after them.
func before_match(map_id, mode_id, then):
	if busy(): return true
	list = [finale] if finale != "" else []
	finale = ""
	if mode_id == "campaign":
		var id = Data.mission_for_map(map_id)
		for name in Data.films_before(id):
			if Data.opens_campaign(name):
				if shown.has(name): continue
				shown[name] = true
			list.append(name)
	if list.empty() or people().empty(): return false
	next = then
	_next()
	return true

func mission_over(result):
	finale = Data.finale(result)
	finale_clock = 0.0
	back.clear()

func _next():
	voters.clear()
	if list.empty() or people().empty():
		rpc("close_film", number)
		var then = next
		next = null
		if then != null: then[0].callv(then[1], then[2])
		return
	clock = 0.0
	number += 1
	for peer in people(): voters[int(peer)] = ""
	var name = list.pop_front()
	for peer in voters.keys():
		if peer != 1: rpc_id(peer, "show_film", name, number)
	if voters.has(1): show_film(name, number)
	_tell()

func _tell():
	var agreed = 0
	for peer in voters: agreed += int(voters[peer] in ["skip", "done"])
	rpc("receive_votes", number, agreed, voters.size())

func _answer(peer, which, what):
	if which != number or not voters.has(peer) or not what in ["open", "skip", "done"] or voters[peer] in ["skip", "done"]: return
	voters[peer] = what
	if what != "open": _tell()

remote func submit_film(which, what):
	if holds(): _answer(multiplayer.get_rpc_sender_id(), int(which), str(what))

remote func submit_back():
	if holds(): back[multiplayer.get_rpc_sender_id()] = true

func _process(delta):
	if film != null and (not net.active or net.transfer.busy() or generation != net.session_generation): clear()
	if not holds() or net.transfer.busy(): return
	if generation != net.session_generation:
		generation = net.session_generation
		shown.clear()
		clear()
	if finale != "" and not busy() and not net.dedicated and not net.match_running:
		finale_clock += delta
		var all = true
		for peer in people(): all = all and back.has(int(peer))
		if all or finale_clock > RESULTS: before_match("", "", null)
	if not busy(): return
	clock += delta
	var here = people()
	var agreed = true
	for peer in voters.keys():
		if not peer in here or (voters[peer] == "" and clock > ANSWER):
			voters.erase(peer)
			_tell()
		elif not voters[peer] in ["skip", "done"]: agreed = false
	if agreed or clock > LONGEST: _next()

# --- on every machine ---

func _say(what):
	if not net.active: return
	if multiplayer.is_network_server(): _answer(1, number, what)
	else: rpc_id(1, "submit_film", number, what)

func back_in_room():
	if multiplayer.is_network_server(): back[1] = true
	else: rpc_id(1, "submit_back")

puppet func show_film(name, which):
	_close()
	number = int(which)
	generation = net.session_generation
	film_name = str(name)
	var game = net.game
	if game.game_mode_manager.results.active: game.game_mode_manager.results.finish()
	if Film.exists(film_name):
		film = Film.new()
		film.game = game
		film.shared = true
		if film.open(film_name):
			game.lobby_menu.chat_entry.release_focus()
			film.connect("skipped", self, "_say", ["skip"])
			film.connect("done", self, "_say", ["done"])
			game.lobby_menu.get_parent().add_child(film)
		else:
			film.free()
			film = null
	_say("open")
	if film == null: _say("done")

remotesync func receive_votes(which, agreed, everybody):
	if multiplayer.get_rpc_sender_id() != 1 or int(which) != number or film == null: return
	film.votes = [int(agreed), int(everybody)]
	film.update()

remotesync func close_film(which):
	if multiplayer.get_rpc_sender_id() == 1 and int(which) == number: _close()

func _close():
	if film == null: return
	if is_instance_valid(film):
		film.close()
		if net.active and is_instance_valid(net.game): net.game.main_menu.film_seen(film_name)
	film = null
