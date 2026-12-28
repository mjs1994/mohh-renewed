extends Reference
# Health comes back in Heroes 2 multiplayer, as in its campaign: after a while without being hit, while standing still.
# Heroes 2's maps have no health packs. The host (or the game on its own) does it for everybody; hardcore has none, and
# a PSP server's match keeps that server's health.
const AFTER = 5.8
const RATE = 10.0 # of 100 a second
const STEP = 0.25

var timer = 0.0
var hurt = {} # who -> [health then, seconds without harm, place, part of a point]

func process(game, delta):
	timer += delta
	if timer < STEP: return
	var passed = timer
	timer = 0.0
	var net = game.network_session
	if not game.map_active or not str(game.recovered_map.map_id).begins_with("h2_") or bool(game.get("hardcore")) or bool(net.get("in_match")):
		hurt.clear()
		return
	if not game.dedicated_server and is_instance_valid(game.player) and not game.player.deployment_pending and not game.player.is_dead:
		var peer = net.multiplayer.get_network_unique_id() if net.active else 1
		if _heal(game.player, peer, game.player.global_transform.origin, passed): _tell(net, peer, game.player)
	for peer in net.remote_players:
		if net.pending_deployments.has(int(peer)) or not net.scores.get(int(peer), {}).get("connected", true): continue
		var body = net.remote_players[peer]
		if is_instance_valid(body) and _heal(body, int(peer), net.states.get(peer, {}).get("position", body.global_transform.origin), passed): _tell(net, int(peer), body)
	for bot in game.bot_manager.active_bots: # their health reaches other players with the bots' positions
		if is_instance_valid(bot) and not bot.is_dead: _heal(bot, "bot" + str(bot.bot_id), bot.global_transform.origin, passed)

# True when a point or more came back.
func _heal(body, who, place, passed):
	var now = int(body.health)
	if not hurt.has(who) or now < hurt[who][0]: hurt[who] = [now, 0.0, place, 0.0]
	var entry = hurt[who]
	var still = entry[2].distance_to(place) < 0.05
	entry[0] = now
	entry[1] += passed
	entry[2] = place
	if now <= 0 or now >= body.max_health or not still or entry[1] < AFTER: return false
	entry[3] += RATE * passed
	var whole = int(entry[3])
	if whole < 1: return false
	entry[3] -= whole
	body.health = int(min(body.max_health, now + whole))
	entry[0] = body.health
	return true

func _tell(net, peer, body):
	if not net.active: return
	net.server_health[peer] = int(body.health)
	net.rpc("receive_player_health_sync", peer, int(body.health), false)
