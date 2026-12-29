extends Control
var game
var active = false
var elapsed = 0.0
var seen_mode = 0
var campaign = false # kept here: the mode itself may be gone while the results still show
var result_mode
var camera
var old_camera
var rows = []
var font
var title_font
var icon_font
var winner_text = ""
var font_metrics = {}
const Pages = {"h1": preload("res://scripts/campaign_pages_h1.gd"), "h2": preload("res://scripts/campaign_pages_h2.gd")}
const CampaignData = preload("res://scripts/campaign_data.gd")
var pen
var page = 0
var page_since = 0.0
const CAMERA_HOLD = 0.8
const SCOREBOARD_TIME = 10.0

func dm_table_offset():
	# The recovered shared DM table spans x186..796; centre it on x480 here.
	return Vector2(-11,0)

func _ready():
	set_anchors_and_margins_preset(Control.PRESET_WIDE)
	font = load("res://assets/ui/original/moh_menu_16.fnt")
	title_font = load("res://assets/ui/original/moh_18.fnt")
	icon_font = load("res://assets/ui/original/auxgraph.fnt")
	for path in ["moh_menu_16", "moh_18", "auxgraph"]:
		font_metrics[path] = read_metrics("res://assets/ui/original/"+path+".fnt")
	marks = Layer.add(self, "marks")
	visible = false

func read_metrics(path):
	var result = {"base":0, "glyphs":{}}
	var file = File.new()
	if file.open(path, File.READ) != OK: return result
	var pattern = RegEx.new()
	pattern.compile("([A-Za-z]+)=(-?[0-9]+)")
	while not file.eof_reached():
		var line = file.get_line()
		var values = {}
		for item in pattern.search_all(line): values[item.get_string(1)] = int(item.get_string(2))
		if line.begins_with("common "): result.base = values.get("base", 0)
		if line.begins_with("char "): result.glyphs[int(values.id)] = values
	file.close()
	return result

func ink_bounds(text, metrics):
	var bounds = Rect2()
	var cursor = 0.0
	var found = false
	for index in range(text.length()):
		var glyph = metrics.glyphs.get(text.ord_at(index), {})
		if glyph.empty(): continue
		if glyph.width > 0 and glyph.height > 0:
			var rect = Rect2(cursor+glyph.xoffset, glyph.yoffset-metrics.base, glyph.width, glyph.height)
			bounds = bounds.merge(rect) if found else rect
			found = true
		cursor += glyph.xadvance
	return bounds

func draw_centered_ink(face, metrics_id, text, center):
	var bounds = ink_bounds(text, font_metrics[metrics_id])
	draw_string(face, center-bounds.position-bounds.size*0.5, text, Color.white)

func draw_result_prompt(text, glyph, center_y):
	preload("res://scripts/menu_prompts.gd").right(self,font,icon_font,text,glyph,center_y)

func start(mode):
	if seen_mode == mode.get_instance_id(): return
	seen_mode = mode.get_instance_id()
	result_mode = mode
	campaign = mode.mode_id == "campaign"
	var peer=multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	var net=game.network_session
	if game.personal_stats!=null and not net.active:
		var identity=mode.local_record_id
		game.personal_stats.record(identity,mode,net.scores.get(peer,{}))
	if game.skirmish_active and not net.active and mode.mode_id == "dm":
		preload("res://scripts/skirmish_records.gd").submit(game.recovered_map.map_id, int(net.scores.get(peer,{}).get("kills",0)))
	active = true
	elapsed = 0.0
	page = 0
	page_since = 0.0
	pen = null
	visible = true
	rows.clear()
	for id in game.network_session.scores.keys():
		if int(id) == 0 or not game.network_session.scores[id].get("connected", true): continue
		var entry = game.network_session.scores[id].duplicate(true)
		entry["peer_id"] = int(id)
		rows.append(entry)
	rows.sort_custom(game.hud.scoreboard, "_sort_score")
	winner_text = "Draw" if mode.winner == "Draw" else str(mode.winner) + " Wins the Battle"
	if mode.mode_id == "campaign": winner_text = "Mission Complete"
	game.pause_menu.close_menu()
	if is_instance_valid(game.freecam): game.freecam.reset_for_menu()
	game.player.menu_open = true
	game.player.weapon_pivot.visible = false
	game.hud.root.visible = false
	for bot in game.bot_manager.active_bots:
		if is_instance_valid(bot): bot.set_physics_process(false)
	old_camera = get_viewport().get_camera()
	camera = Camera.new()
	game.add_child(camera)
	var anchor = game.recovered_map.spawn + Vector3(0, 2.4, 0)
	var bounds = game.recovered_map.metadata.get("bounds", [[-20,0,-20],[20,0,20]])
	var focus = Vector3((bounds[0][0]+bounds[1][0])*0.5, anchor.y, (bounds[0][2]+bounds[1][2])*0.5)
	var authored = game.recovered_map.metadata.get("end_camera", {})
	if authored.has("position"):
		anchor = Vector3(authored.position[0], authored.position[1], authored.position[2])
	if authored.has("target"):
		focus = Vector3(authored.target[0], authored.target[1], authored.target[2])
	camera.global_transform.origin = anchor
	if anchor.distance_to(focus) < 0.1: focus = anchor + Vector3.FORWARD
	camera.look_at(focus, Vector3.UP)
	camera.current = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	update()

func reset():
	seen_mode=0
	pen = null
	active = false
	visible = false
	if is_instance_valid(camera): camera.queue_free()
	if is_instance_valid(old_camera): old_camera.current = true

# A won mission is shown on the original's pages, one after the other: the result, new awards, the end of a campaign, and the squad.
func campaign_pages():
	if not campaign or not is_instance_valid(result_mode) or result_mode.result.empty(): return []
	var result = result_mode.result
	var key = [seen_mode, result.size(), result.get("new_awards", []).size(), game.network_session.active and rows.size() > 1]
	if key != page_key:
		page_key = key
		page_list = _list_pages(result)
	return page_list

func _list_pages(result):
	var pages = [["results", null]]
	if result.game == "h2": pages.append(["statistics", null])
	for name in result.get("new_awards", []):
		for award in CampaignData.award_list():
			if award.name == name and str(award.rule.get("game", "h1")) == result.game: pages.append(["award", award])
	if result.game == "h1":
		for entry in CampaignData.campaigns(): if entry.missions.back() == result.mission: pages.append(["end", null])
	if game.network_session.active and rows.size() > 1: pages.append(["squad", null])
	return pages

func next_page():
	page += 1
	page_since = elapsed
	if page >= campaign_pages().size(): finish()
	else: update()

const Layer = preload("res://scripts/page_layer.gd")
const SETTLED = 2.2 # seconds until everything has fallen on a page
var marks # the sheet for what falls on the page
var page_list = []
var page_key = []
var settled = false

func _since(): return elapsed - page_since - (CAMERA_HOLD if page == 0 else 0.0)

# The campaign's pages fill the picture: the world behind them need not be drawn.
func covers_world():
	if not active or not campaign or elapsed < CAMERA_HOLD: return false
	var pages = campaign_pages()
	return not pages.empty()

func draw_part(sheet, _part):
	if not covers_world() or pen == null: return
	var now = campaign_pages()[int(min(page, campaign_pages().size() - 1))][0]
	var pages = Pages[str(result_mode.result.game)]
	pen.begin(sheet, str(result_mode.result.game))
	if now == "results": pages.results_marks(pen, result_mode, _since())
	elif now == "end": Pages.h1.campaign_end_marks(pen, _since())
	pen.finish()
	pen.canvas = self

func _draw_campaign(pages):
	if pen == null: pen = preload("res://scripts/menu_pen.gd").new()
	var now = pages[int(min(page, pages.size() - 1))]
	var which = str(result_mode.result.game)
	var since = _since()
	var me = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	pen.begin(self, which)
	if which == "h1":
		pen.cover(Color.black)
		match now[0]:
			"results": Pages.h1.results(pen, result_mode)
			"award":
				Pages.h1.results(pen, result_mode)
				Pages.h1.results_marks(pen, result_mode, 100.0)
				Pages.h1.new_award(pen, now[1], since)
			"end": Pages.h1.campaign_end(pen, result_mode.result.mission)
			"squad": Pages.h1.squad(pen, game.main_menu.settings_background, rows, me)
		pen.prompts([["CONTINUE", "accept"]])
	else:
		pen.cover(Color(0.05, 0.06, 0.03))
		Pages.h2.results(pen, result_mode)
		if page != 0: Pages.h2.results_marks(pen, result_mode, 100.0)
		if now[0] == "statistics": Pages.h2.statistics(pen, result_mode, since)
		elif now[0] == "award": Pages.h2.new_award(pen, now[1], since)
		elif now[0] == "squad": Pages.h2.squad(pen, rows, me)
		pen.hot = []
		if page == 0: pen.prompts([["CONTINUE", "accept"]], 240, pen.DARK, 66)
		else: pen.prompts([["CONTINUE", "accept"]])
	pen.finish()

func finish(quit_match = false):
	if not active: return
	var result = result_mode.result if campaign and is_instance_valid(result_mode) else {}
	var finale = "" if quit_match else CampaignData.finale(result)
	var seen = seen_mode
	reset()
	if quit_match or not game.network_session.active:
		var campaign = game.game_mode_manager.current_mode_id == "campaign"
		game.return_to_main_menu()
		if not quit_match:
			game.main_menu.close_menu()
			if campaign:
				game.main_menu.open_campaign_setup()
				if finale != "": game.main_menu.campaign_setup.play(finale)
			else: game.main_menu.open_skirmish_setup()
	elif not game.network_session.resume_after_results():
		seen_mode = seen # the host goes on saying the match is over: these results are not shown again
		game.network_session.match_running = false
		game.bot_manager.clear_bots()
		game.hud.reset_match_ui()
		game.hud.root.visible = false
		game.lobby_menu.current_view = game.lobby_menu.ViewMode.ROOM
		game.lobby_menu.visible = true
		game.lobby_menu.selection = 3 if game.lobby_menu.is_host else 0
		game.player.menu_open = true
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		game.lobby_menu.update()
		if campaign: game.network_session.films.back_in_room()

func _process(delta):
	if not active: return
	# Results remain a live roster during the ten-second display, so leaving
	# or rejoining here follows the same rules as the in-game scoreboard.
	rows.clear()
	for id in game.network_session.scores:
		var score = game.network_session.scores[id]
		if int(id) == 0 or not score.get("connected", true) or (campaign and score.get("is_bot", false)): continue
		var entry = score.duplicate(true)
		entry.peer_id = int(id)
		rows.append(entry)
	rows.sort_custom(game.hud.scoreboard, "_sort_score")
	elapsed += delta
	game.player.menu_open = true
	game.hud.root.visible = false
	if is_instance_valid(camera): camera.current = true
	var shown = campaign_pages().size()
	if shown > 0 and not game.network_session.active: _refresh_pages() # alone the pages wait, as in the originals
	elif shown > 0 and elapsed - page_since >= (CAMERA_HOLD if page == 0 else 0.0) + (SCOREBOARD_TIME if page == 0 else 5.0): next_page()
	elif shown == 0 and elapsed >= CAMERA_HOLD + SCOREBOARD_TIME:
		finish()
	elif shown > 0: _refresh_pages()
	else: update()

# The page itself is drawn when it opens, and while a mouse may be over its buttons; the marks until they lie still.
func _refresh_pages():
	var now = [page, elapsed < CAMERA_HOLD, page_key.hash(), rows.hash()]
	if now != drawn or not covers_world() or preload("res://scripts/menu_prompts.gd").mouse_ui(self):
		update()
		settled = false
	drawn = now
	if not settled: marks.update()
	settled = _since() > SETTLED

var drawn = []

func _input(event):
	if not active: return
	if event.is_action_pressed("ui_cancel") or (event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_3):
		finish(true)
	elif elapsed >= CAMERA_HOLD and (event.is_action_pressed("ui_accept") or (event is InputEventJoypadButton and event.pressed and event.button_index == (JOY_BUTTON_1 if OS.get_name() == "Switch" else JOY_BUTTON_0))):
		if campaign_pages().empty(): finish()
		else: next_page()
	elif elapsed >= CAMERA_HOLD and event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT:
		var button = preload("res://scripts/menu_prompts.gd").button_at(["CONTINUE", "QUIT"], get_local_mouse_position(), self)
		if not campaign_pages().empty(): next_page()
		elif button != "": finish(button == "QUIT")
		elif Rect2(780, 8, 170, 32).has_point(get_local_mouse_position()): finish()
		elif Rect2(780, 40, 170, 32).has_point(get_local_mouse_position()): finish(true)
	get_tree().set_input_as_handled()

func _draw():
	if not active: return
	if elapsed < CAMERA_HOLD:
		draw_string(title_font, Vector2(449, 25), "00:00", Color.white)
		return
	var pages = campaign_pages()
	if not pages.empty():
		_draw_campaign(pages)
		return
	if campaign: # the result is still on its way from the host: never the score table of the other modes
		draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color.black)
		return
	if not campaign and is_instance_valid(game.performance_options) and game.performance_options.match_style() == 1:
		var Scores = preload("res://scripts/scoreboard_h2.gd")
		if pen == null: pen = preload("res://scripts/menu_pen.gd").new()
		pen.begin(self, "h2")
		Scores.ground(pen)
		Scores.draw(self, pen, game.get_map_label(game.available_maps[game.current_map_idx]) + ": " + result_mode.mode_name, rows, result_mode, multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1, 0, true)
		Scores.winner(pen, winner_text, 228)
		pen.finish()
		preload("res://scripts/menu_prompts.gd").buttons(self,["CONTINUE","QUIT"])
		draw_result_prompt("CONTINUE", "A", 27)
		draw_result_prompt("QUIT", "C", 50)
		return
	draw_rect(preload("res://scripts/display_layout.gd").background_rect(self), Color(0,0,0,0.45))
	var label = game.get_map_label(game.available_maps[game.current_map_idx]) + ": " + result_mode.mode_name
	draw_string(title_font, Vector2(28,48), label, Color.white)
	preload("res://scripts/menu_prompts.gd").buttons(self,["CONTINUE","QUIT"])
	draw_result_prompt("CONTINUE", "A", 27)
	draw_result_prompt("QUIT", "C", 50)
	var local_id = multiplayer.get_network_unique_id() if multiplayer.has_network_peer() else 1
	var style = preload("res://scripts/scoreboard_style.gd")
	if result_mode.team_based:
		var allies = []
		var axis = []
		for row in rows:
			if row.get("team", "Allies") == "Allies": allies.append(row)
			else: axis.append(row)
		style.draw_team(self,font,allies,"Allies",local_id,0,54)
		if campaign:
			draw_rect(Rect2(486,118,420,310),Color(0,0,0,0.45))
			preload("res://scripts/campaign_hud.gd").list(self,result_mode,Vector2(500,146),1.45,1.0,load("res://assets/ui/original/mainhud.fnt"))
		else: style.draw_team(self,font,axis,"Axis",local_id,0,486)
	else:
		draw_set_transform(dm_table_offset(),0,Vector2.ONE)
		style.draw_dm(self,font,rows,local_id,0)
		draw_set_transform(Vector2.ZERO,0,Vector2.ONE)
	draw_rect(Rect2(0,436,960,48), Color(0.5,0.5,0.48,0.35))
	draw_centered_ink(title_font, "moh_18", winner_text, Vector2(480,460))

	if campaign:
		var lines = result_mode.result_lines()
		if not lines.empty(): winner_text = "Mission Complete - " + lines[0]
		for i in range(1, lines.size()): draw_string(font,Vector2(28,484+i*20),lines[i],Color(0.95,0.93,0.85))
	elif game.personal_stats!=null:
		var totals=game.personal_stats.data.totals
		draw_string(font,Vector2(28,514),"PERSONAL RECORD (UNRANKED)   MATCHES %d   WINS %d   KILLS %d   DEATHS %d" % [totals.matches,totals.wins,totals.kills,totals.deaths],Color(0.85,0.85,0.80))
