extends Reference
# The original's throw, read from its code and measured in the running game (26 December 2026): the speed grows from 6 to
# 15.75 m/s with the seconds the grenade is held, the aim is raised by 15 degrees, and the hand lets go 3.3 degrees lower.
const CHARGE_TIME = 1.0
const UNDER_SPEED = 6.0
const FULL_SPEED = 15.75
const GRAVITY = 9.8
const RAISED = 0.261799 # what an original player's game sends and is sent
const RELEASE = -0.0575
const SLIDE = 0.5 # of the speed along a floor, lost at every touch
# Of 200 health, in the middle, and metres. What the original puts in the player's own hand; the soldiers of its campaign carry
# weaker ones that reach further.
const BLAST_DAMAGE = 260.0
const BLAST_RADIUS = 6.0
const SOLDIER_DAMAGE = 180.0
const SOLDIER_RADIUS = 7.5
static func blast(id, campaign_soldier): # [damage, radius]
	if not campaign_soldier: return [BLAST_DAMAGE, BLAST_RADIUS]
	return [SOLDIER_DAMAGE, BLAST_RADIUS if "stick" in str(id) else SOLDIER_RADIUS]
static func charge(held): return clamp(held/CHARGE_TIME,0.0,1.0)
static func speed(strength): return lerp(UNDER_SPEED,FULL_SPEED,clamp(strength,0.0,1.0))
static func bounce(id): return 0.3 if "stick" in str(id) else 0.35
static func tilt(direction,angle):
	var right=direction.cross(Vector3.UP)
	return direction.normalized() if right.length()<0.001 else direction.normalized().rotated(right.normalized(),angle)
static func raised(direction): return tilt(direction,RAISED)
static func leave(raised_direction,requested_speed):
	return tilt(raised_direction,RELEASE)*clamp(requested_speed,UNDER_SPEED,FULL_SPEED)
static func velocity(direction,requested_speed): return leave(raised(direction),requested_speed)
# After touching a surface: part of the speed into it comes back, and a floor takes half of the speed along it.
static func rebound(speed_before,normal,back):
	var into=normal*speed_before.dot(normal)
	return (speed_before-into)*(1.0-SLIDE*pow(max(normal.y,0.0),3))-into*back
# A lob that comes down at a place, for soldiers that aim at one; a little short, as it rolls on.
static func lob(from,to):
	var flat=Vector3(to.x-from.x,0,to.z-from.z)
	var far=max(flat.length()-1.0,1.0)
	var angle=deg2rad(35.0)
	var drop=max(far*tan(angle)-(to.y-from.y),0.5)
	var pace=clamp(sqrt(GRAVITY*far*far/(2.0*pow(cos(angle),2)*drop)),UNDER_SPEED,FULL_SPEED)
	return (flat.normalized()*cos(angle)+Vector3.UP*sin(angle))*pace
