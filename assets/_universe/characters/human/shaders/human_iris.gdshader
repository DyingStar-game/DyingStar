// The iris, on the Vitruvian eye: a disc set back behind the cornea (real geometry: the parallax is free).
// The map is one painted iris; a person's eye colour recolours it, its fibres kept as shading.
shader_type spatial;
render_mode depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// The iris' fibres (colour map; its luminance is what is kept).
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Relief of the fibres (tangent-space normal map).
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap, repeat_disable;
// Mean linear luminance of the map's iris ring: a texel at it shows the eye colour as chosen.
uniform float fibre_luminance : hint_range(0.001, 1.0) = 0.07;
// Darkening of the iris' outer rim (the limbal ring), 0..1.
uniform float limbal_ring : hint_range(0.0, 1.0) = 0.7;
// Brightness of the iris against the chosen colour: it sits in the socket's shade (see human_eye.gdshader
// socket_light). Measured on 2 582 FFHQ eyes, an iris is ~0.1 times as bright as the skin under the eye.
uniform float brightness : hint_range(0.0, 4.0) = 1.1;
// How much of the chosen colour's saturation the iris keeps, 0 (grey) .. 1 (as chosen). The cornea in front of
// it mirrors the whole room, which washes every real iris: on the same FFHQ eyes, a brown iris is 1.9 times as
// red as green, where the chosen colours alone give 4.
uniform float saturation : hint_range(0.0, 1.0) = 0.5;
// The upper lid's and the lashes' shade on the top of the iris, 0..1 (how dark at its upper rim).
uniform float lid_shade : hint_range(0.0, 1.0) = 0.6;

// How much the cornea gathers a light from the side onto the far side of the iris, 0..1: lit from the left, an
// iris is brighter on its right and darker under the rim on its left. What gives an eye its depth in the sun.
uniform float caustic : hint_range(0.0, 1.0) = 0.5;

// ── Per avatar (HumanAppearance) ────────────────────────────────────────────────────────────────────
// Linear eye colour. Index 10: the characters own 8..10 (see human_skin.gdshader).
instance uniform vec3 eye_colour : instance_index(10) = vec3(0.2, 0.1, 0.04);

// Which way the iris' rim is from here, in view space, times how far out (0 at the pupil's centre, 1 at the rim).
varying vec3 outward;

void fragment() {
	vec3 fibres = texture(albedo_texture, UV).rgb;
	float shade = clamp(dot(fibres, vec3(0.2126, 0.7152, 0.0722)) / fibre_luminance, 0.0, 3.0);
	float r = length(UV - vec2(0.5)) * 2.0;
	vec3 colour = mix(vec3(dot(eye_colour, vec3(0.2126, 0.7152, 0.0722))), eye_colour, saturation);
	ALBEDO = colour * shade * brightness * mix(1.0, 1.0 - limbal_ring, smoothstep(0.72, 0.98, r));
	ALBEDO *= mix(1.0, 1.0 - lid_shade, smoothstep(0.55, 0.05, UV.y));
	NORMAL_MAP = texture(normal_texture, UV).rgb;
	ROUGHNESS = 0.45;
	SPECULAR = 0.3;
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	vec3 across = cross(dpdy, NORMAL);
	vec3 along = cross(NORMAL, dpdx);
	vec3 grown = (dFdx(r) * across + dFdy(r) * along) * sign(dot(dpdx, across));
	outward = dot(grown, grown) > 1e-16 ? normalize(grown) * min(r, 1.0) : vec3(0.0);
}

// The iris lies under the cornea's water: no shine of its own (the tear film's is human_eye_wet.gdshader), and
// the light a lamp gives it leans to the side away from the lamp.
void light() {
	float n_l = max(dot(NORMAL, LIGHT), 0.0);
	DIFFUSE_LIGHT += LIGHT_COLOR * ATTENUATION * (n_l / PI) * max(1.0 - caustic * dot(outward, LIGHT), 0.0);
}
