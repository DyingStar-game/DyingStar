// The iris and its pupil, on the Vitruvian eye: a disc set back behind the cornea (real geometry: the parallax is
// free), and the pupil's own, further back, whose map goes on where the iris' stops. The map is one painted iris; a
// person's eye colour recolours it. The mesh is wider than an iris is: the map is drawn in to RIM's size and the white
// of the eye (human_eye.gdshader cornea_scale) covers the rest.
shader_type spatial;
render_mode depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// The iris' fibres (colour map: its luminance is their shading, its hue how the fibres and the ring round the pupil differ).
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Relief of the fibres (tangent-space normal map).
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap, repeat_disable;
// Mean linear luminance of the map's iris ring: a texel at it shows the eye colour as chosen.
uniform float fibre_luminance : hint_range(0.001, 1.0) = 0.056;
// Contrast of the fibres, 0 (a plain disc) .. 1 (as painted). Photos' irises are close to even: a painted one, seen from
// where a face is, is a disc of salt and pepper.
uniform float fibre_contrast : hint_range(0.0, 1.0) = 0.55;
// How much of the map's own changes of hue the iris takes, 0..1: the browner ring round the pupil, the yellower fibres.
// Nearly every pale eye has them; one hue all over is a doll's.
uniform float fibre_hue : hint_range(0.0, 1.0) = 0.55;
// Where the iris ends on the mesh, from the axis (0) to the disc's edge (1, some 8.4 mm): 0.69 is a radius of 5.9 mm, a
// real iris being 11.7 mm wide. The whole mesh showed an eye half as wide as its opening where photos' are 0.43.
uniform float rim : hint_range(0.3, 1.0) = 0.69;
// The pupil's edge at rest, same scale: 0.18 is 3.6 mm wide. face_motion.z widens or narrows it by up to pupil_play.
uniform float pupil : hint_range(0.05, 0.5) = 0.18;
uniform float pupil_play : hint_range(0.0, 0.2) = 0.09;
// How much lighter the iris is towards its rim than the map has it by the pupil: people's are darkest round the pupil and lightest a
// little before their edge, where the map's was darkest (FFHQ's bare eyes, 2026-12-27).
uniform float rim_light : hint_range(0.5, 3.0) = 2.1;
// Darkening of the iris' outer rim (the limbal ring), 0..1.
uniform float limbal_ring : hint_range(0.0, 1.0) = 0.3;
// Brightness of the iris against the chosen colour: it sits in the socket's shade (see human_eye.gdshader
// socket_light). Beside the skin under the eye, a brown iris is 0.08 as bright and a pale one 0.15 (48 FFHQ faces and
// ours made from them): the pale ones, half as bright again as that, shone. brightness is a brown one's by its
// pupil, evenness how much less a pale one gets.
uniform float brightness : hint_range(0.0, 4.0) = 0.56;
uniform float evenness : hint_range(0.0, 1.0) = 0.21;
// How much of the chosen colour's saturation the iris keeps, 0 (grey) .. 1 (as chosen). The cornea in front of
// it mirrors the whole room, which washes every real iris: on the same faces, a brown iris is 1.9 times as red as
// green, where the chosen colours alone give 4.
uniform float saturation : hint_range(0.0, 1.0) = 0.3;
// How much warmer than chosen, 0..0.5: a pale eye is a grey one with amber in it, seldom sky blue (red over green 1.1 in
// photos, 0.87 as chosen).
uniform float warmth : hint_range(0.0, 0.5) = 0.1;
// The upper lid's and the lashes' shade on the top of the iris, 0..1 (how dark at its upper rim).
uniform float lid_shade : hint_range(0.0, 1.0) = 0.66;

// How much the cornea gathers a light from the side onto the far side of the iris, 0..1: lit from the left, an
// iris is brighter on its right and darker under the rim on its left. What gives an eye its depth in the sun.
uniform float caustic : hint_range(0.0, 1.0) = 0.5;

// ── Per avatar (HumanAppearance) ────────────────────────────────────────────────────────────────────
// Linear eye colour. Index 10: the characters own 8..15 (see human_skin.gdshader).
instance uniform vec3 eye_colour : instance_index(10) = vec3(0.2, 0.1, 0.04);
// What moves on the face: here z, the pupil, from -1 (a pinpoint, in the sun) through 0 (at rest) to 1 (wide open).
instance uniform vec4 face_motion : instance_index(14) = vec4(0.0);

// The map's pupil and iris edges, from its centre (0) to its side (1), and how red its iris is on average (red over
// green, linear). A hue is told by that alone, and given from amber to grey-blue: the map's own blue is mauve by the pupil.
const vec2 MAP_RING = vec2(0.235, 0.93);
const float MAP_RED = 2.2;
const vec3 AMBER = vec3(0.55, 0.0, -0.9);
// Linear luminance of a brown iris' colour (CharacterAppearance.EYE_TINTS).
const float BROWN = 0.02;
// What a pupil shows of the room the cornea mirrors: no photo's is quite black.
const float PUPIL_VEIL = 0.0025;

// Which way the iris' rim is from here, in view space, times how far out (0 at the pupil's centre, 1 at the rim).
varying vec3 outward;

void fragment() {
	vec2 from_axis = UV - vec2(0.5);
	float r = length(from_axis) * 2.0;
	float hole = pupil + pupil_play * clamp(face_motion.z, -1.0, 1.0);
	// The fibres stretch and gather between the pupil and the rim, as they do.
	float across_iris = (r - hole) / max(rim - hole, 1e-3);
	vec2 uv = vec2(0.5) + from_axis * (mix(MAP_RING.x, MAP_RING.y, clamp(across_iris, 0.0, 1.1)) / max(r, 1e-3));
	vec3 fibres = texture(albedo_texture, uv).rgb;
	float lum = max(dot(fibres, vec3(0.2126, 0.7152, 0.0722)), 1e-4);
	float shade = pow(clamp(lum / fibre_luminance, 0.02, 3.0), fibre_contrast);
	vec3 hue = exp(AMBER * fibre_hue * clamp(log(fibres.r / max(fibres.g, 1e-4) / MAP_RED), -0.6, 0.9));
	float eye_lum = max(dot(eye_colour, vec3(0.2126, 0.7152, 0.0722)), 1e-3);
	vec3 colour = mix(vec3(eye_lum), eye_colour, saturation) * vec3(1.0 + warmth, 1.0, 1.0 - warmth) * hue;
	colour *= pow(eye_lum / BROWN, -evenness);
	float out_there = r / rim;
	ALBEDO = colour * shade * brightness * mix(1.0, rim_light, smoothstep(0.4, 0.9, out_there)) * mix(1.0, 1.0 - limbal_ring, smoothstep(0.78, 1.0, out_there));
	ALBEDO *= mix(1.0, 1.0 - lid_shade, smoothstep(-0.4, 0.9, (0.5 - UV.y) * 2.0 / rim));
	ALBEDO = mix(vec3(PUPIL_VEIL), ALBEDO, smoothstep(-0.06, 0.06, across_iris));
	NORMAL_MAP = texture(normal_texture, uv).rgb;
	ROUGHNESS = 0.45;
	SPECULAR = 0.3 * smoothstep(-0.05, 0.05, across_iris);
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	vec3 across = cross(dpdy, NORMAL);
	vec3 along = cross(NORMAL, dpdx);
	vec3 grown = (dFdx(r) * across + dFdy(r) * along) * sign(dot(dpdx, across));
	outward = dot(grown, grown) > 1e-16 ? normalize(grown) * min(out_there, 1.0) : vec3(0.0);
}

// The iris lies under the cornea's water: no shine of its own (the tear film's is human_eye_wet.gdshader), and
// the light a lamp gives it leans to the side away from the lamp.
void light() {
	float n_l = max(dot(NORMAL, LIGHT), 0.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * (n_l / PI) * max(1.0 - caustic * dot(outward, LIGHT), 0.0);
}
