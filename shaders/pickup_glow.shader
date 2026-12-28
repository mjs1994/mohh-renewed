shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never;
uniform vec4 glow_color : hint_color = vec4(1.0);
void fragment() {
	float radius = length(UV * 2.0 - 1.0);
	float falloff = pow(max(0.0, 1.0 - radius), 2.0);
	ALBEDO = glow_color.rgb;
	ALPHA = glow_color.a * falloff * 0.28;
}
