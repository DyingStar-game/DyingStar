shader_type spatial;
render_mode blend_premul_alpha, depth_draw_never, cull_disabled, unshaded, shadows_disabled, fog_disabled, skip_vertex_transform;

// The rain round the eye (RainFall): every instance is a drop drawn as the streak it leaves while the eye blinks, falling for ever
// through a box that goes with the eye; a drop that leaves by a side comes back by the other. Worked out in the planet's own axes,
// so the rain stays where it is while one walks or drives through it.
uniform vec3 box = vec3(24.0, 16.0, 24.0); // the box's sides (m)
uniform vec3 eye_at;        // where the eye is in the drops' lattice (shares of the box)
uniform vec3 blown;         // how far the wind has carried the rain (shares of the box)
uniform float fallen;       // how far a middling drop has fallen (m)
uniform vec3 up_dir;        // the planet's up at the eye
uniform vec3 wind;          // (m/s)
uniform vec3 eye_goes;      // the eye's own speed (m/s)
uniform mat3 to_view;       // the planet's axes in the camera's
uniform float speed = 8.0;  // a middling drop's fall (m/s)
uniform float wide = 0.0022; // a streak's width (m)
uniform float blink = 0.028; // how long the eye blends (s): the streaks' length
uniform vec3 light = vec3(0.3); // the light that comes from all round
uniform float strength = 1.0;
// The roofs over the eye (RainFall): a lattice of ROOF_M cells round it; r how high the first thing over a cell is (m, from the
// eye's own height datum), gb which cell it is.
uniform sampler2D roofs : filter_nearest, repeat_enable;
uniform vec3 roof_east;
uniform vec3 roof_north;
uniform vec3 roof_eye;      // the eye in that lattice (m east, north), its height over the datum (m)
const float ROOF_M = 1.5;
const float ROOF_SIDE = 32.0;
varying float fade;

vec4 own(uint n) {
	uvec4 v = uvec4(n, n * 7u + 3u, n * 13u + 5u, n * 29u + 11u) * 1664525u + 1013904223u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	v ^= v >> 16u;
	v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
	return vec4(v) / 4294967295.0;
}

void vertex() {
	vec4 h = own(uint(INSTANCE_ID));
	float quick = mix(0.72, 1.2, h.w);
	vec3 p = (fract(h.xyz + blown - up_dir * (fallen * quick) / box - eye_at) - 0.5) * box;
	vec3 goes = wind - up_dir * (speed * quick) - eye_goes;
	float v = length(goes);
	vec3 along = goes / max(v, 0.01);
	float away = length(p);
	vec3 side = normalize(cross(along, p) + vec3(1e-5));
	// never thinner than a pixel, or it is drawn as a row of dots: it pales instead (the projection's height is negative: upside down)
	float pixel = 2.0 * away / (abs(PROJECTION_MATRIX[1][1]) * VIEWPORT_SIZE.y);
	float w = max(wide, pixel * 1.7);
	vec3 edge = abs(p) / (box * 0.5);
	fade = strength * min(wide / w * 1.8, 1.0) * (1.0 - smoothstep(0.72, 1.0, max(edge.x, max(edge.y, edge.z)))) * smoothstep(0.9, 3.2, away);
	vec2 cell_at = vec2(dot(p, roof_east), dot(p, roof_north)) + roof_eye.xy;
	vec2 cell = floor(cell_at / ROOF_M);
	vec3 roof = texelFetch(roofs, ivec2(mod(cell, ROOF_SIDE)), 0).rgb;
	if (roof.g == cell.x && roof.b == cell.y && dot(p, up_dir) + roof_eye.z < roof.r) {
		fade = 0.0;  // under a roof
	}
	float len = clamp(v * blink, 0.06, 0.8);
	vec3 at = p + side * (VERTEX.x * w) + along * (VERTEX.y * len);
	VERTEX = fade > 0.002 ? to_view * at : vec3(0.0, 0.0, 10.0);
	NORMAL = vec3(0.0, 0.0, 1.0);
}

void fragment() {
	// a drop is a lens: brighter in its middle, darker along its sides
	float x = abs(UV.x - 0.5) * 2.0;
	float y = abs(UV.y - 0.5) * 2.0;
	float a = fade * (1.0 - x * x) * (1.0 - y * y) * 0.8;
	// what stands behind shows through it: it hides little and adds its own gleam
	ALBEDO = light * (mix(1.2, 0.7, x) * a);
	ALPHA = a * 0.03;
}
