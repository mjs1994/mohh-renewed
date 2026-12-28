extends Reference

# Source points may describe feet, the body centre or an airborne start.
# Cast from just above that elevation, not from above nearby ceilings/bridges.
const STAIRS = 0.44 # normal.y of the steepest stairs in the original maps, 64 degrees
static func find_floor(space, position, excluded = [], steepest = 0.707):
	if space == null:
		return {}
	var hit = space.intersect_ray(position + Vector3(0, 0.2, 0), position - Vector3(0, 8.0, 0), excluded, 1)
	if hit.empty() or hit.normal.y < steepest:
		return {}
	return hit
