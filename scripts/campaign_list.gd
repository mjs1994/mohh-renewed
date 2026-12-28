extends Control
# The rows of a record page. They glide by fractions of a row, so they are drawn on a node of their own that cuts off what sticks
# out. Dragging anywhere in the list moves it with the finger or the pointer and lets it run on; the bar can be dragged too.
var menu
var box = {} # area (in the page's units), step, count, shown, bar
var place = 0.0 # the first visible row, with fraction
var goal = 0.0
var speed = 0.0 # rows a second, after being let go
var grab = "" # "", "rows" or "bar"
var moved = false
var from = Vector2.ZERO
var start = 0.0
var last = Vector2.ZERO

func _init():
	rect_clip_content = true
	mouse_filter = MOUSE_FILTER_IGNORE

func setup(value):
	if not box.empty() and value.empty(): grab = ""
	box = value
	visible = not box.empty()
	if not visible: return
	rect_position = box.area.position * 2.0
	rect_size = box.area.size * 2.0
	goal = clamp(goal, 0.0, furthest())
	place = clamp(place, 0.0, furthest())

func furthest(): return float(max(0, box.count - box.shown)) if not box.empty() else 0.0
func reset():
	place = 0.0
	goal = 0.0
	speed = 0.0
	grab = ""

func reveal(row): goal = clamp(goal, max(0, row - box.shown + 1), min(row, furthest())) if not box.empty() else 0.0
func turn(rows): 
	speed = 0.0
	goal = clamp(goal + rows, 0.0, furthest())

func step(delta):
	if grab != "": return
	if abs(speed) > 0.3:
		goal = clamp(goal + speed * delta, 0.0, furthest())
		speed *= exp(-delta * 4.0)
		place = goal
	else: place = lerp(goal, place, exp(-delta * 14.0)) if abs(goal - place) > 0.002 else goal

# True while the pointer belongs to the list. A press that never moved is a click on what lies under it.
func pointer(event):
	if box.empty(): return false
	var at = event.position / 2.0
	if event is InputEventMouseButton and event.button_index == BUTTON_LEFT:
		if event.pressed:
			if box.bar.has_point(at) and furthest() > 0.0:
				grab = "bar"
				moved = true
				_follow_bar(at)
			elif box.area.has_point(at): grab = "rows"
			else: return false
			moved = grab == "bar"
			speed = 0.0
			from = event.position
			last = event.position
			start = place
			return true
		if grab == "": return false
		var was = moved
		if grab == "rows" and not moved:
			grab = ""
			return "click"
		grab = ""
		return was
	if event is InputEventMouseMotion and grab != "":
		if grab == "bar": _follow_bar(at)
		else:
			if from.distance_to(event.position) > 6.0: moved = true
			if moved:
				place = clamp(start - (event.position.y - from.y) / (box.step * 2.0), 0.0, furthest())
				goal = place
		return true
	return false

func _follow_bar(at):
	var track = box.bar
	var knob = track.size.y * box.shown / max(1.0, box.count)
	place = clamp((at.y - track.position.y - knob / 2.0) / max(1.0, track.size.y - knob), 0.0, 1.0) * furthest()
	goal = place

# Rows a second, from where the list was a moment ago.
var before = 0.0
func watch(delta):
	if grab == "rows" and moved and delta > 0.0: speed = lerp(speed, (place - before) / delta, 0.35)
	elif grab == "bar": speed = 0.0
	before = place

func _draw():
	if not box.empty() and menu.visible: menu.draw_rows(self)
