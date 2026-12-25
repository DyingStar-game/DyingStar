// The white of the eye, on the Vitruvian eye: the sclera painted with its veins, and the cornea cut out of
// it -- the black disc at the centre of the map -- so the iris, set back behind it, shows through. The wet
// shine over both is human_eye_wet.gdshader, drawn as this material's next pass.
shader_type spatial;
render_mode depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx, sss_mode_skin;

// Sclera colour; the cornea is its black centre.
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Relief of the sclera (tangent-space normal map).
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap, repeat_disable;
// Roughness of the eye's surface under the tear film, 0..1.
uniform float roughness_base : hint_range(0.0, 1.0) = 0.3;
// Scattering in the sclera, 0..1: softens the white so it does not look painted.
uniform float sss_strength : hint_range(0.0, 1.0) = 0.25;
// Shade the lids and lashes cast on the eye, 0..1: how dark the white gets away from the iris.
uniform float lid_shadow : hint_range(0.0, 1.0) = 0.55;
// Whiteness: the painted sclera is pink with veins; this pulls it towards white, 0..1. A real white of the
// eye is warmer than the skin around it is (FFHQ, face_survey/eye_measure.py): little or none.
uniform float whiten : hint_range(0.0, 1.0) = 0.0;
// The cornea's width against the hole painted in the map: 0.86 brings it from 13.6 to 11.7 mm, a real iris' width.
uniform float cornea_scale : hint_range(0.5, 1.0) = 0.86;
// The white's own hue over the map's grey. Beside the skin under it, photos' is far less red, and a little bluer (FFHQ, 1 938
// faces of every origin: ln(red/green) 0.35 under fair skin's, 0.6 under dark skin's): redder than this, it is a salmon.
uniform vec3 tint = vec3(1.05, 1.0, 0.96);
// How much stronger than painted the veins are, 0 (as painted) .. 2: at the size an eye is seen, the map's vanish.
uniform float veins : hint_range(0.0, 4.0) = 1.2;
// The socket's shade, 0..1: the brow, the lids and the nose hide most of the sky (and often the sun) from the
// eye, which the engine's shadows and SSAO are too coarse to catch. Measured on 2 582 FFHQ eyes, the lit
// white of the eye is 0.75-1.1 times as bright as the skin under it (not brighter).
uniform float socket_light : hint_range(0.0, 1.0) = 0.54;
// The upper lid's shade on the eye under it, 0..1 (how dark at the lid), and the lower lid's: an eye evenly lit
// from lid to lid is a glass ball set in the face. Laid by how much the eye's surface faces up or down -- the
// lids hide what faces further.
uniform float upper_lid_shade : hint_range(0.0, 1.0) = 0.45;
uniform float lower_lid_shade : hint_range(0.0, 1.0) = 0.15;

// Where the white meets the iris (the limbus), same scale as the map's radius: the cornea's rim, and how much further out
// the white is all white. A real one melts into the iris over about a millimetre; cut clean, the iris was a sticker.
uniform float cornea_rim : hint_range(0.0, 1.0) = 0.224;
uniform float limbus : hint_range(0.0, 0.2) = 0.065;
// How bright the limbus is on its inner side beside the chosen colour of the iris (whose own rim is as dark).
uniform float limbus_brightness : hint_range(0.0, 2.0) = 0.45;

// Linear eye colour (see human_iris.gdshader).
instance uniform vec3 eye_colour : instance_index(10) = vec3(0.2, 0.1, 0.04);

varying float facing_up;

void vertex() {
	facing_up = NORMAL.y;
}

void fragment() {
	vec2 from_axis = UV - vec2(0.5);
	float r = length(from_axis) * 2.0;
	vec2 uv = vec2(0.5) + from_axis / mix(cornea_scale, 1.0, smoothstep(0.25, 0.7, r));
	vec4 texel = texture(albedo_texture, uv);
	float cover = smoothstep(0.02, 0.09, max(texel.r, max(texel.g, texel.b)));
	ALPHA = cover;
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	// (the painted map against itself blurred: what is darker than its surroundings is a vein; not by the cornea's edge)
	vec3 around = textureLod(albedo_texture, uv, 5.0).rgb;
	texel.rgb *= mix(vec3(1.0), pow(clamp(texel.rgb / max(around, vec3(1e-3)), vec3(0.3), vec3(1.15)), vec3(veins)), smoothstep(0.42, 0.55, r));
	vec3 white = tint * mix(texel.rgb, vec3(dot(texel.rgb, vec3(0.3333))) * vec3(1.02, 1.0, 0.98), whiten);
	float lids = mix(1.0, 1.0 - upper_lid_shade, smoothstep(0.02, 0.42, facing_up))
			* mix(1.0, 1.0 - lower_lid_shade, smoothstep(-0.2, -0.5, facing_up));
	// Towards the cornea the white is as dark as the map's own edge, and no darker: black, it drew the iris an outline.
	white = max(white, vec3(0.045, 0.036, 0.031));
	white *= socket_light * mix(1.0, 1.0 - lid_shadow, smoothstep(0.35, 0.95, r));
	float eye_lum = max(dot(eye_colour, vec3(0.2126, 0.7152, 0.0722)), 1e-3);
	vec3 iris_edge = mix(vec3(eye_lum), eye_colour, 0.3) * limbus_brightness * pow(eye_lum / 0.02, -0.21);
	float all_white = smoothstep(cornea_rim - 0.2 * limbus, cornea_rim + limbus, r);
	ALBEDO = mix(iris_edge, white, all_white) * lids;
	NORMAL_MAP = texture(normal_texture, uv).rgb;
	NORMAL_MAP_DEPTH = 0.5;
	ROUGHNESS = roughness_base;
	SPECULAR = 0.25;
	// (scattered, the white's light would fill the limbus up again)
	SSS_STRENGTH = sss_strength * all_white * all_white;
}
