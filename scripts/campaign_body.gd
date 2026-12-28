extends StaticBody
# What can be shot at of a mission's object: a door only stops bullets, a safe or a gun breaks (mode_campaign.gd counts the hits).
var mode
var index = -1
var team = "Axis" # so nobody's friendly fire rule protects it
var health = 1
var blasted = -1 # the frame an explosion reached it

func take_hit(damage, shooter = null, _cause = ""):
	if not is_instance_valid(mode): return false
	var hit = mode.hit_object(index, float(damage), shooter, blasted == Engine.get_idle_frames())
	health = 0 if mode.object_broken(index) else 1
	return hit
