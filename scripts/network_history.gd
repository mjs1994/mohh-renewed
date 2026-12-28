extends Reference
# Server-clock history only: clients cannot choose an arbitrary rewind time.
const MAX_REWIND = 0.25
const HISTORY_SECONDS = 0.40
const MAX_SAMPLES = 16
var samples = {}

func clear_peer(id): samples.erase(id)
func clear(): samples.clear()

func record(id,state,now):
	if not state.has("position"): return
	var history = samples.get(id,[])
	# Never interpolate a teleport or a new life into the previous life.
	if not history.empty() and history.back().position.distance_to(state.position) > 3.0: history.clear()
	var entry = {"time":now,"position":state.position,"crouched":bool(state.get("crouched",false))}
	if not history.empty() and now <= float(history.back().time): return
	history.append(entry)
	while history.size() > MAX_SAMPLES or (history.size() > 1 and now-float(history[0].time) > HISTORY_SECONDS): history.pop_front()
	samples[id] = history

func pose(id,time):
	var history = samples.get(id,[])
	if history.empty() or time < float(history[0].time)-0.06: return {}
	for i in range(1,history.size()):
		if float(history[i].time) >= time:
			var a = history[i-1]
			var b = history[i]
			var weight = clamp((time-float(a.time))/max(0.001,float(b.time)-float(a.time)),0.0,1.0)
			return {"position":a.position.linear_interpolate(b.position,weight),"crouched":a.crouched if weight < 0.5 else b.crouched}
	return history.back() if time-float(history.back().time) <= 0.15 else {}

static func sphere_distance(start,direction,centre,radius):
	var offset = start-centre
	var b = offset.dot(direction)
	var c = offset.length_squared()-radius*radius
	if c <= 0: return 0.0
	var discriminant = b*b-c
	if discriminant < 0: return INF
	var distance = -b-sqrt(discriminant)
	return distance if distance >= 0 else INF

static func capsule_hit(start,direction,distance,state):
	var radius = 0.36
	var half_height = 0.2 if state.get("crouched",false) else 0.5
	var centre = state.position+Vector3(0,-0.3 if state.get("crouched",false) else 0.0,0)
	var low = centre-Vector3.UP*half_height
	var high = centre+Vector3.UP*half_height
	var best = min(sphere_distance(start,direction,low,radius),sphere_distance(start,direction,high,radius))
	var offset = start-centre
	var a = direction.x*direction.x+direction.z*direction.z
	var b = offset.x*direction.x+offset.z*direction.z
	var c = offset.x*offset.x+offset.z*offset.z-radius*radius
	if a > 0.000001:
		var discriminant = b*b-a*c
		if discriminant >= 0:
			var hit = (-b-sqrt(discriminant))/a
			var y = start.y+hit*direction.y
			if hit >= 0 and y >= low.y and y <= high.y: best = min(best,hit)
	if best > distance: return {}
	var position = start+direction*best
	var spine = Vector3(centre.x,clamp(position.y,low.y,high.y),centre.z)
	return {"position":position,"normal":(position-spine).normalized(),"headshot":position.y > high.y+radius-0.24,"damage_scale":preload("res://scripts/hit_region.gd").scale_at_depth(high.y+radius-position.y),"distance":best}
