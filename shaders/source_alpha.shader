shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never;

uniform sampler2D source_texture : hint_albedo;
uniform float alpha_cutoff = 0.06470588;
uniform float surface_lift = 0.0;
uniform float camera_bias = 0.0;
uniform vec2 uv_offset = vec2(0.0);
uniform bool distance_fog_enabled = false;
uniform vec4 distance_fog_color : hint_color = vec4(0.57, 0.60, 0.56, 1.0);
uniform float distance_fog_begin = 12.0;
uniform float distance_fog_end = 125.0;
uniform float distance_fog_curve = 0.85;
varying float fog_distance;

void vertex() {
	VERTEX.y += surface_lift;
	vec4 view_position = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	fog_distance = length(view_position.xyz);
	// Grows with distance as the depth buffer gets coarser; a fixed few millimetres still flickered from about 50 m.
	view_position.xyz *= 1.0 - min(0.5, camera_bias * (0.4 + 1.0 / max(0.1, fog_distance)));
	POSITION = PROJECTION_MATRIX * view_position;
}

void fragment() {
	vec4 sample_color = texture(source_texture, UV + uv_offset) * COLOR;
	if (sample_color.a <= alpha_cutoff) {
		discard;
	}
	float fog = pow(clamp((fog_distance - distance_fog_begin) / max(1.0, distance_fog_end - distance_fog_begin), 0.0, 1.0), distance_fog_curve);
	ALBEDO = mix(sample_color.rgb, distance_fog_color.rgb, distance_fog_enabled ? fog : 0.0);
	ALPHA = sample_color.a;
}
