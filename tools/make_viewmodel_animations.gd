extends SceneTree
# Builds arms_anims.scn beside each gun's arms.glb: its first-person animations without the arms mesh and textures.
# The mesh is kept from the first gun (asset_library.viewmodel_arms), so the others only need these; reading the whole
# file for them took about 600 ms a gun on the Vita.
#
# Run: godot --path . --no-window --script res://tools/make_viewmodel_animations.gd

func _init():
	var dir = Directory.new()
	var made = 0
	var failures = []
	dir.open("res://assets/animated")
	dir.list_dir_begin(true, true)
	var folder = dir.get_next()
	while folder != "":
		var source = "res://assets/animated/%s/arms.glb" % folder
		if dir.current_is_dir() and ResourceLoader.exists(source):
			var scene = load(source).instance()
			var player = scene.find_node("AnimationPlayer", true, false)
			var root = Node.new()
			root.name = "ViewmodelAnimations"
			var copy = AnimationPlayer.new()
			copy.name = "AnimationPlayer"
			root.add_child(copy)
			copy.owner = root
			# Detached copies: saving the imported ones would make the file depend on arms.glb again.
			if player:
				for name in player.get_animation_list(): copy.add_animation(name, player.get_animation(name).duplicate())
			var packed = PackedScene.new()
			var error = packed.pack(root)
			if error == OK: error = ResourceSaver.save("res://assets/animated/%s/arms_anims.scn" % folder, packed, ResourceSaver.FLAG_COMPRESS)
			if error != OK or not player: failures.append(folder)
			else: made += 1
			scene.free()
			root.free()
		folder = dir.get_next()
	print("VIEWMODEL_ANIMS made ", made, " failed ", failures)
	quit(0 if made > 0 and failures.empty() else 1)
