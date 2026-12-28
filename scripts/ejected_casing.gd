extends RigidBody

var life = 2.8

func _ready():
	add_to_group("ejected_cases")

func _process(delta):
	life -= delta
	if life <= 0.0:
		queue_free()
