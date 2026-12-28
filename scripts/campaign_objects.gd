extends Reference
# The doors, guns, vehicles, safes and standing guns of a Heroes 2 mission: the original models, moved and swapped by state.
const Data = preload("res://scripts/campaign_data.gd")
const Tools = preload("res://scripts/model_tools.gd")
const Body = preload("res://scripts/campaign_body.gd")
const WHOLE = 0
const GONE = 1
const BROKEN = 2
const OPEN = 3 # and 4: the door swings to the other side
const EMPTY = 5
const EYE = 0.62

var mode
var game
var nodes = [] # per object: {node, whole, wreck, empty, body, turn}
var guns = [] # per standing gun
var shown = []

func setup(owner_mode):
	mode = owner_mode
	game = mode.game
	for i in range(mode.mission.objects.size()): nodes.append(_object(i, mode.mission.objects[i]))
	for item in mode.mission.stations: guns.append(_gun(item))

static func vector(v): return Vector3(float(v[0]), float(v[1]), float(v[2]))

func _model(id, node, label):
	var path = Data.FOLDER + "props/%s.glb" % id
	if str(id) == "" or not ResourceLoader.exists(path): return null
	var model = load(path).instance()
	model.name = label
	scenery_look(model, true)
	node.add_child(model)
	return model

# These stand in the level, so they look like it: with the light that is painted into the model. (The other way,
# prepare_materials, is for what moves through any light: weapons and soldiers.)
static func scenery_look(node, smooth):
	preload("res://scripts/texture_policy.gd").apply(node)
	if smooth: _smooth(node) # Heroes 2 filters its pictures, Heroes 1 does not

static func _smooth(node):
	if node is MeshInstance and node.mesh != null:
		for i in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(i)
			var texture = material.albedo_texture if material is SpatialMaterial else (material.get_shader_param("source_texture") if material is ShaderMaterial else null)
			if texture is Texture: texture.flags |= Texture.FLAG_FILTER
	for child in node.get_children(): _smooth(child)

func _object(i, item):
	var node = Spatial.new()
	node.name = "CampaignObject_" + str(item.name)
	var b = item.basis
	node.transform = Transform(Basis(vector(b[0]), vector(b[1]), vector(b[2])), vector(item.at))
	game.add_child(node)
	mode.objectives.append(node)
	var leaf = Spatial.new() # the part that moves
	node.add_child(leaf)
	var made = {"node": node, "leaf": leaf, "whole": _model(item.model, leaf, "Whole"), "wreck": _model(item.wreck, node, "Wreck"), "empty": _model(item.empty, node, "Empty"), "body": null, "turn": 0.0}
	if (item.solid or item.tough != "") and made.whole != null:
		var body = StaticBody.new()
		if item.tough != "":
			body.set_script(Body)
			body.mode = mode
			body.index = i
		body.set_meta("impact_surface", "wood" if item.tough == "wood" or (item.kind == "door" and float(item.lift) == 0.0) else "metal")
		for mesh in _meshes(made.whole):
			var shape = CollisionShape.new()
			shape.shape = mesh.mesh.create_trimesh_shape()
			shape.transform = _place_in(mesh, leaf)
			body.add_child(shape)
		leaf.add_child(body)
		made.body = body
	made["box"] = _bounds(made.whole, leaf) if made.whole != null else AABB()
	for wreck in [made.wreck, made.empty]: if wreck != null: wreck.visible = false
	return made

func _meshes(node):
	var found = []
	if node is MeshInstance and node.mesh != null: found.append(node)
	for child in node.get_children(): found += _meshes(child)
	return found

static func _place_in(node, top):
	var place = node.transform
	var parent = node.get_parent()
	while parent != top and parent is Spatial:
		place = parent.transform * place
		parent = parent.get_parent()
	return place

func _bounds(model, top):
	var box = AABB()
	var first = true
	for mesh in _meshes(model):
		var part = _place_in(mesh, top).xform(mesh.get_aabb())
		box = part if first else box.merge(part)
		first = false
	return box

# How far a point is from an object's box, for blasts.
func distance(i, point):
	var made = nodes[i]
	if made.whole == null: return INF
	var local = made.leaf.global_transform.affine_inverse().xform(point)
	var box = made.box
	var near = Vector3(clamp(local.x, box.position.x, box.end.x), clamp(local.y, box.position.y, box.end.y), clamp(local.z, box.position.z, box.end.z))
	return local.distance_to(near)

func centre(i): return nodes[i].leaf.global_transform.xform(nodes[i].box.position + nodes[i].box.size * 0.5)

# Which way a door has to turn to open away from somebody: 3 or 4.
func side(i, from):
	var made = nodes[i]
	var box = made.box
	var middle = box.position + box.size * 0.5
	var local = made.node.global_transform.affine_inverse().xform(from)
	var opened = middle.rotated(Vector3.UP, deg2rad(100.0))
	var other = middle.rotated(Vector3.UP, deg2rad(-100.0))
	var flat = Vector3(1, 0, 1)
	return OPEN if (opened * flat).distance_to(local * flat) > (other * flat).distance_to(local * flat) else OPEN + 1

func show(states):
	for i in range(nodes.size()):
		var state = int(states[i]) if i < states.size() else WHOLE
		if i < shown.size() and shown[i] == state: continue
		var fresh = shown.size() <= i
		if fresh: shown.append(state)
		else: shown[i] = state
		var made = nodes[i]
		var item = mode.mission.objects[i]
		var moved = state in [OPEN, OPEN + 1]
		if made.whole != null: made.whole.visible = state == WHOLE or moved or (state == BROKEN and made.wreck == null and item.kind != "object")
		if made.wreck != null: made.wreck.visible = state == BROKEN or (state == EMPTY and made.empty == null)
		if made.empty != null: made.empty.visible = state == EMPTY
		if made.body != null:
			var solid = state == WHOLE or (item.kind == "safe" and state in [BROKEN, EMPTY])
			made.body.collision_layer = (5 if item.solid else 4) if solid else 0
			made.body.collision_mask = 0
		if fresh:
			made.turn = 1.0 if moved else 0.0
			_turn(i)

func _turn(i):
	var made = nodes[i]
	var item = mode.mission.objects[i]
	if float(item.lift) != 0.0: made.leaf.translation = Vector3(0, float(item.lift) * made.turn, 0)
	else: made.leaf.rotation = Vector3(0, deg2rad(100.0 if shown[i] == OPEN else -100.0) * made.turn, 0)

func animate(delta):
	for i in range(nodes.size()):
		var goal = 1.0 if i < shown.size() and shown[i] in [OPEN, OPEN + 1] else 0.0
		if nodes[i].turn == goal: continue
		nodes[i].turn = move_toward(nodes[i].turn, goal, delta / (2.5 if float(mode.mission.objects[i].lift) != 0.0 else 0.6))
		_turn(i)

# --- standing guns ---

func _gun(item):
	var node = Spatial.new()
	node.name = "CampaignGun_" + str(item.name)
	node.transform = Transform(Basis(Vector3.UP, deg2rad(float(item.yaw))), vector(item.at))
	game.add_child(node)
	mode.objectives.append(node)
	var path = ""
	for weapon in game.weapons: if str(weapon.id) == str(item.weapon): path = weapon.path
	var barrel = Spatial.new()
	node.add_child(barrel)
	if path != "":
		var model = load(path).instance()
		Tools.prepare_materials(model)
		barrel.add_child(model)
	return {"node": node, "barrel": barrel, "item": item}

# user: null, or [eye transform] of whoever has it: the gun follows the eyes.
func aim(i, eye):
	var barrel = guns[i].barrel
	if str(guns[i].item.weapon) != "mmg_mg42_gun_geo": # these stand on the ground and only turn
		var turn = guns[i].node.global_transform.basis.get_euler().y if eye == null else eye.basis.get_euler().y
		barrel.global_transform = Transform(Basis(Vector3.UP, turn), guns[i].node.global_transform.origin) * Transform(Basis(), Vector3(0, 0, -1.0))
		return
	if eye == null:
		barrel.global_transform = guns[i].node.global_transform * Transform(Basis(), Vector3(0, 0.42, -0.6))
		return
	barrel.global_transform = eye * Transform(Basis(), Vector3(0, -0.24, -0.62))
