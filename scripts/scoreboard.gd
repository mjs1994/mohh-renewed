extends Control

const TexturePolicy = preload("res://scripts/texture_policy.gd")

var pen = preload("res://scripts/menu_pen.gd").new() # for the Heroes 2 look
var font
var game
var dm_font
var title_font
var icon_font
var rows = []
var bare = false # no button hints: the copy in split screen's fourth quarter
var local_peer_id = 0
var map_name = "Holland Bridge Rain"
var mode_name = "Deathmatch"
var team_based = false
var page = 0
var status_refresh = 0.0

func _process(delta):
	if visible:
		status_refresh -= delta
		if status_refresh <= 0.0:
			status_refresh = 0.1
			update()

func page_entries(entries):
	var result = []
	var start = posmod(page, max(1, int(ceil(entries.size() / 16.0)))) * 16
	for i in range(start, min(start + 16, entries.size())):
		result.append(entries[i])
	return result

func scroll_page(direction):
	var count = rows.size()
	if team_based:
		var allies=0
		var axis=0
		for row in rows:
			if str(row.get("team","DM"))=="Allies": allies+=1
			elif str(row.get("team","DM"))=="Axis": axis+=1
		count=max(allies,axis)
	page=int(clamp(page+direction,0,max(0,int(ceil(count/16.0))-1)))
	update()

func _input(event):
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if visible and wheel != 0:
		if is_instance_valid(game) and is_instance_valid(game.pause_menu) and game.pause_menu.visible: return
		scroll_page(wheel)
		get_tree().set_input_as_handled()
		return
	if visible and event.is_action_pressed("ui_down"):
		page += 1
		update()
	elif visible and event.is_action_pressed("ui_up"):
		page -= 1
		update()

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	font = load("res://assets/ui/original/mainhud.fnt")
	dm_font = load("res://assets/ui/original/moh_menu_16.fnt")
	TexturePolicy.nearest(dm_font)
	title_font = load("res://assets/ui/original/moh_18.fnt")
	icon_font = load("res://assets/ui/original/auxgraph.fnt")
	if font:
		TexturePolicy.nearest(font)
	if title_font:
		TexturePolicy.nearest(title_font)
	if icon_font:
		TexturePolicy.nearest(icon_font)
	visible = false

func set_scores(value, local_id):
	rows.clear()
	local_peer_id = int(local_id)
	if value is Dictionary:
		for key in value.keys():
			if int(key) == 0 or not value[key].get("connected", true):
				continue
			var item = value[key].duplicate(true)
			item["peer_id"] = int(key)
			rows.append(item)
	rows.sort_custom(self, "_sort_score")
	update()

func _sort_score(a, b):
	if int(a.get("score", a.get("kills", 0))) == int(b.get("score", b.get("kills", 0))):
		return int(a.get("deaths", 0)) < int(b.get("deaths", 0))
	return int(a.get("score", a.get("kills", 0))) > int(b.get("score", b.get("kills", 0)))

func _draw():
	if not visible:
		return
	var allied = []
	var axis = []
	var dm = []
	for row in rows:
		if not team_based:
			dm.append(row)
			continue
		match str(row.get("team", "DM")):
			"Allies": allied.append(row)
			"Axis": axis.append(row)
			_: dm.append(row)

	if is_instance_valid(game) and is_instance_valid(game.performance_options) and game.performance_options.match_style() == 1:
		pen.begin(self, "h2")
		preload("res://scripts/scoreboard_h2.gd").ground(pen, 0.6)
		preload("res://scripts/scoreboard_h2.gd").draw(self, pen, map_name + ": " + mode_name, rows, game.game_mode_manager.current_mode, local_peer_id, page)
		pen.finish()
		return

	var active_mode = mode_name

	# Title at top-left with subtle drop shadow matching original Heroes screenshots
	var full_title = map_name + ": " + active_mode
	var t_pos = Vector2(28, 48)
	draw_string(title_font if title_font else font, t_pos + Vector2(1, 1), full_title, Color(0.04, 0.04, 0.04, 0.95))
	draw_string(title_font if title_font else font, t_pos, full_title, Color(0.96, 0.94, 0.88, 1.0))

	if not bare:
		preload("res://scripts/menu_prompts.gd").right(self,font,icon_font,"SELECT","A",25)
		preload("res://scripts/menu_prompts.gd").right(self,font,icon_font,"BACK","C",48)

	if team_based: # never in the campaign: there is no scoreboard in a mission
		_draw_team_table(Rect2(54, 118, 420, 335), allied, "Allies", Color(0.08, 0.32, 0.10, 0.40), Color(0.35, 0.77, 0.37, 1.0))
		_draw_team_table(Rect2(486, 118, 420, 335), axis, "Axis", Color(0.32, 0.045, 0.035, 0.40), Color(0.95, 0.08, 0.055, 1.0))
	else:
		_draw_dm_table(Rect2(185, 118, 610, 335), dm)

func _draw_dm_table(_rect, entries):
	preload("res://scripts/scoreboard_style.gd").draw_dm(self, dm_font, entries, local_peer_id, page)

func _draw_team_table(rect, entries, label, _row_color, _accent):
	preload("res://scripts/scoreboard_style.gd").draw_team(self, dm_font, entries, label, local_peer_id, page, rect.position.x)

func _draw_brackets(rect, col, arm = 8.0, width = 2.0):
	draw_line(rect.position, rect.position + Vector2(arm, 0), col, width)
	draw_line(rect.position, rect.position + Vector2(0, arm), col, width)
	var tr = Vector2(rect.end.x, rect.position.y)
	draw_line(tr, tr - Vector2(arm, 0), col, width)
	draw_line(tr, tr + Vector2(0, arm), col, width)
	var bl = Vector2(rect.position.x, rect.end.y)
	draw_line(bl, bl + Vector2(arm, 0), col, width)
	draw_line(bl, bl - Vector2(0, arm), col, width)
	draw_line(rect.end, rect.end - Vector2(arm, 0), col, width)
	draw_line(rect.end, rect.end - Vector2(0, arm), col, width)

func _row_baseline(top, height):
	return top + height * 0.5 + 22.5
