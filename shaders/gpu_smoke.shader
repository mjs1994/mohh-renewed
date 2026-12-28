shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, blend_mix;
// Vita background smoke without per-frame script: the same plume as smoke_puffs.gd (rise, growth, fade, colour), with every puff a
// pure function of its seed and TIME. All puffs share one colour, so drawing them unsorted gives the same picture.
// The puff shape is a small texture (smoke_puffs.gd gpu_material) because plumes can fill the screen.
uniform sampler2D shape;
const float LIFE = 8.0;
varying float puff_alpha;
void vertex() {
	float cycle = mod(TIME, 4096.0) / LIFE + COLOR.a;
	float turn = floor(cycle);
	float age = cycle - turn;
	float size = mix(1.6, 2.2, COLOR.g) * (1.0 + age * 2.5);
	float angle = (COLOR.b + fract(turn * 0.381966)) * 6.2831853;
	vec2 corner = (UV * 2.0 - 1.0) * size;
	vec2 spin = vec2(corner.x * cos(angle) - corner.y * sin(angle), corner.x * sin(angle) + corner.y * cos(angle));
	vec3 centre = vec3((COLOR.r - 0.5) * 1.2, 0.0, (fract(COLOR.r * 7.0 + COLOR.g) - 0.5) * 1.2) + vec3(0.30, 1.5, 0.0) * age * LIFE;
	VERTEX = centre + CAMERA_MATRIX[0].xyz * spin.x + CAMERA_MATRIX[1].xyz * spin.y; // the node is not rotated or scaled
	puff_alpha = 0.62 * min(age * 12.0, 1.0) * (1.0 - age);
}
void fragment() {
	ALBEDO = vec3(0.10, 0.105, 0.10);
	ALPHA = texture(shape, UV).a * puff_alpha;
}
