shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float edge = 0.88 + 0.08 * sin(atan(p.y, p.x) * 5.0 + UV.x * 8.0);
	float opacity = 1.0 - smoothstep(0.15, edge, r);
	ALBEDO = COLOR.rgb;
	ALPHA = opacity * COLOR.a;
}
