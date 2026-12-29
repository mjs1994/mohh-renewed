extends Node

onready var _runtime_profiler = get_node_or_null("/root/RuntimeProfiler")

# Central audio manager for Medal of Honor Heroes
# Manages authentic 2D/3D SFX playback, pooling, sound catalogs, and surface reactions.

const WEAPON_SOUND_MAP = {
	"smg_thompson_gun_geo": "res://assets/audio/weapons/smg_thompson_fire.wav",
	"smg_mp40_gun_geo": "res://assets/audio/h1_samples/sample_0096.wav",
	"rifle_m1_gun_geo": "res://assets/audio/weapons/rifle_m1_fire.wav",
	"rifle_karabiner_gun_geo": "res://assets/audio/weapons/rifle_karabiner_fire.wav",
	"rifle_gewehrScoped_gun_geo": "res://assets/audio/weapons/rifle_gewehrScoped_fire.wav",
	"rifle_enfieldScoped_gun_geo": "res://assets/audio/weapons/rifle_enfieldScoped_fire.wav",
	"rifle_shotgun_gun_geo": "res://assets/audio/weapons/rifle_shotgun_fire.wav",
	"mg_bar_gun_geo": "res://assets/audio/weapons/mg_bar_fire.wav",
	"mg_stg_gun_geo": "res://assets/audio/weapons/mg_stg_fire.wav",
	"mmg_mg42_gun_geo": "res://assets/audio/weapons/mmg_mg42_fire.wav",
	"PISTOL_45auto_gun_geo": "res://assets/audio/weapons/PISTOL_45auto_fire.wav",
	"pistol_p08_gun_geo": "res://assets/audio/weapons/pistol_p08_fire.wav",
	"misc_M1bazooka_gun_geo": "res://assets/audio/weapons/misc_M1bazooka_fire.wav",
	"misc_panzerschrek_gun_geo": "res://assets/audio/weapons/misc_panzerschrek_fire.wav",
	"grenade_frag_gun_geo": "res://assets/audio/weapons/grenade_frag_prime.wav",
	"grenade_stick_geo": "res://assets/audio/weapons/grenade_stick_prime.wav"
}

const UI_SOUND_MAP = {
	"click": "res://assets/audio/ui/ui_click.wav",
	"navigate": "res://assets/audio/ui/ui_navigate.wav",
	"select": "res://assets/audio/ui/ui_select.wav",
	"confirm": "res://assets/audio/ui/ui_confirm.wav",
	"back": "res://assets/audio/ui/ui_back.wav",
	"start": "res://assets/audio/ui/ui_start.wav",
	"countdown": "res://assets/audio/ui/ui_countdown.wav",
	"fanfare": "res://assets/audio/ui/ui_fanfare.wav"
}

const IMPACT_SOUND_MAP = {
	"concrete": "res://assets/audio/combat/bullet_concrete.wav",
	"dirt": "res://assets/audio/combat/bullet_dirt.wav",
	"wood": "res://assets/audio/combat/bullet_wood.wav",
	"metal": "res://assets/audio/combat/bullet_metal.wav",
	"flesh": "res://assets/audio/combat/bullet_flesh.wav",
	"water": "res://assets/audio/combat/bullet_water.wav",
	"ricochet": "res://assets/audio/combat/bullet_ricochet.wav"
}

const FOOTSTEP_SOUND_MAP = {
	"concrete": "res://assets/audio/movement/step_concrete_01.wav",
	"dirt": "res://assets/audio/movement/step_dirt_01.wav",
	"wood": "res://assets/audio/movement/step_wood_01.wav",
	"sand": "res://assets/audio/movement/step_sand_01.wav"
}

var sound_cache = {}
var pool_2d = []
var pool_3d = []
var report_players = []
var spatial_report_players = []
var headshot_duck_timer = 0.0
var headshot_player
var report_composites = {}
var alias_catalog = {}
var missing_audio_paths = {}
var ambient_player
var music_player
var ui_players = []
var ui_player_index = 0
var recovered_catalog = {}
var frontend_active = false
var ui_muted = false
var incoming_round_cooldown = 0.0
var incoming_round_players = []
var grenade_bounce_players = []
const PRIMARY_REPORTS = {
	"WpnFire_PC_M1_Garand": 62, "WpnFire_PC_Kar98": 38,
	"WpnFire_PC_Gewehr_Sniper": 84, "WpnFire_PC_Enfield_Sniper": 62,
	"WpnFire_PC_Shotgun": 133, "WpnFire_PC_Luger": 127,
	# Local launchers use report_composites (attack119 + decay121). Retain
	# the attack as fallback, never play the decay alone as a gun report.
	"WpnFire_PC_Bazooka": 119,
	"WpnFire_NPC_Kar98": 152, "WpnFire_NPC_M1_Garand": 62,
	"WpnFire_NPC_Enfield_Sniper": 62, "WpnFire_NPC_Gewehr_Sniper": 84,
	"WpnFire_NPC_Shotgun": 133, "WpnFire_NPC_Luger": 127,
	"WpnFire_NPC_MP40": 230, "WpnFire_NPC_BAR": 217,
	"WpnFire_NPC_StG44": 279, "WpnFire_NPC_Bazooka": 119
}
var ambient_layer_players = []
var automatic_fire_states = {}
var reported_weapon_routes = {}
const POOL_SIZE_2D = 8
const POOL_SIZE_3D = 16
const SFX_BUS_NAME = "MOH SFX"
const REPORT_BUS_NAME = "MOH Reports"
const AMBIENCE_BUS_NAME = "MOH Ambience"

const WEAPON_CUE_SUFFIX = {
	"smg_thompson_gun_geo": "Thompson",
	"smg_mp40_gun_geo": "MP40",
	"rifle_m1_gun_geo": "M1_Garand",
	"rifle_karabiner_gun_geo": "Kar98",
	"rifle_gewehrScoped_gun_geo": "Gewehr_Sniper",
	"rifle_enfieldScoped_gun_geo": "Enfield_Sniper",
	"rifle_shotgun_gun_geo": "Shotgun",
	"mg_bar_gun_geo": "BAR",
	"mg_stg_gun_geo": "StG44",
	"mmg_mg42_gun_geo": "MG42",
	"PISTOL_45auto_gun_geo": "Colt_45",
	"pistol_p08_gun_geo": "Luger",
	"misc_M1bazooka_gun_geo": "Bazooka",
	"misc_panzerschrek_gun_geo": "Bazooka"
}

const DRYFIRE_CUES = {
	"smg_thompson_gun_geo": "WpnDryFire_PC_Thompson",
	"smg_mp40_gun_geo": "WpnDryFire_PC_MP40",
	"rifle_m1_gun_geo": "WpnDryFire_PC_M1_Garand",
	"rifle_karabiner_gun_geo": "WpnDryFire_PC_Kar98",
	"rifle_gewehrScoped_gun_geo": "WpnDryFire_PC_Gewehr_Sniper",
	"rifle_enfieldScoped_gun_geo": "WpnDryFire_PC_Enfield",
	"rifle_shotgun_gun_geo": "WpnDryFire_PC_Shotgun",
	"mg_bar_gun_geo": "WpnDryFire_PC_BAR",
	"mg_stg_gun_geo": "WpnDryFire_PC_StG44",
	"PISTOL_45auto_gun_geo": "WpnDryFire_PC_Colt_45",
	"pistol_p08_gun_geo": "WpnDryFire_PC_Luger",
	"misc_M1bazooka_gun_geo": "WpnDryFire_PC_Bazooka",
	"misc_panzerschrek_gun_geo": "WpnDryFire_PC_Bazooka"
}

const RELOAD_CUE_PREFIX = {
	"smg_thompson_gun_geo": "WpnReload_PC_Thompson_",
	"smg_mp40_gun_geo": "WpnReload_PC_MP40_",
	"rifle_m1_gun_geo": "WpnReload_PC_M1_Garand_",
	"rifle_karabiner_gun_geo": "WpnReload_PC_K98_",
	"rifle_gewehrScoped_gun_geo": "WpnReload_PC_Gewehr_",
	"rifle_enfieldScoped_gun_geo": "WpnReload_PC_Enfield_",
	"rifle_shotgun_gun_geo": "WpnReload_PC_Shotgun_",
	"mg_bar_gun_geo": "WpnReload_PC_BAR_",
	"mg_stg_gun_geo": "WpnReload_PC_Stg44_",
	"PISTOL_45auto_gun_geo": "WpnReload_PC_Colt_45_",
	"pistol_p08_gun_geo": "WpnReload_PC_Luger_",
	"misc_M1bazooka_gun_geo": "WpnReload_PC_M1Bazooka_",
	"misc_panzerschrek_gun_geo": "WpnReload_PC_M1Bazooka_"
}

const RELOAD_START_CUES = {
	"smg_thompson_gun_geo": "WpnReload_PC_Thompson_0",
	"smg_mp40_gun_geo": "WpnReload_PC_MP40_0",
	"rifle_m1_gun_geo": "WpnReload_PC_M1_Garand_0",
	"rifle_karabiner_gun_geo": "WpnReload_PC_K98_Bolt_Open",
	"rifle_gewehrScoped_gun_geo": "WpnReload_PC_Gewehr_Clip_Out",
	"rifle_enfieldScoped_gun_geo": "WpnReload_PC_Enfield_0",
	"rifle_shotgun_gun_geo": "WpnReload_PC_Shotgun_1",
	"mg_bar_gun_geo": "WpnReload_PC_BAR_1",
	"mg_stg_gun_geo": "WpnReload_PC_Stg44_clipout",
	"PISTOL_45auto_gun_geo": "WpnReload_PC_Colt_45_01",
	"pistol_p08_gun_geo": "WpnReload_PC_Luger_01",
	"misc_M1bazooka_gun_geo": "WpnReload_PC_M1Bazooka_01",
	"misc_panzerschrek_gun_geo": "WpnReload_PC_M1Bazooka_01"
}

const RELOAD_FINISH_CUES = {
	"smg_thompson_gun_geo": "WpnReload_PC_Thompson_4",
	"smg_mp40_gun_geo": "WpnReload_PC_MP40_4",
	"rifle_m1_gun_geo": "WpnReload_PC_M1_Garand_4",
	"rifle_karabiner_gun_geo": "WpnReload_PC_K98_Bolt_Closed",
	"rifle_gewehrScoped_gun_geo": "WpnReload_PC_Gewehr_Bolt_Forward",
	"rifle_enfieldScoped_gun_geo": "WpnReload_PC_Enfield_4",
	"rifle_shotgun_gun_geo": "WpnReload_PC_Shotgun_6",
	"mg_bar_gun_geo": "WpnReload_PC_BAR_4",
	"mg_stg_gun_geo": "WpnReload_PC_Stg44_Bolt",
	"PISTOL_45auto_gun_geo": "WpnReload_PC_Colt_45_04",
	"pistol_p08_gun_geo": "WpnReload_PC_Luger_04"
}

func _ready():
	name = "AudioManager"
	_init_sfx_bus()
	_init_pools()
	ambient_player = AudioStreamPlayer.new()
	ambient_player.name = "MapAmbience"
	ambient_player.bus = AMBIENCE_BUS_NAME
	add_child(ambient_player)
	music_player = AudioStreamPlayer.new()
	music_player.name = "MenuMusic"
	add_child(music_player)
	var catalog_file = File.new()
	if catalog_file.open("res://assets/audio/recovered/catalog.json", File.READ) == OK:
		var parsed = JSON.parse(catalog_file.get_as_text())
		catalog_file.close()
		if parsed.error == OK and parsed.result is Dictionary:
			recovered_catalog = parsed.result
	set_process(true)
	var reports_file = File.new()
	if reports_file.open("res://assets/audio/recovered/report_composites.json", File.READ) == OK:
		var reports = JSON.parse(reports_file.get_as_text())
		reports_file.close()
		if reports.error == OK and reports.result is Dictionary: report_composites = reports.result

# Each game has its own menu music; the one of the chosen style plays.
var music_name = "menu_music"
# In split screen: this would only repeat what the first player's game plays already.
func _echo(): return get_parent() != null and get_parent().get("seat") != null and get_parent().seat > 0

func _play_menu_music():
	if _echo(): return
	var stream = get_stream(str(recovered_catalog.get(music_name, {}).get("path", "")))
	if not stream: return
	music_player.stream = stream
	music_player.volume_db = -2.0
	music_player.play()

func set_frontend_active(active, style = 0):
	active = bool(active)
	var wanted = "menu_music_h2" if style == 1 else "menu_music"
	if wanted != music_name:
		music_name = wanted
		if active and frontend_active: _play_menu_music()
	if active == frontend_active:
		if not active and ui_sounding: stop_frontend_audio()
		return
	frontend_active = active
	AudioServer.set_bus_mute(AudioServer.get_bus_index(AMBIENCE_BUS_NAME), active)
	if active:
		for voice in report_players: voice.stop()
		for voice in spatial_report_players: voice.stop()
		headshot_player.stop()
		headshot_duck_timer = 0.0
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index(REPORT_BUS_NAME), 0.0)
		_play_menu_music()
		for state in automatic_fire_states.values():
			if is_instance_valid(state.player):
				state.player.stop()
				state.player.queue_free()
		automatic_fire_states.clear()
	else:
		stop_frontend_audio()

var ui_sounding = true # a menu sound was started since the last stop
func stop_frontend_audio():
	ui_sounding = false
	if is_instance_valid(music_player): music_player.stop()
	for voice in ui_players:
		if is_instance_valid(voice): voice.stop()

func _init_sfx_bus():
	var bus_index = AudioServer.get_bus_index(SFX_BUS_NAME)
	if bus_index == -1:
		bus_index = AudioServer.bus_count
		AudioServer.add_bus(bus_index)
		AudioServer.set_bus_name(bus_index, SFX_BUS_NAME)
	AudioServer.set_bus_send(bus_index, "Master")
	if AudioServer.get_bus_effect_count(bus_index) == 0:
		# The original VAG effects are mono 22.05 kHz. A small low shelf restores
		# body on modern speakers; light compression preserves peaks after the boost.
		var warmth = AudioEffectLowShelfFilter.new()
		warmth.cutoff_hz = 250.0
		warmth.gain = 1.30
		warmth.resonance = 0.35
		AudioServer.add_bus_effect(bus_index, warmth)
		var compressor = AudioEffectCompressor.new()
		compressor.threshold = -3.0
		compressor.ratio = 2.0
		compressor.attack_us = 900.0
		compressor.release_ms = 140.0
		AudioServer.add_bus_effect(bus_index, compressor)
	var reports_index = AudioServer.get_bus_index(REPORT_BUS_NAME)
	if reports_index == -1:
		reports_index = AudioServer.bus_count
		AudioServer.add_bus(reports_index)
		AudioServer.set_bus_name(reports_index, REPORT_BUS_NAME)
	AudioServer.set_bus_send(reports_index, SFX_BUS_NAME)
	var ambience_index = AudioServer.get_bus_index(AMBIENCE_BUS_NAME)
	if ambience_index == -1:
		ambience_index = AudioServer.bus_count
		AudioServer.add_bus(ambience_index)
		AudioServer.set_bus_name(ambience_index, AMBIENCE_BUS_NAME)
	AudioServer.set_bus_send(ambience_index, "Master")

func _load_alias_catalog():
	var file = File.new()
	if file.open("res://assets/audio/h1_aliases.json", File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		file.close()
		if parsed.error == OK and parsed.result is Dictionary:
			alias_catalog = parsed.result

	# Overlay custom mappings from Sound Mapper if available
	var map_file = File.new()
	if map_file.open("res://assets/audio/sound_mappings.json", File.READ) == OK:
		var custom_parsed = JSON.parse(map_file.get_as_text())
		map_file.close()
		if custom_parsed.error == OK and custom_parsed.result is Dictionary:
			if not alias_catalog.has("aliases"):
				alias_catalog["aliases"] = {}
			for sample_num in custom_parsed.result.keys():
				var info = custom_parsed.result[sample_num]
				if info is Dictionary:
					var weapon_tag = str(info.get("weapon", ""))
					var action_tag = str(info.get("action", ""))
					var s_int = int(sample_num)
					if not weapon_tag.empty() and not action_tag.empty():
						var custom_alias = "%s_%s" % [weapon_tag, action_tag]
						if not alias_catalog["aliases"].has(custom_alias):
							alias_catalog["aliases"][custom_alias] = []
						if not s_int in alias_catalog["aliases"][custom_alias]:
							alias_catalog["aliases"][custom_alias].append(s_int)
					var note_tag = str(info.get("notes", "")).strip_edges()
					if note_tag.begins_with("Wpn") or note_tag.begins_with("explo") or note_tag.begins_with("ProjType"):
						if not alias_catalog["aliases"].has(note_tag):
							alias_catalog["aliases"][note_tag] = []
						if not s_int in alias_catalog["aliases"][note_tag]:
							alias_catalog["aliases"][note_tag].append(s_int)
			alias_catalog["aliases"]["Foley_Crouch"] = [0, 1]

func _init_pools():
	for _i in range(6):
		var bounce = AudioStreamPlayer3D.new()
		bounce.bus = SFX_BUS_NAME
		bounce.unit_size = 8.0
		bounce.max_distance = 40.0
		bounce.attenuation_filter_db = 0.0
		add_child(bounce)
		grenade_bounce_players.append(bounce)
	for _i in range(4):
		var incoming = AudioStreamPlayer3D.new()
		incoming.bus = SFX_BUS_NAME
		incoming.max_distance = 8.0
		incoming.unit_size = 1.0
		incoming.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		# Keep the source whiz spectrum intact; default distance low-pass
		# made this already band-limited recording sound hollow/tinny.
		incoming.attenuation_filter_db = 0.0
		add_child(incoming)
		incoming_round_players.append(incoming)
	headshot_player = AudioStreamPlayer.new()
	headshot_player.bus = SFX_BUS_NAME
	add_child(headshot_player)
	for _i in range(24):
		var report = AudioStreamPlayer3D.new()
		report.bus = REPORT_BUS_NAME
		report.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		report.unit_size = 24.0
		report.max_distance = 180.0
		add_child(report)
		spatial_report_players.append(report)
	for _i in range(16):
		var report = AudioStreamPlayer.new()
		report.bus = REPORT_BUS_NAME
		add_child(report)
		report_players.append(report)
	for _i in range(POOL_SIZE_2D):
		var p = AudioStreamPlayer.new()
		p.bus = SFX_BUS_NAME
		add_child(p)
		pool_2d.append(p)
	for _i in range(4):
		var ui = AudioStreamPlayer.new()
		ui.bus = SFX_BUS_NAME
		add_child(ui)
		ui_players.append(ui)
	
	for _i in range(POOL_SIZE_3D):
		var p3 = AudioStreamPlayer3D.new()
		p3.bus = SFX_BUS_NAME
		p3.unit_size = 10.0
		p3.max_distance = 65.0
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		add_child(p3)
		pool_3d.append(p3)

var slow_load_lines = 0
func get_stream(path):
	if sound_cache.has(path):
		return sound_cache[path]
	if ResourceLoader.exists(path):
		var started = OS.get_ticks_usec()
		var stream = load(path)
		sound_cache[path] = stream
		# A sound loaded for the first time mid-match stalls that frame (50-300 ms on the Vita): log it so missing prewarms show up.
		var elapsed_ms = (OS.get_ticks_usec() - started) / 1000.0
		if elapsed_ms >= 15.0 and slow_load_lines < 40 and has_node("/root/DebugLogger") and not _prewarming:
			slow_load_lines += 1
			get_node("/root/DebugLogger").log_event("AUDIO_LOAD", "%s took %.0f ms (first use during play)" % [path, elapsed_ms])
		return stream
	return null

# Combat sounds are normally loaded the first time they play, which stalls a physics step mid-fight. This loads the cues a weapon
# can produce (fire for player/NPC, reload, dry fire, swap) plus the shared impact/movement/grenade cues during loading instead.
const PREWARM_PREFIXES = ["WpnFire_PC_", "WpnFire_NPC_", "WpnReload_PC_", "WpnDryFire_PC_"]
# Swap cues are named after the handling sound (cloth, rattle), not the gun, so every gun shares them.
const PREWARM_SHARED = ["WpnSwap_PC_", "ProjType_", "PC_ProjType", "Mvmt_", "Wpn_Grenade", "WhizBy", "explo_grenade"]
var _prewarming = false
var _prewarmed_weapons = {}
func _prewarm_wants(name, suffixes, own_cues = []):
	# Reload and dry-fire cues spell some guns differently from the fire cues (Stg44/StG44, K98/Kar98).
	for own in own_cues:
		if name.begins_with(own): return true
	for shared in PREWARM_SHARED:
		if name.begins_with(shared): return true
	for prefix in PREWARM_PREFIXES:
		if name.begins_with(prefix):
			var rest = name.substr(prefix.length())
			for suffix in suffixes:
				if rest == suffix or rest.begins_with(suffix + "_"): return true
	return false

func prewarm_combat_audio(weapon_ids):
	var suffixes = []
	var own_cues = []
	for id in weapon_ids:
		var key = str(id)
		var suffix = str(WEAPON_CUE_SUFFIX.get(key, ""))
		if suffix.empty() or _prewarmed_weapons.has(key): continue
		_prewarmed_weapons[key] = true
		if not suffix in suffixes: suffixes.append(suffix)
		for cues in [RELOAD_CUE_PREFIX, RELOAD_START_CUES, RELOAD_FINISH_CUES, DRYFIRE_CUES]:
			if str(cues.get(key, "")) != "": own_cues.append(str(cues[key]))
	var first = not _prewarmed_weapons.has("*shared")
	_prewarmed_weapons["*shared"] = true
	if suffixes.empty() and not first: return 0
	if alias_catalog.empty(): _load_alias_catalog()
	var paths = {}
	for name in recovered_catalog.get("cues", {}).keys():
		if _prewarm_wants(str(name), suffixes, own_cues) and (first or not _is_shared_name(str(name))):
			for entry in recovered_catalog.cues[name]:
				if entry is Dictionary and entry.has("path"): paths[str(entry.path)] = true
	for name in report_composites.keys():
		if _prewarm_wants(str(name), suffixes, own_cues) and (first or not _is_shared_name(str(name))):
			var report = report_composites[name]
			if report is Dictionary:
				for key in ["path", "launch_path", "body_path"]:
					if report.has(key): paths[str(report[key])] = true
	for alias in alias_catalog.get("aliases", {}).keys():
		# The numbered samples only play for a cue without a recording of its own (_play_alias): 200 of them were read for nothing.
		if not recovered_catalog.get("cues", {}).get(str(alias), []).empty() or report_composites.has(str(alias).trim_suffix("_IRON")): continue
		if _prewarm_wants(str(alias), suffixes, own_cues) and (first or not _is_shared_name(str(alias))):
			for index in alias_catalog.aliases[alias]:
				if typeof(index) == TYPE_INT or typeof(index) == TYPE_REAL:
					paths["res://assets/audio/h1_samples/sample_%04d.wav" % int(index)] = true
	if first:
		for id in ["grenade_frag_gun_geo", "grenade_stick_geo"]: paths[str(WEAPON_SOUND_MAP[id])] = true
		if is_instance_valid(get_parent()) and is_instance_valid(get_parent().get("voices")):
			for path in get_parent().voices.paths(): paths[path] = true
		paths["res://assets/audio/recovered/objective.wav"] = true
		for dir_name in ["combat", "movement"]:
			var dir = Directory.new()
			if dir.open("res://assets/audio/" + dir_name) == OK:
				dir.list_dir_begin(true, true)
				var file_name = dir.get_next()
				while file_name != "":
					if file_name.ends_with(".wav"): paths["res://assets/audio/%s/%s" % [dir_name, file_name]] = true
					file_name = dir.get_next()
	_prewarming = true
	var loaded = 0
	for path in paths.keys():
		if not sound_cache.has(path):
			get_stream(path)
			loaded += 1
	_prewarming = false
	if has_node("/root/DebugLogger"): get_node("/root/DebugLogger").log_event("AUDIO_PREWARM", "weapons=%s loaded %d of %d sounds" % [str(weapon_ids), loaded, paths.size()])
	return loaded

func _is_shared_name(name):
	for shared in PREWARM_SHARED:
		if name.begins_with(shared): return true
	return false

func _alias_samples(alias):
	if alias_catalog.empty():
		_load_alias_catalog()
	return alias_catalog.get("aliases", {}).get(str(alias), [])

func _has_alias(alias):
	return recovered_catalog.get("cues", {}).has(str(alias)) or not _alias_samples(alias).empty()

var alias_candidates = {}
func _play_alias(alias, global_position = Vector3.ZERO, is_local = true, volume_db = -2.0, pitch = 1.0, max_dist = 45.0):
	var composite_key = str(alias).trim_suffix("_IRON")
	if report_composites.has(composite_key):
		var report=report_composites[composite_key]
		if report.has("launch_path"):
			# Keep the launch audible instead of normalizing it down together
			# with the overlapping body/tail. Neither stream duplicates layers.
			if is_local:
				play_report_2d(str(report.launch_path),volume_db+2.0,pitch)
				play_report_2d(str(report.body_path),volume_db,pitch)
			else:
				play_report_3d(str(report.launch_path),global_position,volume_db+2.0,pitch)
				play_report_3d(str(report.body_path),global_position,volume_db,pitch)
		else:
			var path=str(report.path)
			if is_local: play_report_2d(path,volume_db,pitch)
			else: play_report_3d(path,global_position,volume_db,pitch)
		return true
	var recovered = recovered_catalog.get("cues", {}).get(str(alias), [])
	if not recovered.empty():
		var report_key = str(alias).trim_suffix("_IRON")
		if PRIMARY_REPORTS.has(report_key):
			var reports = []
			for entry in recovered:
				if int(entry.patch) == int(PRIMARY_REPORTS[report_key]): reports.append(entry)
			if not reports.empty(): recovered = reports
		# Multiple fire descriptors include quiet mechanical layers. They are
		# not interchangeable report variants; select the full report here.
		var candidates = alias_candidates.get(alias)
		if candidates == null:
			candidates = []
			var highest_gain = -1
			for entry in recovered:
				var gain = int(entry.get("fields", {}).get("0x6", 100))
				if gain > highest_gain:
					candidates.clear()
					highest_gain = gain
				if gain == highest_gain:
					candidates.append(entry)
			alias_candidates[alias] = candidates
		var recovered_path = str(candidates[randi() % candidates.size()].path)
		if is_local:
			if str(alias).begins_with("WpnFire_PC_"): play_report_2d(recovered_path, volume_db, pitch)
			else: play_sfx_2d(recovered_path, volume_db, pitch)
		else:
			if str(alias).begins_with("WpnFire_"): play_report_3d(recovered_path, global_position, volume_db, pitch)
			else: play_sfx_3d(recovered_path, global_position, volume_db, pitch, max_dist)
		return true
	var samples = _alias_samples(alias)
	if samples.empty():
		return false
	var sample_index = int(samples[randi() % samples.size()])
	var path = "res://assets/audio/h1_samples/sample_%04d.wav" % sample_index
	var stream = get_stream(path)
	if not stream:
		if not missing_audio_paths.has(path):
			missing_audio_paths[path] = true
			printerr("AUDIO_SAMPLE_MISSING " + path)
		return false
	if is_local:
		play_sfx_2d(path, volume_db, pitch)
	else:
		play_sfx_3d(path, global_position, volume_db, pitch, max_dist)
	return true

func _play_alias_prefix(prefix, global_position = Vector3.ZERO, is_local = true, volume_db = -2.0, pitch = 1.0, max_dist = 45.0):
	var names = []
	for alias in alias_catalog.get("aliases", {}).keys():
		if str(alias).begins_with(str(prefix)):
			names.append(str(alias))
	if names.empty():
		return false
	names.sort()
	return _play_alias(names[randi() % names.size()], global_position, is_local, volume_db, pitch, max_dist)

func set_map_ambience(settings, active = true):
	if not is_instance_valid(ambient_player):
		return
	ambient_player.stop()
	for layer_player in ambient_layer_players:
		if is_instance_valid(layer_player):
			layer_player.stop()
			layer_player.queue_free()
	ambient_layer_players.clear()
	# Beds are up to 1.3 MB each: keep only the current map's in memory.
	ambient_player.stream = null
	for path in sound_cache.keys():
		if str(path).begins_with("res://assets/audio/map_ambience/"): sound_cache.erase(path)
	if not active or not settings is Dictionary or _echo():
		return
	if settings.has("path"):
		var stream = get_stream(str(settings.path))
		if stream:
			if stream is AudioStreamSample and bool(settings.get("loop", true)):
				stream = _looped_ambient_stream(stream, settings)
			ambient_player.stream = stream
			ambient_player.volume_db = float(settings.get("volume_db", -20.0))
			ambient_player.play()
	for layer in settings.get("layers", []):
		if not layer is Dictionary:
			continue
		var layer_stream = get_stream(str(layer.get("path", "")))
		if not layer_stream:
			continue
		var positions = layer.get("positions", [])
		for position in positions:
			if not position is Array or position.size() < 3:
				continue
			var player = AudioStreamPlayer3D.new()
			player.bus = AMBIENCE_BUS_NAME
			player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
			player.max_distance = float(layer.get("max_distance", 24.0))
			player.unit_size = 4.0
			player.unit_db = float(layer.get("volume_db", -16.0))
			player.stream = _looped_ambient_stream(layer_stream, layer) if layer_stream is AudioStreamSample and bool(layer.get("loop", true)) else layer_stream
			add_child(player)
			player.global_transform.origin = Vector3(float(position[0]), float(position[1]), float(position[2]))
			ambient_layer_players.append(player)
			player.play()

func _looped_ambient_stream(stream, settings):
	# Only ambience uses these files, so set the loop on the shared stream: a duplicate would double several MB on the Vita.
	stream.loop_mode = AudioStreamSample.LOOP_FORWARD
	stream.loop_begin = int(settings.get("loop_begin", 0))
	var loop_end = int(settings.get("loop_end", 0))
	stream.loop_end = loop_end if loop_end > 0 else int(round(stream.get_length() * stream.mix_rate))
	return stream

# Looping copies of the firing sounds, and players that finished a burst: each burst used to make a new one of both.
var loop_streams = {}
var idle_loop_players = {true: [], false: []}
# The engine forgets a stop that arrives in the same audio step as the start: a gun that was cut off at its first shot (killed,
# weapon swapped, magazine empty) went on firing for the rest of the match and in the main menu. Whoever should be silent is
# told again until it is.
func _keep_silent():
	for idle in idle_loop_players.values():
		for player in idle:
			if player.playing: player.stop()
	if not frontend_active and is_instance_valid(music_player) and music_player.playing: music_player.stop()

func _retire_loop_player(player, is_local):
	player.stop()
	var idle = idle_loop_players[is_local]
	idle.append(player)
	if idle.size() > 4: idle.pop_front().queue_free()

func _start_automatic_fire(key, loop_alias, end_alias, global_position, is_local, volume_db):
	var samples = _alias_samples(loop_alias)
	var recovered = recovered_catalog.get("cues", {}).get(str(loop_alias), [])
	if samples.empty() and recovered.empty():
		return false
	# Loop aliases can contain both a short cyclic gunfire bed and a much longer
	# one-shot/burst variant. Repeating the long variant from its start sounds
	# like a broken record, so use the shortest valid source variant as the loop.
	var sample_index = int(samples[0]) if not samples.empty() else 0
	var sample_catalog = alias_catalog.get("samples", {})
	var shortest_duration = INF
	for candidate in samples:
		var details = sample_catalog.get(str(candidate), {})
		var rate = float(details.get("sample_rate", 0.0))
		if rate <= 0.0:
			continue
		var duration = float(details.get("sample_count", 0)) / rate
		if duration > 0.0 and duration < shortest_duration:
			shortest_duration = duration
			sample_index = int(candidate)
	var stream = get_stream("res://assets/audio/h1_samples/sample_%04d.wav" % sample_index) if recovered.empty() else null
	var source_fields = {}
	if not recovered.empty():
		var entry = recovered[randi() % recovered.size()]
		stream = get_stream(str(entry.path))
		source_fields = entry.get("fields", {})
	if not stream is AudioStreamSample:
		return false
	var source = stream
	stream = loop_streams.get(source)
	if stream == null:
		stream = source.duplicate()
		stream.loop_mode = AudioStreamSample.LOOP_FORWARD
		stream.loop_begin = int(source_fields.get("0x86", 0))
		# -1 is a WAV importer sentinel, not a runtime sample endpoint.
		stream.loop_end = int(source_fields.get("0x87", int(round(stream.get_length() * stream.mix_rate)) - 1)) + 1
		loop_streams[source] = stream
	var idle = idle_loop_players[is_local]
	var player = null
	for i in range(idle.size()):
		if idle[i].stream == stream and not idle[i].playing:
			player = idle[i]
			idle.remove(i)
			break
	if player != null:
		if is_local: player.volume_db = volume_db - 5.0
		else:
			player.unit_db = volume_db - 2.0
			player.global_transform.origin = global_position
		player.play()
		automatic_fire_states[key] = {"player": player, "end_alias": end_alias, "remaining": 0.24, "position": global_position, "is_local": is_local}
		return true
	if is_local:
		player = AudioStreamPlayer.new()
		player.bus = REPORT_BUS_NAME
		player.volume_db = volume_db - 5.0
		add_child(player)
	else:
		player = AudioStreamPlayer3D.new()
		player.bus = REPORT_BUS_NAME
		player.unit_size = 24.0
		player.max_distance = 180.0
		player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		player.unit_db = volume_db - 2.0
		add_child(player)
		player.global_transform.origin = global_position
	player.stream = stream
	player.play()
	automatic_fire_states[key] = {"player": player, "end_alias": end_alias, "remaining": 0.24, "position": global_position, "is_local": is_local}
	return true

func stop_weapon_fire(source_key = "local", play_tail = true):
	if not automatic_fire_states.has(str(source_key)):
		return
	var state = automatic_fire_states[str(source_key)]
	if is_instance_valid(state.player):
		_retire_loop_player(state.player, state.is_local)
	if play_tail and not str(state.end_alias).empty():
		_play_alias(state.end_alias, state.position, state.is_local, -3.0)
	automatic_fire_states.erase(str(source_key))

var mp40_report
func _mp40_shot_stream():
	# UBER's full-gain MP40 attack resolves to BNKl patch 244 (stereo).
	# Play the authored report once per shot, without cutting/repeating a
	# different bank sample's decay. Keep the old review WAV intact for A/B.
	var source = get_stream("res://assets/audio/recovered/1_101_0244.wav")
	if not source is AudioStreamSample:
		return null
	# One copy for the whole session: a new one per shot also meant a new sound for the voice.
	if mp40_report == null:
		mp40_report = source.duplicate()
		mp40_report.loop_mode = AudioStreamSample.LOOP_DISABLED
	return mp40_report

func _play_mp40_fire(_key, global_position, is_local):
	var stream = _mp40_shot_stream()
	if not stream:
		return
	var player
	if is_local:
		player = free_voice(report_players, stream)
		player.volume_db = -2.0
	else:
		player = free_voice(spatial_report_players, stream)
		player.global_transform.origin = global_position
		player.unit_db = 0.0
	player.pitch_scale = 1.0
	player.play()

func _process(delta):
	if not is_instance_valid(_runtime_profiler) or not _runtime_profiler.enabled:
		_profile_body_process(delta)
		return
	var profiler_start_us = OS.get_ticks_usec()
	_profile_body_process(delta)
	_runtime_profiler.add_time("script.audio_control.process", OS.get_ticks_usec() - profiler_start_us)

func _profile_body_process(delta):
	if headshot_duck_timer > 0.0:
		headshot_duck_timer = max(0.0, headshot_duck_timer - delta)
		if headshot_duck_timer <= 0.0:
			AudioServer.set_bus_volume_db(AudioServer.get_bus_index(REPORT_BUS_NAME), 0.0)
	incoming_round_cooldown = max(0.0, incoming_round_cooldown - delta)
	_keep_silent()
	for key in automatic_fire_states.keys():
		var state = automatic_fire_states[key]
		state.remaining = float(state.remaining) - delta
		if state.remaining <= 0.0:
			var player = state.player
			if is_instance_valid(player):
				_retire_loop_player(player, state.is_local)
			if not str(state.end_alias).empty():
				_play_alias(state.end_alias, state.position, state.is_local, -3.0)
			automatic_fire_states.erase(key)
		else:
			automatic_fire_states[key] = state

func play_sfx_2d(path, volume_db = 0.0, pitch = 1.0):
	var stream = get_stream(path)
	if not stream:
		return
	var player = free_voice(pool_2d, stream)
	player.volume_db = volume_db
	player.pitch_scale = pitch
	player.play()

# Objective added or complete: both games have one recording for both.
var objectives_heard = 0 # for tests
func play_objective():
	objectives_heard += 1
	if _echo(): return
	_play_alias("Objective_Completed", Vector3.ZERO, true, -3.0)

func play_sfx_3d(path, global_position, volume_db = 0.0, pitch = 1.0, max_dist = 45.0):
	var stream = get_stream(path)
	if not stream:
		return
	var player = free_voice(pool_3d, stream)
	player.global_transform.origin = global_position
	player.unit_db = volume_db
	player.pitch_scale = pitch
	player.max_distance = max_dist
	player.unit_size = 1.0 if max_dist <= 8.0 else 10.0
	player.play()

# The order voices were handed out in. Asking every busy voice for its position was a large part of a 32-player match.
var voice_starts = {}
var voice_serial = 0
var native = preload("res://scripts/native_helpers.gd").get_native()
# A silent voice that already holds the sound is best: giving a voice another sound waits for the audio mixer's lock, up to a
# whole mix. Otherwise the silent voice unused for longest, so frequent sounds keep theirs, and only then the oldest busy one.
func free_voice(pool, stream = null):
	var best = _pick_voice(pool, stream)
	voice_serial += 1
	voice_starts[best] = voice_serial
	if stream != null and (best.playing or best.stream != stream): best.stream = stream
	return best

func _pick_voice(pool, stream):
	if native != null: return native.pick_voice(pool, voice_starts, stream)
	var silent = null
	var oldest = null
	var silent_start = 0
	var oldest_start = 0
	for voice in pool:
		var busy = voice.playing
		if not busy and stream != null and voice.stream == stream: return voice
		var started = voice_starts.get(voice, 0)
		if not busy and (silent == null or started < silent_start):
			silent = voice
			silent_start = started
		if busy and (oldest == null or started < oldest_start):
			oldest = voice
			oldest_start = started
	return silent if silent != null else oldest

func play_report_2d(path, volume_db, pitch = 1.0):
	var stream = get_stream(path)
	if not stream: return
	var voice = free_voice(report_players, stream)
	voice.volume_db = volume_db
	voice.pitch_scale = pitch
	voice.play()

func play_report_3d(path, global_position, volume_db = 0.0, pitch = 1.0):
	var stream = get_stream(path)
	if not stream: return
	var voice = free_voice(spatial_report_players, stream)
	voice.global_transform.origin = global_position
	voice.unit_db = volume_db
	voice.pitch_scale = pitch
	voice.play()

func play_headshot():
	# Original helmet-on-metal clink, protected from impacts/reload voice stealing.
	var entries = recovered_catalog.get("cues", {}).get("ProjType_Helmet_MetalLight", [])
	if entries.empty(): return
	headshot_player.stream = get_stream(str(entries[0].path))
	headshot_player.volume_db = 10.0
	headshot_duck_timer = 0.28
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index(REPORT_BUS_NAME), -10.0)
	headshot_player.play()

# Convenience Sound Triggers
func play_weapon_fire(weapon_id, global_position = Vector3.ZERO, is_local = true, aimed = false, automatic = false, source_key = ""):
	var suffix = str(WEAPON_CUE_SUFFIX.get(str(weapon_id), ""))
	if not suffix.empty():
		if suffix == "Shotgun" and not is_local and report_composites.has("WpnFire_PC_Shotgun"):
			play_report_3d(str(report_composites["WpnFire_PC_Shotgun"].path),global_position,0.0,1.0)
			return
		var cue = "WpnFire_PC_" + suffix
		if not is_local and _has_alias("WpnFire_NPC_" + suffix):
			_play_alias("WpnFire_NPC_" + suffix, global_position, false, 0.0, 1.0, 65.0)
			return
		if aimed and _has_alias(cue + "_IRON"):
			cue += "_IRON"
		var firing_key = str(source_key)
		if firing_key.empty():
			firing_key = "local" if is_local else "remote"
		var loop_alias = cue + "_LP"
		var end_alias = cue + "_END"
		var has_source_cue = _has_alias(cue) or _has_alias(loop_alias)
		var route_key = cue + ("_IRON" if aimed else "")
		if has_source_cue and not reported_weapon_routes.has(route_key):
			reported_weapon_routes[route_key] = true
			var fire_mode = "bnkl_patch_244_report_per_shot" if str(weapon_id) == "smg_mp40_gun_geo" else "attack_plus_loop"
			print("AUDIO_FIRE_ROUTE weapon=" + str(weapon_id) + " mode=" + fire_mode + " cue=" + cue + " samples=" + str(_alias_samples(cue)) + " loop=" + loop_alias + " loop_samples=" + str(_alias_samples(loop_alias)))
		if str(weapon_id) == "smg_mp40_gun_geo":
			_play_mp40_fire(firing_key + "_mp40", global_position, is_local)
			return
		if aimed and not _has_alias(end_alias) and _has_alias("WpnFire_PC_" + suffix + "_IRON_END"):
			end_alias = "WpnFire_PC_" + suffix + "_IRON_END"
		if automatic and _has_alias(loop_alias):
			if automatic_fire_states.has(firing_key):
				var active = automatic_fire_states[firing_key]
				active.remaining = 0.24
				active.position = global_position
				automatic_fire_states[firing_key] = active
				if not is_local and is_instance_valid(active.player):
					active.player.global_transform.origin = global_position
				return
			if _has_alias(cue):
				_play_alias(cue, global_position, is_local, -2.0 if is_local else 0.0, 1.0, 50.0)
			if _start_automatic_fire(firing_key, loop_alias, end_alias if _has_alias(end_alias) else "", global_position, is_local, -2.0 if is_local else 0.0):
				return
		if _play_alias(cue, global_position, is_local, -2.0 if is_local else 0.0, 1.0, 50.0):
			return
		# When a recovered cue is in the catalog, never hide a missing generated
		# sample by quietly playing the legacy static WAV. The one-time diagnostic
		# from _play_alias identifies stale or incomplete exported packages.
		if has_source_cue:
			return
	var path = WEAPON_SOUND_MAP.get(weapon_id, "res://assets/audio/weapons/smg_thompson_fire.wav")
	if is_local:
		play_sfx_2d(path, -2.0)
	else:
		play_report_3d(path, global_position, 0.0, 1.0)

func play_dryfire(weapon_id):
	var cue = str(DRYFIRE_CUES.get(str(weapon_id), ""))
	if not cue.empty():
		if _play_alias(cue, Vector3.ZERO, true, -4.0):
			return
		if _has_alias(cue):
			return
	var path = "res://assets/audio/weapons/dryfire_smg.wav"
	if "rifle" in weapon_id:
		path = "res://assets/audio/weapons/dryfire_rifle.wav"
	elif "pistol" in weapon_id.lower() or "45auto" in weapon_id:
		path = "res://assets/audio/weapons/dryfire_pistol.wav"
	play_sfx_2d(path, -4.0)

func play_reload(weapon_id, is_local = true, global_position = Vector3.ZERO, phase = "start"):
	var id = str(weapon_id)
	var phase_name = str(phase)
	if phase_name.begins_with("stage_") and RELOAD_CUE_PREFIX.has(id):
		_play_alias(str(RELOAD_CUE_PREFIX[id]) + phase_name.trim_prefix("stage_"), global_position, is_local, -5.0)
		return
	var cue = str(RELOAD_FINISH_CUES.get(id, "")) if phase_name == "finish" else str(RELOAD_START_CUES.get(id, "")) if phase_name == "start" else ""
	if not cue.empty():
		if _play_alias(cue, global_position, is_local, -3.0):
			return
		return
	var prefix = str(RELOAD_CUE_PREFIX.get(id, ""))
	# Use a phase-specific cue whenever the source alias exists. Prefix roulette
	# mixed clip-out, insertion and bolt sounds at reload start for every weapon.
	if phase_name == "insert":
		var insert_cue = "WpnReload_PC_Shotgun_2" if id == "rifle_shotgun_gun_geo" else prefix + "2"
		if not prefix.empty() and _play_alias(insert_cue, global_position, is_local, -3.0):
			return
		return
	if phase_name == "finish":
		return
	var path = "res://assets/audio/weapons/smg_thompson_reload.wav"
	if is_local:
		play_sfx_2d(path, -3.0)
	else:
		play_sfx_3d(path, global_position, -3.0)

func play_bullet_impact(surface_type, global_position, is_local = false):
	var cue = {
		"concrete": "ProjType_Bullet_Concrete", "dirt": "ProjType_Bullet_DirtDry",
		"wood": "ProjType_Bullet_WoodHollow", "metal": "ProjType_Bullet_MetalHeavy",
		"flesh": "ProjType_Bullet_Flesh", "water": "ProjType_Bullet_WaterShallow",
		"ricochet": "ProjType_Bullet"
	}.get(str(surface_type), "ProjType_Bullet_Concrete")
	var vol = 1.0 if is_local else -2.0
	if _play_alias(cue, global_position, is_local, vol, rand_range(0.95, 1.05), 35.0):
		return
	var path = IMPACT_SOUND_MAP.get(surface_type, IMPACT_SOUND_MAP["concrete"])
	if is_local:
		play_sfx_2d(path, vol, rand_range(0.95, 1.05))
	else:
		play_sfx_3d(path, global_position, vol, rand_range(0.95, 1.05), 35.0)

func play_incoming_round(start, finish):
	var camera = get_viewport().get_camera()
	if frontend_active or incoming_round_cooldown > 0.0 or not is_instance_valid(camera):
		return
	var listener = camera.global_transform.origin
	var direction = finish - start
	if direction.length_squared() < 0.01 or listener.distance_to(start) < 3.0:
		return
	var along = (listener - start).dot(direction) / direction.length_squared()
	if along <= 0.0 or along >= 1.0:
		return
	var closest = start + direction * along
	var distance = listener.distance_to(closest)
	if distance < 2.0 and listener.distance_to(finish) > 0.6:
		incoming_round_cooldown = 0.09
		_play_incoming_whiz(closest,lerp(-2.0,-12.0,distance/2.0))

func _play_incoming_whiz(position,volume_db):
	var entries = recovered_catalog.get("cues",{}).get("WhizBy_Generic",[])
	if entries.empty() or incoming_round_players.empty(): return false
	var stream = get_stream(str(entries[0].path))
	if not stream: return false
	var voice = free_voice(incoming_round_players, stream)
	voice.global_transform.origin = position
	voice.unit_db = volume_db
	voice.pitch_scale = 1.0
	voice.play()
	return true

func play_explosion(global_position):
	if _play_alias("explo_grenade", global_position, false, 4.0, rand_range(0.94, 1.06), 80.0):
		return
	var path = "res://assets/audio/combat/grenade_explode.wav"
	play_sfx_3d(path, global_position, 4.0, rand_range(0.9, 1.1), 80.0)

# Both games have this one 95 ms clink for every bounce and give it another pitch each time (0.57 to 1.74 in the event's middle
# variants) and a volume of its own. Here a hard hit is loud and deep, the last little hops are light and quiet.
func play_grenade_bounce(global_position, surface = "concrete", impact_speed = 6.0):
	var strength = clamp((float(impact_speed) - 0.8) / 7.0, 0.0, 1.0)
	var soft = str(surface).to_lower() in ["dirt", "sand", "snow", "grass", "mud", "flesh", "cloth"]
	var entries=recovered_catalog.get("cues",{}).get("Wpn_Grenade_Bounce_Frag",[])
	if entries.empty() or grenade_bounce_players.empty(): return
	var stream=get_stream(str(entries[0].path))
	if not stream: return
	var voice=free_voice(grenade_bounce_players,stream)
	voice.global_transform.origin=global_position
	voice.unit_db=lerp(-20.0,2.0,sqrt(strength))-(6.0 if soft else 0.0)
	voice.pitch_scale=lerp(1.45,0.72,strength)*rand_range(0.85,1.2)*(0.8 if soft else 1.0)
	voice.play()

const FOOTSTEP_CUES = {"sand": "SandDry", "dirt": "DirtDry", "snow": "SnowSlush", "wood": "WoodHollow", "metal": "MetalLight", "gravel": "Gravel", "grass": "Grass"}
const FOOTSTEP_RANGE = 25.0
func play_footstep(surface_type, global_position, is_local = true, sprinting = false, crouched = false):
	if not is_local:
		# Steps are silent beyond their range, so they must not take a voice either.
		var camera = get_viewport().get_camera()
		if camera != null and camera.global_transform.origin.distance_squared_to(global_position) > (FOOTSTEP_RANGE + 3.0) * (FOOTSTEP_RANGE + 3.0): return
	var surface = str(surface_type).to_lower()
	var original_surface = FOOTSTEP_CUES.get(surface, surface.capitalize())
	if crouched and _play_alias("Mvmt_Crouch_" + original_surface, global_position, is_local, -12.0, 1.0, 16.0):
		return
	var cue = "Mvmt_Step_Walk_" + original_surface
	if _play_alias(cue, global_position, is_local, -8.0, rand_range(0.95, 1.04) + (0.02 if sprinting else 0.0), 25.0):
		return
	var path = FOOTSTEP_SOUND_MAP.get(surface, FOOTSTEP_SOUND_MAP.get("concrete"))
	if is_local:
		play_sfx_2d(path, -8.0, rand_range(0.92, 1.08))
	else:
		play_sfx_3d(path, global_position, -8.0, rand_range(0.92, 1.08), 25.0)

const BODY_FALL_CUES = {"sand": "SandDry", "dirt": "DirtDry", "snow": "DirtDry", "grass": "DirtDry", "gravel": "DirtDry"} # wood has only the small fall
func play_landing(surface_type, global_position, is_local = true, hurt = false):
	var surface = str(surface_type).to_lower()
	# A landing that hurts is the original's heavy body fall instead of its footfall.
	if hurt and _play_alias("Mvmt_BodyFall_Lrg_" + BODY_FALL_CUES.get(surface, "Concrete"), global_position, is_local, -3.0, 1.0, 24.0): return
	var original_surface = {"sand": "SandDry", "dirt": "DirtDry", "snow": "SnowSlush", "wood": "WoodHollow", "metal": "MetalLight", "gravel": "Gravel", "grass": "Grass"}.get(surface, surface.capitalize())
	var cue = "Mvmt_Jump_Land_" + original_surface
	if not _play_alias(cue, global_position, is_local, -6.0, 1.0, 24.0):
		_play_alias("Mvmt_Jump_Land_Concrete", global_position, is_local, -6.0, 1.0, 24.0)

func play_ui(sound_name):
	if ui_muted: return
	var path = UI_SOUND_MAP.get(sound_name, "")
	if path.empty(): return
	var stream=get_stream(path)
	if not stream: return
	var voice=ui_players[ui_player_index]
	ui_player_index=(ui_player_index+1)%ui_players.size()
	voice.stream=stream
	voice.volume_db=-4.0
	voice.pitch_scale=1.0
	voice.play()
	ui_sounding=true

func play_bomb_tick(global_position):
	play_sfx_3d("res://assets/audio/objectives/bomb_tick.wav", global_position, 2.0, 1.0, 25.0)

func play_weapon_swap(weapon_id):
	var id = str(weapon_id)
	var cue = "WpnSwap_PC_RifleRattle"
	if id.find("shotgun") != -1:
		cue = "WpnSwap_PC_Shotgun"
	elif id.begins_with("grenade"):
		cue = "WpnSwap_PC_Grenade"
	elif id.begins_with("pistol") or id.begins_with("PISTOL"):
		cue = "WpnSwap_PC_ClothMvmt_Raise"
	elif id.begins_with("smg") or id.begins_with("mg_") or id.begins_with("mmg_") or id.begins_with("misc"):
		cue = "WpnSwap_PC_ClothMvmt"
	_play_alias(cue, Vector3.ZERO, true, -6.0)

func play_grenade_prime(weapon_id):
	var cue = "Wpn_PC_FragGrenade_Prime_01" if str(weapon_id) == "grenade_frag_gun_geo" else "Wpn_PC_StickGrenade_Prime_01"
	_play_alias(cue, Vector3.ZERO, true, -3.0)

func play_casing(global_position):
	_play_alias("WpnReload_NPC_K98_Shell_Casing", global_position, false, -13.0, rand_range(0.92, 1.08), 12.0)

var scope_zoom_player: AudioStreamPlayer

func _init_scope_zoom_player():
	if not is_instance_valid(scope_zoom_player):
		scope_zoom_player = AudioStreamPlayer.new()
		scope_zoom_player.name = "ScopeZoomPlayer"
		scope_zoom_player.bus = SFX_BUS_NAME
		add_child(scope_zoom_player)

func set_scope_zoom_loop(active: bool):
	_init_scope_zoom_player()
	if active:
		if not scope_zoom_player.playing:
			var entries = recovered_catalog.get("cues", {}).get("Wpn_PC_Scope_LP", [])
			var stream = get_stream(str(entries[0].path)) if not entries.empty() else null
			if stream:
				if stream is AudioStreamSample:
					stream = stream.duplicate()
					stream.loop_mode = AudioStreamSample.LOOP_FORWARD
					stream.loop_begin = int(entries[0].fields.get("0x86", 0))
					stream.loop_end = min(int(round(stream.get_length() * stream.mix_rate)), int(entries[0].fields.get("0x87", int(round(stream.get_length() * stream.mix_rate)) - 1)) + 1)
				scope_zoom_player.stream = stream
				scope_zoom_player.volume_db = -1.5
				scope_zoom_player.play()
	else:
		if scope_zoom_player.playing:
			scope_zoom_player.stop()

func play_melee(global_position = Vector3.ZERO, is_local = false):
	_play_alias("Wpn_PC_Melee_Generic_Miss",global_position,is_local,-1.0,1.0,16.0)

func play_melee_impact(global_position = Vector3.ZERO, is_local = false):
	_play_alias("Wpn_PC_Melee_Impact",global_position,is_local,0.0,1.0,20.0)
