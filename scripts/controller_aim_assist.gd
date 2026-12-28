extends Reference
# Controller friction and gentle rotation only; never change a shot's ray.
var target=null
var scan_remaining=0.0
var scans=0
var active_frames=0
var movement_active_frames=0
var acquisition_frames=0
var acquire_remaining=0.0
var was_aiming=false
var was_firing=false
var blocked_frames=0
var last_reason="inactive"
var last_look_strength=0.0
const TRACKING_RATE=0.22
const SCOPED_TRACKING_RATE=0.03

func enemy(player,subject):
	if not is_instance_valid(subject) or subject==player or subject.health<=0: return false
	var game=player.get_parent()
	var mode=game.game_mode_manager.current_mode
	if not is_instance_valid(mode) or not mode.team_based: return true
	var net=game.network_session
	var team=net.get_local_team() if net.active else mode.get_player_team(1)
	return team=="DM" or subject.team=="DM" or subject.team!=team

func angles(player,subject):
	var crouched=subject.actor.crouched if is_instance_valid(subject.get("actor")) else false
	var point=subject.global_transform.origin+Vector3(0,-0.1 if crouched else 0.25,0)
	var direction=point-player.camera.global_transform.origin
	var distance_limit=160.0 if player.is_scoped_weapon() else 80.0
	if direction.length_squared()<0.01 or direction.length_squared()>distance_limit*distance_limit: return null
	var local=player.camera.global_transform.basis.xform_inv(direction).normalized()
	if local.z>=0: return null
	return {"yaw":atan2(-local.x,-local.z),"pitch":atan2(local.y,Vector2(local.x,local.z).length()),"angle":acos(clamp(-local.z,-1.0,1.0)),"point":point}

func visible(player,subject,point):
	var game=player.get_parent()
	# Match bullets: movement-only collision may contain invisible navigation
	# barriers. Other actors still occlude the line of sight.
	var world_mask=2 if game.map_active and game.recovered_map.has_scenery_collision() else 1
	return player.get_world().direct_space_state.intersect_ray(player.camera.global_transform.origin,point,[player,subject],world_mask|4).empty()

func nearer_angle(a,b): return a.offset.angle<b.offset.angle

func adjust(player,look,delta,move=Vector2.ZERO):
	var result={"slowdown":1.0,"yaw":0.0,"pitch":0.0}
	var aim_started=player.aim_held and not was_aiming
	was_aiming=player.aim_held
	acquire_remaining=max(0.0,acquire_remaining-delta)
	# Hip fire gets the same assist: pressing fire acquires like starting to aim, and it keeps tracking while fire is held.
	var firing=Input.is_action_pressed("fire"+player.keys)
	var fire_started=firing and not was_firing
	was_firing=firing
	if aim_started or fire_started: acquire_remaining=0.22
	if not (player.aim_held or firing): acquire_remaining=0.0
	last_look_strength=look.length()
	scan_remaining=max(0.0,scan_remaining-delta)
	last_reason="inactive"
	if not player.aim_assist_enabled or not (player.controller_input_active or player.touch_active or OS.get_name() in ["Vita","PSVita","Switch"]) or player.menu_open or player.health<=0 or player.is_sprinting or player.weapons[player.current_weapon].id.begins_with("grenade"):
		target=null
		acquire_remaining=0.0
		return result
	# Strafing past a target engages assist without needing to aim down sights.
	var moving_aim=move.length()>0.1
	if look.length()<0.001 and not moving_aim and acquire_remaining<=0.0 and not firing:
		target=null
		last_reason="no_stick_input"
		return result
	var cone=deg2rad(7.0 if player.aim_held else 5.5)
	if player.is_scoped_aiming(): cone=deg2rad(1.6)
	if scan_remaining<=0:
		scans+=1
		scan_remaining=0.1
		target=null
		var ranked=[]
		var game=player.get_parent()
		var candidates=game.bot_manager.get_active_bots().duplicate()+game.network_session.remote_players.values()+game.network_session.remote_bots.values()
		for subject in candidates:
			if not enemy(player,subject): continue
			var offset=angles(player,subject)
			if offset!=null and offset.angle<cone: ranked.append({"subject":subject,"offset":offset})
		ranked.sort_custom(self,"nearer_angle")
		for i in range(min(3,ranked.size())):
			if visible(player,ranked[i].subject,ranked[i].offset.point):
				target=ranked[i].subject
				break
		if target==null and not ranked.empty():
			blocked_frames+=1
			last_reason="occluded"
	if not enemy(player,target):
		if last_reason!="occluded": last_reason="no_target"
		return result
	var offset=angles(player,target)
	if offset==null or offset.angle>=cone: return result
	if not visible(player,target,offset.point):
		blocked_frames+=1
		last_reason="occluded"
		return result
	var weight=1.0-offset.angle/cone
	var scoped=player.is_scoped_aiming()
	result.slowdown=lerp(1.0,0.88 if scoped else (0.70 if player.aim_held else 0.85),weight)
	var acquiring=acquire_remaining>0.0
	var strength=(1.0-exp(-delta*(18.0 if acquiring else 12.0)))*(1.0 if acquiring else (0.55+min(look.length(),1.0)*0.45))
	var intent=Vector2(-look.x,look.y if player.invert_y else -look.y)
	if intent.dot(Vector2(offset.yaw,offset.pitch))<0: strength*=0.2
	var cap=delta*((0.06 if scoped else 0.45) if acquiring else (SCOPED_TRACKING_RATE if scoped else TRACKING_RATE))
	result.yaw=clamp(offset.yaw*strength,-cap,cap)
	result.pitch=clamp(offset.pitch*strength,-cap,cap)
	active_frames+=1
	if moving_aim and look.length()<0.001: movement_active_frames+=1
	if acquiring: acquisition_frames+=1
	last_reason="acquiring" if acquiring else "active"
	return result
