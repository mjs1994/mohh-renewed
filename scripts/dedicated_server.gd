extends Node

var game
var config={}
var rotation_index=-1
var transition=false
var intermission_left=-1.0
var matches_completed=0
var last_logged=""
var error=""

func validate(value):
	if not value is Dictionary: return "Server config must be an object"
	if not value.get("rotation") is Array or value.rotation.empty() or value.rotation.size()>64: return "Rotation requires 1-64 entries"
	if not typeof(value.get("port",24567)) in [TYPE_INT,TYPE_REAL] or int(value.get("port",24567))<1024 or int(value.get("port",24567))>65535: return "Port must be 1024-65535"
	if not typeof(value.get("max_players",32)) in [TYPE_INT,TYPE_REAL] or int(value.get("max_players",32))<1 or int(value.get("max_players",32))>32: return "max_players must be 1-32"
	for entry in value.rotation:
		if not entry is Dictionary or not str(entry.get("map","")) in game.available_maps or not game.game_mode_manager.MODES.has(str(entry.get("mode",""))): return "Unknown map/mode in rotation"
		if str(entry.mode)!="campaign" and game.available_maps.find(str(entry.map))>=game.open_map_count: return "Map %s is only for the campaign" % entry.map
		if not entry.get("rules",{}) is Dictionary: return "Rotation rules must be an object"
		if not typeof(entry.get("bot_fill",0)) in [TYPE_INT,TYPE_REAL] or int(entry.get("bot_fill",0))<0 or int(entry.get("bot_fill",0))>32: return "bot_fill must be 0-32"
	if not typeof(value.get("intermission",10)) in [TYPE_INT,TYPE_REAL] or float(value.get("intermission",10))<1 or float(value.get("intermission",10))>60: return "intermission must be 1-60 seconds"
	return ""

func start():
	var path="res://config/server.json"
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--server-config="): path=arg.substr(16)
	var file=File.new()
	if file.open(path,File.READ)!=OK:
		fail("Cannot read server config: "+path)
		return
	var parsed=JSON.parse(file.get_as_text())
	file.close()
	if parsed.error!=OK:
		fail("Invalid server config JSON")
		return
	config=parsed.result
	error=validate(config)
	if error!="":
		fail(error)
		return
	Engine.target_fps=60
	disable_frontend()
	game.network_session.max_players=int(config.get("max_players",32))
	game.lobby_menu.room_match_name=str(config.get("name","Heroes Dedicated")).substr(0,28)
	if str(config.get("finder",""))!="": game.network_session.internet.use(str(config.finder))
	if not game.network_session.start_host(int(config.get("port",24567))):
		fail(game.network_session.status)
		return
	print("DEDICATED_LISTENING port=",game.network_session.host_port," capacity=",game.network_session.max_players)
	next_match()

func fail(message):
	error=message
	printerr("DEDICATED_CONFIG_ERROR: "+message)
	get_tree().quit(2)

func disable_frontend():
	game.main_menu.close_menu()
	for node in [game.lobby_menu,game.options_menu,game.pause_menu,game.dev_menu,game.aim_debug]:
		if not is_instance_valid(node): continue # the developer menus are not in a release
		node.visible=false
		node.set_process(false)
		node.set_process_input(false)
	game.hud.root.visible=false
	game.hud.set_process(false)
	game.weather.set_process(false)
	game.weather.visible=false
	game.audio_manager.set_process(false)
	if is_instance_valid(game.freecam):
		game.freecam.set_process(false)
		game.freecam.set_physics_process(false)
		game.freecam.set_process_input(false)
	game.player.set_physics_process(false)
	game.player.set_process(false)
	game.player.set_process_input(false)
	game.player.menu_open=true
	game.player.health=0
	game.player.is_dead=true
	game.player.visible=false
	game.player.collision_layer=0
	game.player.collision_mask=0
	game.player.translation=Vector3(0,-10000,0)
	game.player.camera.current=false

func effective_bot_fill(entry):
	return int(entry.get("bot_fill",0)) if str(entry.mode) != "campaign" else 0

func next_match():
	if transition: return
	transition=true
	intermission_left=-1
	rotation_index=posmod(rotation_index+1,config.rotation.size())
	var entry=config.rotation[rotation_index]
	if game.network_session.films.before_match(str(entry.map),str(entry.mode),[self,"_launch",[entry]]): return
	_launch(entry)

func _launch(entry):
	var room=game.lobby_menu
	room.room_match_name=str(config.get("name","Heroes Dedicated")).substr(0,28)
	room.room_map_id=str(entry.map)
	room.room_mode_id=str(entry.mode)
	room.host_fill_target=effective_bot_fill(entry)
	if int(entry.get("bot_fill",0))>0 and room.host_fill_target==0:
		print("DEDICATED_CONFIG_WARNING: bot_fill disabled for ",entry.mode,"; the campaign brings its own soldiers")
	room.host_rules=preload("res://scripts/match_rules.gd").sanitize(room.room_mode_id,entry.get("rules",{}))
	room.rules_mode_id=room.room_mode_id
	room.is_host=true
	var net=game.network_session
	var identity=preload("res://scripts/personal_stats.gd").new_id()
	# Synchronous local load prevents renderer-frame waits in a rendering-free process.
	net.rpc("receive_lobby_info",room.room_match_name,room.room_map_id,room.room_mode_id,room.host_fill_target,bool(config.get("hardcore",false)),bool(config.get("friendly_fire",false)),room.host_rules)
	net.rpc("rpc_launch_match",room.room_map_id,room.room_mode_id,room.host_fill_target,bool(config.get("hardcore",false)),bool(config.get("friendly_fire",false)),-1,room.host_rules,identity)
	disable_frontend()
	transition=false
	print("DEDICATED_MATCH_READY id=",net.match_id," map=",entry.map," mode=",entry.mode," index=",rotation_index," humans=",net.remote_players.size())

func complete_match(mode):
	var net=game.network_session
	if last_logged==net.match_id: return
	last_logged=net.match_id
	var rows=[]
	for id in net.scores:
		if int(id)==1 or int(id)==0: continue
		var row=net.scores[id].duplicate(true)
		row.peer_id=int(id)
		rows.append(row)
	var record={"schema":1,"match_id":net.match_id,"timestamp":OS.get_unix_time(),"unranked":true,"map":game.lobby_menu.room_map_id,"mode":mode.mode_id,"rules":net.rules_config,"winner":mode.winner,"reason":mode.end_reason,"players":rows}
	var path=str(config.get("match_log","user://server/matches.jsonl"))
	var dir=Directory.new()
	dir.make_dir_recursive(path.get_base_dir())
	var file=File.new()
	var code=file.open(path,File.READ_WRITE if file.file_exists(path) else File.WRITE)
	if code==OK:
		file.seek_end()
		file.store_line(JSON.print(record))
		file.close()
	else: printerr("DEDICATED_LOG_WRITE_FAILED: "+path)
	matches_completed+=1
	intermission_left=float(config.get("intermission",10))
	print("DEDICATED_MATCH_COMPLETE id=",net.match_id," winner=",mode.winner)

# With nobody there the game only has to notice the first one who comes: a sixth of the work.
var resting=false
func _rest():
	var empty=multiplayer.has_network_peer() and multiplayer.get_network_connected_peers().empty()
	if empty==resting: return
	resting=empty
	Engine.target_fps=10 if empty else 60
	Engine.iterations_per_second=10 if empty else 60
	print("DEDICATED_RESTING" if empty else "DEDICATED_AWAKE")

func _process(delta):
	_rest()
	if intermission_left<0 or transition: return
	intermission_left-=delta
	if intermission_left<=0:
		intermission_left=-1
		call_deferred("next_match")
