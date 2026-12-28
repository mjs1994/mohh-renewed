extends StaticBody

var reset_time = 0.0
var hit_count = 0
var mesh_instance
var active_material
var hit_material

func take_hit(_amount = 0, _attacker = null):
	if reset_time > 0.0:
		return false
	hit_count += 1
	reset_time = 1.4
	mesh_instance.material_override = hit_material
	return true

func _process(delta):
	if reset_time > 0.0:
		reset_time -= delta
		if reset_time <= 0.0:
			mesh_instance.material_override = active_material
