// The inside of the mouth, on the Vitruvian's: its teeth, gums and tongue, told apart by their colour on the map. They
// are lit through the lips of an open mouth (shade_texture): the engine's shadows are too coarse to fall in there, and
// without that shade the molars shone as the front teeth do and the throat as the tip of the tongue.
// Colours and shades are what 520 photos of smiles and laughs show (FFHQ; see tools/character/face_survey/README.md).
shader_type spatial;
render_mode depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Colour map of the teeth, the gums and the tongue.
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
// Their relief (tangent-space normal map).
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap, repeat_disable;
// How much of the light outside gets here through the lips of an open mouth, 0 (dark) .. 1: R = as it smiles, its corners back round
// the teeth, G = as it opens otherwise (tools/character/skin_detail/bake_mouth_shade.py).
uniform sampler2D shade_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
// The least of it, 0..1: what the mouth's walls send one another.
uniform float shade_floor : hint_range(0.0, 1.0) = 0.14;
// What the map's teeth are multiplied by: painted, they were three quarters as bright again as a photo's.
uniform vec3 teeth_tint = vec3(0.47, 0.45, 0.51);
// What the map's tongue and gums are multiplied by, and how much of their red they keep, 0 (grey) .. 1 (as painted).
uniform vec3 flesh_tint = vec3(1.22, 1.2, 1.24);
uniform float flesh_saturation : hint_range(0.0, 1.0) = 0.6;
// What is left of the flesh's colour (rgb) and of the teeth's (a) in the mouth of the darkest skin, 0..1: beside a dark
// skin, a light one's tongue glowed.
uniform vec4 dark_skin = vec4(0.52, 0.42, 0.42, 0.8);
// How far teeth are from one person to another, 0 (all the same) .. 1, and how much an old person's have yellowed.
uniform float teeth_spread : hint_range(0.0, 1.0) = 0.35;
uniform float teeth_age : hint_range(0.0, 1.0) = 0.5;
// Roughness of the wet teeth and of the tongue's skin, 0..1: lower = sharper glints.
uniform float teeth_roughness : hint_range(0.0, 1.0) = 0.28;
uniform float flesh_roughness : hint_range(0.0, 1.0) = 0.42;
// Strength of their reflections, 0..1.
uniform float specular_level : hint_range(0.0, 1.0) = 0.45;

// ── Per avatar (HumanAppearance; see human_skin.gdshader and human_skin_detail.gdshaderinc) ─────────────────────────
// x = skin tone (0 light .. 1 dark), z = the wrinkles of age, 0..1.
instance uniform vec4 skin_look : instance_index(8) = vec4(0.2, 0.5, 0.0, 0.5);
// z = this person's own number, 0..1.
instance uniform vec4 skin_marks : instance_index(13) = vec4(0.3, 0.3, 0.0, 0.0);
// x = how much the face smiles now, 0..1.
instance uniform vec4 face_motion : instance_index(14) = vec4(0.0);

// What a tooth loses from the whitest to the yellowest of a shade guide (linear): blue first.
const vec3 YELLOWED = vec3(0.88, 0.77, 0.58);

void fragment() {
	vec3 albedo = texture(albedo_texture, UV).rgb;
	float tooth = smoothstep(0.5, 0.68, albedo.g / max(albedo.r, 1e-3));
	vec2 let_in = texture(shade_texture, UV).rg;
	float shade = mix(shade_floor, 1.0, mix(let_in.g, let_in.r, clamp(face_motion.x, 0.0, 1.0)));
	float yellow = clamp(fract(skin_marks.z * 7.31) * teeth_spread + skin_look.z * teeth_age, 0.0, 1.0);
	vec3 teeth = albedo * teeth_tint * mix(vec3(1.0), YELLOWED, yellow);
	vec3 flesh = mix(vec3(dot(albedo, vec3(0.2126, 0.7152, 0.0722))), albedo, flesh_saturation) * flesh_tint;
	vec4 dark = mix(vec4(1.0), dark_skin, smoothstep(0.3, 0.9, skin_look.x));
	teeth *= dark.a;
	flesh *= dark.rgb;
	ALBEDO = mix(flesh, teeth, tooth);
	AO = shade;
	AO_LIGHT_AFFECT = 1.0;
	NORMAL_MAP = texture(normal_texture, UV).rgb;
	ROUGHNESS = mix(flesh_roughness, teeth_roughness, tooth);
	SPECULAR = specular_level * shade;
}
