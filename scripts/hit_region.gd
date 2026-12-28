extends Reference

# Measured on the original server: hits on the head count three times, on the chin and neck 2.25 times, everywhere else once.
const HEAD_DEPTH = 0.24
const SKULL_DEPTH = 0.16
static func scale_at_depth(below_top):
	return 1.0 if below_top >= HEAD_DEPTH else (3.0 if below_top < SKULL_DEPTH else 2.25)

static func damage_scale(body, world_position):
	return scale_at_depth(body_top(body) - world_position.y)

# Use the live collision stance, before damage starts a death animation.
# Head occupies the upper 24 cm of the shared character capsule.
static func is_headshot(body, world_position):
	return world_position.y > body_top(body) - HEAD_DEPTH

static func body_top(body):
	for child in body.get_children():
		if child is CollisionShape and child.shape is CapsuleShape:
			return child.global_transform.origin.y + child.shape.height * 0.5 + child.shape.radius
	return body.global_transform.origin.y + 0.62 + HEAD_DEPTH
