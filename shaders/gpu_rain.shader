shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
// Console rain without per-frame script: each streak's position is a pure function
// of its seed and TIME, wrapped around the camera so the rain stays world-anchored.
const vec3 RAIN_VELOCITY = vec3(3.48, -13.0, 0.0);
varying float streak_alpha;
void vertex() {
	vec3 cam = CAMERA_MATRIX[3].xyz;
	float t = mod(TIME, 4096.0);
	vec3 rel = COLOR.rgb * vec3(193.0, 131.0, 177.0) + RAIN_VELOCITY * t - cam;
	rel.x = mod(rel.x + 9.0, 18.0) - 9.0;
	rel.z = mod(rel.z + 9.0, 18.0) - 9.0;
	rel.y = mod(rel.y + 12.0, 24.0) - 12.0;
	vec3 bottom = cam + rel;
	vec3 side = CAMERA_MATRIX[0].xyz * 0.007;
	vec3 streak = normalize(RAIN_VELOCITY) * 0.42;
	VERTEX = bottom + side * UV.x - streak * UV.y; // the node sits at the world origin
	float d = length(rel);
	streak_alpha = d < 0.8 ? 0.0 : 0.24 * clamp((d - 0.8) / 2.0, 0.0, 1.0);
}
void fragment() {
	ALBEDO = vec3(0.7, 0.75, 0.8);
	ALPHA = streak_alpha;
}
