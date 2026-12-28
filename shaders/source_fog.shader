shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_opaque;
uniform sampler2D source_texture : hint_albedo;
uniform vec4 source_color : hint_color = vec4(1.0);
uniform bool use_texture = true;
uniform bool use_vertex_color = true;
uniform vec2 uv_scale = vec2(1.0);
uniform vec2 uv_offset = vec2(0.0);
uniform float alpha_cutoff = 0.0;
uniform bool distance_fog_enabled = false;
uniform vec4 distance_fog_color : hint_color = vec4(0.57, 0.60, 0.56, 1.0);
uniform float distance_fog_begin = 12.0;
uniform float distance_fog_end = 125.0;
uniform float distance_fog_curve = 0.85;
varying float fog_distance;
void vertex() {
	fog_distance = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
}
void fragment() {
	vec4 sample_color = source_color;
	if (use_texture) { sample_color *= texture(source_texture, UV * uv_scale + uv_offset); }
	if (use_vertex_color) { sample_color *= COLOR; }
	if (sample_color.a <= alpha_cutoff) { discard; }
	float fog = pow(clamp((fog_distance - distance_fog_begin) / max(1.0, distance_fog_end - distance_fog_begin), 0.0, 1.0), distance_fog_curve);
	ALBEDO = mix(sample_color.rgb, distance_fog_color.rgb, distance_fog_enabled ? fog : 0.0);
}
