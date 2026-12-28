shader_type spatial;
render_mode unshaded, blend_mul, depth_draw_never, cull_disabled;
uniform sampler2D hole_texture : hint_albedo;
void fragment() {
	vec4 mark = texture(hole_texture, UV);
	// Multiplication needs white at transparent texels; alpha alone is not neutral.
	float coverage = clamp(mark.a * 1.8, 0.0, 1.0);
	ALBEDO = mix(vec3(1.0), mark.rgb * 0.28, coverage);
	ALPHA = 1.0;
}
