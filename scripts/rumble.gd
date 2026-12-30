extends Reference
# Controller vibration. Only the controller the player is holding: the seat's own in split screen, otherwise the one used last,
# and none while the keyboard or touch screen is in use.
static func device(game):
	if not is_instance_valid(game): return -1
	if game.seat >= 0: return game.seat_pad if game.seat_pad in Input.get_connected_joypads() else -1
	if not Engine.has_meta("menu_pad") or not Engine.get_meta("menu_pad"): return -1
	var last = Engine.get_meta("pad_device") if Engine.has_meta("pad_device") else 0
	return last if last in Input.get_connected_joypads() else -1

static func play(game, weak, strong, seconds):
	var pad = device(game)
	if pad >= 0: Input.start_joy_vibration(pad, clamp(weak, 0.0, 1.0), clamp(strong, 0.0, 1.0), seconds)
