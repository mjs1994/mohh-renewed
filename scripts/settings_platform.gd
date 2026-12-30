extends Reference

static func cycle_aimed_fov(game,index,direction):
	if index != 25: return false
	# Slider grows toward maximum zoom; lower angular FOV means more zoom.
	game.player.set_aimed_fov(game.player.current_ads_fov - direction * 3.0)
	game.player.save_settings()
	return true

static func touch_platform(platform):
	return platform in ["Android","iOS"] or OS.get_environment("MOHH_FORCE_TOUCH") == "1"

static func cycle_controller(game,index,direction):
	if index==39:
		game.touch_controls.set_auto_fire(not game.touch_controls.auto_fire)
		return true
	if index==40:
		game.player.vibration_enabled=not game.player.vibration_enabled
		game.player.save_settings()
		if game.player.vibration_enabled: game.player.rumble(0.6, 0.6, 0.2)
		return true
	if index==41:
		preload("res://scripts/controls_menu.gd").open(game)
		return true
	if index==42 or index==43:
		var split = preload("res://scripts/split_screen.gd")
		split.change_layout(game, 2 if index==42 else 3, direction)
		return true
	if index==26:
		game.player.aim_assist_enabled=not game.player.aim_assist_enabled
		game.player.save_settings()
		return true
	if index < 22 or index > 24: return false
	var p=game.player
	var keys=["controller_look_index","controller_aim_index","controller_scoped_index"]
	p.set(keys[index-22],posmod(int(p.get(keys[index-22]))+direction,8))
	p.save_settings()
	return true

static func reset_requested(event):
	return (event is InputEventKey and event.pressed and not event.echo and event.scancode == KEY_F5) or (event is InputEventJoypadButton and event.pressed and event.button_index == 2)

static func reset_defaults(game):
	var p = game.player
	p.invert_y = false
	p.controller_look_index=3
	p.controller_aim_index=3
	p.controller_scoped_index=3
	p.aim_assist_enabled=true
	p.vibration_enabled=true
	preload("res://scripts/bindings.gd").reset(game)
	if is_instance_valid(game.touch_controls): game.touch_controls.set_auto_fire(false)
	p.sensitivity_index = 2
	p.aim_sensitivity_index = 2
	p.aim_sensitivity_custom = -1.0
	p.scoped_sensitivity_index = 2
	p.aim_toggle = false
	p.fov_index = 2
	p.set_aimed_fov(p.default_aimed_fov())
	p.move_deadzone = 0.18
	p.look_deadzone = 0.18
	p.apply_fov()
	# Do not save the current pickup as a selected spawn weapon.
	var config = ConfigFile.new()
	config.load(game.saved("settings.cfg"))
	for pair in [["controller_look_index",3],["controller_aim_index",3],["controller_scoped_index",3],["invert_y",false],["sensitivity_index",2],["aim_sensitivity_index",2],["aim_sensitivity_custom",-1.0],["scoped_sensitivity_index",2],["aim_toggle",false],["move_deadzone",0.18],["look_deadzone",0.18]]:
		config.set_value("controls",pair[0],pair[1])
	config.set_value("display","fov_index",2)
	config.set_value("controls","aim_assist",true)
	config.set_value("controls","vibration",true)
	config.set_value("display","aimed_fov",p.current_ads_fov)
	config.set_value("display","debug_ads_fov",p.current_ads_fov)
	config.set_value("display","fullscreen",false)
	if config.has_section_key("environment","procedural_sky"): config.erase_section_key("environment","procedural_sky")
	if config.has_section("performance"): config.erase_section("performance")
	config.save(game.saved("settings.cfg"))
	game.hud.status_label.visible = false
	game.performance_options.load_settings()
	game.performance_options.apply_settings()

static func prompts(canvas,_font,icon_font,editing):
	preload("res://scripts/menu_prompts.gd").buttons(canvas,["RESET DEFAULTS","BACK"])
	var font=preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/communication/moh_8.fnt")
	for hint in [["CONFIRM" if editing else "SELECT","A",25],["RESET DEFAULTS","B",48],["BACK","C",71]]:
		preload("res://scripts/menu_prompts.gd").right(canvas,font,icon_font,hint[0],hint[1],hint[2],1.5)

# Tools for finding faults and measuring speed: profiler, physics rate, visibility, distant AI, benchmark and
# name tags. Consoles also lose the rain and view distance rows, which their frame rate governs. Developer runs keep all.
const DEVELOPER_ROWS = [13, 15, 16, 19, 34, 35]
const DEVELOPER_CONSOLE_ROWS = [9, 10, 11]

static func ids(platform = "", developer = null):
	if developer == null: developer = preload("res://scripts/developer_tools.gd").enabled()
	if platform == "": platform = OS.get_name()
	var console = platform in ["Vita","PSVita","Switch"]
	var result = []
	for i in range(21):
		# Retired canonical IDs remain reserved for saved/test compatibility.
		if i in [6,7,12,14]: continue
		if not console and i in [15,16,19]: continue
		if i == 16 and platform in ["Vita","PSVita"]: continue
		if i == 20: continue # Lite FX Detail retired: consoles always run muzzle flash, impacts and tracers
		result.append(i)
		if i==3:
			if not console: result += [22,23,24]
			result.append(26)
			if touch_platform(platform): result.append(39)
		if i == 5 and not console: result += [25,21]
	# 27 (Render Resolution) is retired on Vita: the resolution is fixed.
	if platform in ["Vita","PSVita"]: result += [34,35]
	# Fixed there (performance_options.gd VITA_PROFILE), so not offered.
	var options = load("res://scripts/performance_options.gd")
	if not options.locked_profile(platform).empty():
		for row in options.LOCKED_ROWS: result.erase(row)
	if not console: result.append(36)
	# A matter of taste, so it is offered everywhere, right after the frame rate counter.
	result.insert(result.find(8)+1,37)
	result.insert(result.find(37),38)
	# Buttons and vibration (none on the Vita, which has no motor); a touch screen only with a controller.
	if not touch_platform(platform) or not Input.get_connected_joypads().empty():
		var at = result.find(26) + 1
		if not platform in ["Vita","PSVita"]:
			result.insert(at, 40)
			at += 1
		result.insert(at, 41)
	if not platform in ["Vita","PSVita"]:
		result.insert(result.find(38) + 1, 42)
		result.insert(result.find(42) + 1, 43)
	if not developer:
		for row in DEVELOPER_ROWS + (DEVELOPER_CONSOLE_ROWS if console else []): result.erase(row)
	return result

static func wheel_direction(event):
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == BUTTON_WHEEL_UP: return -1
		if event.button_index == BUTTON_WHEEL_DOWN: return 1
	return 0

static func wheel_move(selected,direction):
	var rows = [-1]+ids()
	return rows[int(clamp(rows.find(selected)+direction,0,rows.size()-1))]

static func move(selected, direction):
	var rows = [-1]+ids()
	return rows[posmod(rows.find(selected)+direction,rows.size())]

static func start(selected,who = null):
	var rows = ids()
	var last = int(max(0,rows.size()-5))
	var index = rows.find(selected)
	if not preload("res://scripts/menu_prompts.gd").mouse_ui(who): return int(clamp(index-2,0,last))
	# Under a mouse the list must stay put, and only move when the chosen row is out of sight.
	var first = _first()
	if index >= 0: first = clamp(first,index-4,index)
	first = int(clamp(first,0,last))
	Engine.set_meta("settings_first",first)
	return first

static func _first(): return Engine.get_meta("settings_first") if Engine.has_meta("settings_first") else 0
static func opened(): Engine.set_meta("settings_first",0)

const SLIDERS = {1:["sensitivity_index","SENSITIVITY_VALUES"],2:["aim_sensitivity_index","AIM_SENSITIVITY_VALUES"],3:["scoped_sensitivity_index","SCOPED_SENSITIVITY_VALUES"],22:["controller_look_index","CONTROLLER_LOOK_VALUES"],23:["controller_aim_index","CONTROLLER_AIM_VALUES"],24:["controller_scoped_index","CONTROLLER_SCOPED_VALUES"]}
const SCROLL_BAR = Rect2(14,180,26,174)

# The row under the pointer: -1 is Done, -2 nothing.
static func row_at(point,selected,who = null):
	if Rect2(50,138,888,32).has_point(point): return -1
	if not Rect2(50,174,888,180).has_point(point): return -2
	var index = start(selected,who)+int((point.y-174)/36)
	return ids()[index] if index < ids().size() else -2

static func _slide(menu,x):
	var player = menu.game.player
	var entry = SLIDERS[menu.settings_selection]
	var count = player.get(entry[1]).size()
	var change = int(clamp(floor((x-708)*count/190),0,count-1))-int(player.get(entry[0]))
	if change != 0: menu._cycle_setting(change)

static func _scroll(menu,first):
	var rows = ids()
	first = int(clamp(first,0,max(0,rows.size()-5)))
	Engine.set_meta("settings_first",first)
	if menu.settings_selection >= 0: menu.settings_selection = rows[int(clamp(rows.find(menu.settings_selection),first,first+4))]

# Pointing chooses a row, the wheel and the bar at the left scroll, a click steps a value, and a slider follows the pointer.
# Returns whether the event was used. Done is left to the menu.
static func pointer(menu,event):
	if not event is InputEventMouse: return false
	var mouse_ui = preload("res://scripts/menu_prompts.gd").mouse_ui(menu)
	var point = event.position
	var over = row_at(point,menu.settings_selection,menu)
	if event is InputEventMouseMotion:
		var drag = Engine.get_meta("settings_drag") if Engine.has_meta("settings_drag") and event.button_mask & BUTTON_MASK_LEFT else ""
		if drag == "bar": _scroll(menu,round((point.y-SCROLL_BAR.position.y)/SCROLL_BAR.size.y*ids().size()-2.5))
		elif drag == "slider" and SLIDERS.has(menu.settings_selection): _slide(menu,point.x)
		elif mouse_ui and over > -2 and over != menu.settings_selection: menu.settings_selection = over
		menu.update()
		return true
	var wheel = wheel_direction(event)
	if wheel != 0:
		if mouse_ui and over >= 0:
			_scroll(menu,_first()+wheel)
			menu.settings_selection = row_at(point,menu.settings_selection,menu)
		else: menu.settings_selection = wheel_move(menu.settings_selection,wheel)
	elif event.pressed and event.button_index == BUTTON_LEFT:
		Engine.set_meta("settings_drag","")
		if mouse_ui and SCROLL_BAR.has_point(point):
			Engine.set_meta("settings_drag","bar")
			_scroll(menu,round((point.y-SCROLL_BAR.position.y)/SCROLL_BAR.size.y*ids().size()-2.5))
		elif over >= 0:
			menu.settings_selection = over
			var slider = SLIDERS.has(over)
			if slider and point.x >= 700 and point.x < 904:
				Engine.set_meta("settings_drag","slider")
				_slide(menu,point.x)
			elif point.x >= 670 and point.x < (700 if slider else 808): menu._cycle_setting(-1)
			elif not slider or point.x >= 904: menu._cycle_setting(1)
		else: return false
	else: return false
	menu.update()
	return true

static func draw(canvas,font,labels,values,selected,editing,sliders):
	var rows = ids()
	labels=labels.duplicate()
	values=values.duplicate()
	sliders=sliders.duplicate()
	if not OS.get_name() in ["Vita","PSVita","Switch"]:
		labels[1]="Mouse Look Sensitivity"
		labels[2]="Mouse Aimed Sensitivity"
		labels[3]="Mouse Scoped Sensitivity"
	labels += ["Controller Look Sensitivity","Controller Aimed Sensitivity","Controller Scoped Sensitivity","Aimed FOV","Controller Aim Assist"]
	var p=canvas.game.player
	values += ["%.2fx"%p.CONTROLLER_LOOK_VALUES[p.controller_look_index],"%.2fx"%p.CONTROLLER_AIM_VALUES[p.controller_aim_index],"%.2fx"%p.CONTROLLER_SCOPED_VALUES[p.controller_scoped_index]]
	values.append("%.0fo" % p.current_ads_fov)
	values.append("On" if p.aim_assist_enabled else "Off")
	labels += ["Render Resolution","Animation Rate","Ambient Smoke","Potato Preset"]
	var performance=canvas.game.performance_options
	values += [str(performance.render_percent)+"%",str(performance.animation_hz)+" Hz","On" if performance.ambient_smoke else "Off","On" if performance.potato_mode else "Off"]
	labels += ["Show First-Person Weapon","World Textures","Actor Culling"]
	values += ["On" if performance.show_viewmodel else "Off","On" if performance.world_textures else "Solids Off","On" if performance.actor_culling else "Off"]
	labels.append("Visibility Benchmark")
	values.append("Cancel" if performance.visibility_benchmark.running else "Run (78 sec)")
	labels.append("Player Name Tags")
	values.append("On" if performance.show_name_tags else "Off")
	labels.append("Frame Rate Cap")
	values.append(performance.frame_cap_label())
	labels.append("Screen Filter")
	values.append(performance.ScreenFilter.MODES[performance.screen_filter])
	labels.append("World Resolution")
	values.append("PSP (272 Lines)" if performance.psp_world else "Full")
	labels.append("Auto Shoot")
	values.append("On" if is_instance_valid(canvas.game.touch_controls) and canvas.game.touch_controls.auto_fire else "Off")
	for row in [22,23,24]:
		var key=["controller_look_index","controller_aim_index","controller_scoped_index"][row-22]
		sliders[row]=float(p.get(key)+1)/8.0
	labels += ["Vibration","Controls","Split Screen: 2 Players","Split Screen: 3 Players"]
	var split = preload("res://scripts/split_screen.gd")
	values += ["On" if p.vibration_enabled else "Off", "Change", split.layout_name(canvas, 2), split.layout_name(canvas, 3)]
	var filtered_labels = []
	var filtered_values = []
	var filtered_sliders = {}
	for i in range(rows.size()):
		filtered_labels.append(labels[rows[i]])
		filtered_values.append(values[rows[i]])
		if sliders.has(rows[i]): filtered_sliders[i] = sliders[rows[i]]
	preload("res://scripts/pause_options_style.gd").draw(canvas,font,filtered_labels,filtered_values,rows.find(selected),editing,filtered_sliders,selected,start(selected,canvas))
