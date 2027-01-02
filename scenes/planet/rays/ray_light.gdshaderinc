// What a material does to be lit by the rays (RayLight). RayMaterials adds RAY_LIT at the end of every lit material's fragment(), on the
// card only; a plant, which has a light of its own under the trees, calls these itself (foliage.gdshader).
// It takes the place of the engine's own light from all round: what follows, how much of it shows on metal and in a reflection, stays the
// engine's, as do the sun, the lamps and their shadows. Only Forward+ throws rays: elsewhere the share is 0.
#if CURRENT_RENDERER == RENDERER_FORWARD_PLUS
global uniform sampler2D ray_light : filter_nearest, repeat_disable;  // the light that comes to each pixel from all round
global uniform vec4 ray_light_ends;  // x, y: from where to where the game's own light takes over (m), z: how much of a forest stands there, w: their share

// How much of this pixel the rays light, 0..1. None while the option is off, nor in another view than the one they were thrown for (a
// reflection, a screen): its size is not the same.
float ray_share(vec4 at, vec2 view) {
	return view == vec2(textureSize(ray_light, 0)) ? ray_light_ends.w * (1.0 - smoothstep(ray_light_ends.x, ray_light_ends.y, 1.0 / at.w)) : 0.0;
}

float ray_forest() { return ray_light_ends.z; }

// Under a forest, the light found times this: with it a forest is as bright as with the game's own light, so that no player sees better.
const float RAY_FOREST_GAIN = 1.75;

vec3 ray_found(vec4 at, float share) {
	return share > 0.0 ? texelFetch(ray_light, ivec2(at.xy), 0).rgb * mix(1.0, RAY_FOREST_GAIN, ray_forest()) : vec3(0.0);
}

// A matte thing sends [found] back, one that shines mirrors it. A plant emits its light itself (RAY_LIGHT): the engine gives it none.
#define RAY_LIGHT(share, found) IRRADIANCE = vec4(0.0, 0.0, 0.0, share); RADIANCE = vec4(found, share);
#define RAY_LIT { \
	float ray_part = ray_share(FRAGCOORD, VIEWPORT_SIZE); \
	vec4 ray_lit = vec4(ray_found(FRAGCOORD, ray_part), ray_part); \
	IRRADIANCE = ray_lit; \
	RADIANCE = ray_lit; }
#else
float ray_share(vec4 at, vec2 view) { return 0.0; }
float ray_forest() { return 0.0; }
vec3 ray_found(vec4 at, float share) { return vec3(0.0); }
#define RAY_LIGHT(share, found)
#define RAY_LIT
#endif
