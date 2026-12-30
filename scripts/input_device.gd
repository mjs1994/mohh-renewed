extends Node
# Remembers whether a controller or the mouse and keyboard was used last (menu_prompts.gd mouse_ui()).
# Lives at the end of the scene root, where input arrives before any menu can swallow it.
var game
var pad_at = -1000

func _init(): pause_mode = PAUSE_MODE_PROCESS

func _input(event):
	var pad = event is InputEventJoypadButton and event.pressed or event is InputEventJoypadMotion and abs(event.axis_value) > 0.5
	if pad:
		pad_at = OS.get_ticks_msec()
		Engine.set_meta("pad_device", event.device) # which one vibrates (rumble.gd)
	elif event is InputEventMouseMotion:
		# Showing the cursor when a controller opens a menu can move it by itself.
		if event.relative.length() < 2 or OS.get_ticks_msec() - pad_at < 300: return
	elif not (event is InputEventKey or event is InputEventMouseButton) or not event.pressed: return
	if Engine.has_meta("menu_pad") and Engine.get_meta("menu_pad") == pad: return
	Engine.set_meta("menu_pad", pad)
	if not is_instance_valid(game): return
	for menu in [game.main_menu, game.pause_menu, game.lobby_menu, game.options_menu, game.main_menu.skirmish_setup if is_instance_valid(game.main_menu) else null, game.main_menu.campaign_setup if is_instance_valid(game.main_menu) else null]:
		if is_instance_valid(menu) and menu.visible: menu.update()
