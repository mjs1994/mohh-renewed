extends Spatial

const ActorScript = preload("res://scripts/character_actor.gd")
const ModelTools = preload("res://scripts/model_tools.gd")
const TexturePolicy = preload("res://scripts/texture_policy.gd")

const BG = Color(0.035, 0.055, 0.068, 1)
const PANEL = Color(0.075, 0.105, 0.12, 0.96)
const PANEL_ALT = Color(0.105, 0.139, 0.148, 0.97)
const GOLD = Color(0.91, 0.69, 0.34, 1)
const INK = Color(0.92, 0.91, 0.83, 1)
const MUTED = Color(0.54, 0.62, 0.62, 1)

var uniforms = []
var weapons = []
var clips = []
var hud_assets = []
var mode = 0 # Uniforms, animations, HUD textures, weapon icons
var index = 0
var actor
var camera
var ui
var title_label
var eyebrow_label
var name_label
var detail_label
var count_label
var help_label
var category_label
var asset_texture
var portrait_texture
var list_labels = []
var selected_font
var small_font
var viewport_width = 960
var viewport_height = 544

func _ready():
	uniforms = _read_json("res://assets/characters/catalog.json")
	weapons = _read_json("res://assets/weapons/catalog.json")
	clips = get_node("/root/AssetLibrary").character_index.keys()
	clips.sort()
	hud_assets = _read_json("res://assets/ui/hud/catalog.json")
	_build_world()
	_build_ui()
	show_current()

func _read_json(path):
	var f = File.new()
	if f.open(path, File.READ) != OK:
		return []
	var value = JSON.parse(f.get_as_text()).result
	f.close()
	return value if typeof(value) == TYPE_ARRAY else []

func _build_world():
	var environment = WorldEnvironment.new()
	var env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.065, 0.083, 0.09, 1)
	env.ambient_light_color = Color(0.72, 0.76, 0.78)
	env.ambient_light_energy = 2.0
	environment.environment = env
	add_child(environment)
	camera = Camera.new()
	camera.translation = Vector3(0, 1.03, 3.7)
	camera.fov = 35
	camera.current = true
	add_child(camera)
	camera.look_at(Vector3(0, 0.92, 0), Vector3.UP)
	var key = DirectionalLight.new()
	key.rotation_degrees = Vector3(-23, -28, 0)
	key.light_color = Color(1.0, 0.83, 0.61)
	key.light_energy = 2.0
	add_child(key)
	var fill = OmniLight.new()
	fill.translation = Vector3(0.0, 2.0, 2.8)
	fill.light_color = Color(0.42, 0.66, 0.78)
	fill.light_energy = 3.0
	fill.omni_range = 8.0
	add_child(fill)
	var ground = MeshInstance.new()
	var plane = PlaneMesh.new()
	plane.size = Vector2(30, 30)
	ground.mesh = plane
	ground.rotation_degrees.x = -90
	ground.translation.y = -0.025
	var floor_mat = SpatialMaterial.new()
	floor_mat.albedo_color = Color(0.105, 0.135, 0.144)
	floor_mat.roughness = 1.0
	ground.material_override = floor_mat
	add_child(ground)
	var cylinder = MeshInstance.new()
	var plinth = CylinderMesh.new()
	plinth.top_radius = 0.58
	plinth.bottom_radius = 0.58
	plinth.height = 0.07
	cylinder.mesh = plinth
	cylinder.translation.y = 0.01
	var plinth_mat = SpatialMaterial.new()
	plinth_mat.albedo_color = Color(0.18, 0.22, 0.22)
	plinth_mat.metallic = 0.28
	plinth_mat.roughness = 0.72
	cylinder.material_override = plinth_mat
	add_child(cylinder)

func _build_ui():
	var layer = CanvasLayer.new()
	add_child(layer)
	ui = Control.new()
	ui.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(ui)
	selected_font = load("res://assets/ui/original/moh_18.fnt")
	small_font = load("res://assets/ui/original/mainhud.fnt")
	TexturePolicy.nearest(selected_font)
	TexturePolicy.nearest(small_font)
	_panel(Rect2(22, 20, 292, 504), PANEL)
	_panel(Rect2(332, 20, 606, 504), Color(0.04, 0.063, 0.073, 0.2))
	_label("RECOVERY LAB     /     ASSET BROWSER", Vector2(42, 34), 255, small_font, MUTED, 1.0)
	title_label = _label("UNIFORMS", Vector2(42, 60), 250, selected_font, GOLD, 1.3)
	category_label = _label("35 — PLAYER MODELS", Vector2(42, 96), 246, small_font, MUTED, 1.0)
	for row in range(7):
		_panel(Rect2(38, 125 + row * 45, 260, 39), PANEL_ALT if row == 0 else Color(0.075, 0.105, 0.12, 0.65))
		list_labels.append(_label("", Vector2(50, 133 + row * 45), 238, small_font, INK if row == 0 else MUTED, 1.0))
	_panel(Rect2(38, 455, 260, 45), Color(0.13, 0.16, 0.15, 0.94))
	count_label = _label("", Vector2(50, 469), 236, small_font, GOLD, 1.0)
	# Portrait/icon card and metadata rail
	_panel(Rect2(742, 42, 176, 192), Color(0.075, 0.105, 0.12, 0.98))
	asset_texture = TextureRect.new()
	asset_texture.rect_position = Vector2(754, 55)
	asset_texture.rect_size = Vector2(152, 152)
	asset_texture.expand = true
	asset_texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	asset_texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(asset_texture)
	portrait_texture = TextureRect.new()
	portrait_texture.rect_position = Vector2(754, 55)
	portrait_texture.rect_size = Vector2(152, 152)
	portrait_texture.expand = true
	portrait_texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	portrait_texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(portrait_texture)
	eyebrow_label = _label("PREVIEW TARGET", Vector2(750, 252), 166, small_font, MUTED, 0.9)
	name_label = _label("", Vector2(750, 274), 172, selected_font, INK, 1.05)
	detail_label = _label("", Vector2(750, 312), 172, small_font, MUTED, 0.92)
	_panel(Rect2(750, 390, 168, 81), Color(0.11, 0.145, 0.15, 0.9))
	_label("LIVE MODEL", Vector2(764, 402), 140, small_font, GOLD, 0.88)
	_label("ACTIONS / TEXTURES", Vector2(764, 424), 145, small_font, INK, 0.82)
	help_label = _label("← → BROWSE     1 SKINS   2 CLIPS   3 HUD   4 WEAPONS", Vector2(42, 510), 870, small_font, INK, 0.9)
	ui.raise()

func _panel(rect, color):
	var panel = ColorRect.new()
	panel.rect_position = rect.position
	panel.rect_size = rect.size
	panel.color = color
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(panel)

func _label(text, pos, width, font, color, scale):
	var label = Label.new()
	label.text = text
	label.rect_position = pos
	label.rect_size = Vector2(width / scale, 22)
	label.rect_scale = Vector2(scale, scale)
	label.add_font_override("font", font)
	label.add_color_override("font_color", color)
	label.add_color_override("font_color_shadow", Color(0, 0, 0, 0.75))
	label.add_constant_override("shadow_offset_x", 1)
	label.add_constant_override("shadow_offset_y", 1)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(label)
	return label

func _input(event):
	var wheel = preload("res://scripts/settings_platform.gd").wheel_direction(event)
	if visible and wheel != 0 and not _current_list().empty():
		index = int(clamp(index+wheel,0,_current_list().size()-1))
		show_current()
		get_tree().set_input_as_handled()
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.scancode in [KEY_LEFT, KEY_A]:
		index = posmod(index - 1, _current_list().size())
		show_current()
	elif event.scancode in [KEY_RIGHT, KEY_D]:
		index = posmod(index + 1, _current_list().size())
		show_current()
	elif event.scancode in [KEY_1, KEY_2, KEY_3, KEY_4]:
		mode = int(event.scancode - KEY_1)
		index = 0
		show_current()
	elif event.scancode == KEY_ESCAPE:
		get_tree().quit()

func _current_list():
	match mode:
		0: return uniforms
		1: return clips
		2: return hud_assets
		_: return weapons

func _current_title():
	return ["UNIFORMS", "ANIMATION CLIPS", "HUD TEXTURES", "WEAPON ICONS"][mode]

func show_current():
	if _current_list().empty():
		return
	var item = _current_list()[index]
	title_label.text = _current_title()
	category_label.text = ["35 — PLAYER MODELS", "776 — THIRD PERSON CLIPS", "40 — ORIGINAL HUD TEXTURES", "16 — WEAPON SETS"][mode]
	var start = max(0, index - 3)
	for row in range(list_labels.size()):
		var list_index = start + row
		if list_index >= _current_list().size():
			list_labels[row].text = ""
			continue
		var text = _item_name(mode, _current_list()[list_index])
		list_labels[row].text = ("›  " if list_index == index else "   ") + text
		var label_scale = min(1.0, 238.0 / max(1.0, small_font.get_string_size(text).x))
		list_labels[row].rect_scale = Vector2(label_scale, label_scale)
		list_labels[row].rect_size = Vector2(238.0 / label_scale, 22)
		list_labels[row].add_color_override("font_color", GOLD if list_index == index else INK)
	count_label.text = "%02d  /  %02d" % [index + 1, _current_list().size()]
	name_label.text = _item_name(mode, item)
	var name_width = max(1.0, selected_font.get_string_size(name_label.text).x)
	var name_scale = min(1.05, 172.0 / name_width)
	name_label.rect_scale = Vector2(name_scale, name_scale)
	name_label.rect_size = Vector2(172.0 / name_scale, 30)
	detail_label.autowrap = true
	detail_label.rect_size = Vector2(172.0 / 0.92, 66)
	portrait_texture.visible = false
	asset_texture.visible = true
	if mode == 0:
		portrait_texture.visible = true
		portrait_texture.texture = load(item.get("portrait", ""))
		eyebrow_label.text = "CHARACTER PREVIEW"
		detail_label.text = "%s  /  %s" % [item.get("faction", "Unknown").to_upper(), item.get("id", "")]
		_update_actor(item, "")
	elif mode == 1:
		portrait_texture.visible = true
		portrait_texture.texture = load(uniforms[0].get("portrait", ""))
		eyebrow_label.text = "LIVE CLIP PREVIEW"
		detail_label.text = "chunk: " + str(get_node("/root/AssetLibrary").character_index.get(item, "").get_file())
		_update_actor(uniforms[0], item)
	elif mode == 2:
		asset_texture.texture = load(item.get("path", ""))
		asset_texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		eyebrow_label.text = "ORIGINAL HUD ATLAS"
		detail_label.text = "%s  ·  %s × %s px" % [item.get("tag", ""), item.get("width", 0), item.get("height", 0)]
		_update_actor(uniforms[0], "")
	else:
		var icon_path = item.get("icon", "")
		if icon_path == "":
			icon_path = "res://assets/ui/renders/weapons/" + item.get("id", "") + ".png"
		asset_texture.texture = load(icon_path) if ResourceLoader.exists(icon_path) else null
		eyebrow_label.text = "RECOVERED WEAPON"
		detail_label.text = item.get("id", "")
		_update_actor(uniforms[0], "", item)

func _item_name(category, item):
	if category == 0 or category == 3:
		return item.get("name", item.get("id", ""))
	if category == 1:
		return item
	return "%s  [%s]" % [item.get("tag", "unnamed"), item.get("path", "").get_file()]

func _update_actor(selected_uniform, clip, selected_weapon = null):
	if is_instance_valid(actor):
		remove_child(actor)
		actor.queue_free()
	actor = ActorScript.new()
	actor.automated = true
	actor.uniform = selected_uniform
	if selected_weapon == null:
		actor.weapon = weapons[0]
	else:
		actor.weapon = selected_weapon
	add_child(actor)
	actor.translation = Vector3(0, 0.04, 0)
	actor.rotation.y = PI
	actor.scale = Vector3.ONE * 0.92
	_brighten_preview(actor)
	if clip != "":
		actor.call_deferred("play_clip", clip, true)
	TexturePolicy.nearest(actor)

func _brighten_preview(node):
	if node is MeshInstance and node.mesh:
		for surface in range(node.mesh.get_surface_count()):
			var material = node.get_active_material(surface)
			if material is SpatialMaterial:
				material.albedo_color = Color(1.2, 1.2, 1.2, 1.0)
				material.emission_enabled = true
				material.emission = Color(0.24, 0.24, 0.24)
	for child in node.get_children():
		_brighten_preview(child)
