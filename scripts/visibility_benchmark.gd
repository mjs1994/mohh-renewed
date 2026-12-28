extends Node
# Controlled fixed-camera OFF/Chunks/Occlusion trial, not a combat FPS promise.
const ORDER = [0,1,2,2,1,0]
const WARMUP = 3.0
const MEASURE = 10.0
var game
var running=false
var stage=0
var elapsed=0.0
var seconds=0.0
var frames=0
var rows=[]
var saved={}
var frozen=[]
var status="Run in offline gameplay"
func _ready():
	pause_mode=Node.PAUSE_MODE_PROCESS
	set_process(false)
func start():
	if running:
		finish(false)
		return false
	if not game.map_active or game.main_menu.visible or game.network_session.active:
		status="Offline gameplay only"
		game.hud.show_shot_feedback(status)
		return false
	var visibility=game.recovered_map.visibility_controller
	if not is_instance_valid(visibility) or not visibility.available:
		status="No visibility data for this map"
		return false
	saved={"map":game.recovered_map.map_id,"mode":visibility.mode,"automated":game.player.automated,"player_physics":game.player.is_physics_processing()}
	frozen=[]
	for bot in game.bot_manager.get_active_bots():
		frozen.append([bot,bot.is_physics_processing()])
		bot.set_physics_process(false)
	game.pause_menu.close_menu()
	game.options_menu.close_menu()
	game.player.automated=true
	game.player.set_physics_process(false)
	game.player.clear_typing_gameplay_input()
	stage=0
	rows=[]
	running=true
	begin_stage()
	set_process(true)
	return true
func begin_stage():
	elapsed=0.0
	seconds=0.0
	frames=0
	game.recovered_map.set_visibility_mode(ORDER[stage])
	status="%s %d/6"%[["Off","Chunks","Occlusion"][ORDER[stage]],stage+1]
	game.hud.show_shot_feedback("Visibility trial: "+status)
func _process(delta):
	if not running: return
	if game.network_session.active or not game.map_active or game.recovered_map.map_id!=saved.map or get_tree().paused:
		finish(false)
		return
	var prior=elapsed
	elapsed+=delta
	if prior>=WARMUP:
		seconds+=delta
		frames+=1
	if elapsed<WARMUP+MEASURE: return
	rows.append({"mode":ORDER[stage],"frames":frames,"seconds":seconds,"fps":frames/max(.0001,seconds)})
	stage+=1
	if stage==ORDER.size(): finish(true)
	else: begin_stage()
func finish(completed):
	if not running: return
	running=false
	set_process(false)
	game.player.automated=saved.automated
	game.player.set_physics_process(saved.player_physics)
	for pair in frozen:
		if is_instance_valid(pair[0]): pair[0].set_physics_process(pair[1])
	if game.recovered_map.map_id==saved.map: game.recovered_map.set_visibility_mode(saved.mode)
	status="Finished; profiling log saved" if completed else "Cancelled; settings restored"
	if completed:
		var file=File.new()
		Directory.new().make_dir_recursive("user://profiling")
		if file.open("user://profiling/visibility_benchmark.json",File.WRITE)==OK:
			file.store_string(JSON.print({"platform":OS.get_name(),"map":saved.map,"results":rows,"render_percent":game.performance_options.render_percent,"physics_hz":Engine.iterations_per_second,"view_distance":game.performance_options.view_distance,"limits":"Two reversed-order fixed-camera trials. AI and local movement frozen. Not a combat performance test; no automatic winner selection."},"  "))
			file.close()
	game.hud.show_shot_feedback(status)
