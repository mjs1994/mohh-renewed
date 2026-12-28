extends Node
# Preserve the recovered glyph sheets, metrics and kerning in every display mode.
# Desktop menus get private atlas resources so filtering cannot affect HUD/name tags.
var fonts = {}
func _exit_tree(): fonts.clear()
static func load_font(path):
	var original=load(path)
	if OS.get_name() in ["Vita","PSVita","Switch"]: return original
	var cache=Engine.get_main_loop().get_root().get_node("MenuFonts").fonts
	if not cache.has(path):
		var font=original.duplicate()
		var textures=[]
		for i in range(original.get_texture_count()):
			var source=original.get_texture(i)
			var texture=ImageTexture.new()
			texture.create_from_image(source.get_data(),source.flags)
			textures.append(texture)
		font.set("textures",textures)
		cache[path]=font
	return cache[path]
func update_sampling(_smooth=false):
	# Keep the original pixel edges at every window size and display mode.
	for font in fonts.values():
		for i in range(font.get_texture_count()):
			var texture=font.get_texture(i)
			texture.flags=texture.flags&~Texture.FLAG_FILTER
