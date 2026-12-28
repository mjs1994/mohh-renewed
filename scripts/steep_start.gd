extends Reference
# Walking from flat ground straight into a steep but climbable slope (45 to 64 degrees): the slide pushes the body along its
# foot, and the snap pulls it down again. The way up along the slope, or null where there is none.
static func way_up(body, horizontal, steepest):
	for i in range(body.get_slide_count()):
		var normal = body.get_slide_collision(i).normal
		if normal.y < 0.75 and normal.y >= steepest and normal.dot(horizontal) < -0.3 * horizontal.length(): return horizontal.slide(normal)
	return null
