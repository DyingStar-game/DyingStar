// The ground of the biomes that wear grass (GrassKeeper sets the uniforms): under the blades, the dark litter the meadow shades,
// seen between them; farther and farther, the colour the meadow itself has from there, so that the last blades melt into the
// ground that goes on without them. Far away it hands over to the ground's own colour, the map's.
// Read by terrain_biome.gdshaderinc, on Nova's bodies, and by an Earth-like massif's foot (dm_earth.gdshader), which has no noise of
// the ground's: GRASS_OWN_NOISE gives it the terrain's two functions, for the same patches at the same place.
#ifdef GRASS_OWN_NOISE
float nova_hash(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float nova_noise(vec3 x, float period) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = nova_hash(mod(i, period));
	float n100 = nova_hash(mod(i + vec3(1, 0, 0), period));
	float n010 = nova_hash(mod(i + vec3(0, 1, 0), period));
	float n110 = nova_hash(mod(i + vec3(1, 1, 0), period));
	float n001 = nova_hash(mod(i + vec3(0, 0, 1), period));
	float n101 = nova_hash(mod(i + vec3(1, 0, 1), period));
	float n011 = nova_hash(mod(i + vec3(0, 1, 1), period));
	float n111 = nova_hash(mod(i + vec3(1, 1, 1), period));
	return mix(mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
	           mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y), f.z);
}
#endif
uniform sampler2D grass_floor : filter_nearest, repeat_disable;  // a variant a column: litter (a: share of the ground covered), meadow (a: light a blade lets through)
uniform vec3 grass_floor_m = vec3(0.0);  // the meadow's patches (m, 0: no grass on the body), from where the ground's own colour comes back, to where it is whole

// [param w], [param ids]: the chunk's variants and their weights there; [param at]: tri_pos; [param sun_up], [param ahead], [param down]: how
// high the sun stands, how straight one looks into it, and how straight one looks down (0..1).
// The colour seen there, and in a how much of the ground's own it covers.
vec4 grass_seen(vec3 albedo, vec4 w, vec4 ids, float dist, float slope, float over_sea, vec3 at, float sun_up, float ahead, float down) {
	float foot = length(fwidth(at));  // a pixel on the ground (m); taken before any branch
	if (grass_floor_m.x <= 0.0 || dist > grass_floor_m.z) {
		return vec4(0.0);
	}
	vec4 litter = vec4(0.0), stand = vec4(0.0);
	float w_in[4] = float[](w.x, w.y, w.z, w.w);
	float id_in[4] = float[](ids.x, ids.y, ids.z, ids.w);
	for (int i = 0; i < 4; i++) {
		int id = int(id_in[i] + 0.5);
		if (w_in[i] > 0.004 && id > 0) {
			vec4 l = texelFetch(grass_floor, ivec2(id, 0), 0);
			vec4 m = texelFetch(grass_floor, ivec2(id, 1), 0);
			litter += vec4(l.rgb * l.a, l.a) * w_in[i];
			stand += m * l.a * w_in[i];
		}
	}
	if (litter.a < 0.004) {
		return vec4(0.0);
	}
	litter.rgb /= litter.a;
	stand /= litter.a;
	float s = round(8192.0 / grass_floor_m.x) / 8192.0;  // tri_pos comes back every 8192 m
	float lush = nova_noise(at * s, 8192.0 * s) * 0.5 + nova_noise(at * s * 3.0, 8192.0 * s * 3.0) * 0.2
			+ nova_noise(at / 256.0 + 7.0, 32.0) * 0.3;
	// Its grain: the tufts, as long as a pixel is smaller than they are.
	float speck = (nova_noise(at, 8192.0) - 0.5) * (1.0 - smoothstep(0.3, 1.0, foot))
			+ (nova_noise(at * 0.25 + 3.0, 2048.0) - 0.5) * (1.0 - smoothstep(1.2, 4.0, foot));
	float afar = smoothstep(9.0, 90.0, dist);
	// The blades are lit from every side and through; the ground from above alone: what the first get over what it gets.
	float up = max(sun_up, 0.12);
	float lit = clamp((0.85 * (up + 0.25) / 1.25 + stand.a * 0.8 * (0.30 + 2.2 * ahead)) * 0.84 / up, 0.0, 2.6);
	vec3 far_seen = stand.rgb * lit * mix(vec3(1.14, 1.0, 0.84), vec3(0.74, 0.86, 0.66), smoothstep(0.25, 0.75, lush)) * (1.0 + 0.55 * speck);
	// From above one looks between the blades: part litter, and the blades in one another's shade; from the side, blades alone.
	// Less so from high up: the map's colour, which takes over there, knows nothing of it.
	float between = smoothstep(0.06, 0.55, down);
	far_seen *= 1.0 - 0.30 * between * (1.0 - 0.6 * smoothstep(200.0, 1500.0, dist));
	vec3 seen = mix(litter.rgb + albedo * 0.03, far_seen, max(afar, 0.75 * smoothstep(8.0, 40.0, dist) * between));
	float k = smoothstep(0.0, 0.75, litter.a) * smoothstep(0.66, 0.78, slope) * smoothstep(1.5, 2.3, over_sea) * 0.97
			* (1.0 - smoothstep(grass_floor_m.y, grass_floor_m.z, dist));
	return vec4(clamp(seen, vec3(0.0), vec3(1.0)), k);
}

void lay_grass_floor(inout vec3 albedo, inout float rough, inout float spec, vec4 w, vec4 ids, float dist, float slope, float over_sea,
		vec3 at, float sun_up, float ahead, float down) {
	vec4 grass = grass_seen(albedo, w, ids, dist, slope, over_sea, at, sun_up, ahead, down);
	albedo = mix(albedo, grass.rgb, grass.a);
	rough = mix(rough, 1.0, grass.a);
	spec = mix(spec, 0.15, grass.a);
}
