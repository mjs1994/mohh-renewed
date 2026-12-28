extends Reference

# Exact reviewed image matches, audited across the current map GLBs.
const Catalog = preload("res://scripts/impact_material_catalog.gd")
const Foliage = preload("res://scripts/foliage_material_catalog.gd")

static func is_foliage(material, map_id):
	if not is_instance_valid(material): return false
	var tag=str(material.resource_name).split("__")[0].trim_prefix("Mat_")
	return tag in Foliage.MAPS.get(str(map_id),[])

static func material_type(material, map_id):
	if not is_instance_valid(material):
		return "concrete"
	var tag = str(material.resource_name).split("__")[0].trim_prefix("Mat_")
	return Catalog.MAPS.get(str(map_id),{}).get(tag,"concrete")

static func from_hit(hit):
	if hit.empty() or not is_instance_valid(hit.get("collider")):
		return "concrete"
	var body = hit.collider
	if body is KinematicBody:
		return "flesh"
	if body.has_meta("impact_surface"):
		return str(body.get_meta("impact_surface"))
	if hit.has("shape") and body is CollisionObject:
		var owner = body.shape_owner_get_owner(body.shape_find_owner(int(hit.shape)))
		if is_instance_valid(owner) and owner.has_meta("impact_surface"):
			return str(owner.get_meta("impact_surface"))
	# Movement collision can win a coplanar tie with visual scenery. Resolve
	# its nearby rendered face without editing the user's collision mesh.
	if body is Spatial and hit.has("position") and hit.has("normal"):
		var offset = hit.normal * 0.04
		var visual = body.get_world().direct_space_state.intersect_ray(hit.position+offset, hit.position-offset, [], 2)
		if not visual.empty() and visual.collider.has_meta("impact_surface"):
			return str(visual.collider.get_meta("impact_surface"))
	return "concrete"

static func water_crossing(map, start, finish):
	if not is_instance_valid(map) or map.water_regions.empty(): return null
	var delta = finish-start
	if delta.length_squared() > 90000 or delta.length_squared() < 0.0001: return null
	var cell = map.WATER_CELL_SIZE
	var first = Vector2(floor(min(start.x,finish.x)/cell),floor(min(start.z,finish.z)/cell))
	var last = Vector2(floor(max(start.x,finish.x)/cell),floor(max(start.z,finish.z)/cell))
	if (last.x-first.x+1)*(last.y-first.y+1) > 256: return null
	var candidates = map.water_region_large.duplicate()
	for x in range(int(first.x),int(last.x)+1):
		for z in range(int(first.y),int(last.y)+1):
			candidates += map.water_region_cells.get(Vector2(x,z),[])
	var nearest = 2.0
	var result = null
	for region in candidates:
		var ab = Vector3(region[1].x,region[5],region[1].y)
		var ac = Vector3(region[2].x,region[6],region[2].y)
		var normal = ab.cross(ac).normalized()
		var denominator = normal.dot(delta)
		if abs(denominator) < 0.000001: continue
		var fraction = normal.dot(region[0]-start)/denominator
		if fraction < 0 or fraction > 1 or fraction >= nearest: continue
		var point = start+delta*fraction
		var ap = Vector2(point.x-region[0].x,point.z-region[0].z)
		var u = ap.cross(region[2])*region[3]
		var v = region[1].cross(ap)*region[3]
		if u >= -0.0001 and v >= -0.0001 and u+v <= 1.0001:
			nearest = fraction
			result = point
	return result
