shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_add;
uniform sampler2D sprite_texture;
void vertex() {
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION.z = min(POSITION.z, POSITION.w);
}
void fragment() {
	vec4 sprite = texture(sprite_texture, UV);
	ALBEDO = sprite.rgb * COLOR.rgb;
	ALPHA = sprite.a * COLOR.a;
}
