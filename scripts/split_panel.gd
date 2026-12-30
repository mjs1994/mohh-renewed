extends Control
# The quarter nobody has, with three players in equal quarters: the game's own scoreboard made small (the mission's objectives
# in the campaign), with our name in the bottom right corner.
var split
var font
var logo
var word
var wait = 0.0
var sheet # the scoreboard draws itself at full size in here
var board
const FULL = Vector2(960, 544)

func _ready():
	mouse_filter = MOUSE_FILTER_IGNORE
	font = preload("res://scripts/menu_font.gd").load_font("res://assets/ui/original/options/moh_10.fnt")
	logo = load("res://assets/ui/original/frontend/menu_logo.png")
	word = load("res://assets/own/renewed.png")
	sheet = Viewport.new()
	sheet.size = FULL
	sheet.usage = Viewport.USAGE_2D
	sheet.transparent_bg = true
	sheet.render_target_v_flip = true
	sheet.render_target_update_mode = Viewport.UPDATE_ALWAYS
	add_child(sheet)

func _process(delta):
	wait -= delta
	if visible and wait <= 0.0:
		wait = 0.5
		_fill()
		update()

func _campaign(): return split.seats[0].game.game_mode_manager.current_mode_id == "campaign"

func _fill():
	if split == null or split.seats.empty(): return
	var game = split.seats[0].game
	if not game.map_active or game.game_mode_manager.current_mode == null or _campaign(): return
	if board == null:
		board = load("res://scripts/scoreboard.gd").new() # preload here would go round in a circle
		board.game = game
		board.bare = true
		sheet.add_child(board)
		board.set_process_input(false)
		board.rect_size = FULL
	board.map_name = game.get_map_label(game.available_maps[game.current_map_idx]).replace(" [MOH:H1]", "").replace(" [MOH:H2]", "")
	board.mode_name = game.game_mode_manager.current_mode.mode_name
	board.team_based = game.game_mode_manager.current_mode.team_based
	board.visible = true
	board.set_scores(game.network_session.scores, -1)

func _write(text, at, color, factor = 1.0, align = 1): # align: 0 from the left, 1 centred, 2 to the right
	var width = preload("res://scripts/comms_text.gd").bounds(font, text).size.x * factor
	preload("res://scripts/menu_prompts.gd").draw_at(self, font, text, at + Vector2(width * (0.5 - align * 0.5), 0), factor, color)

static func _by_score(a, b): return int(a.get("score", 0)) > int(b.get("score", 0))

func _draw():
	draw_rect(Rect2(Vector2.ZERO, rect_size), Color.black)
	var scale = min(rect_size.x / FULL.x, rect_size.y / FULL.y)
	var corner = (rect_size - FULL * scale) / 2
	if split != null and not split.seats.empty() and split.seats[0].game.map_active:
		var game = split.seats[0].game
		var mode = game.game_mode_manager.current_mode
		if mode != null and _campaign():
			var y = 24.0
			for i in range(mode.objective_state.size()):
				if mode.objective_state[i] == mode.HIDDEN or y > rect_size.y - 50: continue
				_write(str(mode.objective_text[i]), Vector2(rect_size.x / 2, y), Color(0.62, 0.62, 0.57) if mode.objective_state[i] == mode.DONE else Color(0.94, 0.94, 0.91))
				y += 17
		elif board != null:
			draw_texture_rect(sheet.get_texture(), Rect2(corner, FULL * scale), false)
	var at = rect_size - Vector2(8, 6)
	if word != null: draw_texture_rect(word, Rect2(at - Vector2(64, 9), Vector2(64, 9)), false)
	if logo != null: draw_texture_rect(logo, Rect2(at - Vector2(75, 38), Vector2(86, 28)), false)
