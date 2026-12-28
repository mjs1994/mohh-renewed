shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
uniform float brightness = 0.0;
uniform bool distance_fog_enabled = false;
uniform vec4 distance_fog_color : hint_color;
uniform float distance_fog_begin = 12.0;
uniform float distance_fog_end = 125.0;
uniform float distance_fog_curve = 0.85;
varying float fog_distance;
void vertex() { fog_distance = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz); }
void fragment() {
	float fog = pow(clamp((fog_distance-distance_fog_begin)/max(1.0,distance_fog_end-distance_fog_begin),0.0,1.0),distance_fog_curve);
	ALBEDO = vec3(brightness * (distance_fog_enabled ? 1.0-fog : 1.0));
}
