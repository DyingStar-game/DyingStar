shader_type spatial;
// The water of the rivers (RiverWater): the sea's own optics (sea_common: Fresnel, the sky it mirrors, the sun's glint, the bed seen
// through it) over a surface that runs. Drawn like the sea's technique A (sea_refraction): after the air of the scene, alpha 1, with its own air.
//
// Near the eye the surface, the current and the foam are the simulation's (RiverFlow, river_flow_step.glsl); past its planes the river's
// own: the current its mesh carries, white where it falls. From afar the banks are drawn by a coarser ground than the river's bed: the
// water is then brought forward along the eye's rays (never moved on the screen) and cut at its own edge instead of the ground's.
//
// A marsh (MarshCore) comes as a river whose slope is under 0: still water with a little mud in it, over a bed of mud.
//
// Per vertex (RiverNetNative.Water): UV (side in half widths, metres along), UV2 (depth, half width, m), CUSTOM0 (current m/s, planet
// frame; the water's share), CUSTOM1 (slope, speed on the axis, how much it boils under a fall; under 0: a mouth, -1 less the
// kilometres from the shore).
render_mode blend_mix, depth_draw_always, cull_back;

#include "res://assets/_universe/environment/terrain/sea_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"
#include "res://scenes/planet/clouds/cloud_shade.gdshaderinc"
#include "res://scenes/planet/rivers/river_plume.gdshaderinc"

uniform sampler2D river_screen : hint_screen_texture, filter_linear;
uniform sampler2D river_depth_texture : hint_depth_texture, filter_nearest;

group_uniforms simulation;
// The simulation's planes, finest first: the state (surface m, current m/s along the axes, foam), the bed and the river's level; where each
// stands on the axes (m) and its side (0: off).
uniform sampler2D river_flow0 : filter_linear, repeat_disable;
uniform sampler2D river_flow1 : filter_linear, repeat_disable;
uniform vec3 river_at0 = vec3(0.0);
uniform vec3 river_at1 = vec3(0.0);
uniform vec3 river_e1 = vec3(1.0, 0.0, 0.0);
uniform vec3 river_e2 = vec3(0.0, 0.0, 1.0);
group_uniforms;

group_uniforms river;
// The silt it carries, as scattering (1/m), for a stream and for a great river.
uniform vec2 river_silt = vec2(0.10, 0.85);
// How steep its ripples are (1: a natural river).
uniform float river_ripples : hint_range(0.0, 3.0) = 1.0;
// How high the sea's waves stand over its level (m).
uniform float river_sea_waves = 0.5;
// A marsh's water: what it takes from the light and what the mud in it sends back (1/m).
uniform vec3 marsh_absorption = vec3(0.42, 0.24, 0.52);
uniform vec3 marsh_mud = vec3(0.074, 0.074, 0.037);
// The forest round a marsh, as its water mirrors it: its colour against the sky's light, and between which heights (sine) the sky opens over it.
uniform vec3 marsh_trees = vec3(0.17, 0.21, 0.085);
uniform vec2 marsh_open = vec2(0.32, 0.78);
// The same of a lake (a marsh with a depth): dark and clear, and wide enough for the sky to come down to the trees across.
uniform vec3 lake_absorption = vec3(0.78, 0.58, 1.15);
uniform vec3 lake_mud = vec3(0.016, 0.018, 0.009);
uniform vec3 lake_trees = vec3(0.115, 0.135, 0.050);
uniform vec2 lake_open = vec2(0.10, 0.30);
group_uniforms;

// From the axes' origin to this stretch's centre (m, planet frame).
instance uniform vec3 river_off : instance_index(9);

// A shader has 32 varyings at most and the engine's and the sea's own take them all: the river's travel in those that only the sea's
// surface (sea_surface) and its shell read, which this shader never calls. The depth is sea_depth.
#define RIVER_CURRENT sea_grad
#define RIVER_SIDE sea_beach.x
#define RIVER_HALF sea_beach.y
#define RIVER_SHARE sea_shore_depth
#define RIVER_SLOPE sea_drawn_h
#define RIVER_BOIL sea_lift


// The simulation at [param at] (m on the axes): its state, and in [param on] how much of it holds there.
vec4 river_sim(vec2 at, out float on, out float texel) {
	on = 0.0;
	texel = 1.0;
	vec4 s = vec4(0.0);
	if (river_at1.z > 0.0) {
		vec2 q = (at - river_at1.xy) / river_at1.z;
		float k = 1.0 - smoothstep(0.40, 0.47, max(abs(q.x), abs(q.y)));
		if (k > 0.0) {
			s = textureLod(river_flow1, q + 0.5, 0.0);
			on = k;
			texel = river_at1.z / 512.0;
		}
	}
	if (river_at0.z > 0.0) {
		vec2 q = (at - river_at0.xy) / river_at0.z;
		float k = 1.0 - smoothstep(0.38, 0.47, max(abs(q.x), abs(q.y)));
		if (k > 0.0) {
			s = mix(s, textureLod(river_flow0, q + 0.5, 0.0), k);
			on = max(on, k);
			texel = mix(texel, river_at0.z / 512.0, k);
		}
	}
	return s;
}


// How wide (half, m) a river is at least drawn at [param dist] m.
float river_least(float dist, mat4 projection, float height) {
	return 1.2 * dist / (abs(projection[1][1]) * height);
}


// 0 where the ground cuts the water .. 1 where the water cuts itself.
float river_far(float dist) {
	return smoothstep(350.0, 1100.0, dist);
}


void vertex() {
	RIVER_SIDE = UV.x;
	RIVER_HALF = UV2.y;
	RIVER_CURRENT = CUSTOM0.xyz;
	RIVER_SHARE = CUSTOM0.w;
	RIVER_SLOPE = CUSTOM1.x;
	RIVER_BOIL = CUSTOM1.z;
	vec3 rel = river_off + VERTEX;
	vec2 plane = vec2(dot(rel, river_e1), dot(rel, river_e2));
	float dist = length((MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz);
	// The simulation's surface, where the mesh is fine enough to show it.
	float on, texel;
	vec4 s = river_sim(plane, on, texel);
	VERTEX += NORMAL * (s.r * on * (1.0 - smoothstep(60.0, 180.0, dist)) * CUSTOM0.w);
	// Under a fall the pool heaves.
	if (RIVER_BOIL > 0.02 && dist < 400.0) {
		vec3 p = chunk_origin_mod + VERTEX;
		VERTEX += NORMAL * (RIVER_BOIL * RIVER_BOIL * 0.22 * (sin(dot(p, vec3(0.9, 0.5, 0.3)) + sea_time * 3.1) + sin(dot(p, vec3(-0.4, 0.8, 0.9)) * 1.7 - sea_time * 4.3)));
	}
	// A river thinner than a pixel is drawn a pixel wide, as much fainter.
	float want = river_least(dist, PROJECTION_MATRIX, VIEWPORT_SIZE.y);
	if (UV2.y < want) {
		VERTEX += normalize(cross(NORMAL, CUSTOM0.xyz + vec3(1e-6))) * (UV.x * (want - UV2.y));
	}

	sea_up_model = chunk_center_local + VERTEX;
	sea_wrap = chunk_origin_mod + VERTEX;
	sea_depth = UV2.x;
	sea_radial_world = far_light_radial(MODEL_MATRIX, VERTEX);
	sea_cam_dist = far_light_cam_dist(MODELVIEW_MATRIX, VERTEX);

	// Over a ground drawn coarser than the bed: forward along the ray by what that ground may stand too high.
	float far = river_far(dist);
	vec3 view = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float rise = max(dot(normalize((MODELVIEW_MATRIX * vec4(NORMAL, 0.0)).xyz), -view / max(dist, 1e-3)), 0.04);
	// (A little always: where a river comes to the sea their surfaces stand at the same height.)
	float over = 0.02 + 0.0004 * dist + far * (2.0 + 0.0035 * dist);
	// Past the shore the sea's waves, half as high as they are from trough to crest, would come through it before it has handed over.
	if (RIVER_BOIL < -0.5) {
		over += river_sea_waves * smoothstep(0.0, 30.0 + 0.5 * UV2.y, (-1.0 - RIVER_BOIL) * 1000.0);
	}
	POSITION = PROJECTION_MATRIX * vec4(view * (1.0 - min(over / rise, 0.10 * dist) / max(dist, 1.0)), 1.0);
}


float river_bed_distance(vec2 uv, mat4 inv_projection) {
	float raw = texture(river_depth_texture, uv).r;
	if (raw <= 0.0) {
		return 1e9;
	}
	vec4 p = inv_projection * vec4(uv * 2.0 - 1.0, raw, 1.0);
	return length(p.xyz / p.w);
}


// One octave of ripples of cell [param cell] m carried by the current [param vel] (model frame): the slope it gives. Two layers, each carried for
// [param life] s then drawn anew elsewhere in the pattern, one always whole while the other changes: they run with the water without tearing.
vec3 river_octave(vec3 pos, float cell, vec3 vel, float life, float footprint, float amp, uint salt) {
	float seen = clamp(cell / max(footprint * 4.0, 1e-4) - 1.0, 0.0, 1.0);
	if (seen <= 0.0 || amp <= 0.0) {
		return vec3(0.0);
	}
	int period = int(SEA_WRAP / cell + 0.5);
	vec3 g = vec3(0.0);
	for (int layer = 0; layer < 2; layer++) {
		float phase = sea_time / life + 0.5 * float(layer);
		float t = fract(phase);
		uint turn = uint(mod(floor(phase), 4096.0));
		vec3 jump = vec3(float(sea_hash(turn * 2u + uint(layer)) & 1023u), float(sea_hash(turn * 2u + uint(layer) + 77u) & 1023u), 0.0);
		g += abs(sin(SEA_PI * t)) * sea_noise_slope((pos - vel * ((t - 0.5) * life)) / cell + jump, period, salt);
	}
	return g * (amp * seen);
}


// Bubbles of cell [param cell] m carried by the current, drawn out along it ([param along], its way): about 0.65 .. 0.97.
float river_bubbles(vec3 pos, vec3 vel, vec3 along, float cell, float life, uint salt) {
	float sum = 0.0;
	int period = int(SEA_WRAP / cell + 0.5);
	for (int layer = 0; layer < 2; layer++) {
		float phase = sea_time / life + 0.5 * float(layer);
		float t = fract(phase);
		uint turn = uint(mod(floor(phase), 4096.0));
		vec3 p = (pos - vel * ((t - 0.5) * life)) / cell + vec3(float(sea_hash(turn + uint(layer) * 91u) & 255u) * 4.0);
		float a = 0.30 * length(sea_noise_slope(p - along * 0.55, period, salt)) + 0.40 * length(sea_noise_slope(p, period, salt))
				+ 0.30 * length(sea_noise_slope(p + along * 0.55, period, salt));
		float w = sin(SEA_PI * t);
		sum += w * w * a;
	}
	return sum;
}


// Foam where the simulation has [param white] (0..1) of it: threads and rafts of bubbles that run with the water, over a thin veil. The
// bubbles are never smaller than a pixel holds.
float river_foam(vec3 pos, vec3 vel, float white, float footprint) {
	if (white <= 0.01) {
		return 0.0;
	}
	float size = log2(max(footprint * 5.0 / 0.5, 1.0));
	float afar = smoothstep(4.5, 6.0, size);  // cells of 11 m and more: only the veil
	float r = 0.0;
	if (afar < 1.0) {
		vec3 along = vel / max(length(vel), 0.3);
		float k = floor(size), next = smoothstep(0.6, 1.0, size - k);
		for (int i = 0; i < 2; i++) {
			float share = i == 0 ? 1.0 - next : next;
			if (share <= 0.0) {
				continue;
			}
			float cell = 0.5 * exp2(k + float(i));
			float p = 0.45 * river_bubbles(pos, vel, along, cell, 1.6, 501u) + 0.30 * river_bubbles(pos, vel, along, cell * 4.0, 2.6, 502u);
			p += 0.25 * (footprint < 0.05 ? river_bubbles(pos, vel, along, cell * 0.25, 1.1, 503u) : 0.81);
			r += share * clamp((p - 0.655) / 0.31, 0.0, 1.0);
		}
	}
	// (Never whole: the water shows between the rafts even where it boils.)
	float w = min(white * 1.25, 0.90);
	return mix(smoothstep(1.0 - w * 1.1, 1.45 - w * 1.1, r) * (0.55 + 0.40 * white) + 0.20 * white, 0.55 * white, afar);
}


// What the still water of a lake mirrors of the screen, along the ray [param way] from [param from] (view space): its colour, and how far it is so;
// [param sky] how far the ray went by everything the screen shows, up to the sky.
vec4 lake_mirror(vec3 from, vec3 way, mat4 proj, mat4 inv_proj, out float sky) {
	float t = 0.6, last = 0.0;
	sky = 0.0;
	for (int i = 0; i < 26; i++) {
		vec4 q = proj * vec4(from + way * t, 1.0);
		vec2 uv = q.xy / q.w * vec2(0.5, 0.5) + 0.5;
		if (q.w <= 0.0 || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
			return vec4(0.0);
		}
		float past = length(from + way * t) - river_bed_distance(uv, inv_proj);
		if (past > 0.0 && past < 2.0 * (t - last) + 1.0) {
			float a = last, b = t;
			for (int k = 0; k < 5; k++) {
				float m = 0.5 * (a + b);
				q = proj * vec4(from + way * m, 1.0);
				if (length(from + way * m) > river_bed_distance(q.xy / q.w * 0.5 + 0.5, inv_proj)) {
					b = m;
				} else {
					a = m;
				}
			}
			q = proj * vec4(from + way * b, 1.0);
			uv = q.xy / q.w * 0.5 + 0.5;
			vec2 rim = smoothstep(vec2(0.0), vec2(0.06), uv) * smoothstep(vec2(0.0), vec2(0.06), 1.0 - uv);
			return vec4(textureLod(river_screen, uv, 0.0).rgb, rim.x * rim.y);
		}
		last = t;
		t *= 1.30;
	}
	sky = 1.0;
	return vec4(0.0);
}


void fragment() {
	float footprint = length(fwidth(sea_wrap));
	float surface_dist = length(VERTEX);
	float far = river_far(surface_dist);
	float cut = mix(1.0, 1.0 - smoothstep(0.96, 1.03, abs(RIVER_SIDE)), far);
	// Its share of a pixel, where it is thinner than one.
	float thin = RIVER_HALF / max(river_least(surface_dist, PROJECTION_MATRIX, VIEWPORT_SIZE.y), 1e-3);
	// To the sea it hands over whole, both the same water there (river_plume), its edges first. Elsewhere, where it fades out it breaks up in patches,
	// not a ribbon laid on the ground.
	float share = clamp(RIVER_SHARE, 0.0, 1.0);
	bool to_sea = RIVER_BOIL < -0.5;
	if (to_sea) {
		share *= 1.0 - smoothstep(0.85, 1.08, abs(RIVER_SIDE)) * smoothstep(0.0, 0.5 * RIVER_HALF + 8.0, (-1.0 - RIVER_BOIL) * 1000.0);
	} else if (share < 0.999) {
		float torn = 0.6 * length(sea_noise_slope(sea_wrap / 64.0, 128, 31u)) + 0.4 * length(sea_noise_slope(sea_wrap / 16.0, 512, 32u));
		float open_sea = 1.0 - smoothstep(0.85, 1.0, share);
		share = smoothstep(0.0, 0.8, share - 0.45 * torn * (1.0 - share))
				* (1.0 - open_sea * smoothstep(0.8 * share, 1.0, abs(RIVER_SIDE) + 0.4 * (torn - 0.5)));
	}
	ALPHA = share * cut * min(thin, 1.0) * smoothstep(0.10, 0.35, thin);
	if (ALPHA < 0.004) {
		discard;
	}
	vec3 up = normalize(sea_up_model);
	vec3 radial_view = normalize((VIEW_MATRIX * vec4(sea_radial_world, 0.0)).xyz);
	float mu_air = max(dot(radial_view, VIEW), 1e-3);
	float bed_dist = river_bed_distance(SCREEN_UV, INV_PROJECTION_MATRIX);
	float bed_down = clamp((bed_dist - surface_dist) * mu_air, 0.0, 40.0);
	// Where it comes to the sea, what the screen has behind it is the sea's water, not its own bed: its depth and its bed as they are known, there too.
	vec3 from_eye = (INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz;
	float wide;
	float past = river_past_shore(from_eye, wide);
	float known = smoothstep(-20.0 - 1.5 * wide, -6.0 - 0.5 * wide, past);
	float known_down = max(sea_depth * (1.0 - RIVER_SIDE * RIVER_SIDE), 0.03);
	bed_down = mix(mix(bed_down, known_down, known), max(sea_depth, 0.05), far);

	// --- the current, the surface, the foam ---
	vec3 rel = river_off + (sea_wrap - chunk_origin_mod);
	vec2 plane = vec2(dot(rel, river_e1), dot(rel, river_e2));
	float on, texel;
	vec4 sim = river_sim(plane, on, texel);
	vec3 vel = mix(RIVER_CURRENT, river_e1 * sim.g + river_e2 * sim.b, on);
	float speed = length(vel);
	vec3 slope = vec3(0.0);
	if (on > 0.0) {
		float e = texel, k_;
		float t_;
		float gx = river_sim(plane + vec2(e, 0.0), k_, t_).r - river_sim(plane - vec2(e, 0.0), k_, t_).r;
		float gy = river_sim(plane + vec2(0.0, e), k_, t_).r - river_sim(plane - vec2(0.0, e), k_, t_).r;
		slope += (river_e1 * gx + river_e2 * gy) / (2.0 * e) * on * (1.0 - smoothstep(0.3, 1.2, footprint / e));
	}
	float shallow = smoothstep(0.01, 0.25, bed_down);
	float falls = clamp(RIVER_SLOPE * 14.0, 0.0, 1.0);
	// The stir of the water: slow, a mirror barely wrinkled; fast or falling, broken up.
	float stir = (0.018 + 0.060 * smoothstep(0.3, 2.6, speed) + 0.10 * falls + 0.22 * max(RIVER_BOIL, 0.0)) * river_ripples;
	float wind = 0.012 * clamp(sea_wind.w / 6.0, 0.0, 2.0) * river_ripples;
	vec3 wind_t = sea_wind_tangent(up, MODEL_MATRIX);
	// Past the shore the sea's water comes in, and the wind has more room.
	float silt = mix(river_silt.x, river_silt.y, smoothstep(8.0, 160.0, RIVER_HALF));
	bool marsh = RIVER_SLOPE < -0.5;
	bool lake = RIVER_SLOPE < -1.5;
	stir *= lake ? 0.55 : 1.0;
	float fresh = 1.0;
	if (to_sea) {
		fresh = river_plume(from_eye, sea_wrap, silt);
	}
	wind *= 1.0 + 1.5 * (1.0 - fresh);
	vec3 fine = river_octave(sea_wrap, 4.0, vel, 5.0, footprint, stir * 0.55, 11u)
			+ river_octave(sea_wrap, 1.0, vel, 2.4, footprint, stir * 0.9 * shallow, 12u)
			+ river_octave(sea_wrap, 0.25, vel + wind_t * 0.25, 1.1, footprint, (stir * 0.8 + wind) * shallow, 13u)
			+ river_octave(sea_wrap, 0.0625, vel + wind_t * 0.2, 0.55, footprint, (stir * 0.5 + wind) * shallow, 14u);
	fine -= up * dot(fine, up);
	slope += fine;
	float drawn = footprint < 1.0 ? 1.0 - smoothstep(0.02, 0.6, footprint) : 0.0;
	// White water: the simulation's, or where the river falls.
	float white = mix(smoothstep(0.012, 0.055, RIVER_SLOPE) * smoothstep(0.8, 2.2, length(RIVER_CURRENT)) * 0.75, sim.a, on);
	white = max(white, max(RIVER_BOIL, 0.0));
	// (Seen low over the water a pixel is long but thin: between the two.)
	float foam = river_foam(sea_wrap, vel, white, 1.4 * sqrt(length(dFdx(sea_wrap)) * length(dFdy(sea_wrap))));
	// Under the fall it is all froth: heaped up, darker in its hollows.
	float froth = max(foam, smoothstep(0.55, 1.0, RIVER_BOIL)) * (1.0 - smoothstep(0.03, 0.30, footprint));
	float heaped = 1.0;
	if (froth > 0.05) {
		vec3 lumps = river_octave(sea_wrap + up * 7.0, 0.5, vel, 1.3, footprint, 0.75, 31u) + river_octave(sea_wrap + up * 5.0, 0.125, vel, 0.6, footprint, 0.75, 32u);
		lumps -= up * dot(lumps, up);
		slope += lumps * froth;
		heaped = mix(1.0, 0.50 + 0.50 * smoothstep(0.15, 0.95, length(lumps)), froth);
	}
	foam = max(foam, smoothstep(0.55, 1.0, RIVER_BOIL) * 0.9 * heaped);

	SeaSurface s;
	vec3 n_model = normalize(up - slope);
	s.n_view = normalize((VIEW_MATRIX * (MODEL_MATRIX * vec4(n_model, 0.0))).xyz);
	// A wave's far side, seen at a grazing angle, is hidden by the wave itself.
	float back = dot(s.n_view, VIEW);
	if (back < 0.02) {
		s.n_view = normalize(s.n_view + VIEW * (0.02 - back));
	}
	s.radial_view = radial_view;
	s.wind_view = normalize((VIEW_MATRIX * (MODEL_MATRIX * vec4(wind_t, 0.0))).xyz);
	// Even a calm river is wrinkled by the air: a share of Cox and Munk's slopes, the banks and the short fetch holding the rest back.
	float loose = stir * stir * 0.7 + wind * wind + 0.0012 + 0.0003 * min(sea_wind.w, 12.0);
	s.lobe = mix(vec2(0.0015 + 0.00256 * sea_wind.w), vec2(loose * mix(1.0, 0.30, drawn)), fresh);
	s.nv = clamp(dot(s.n_view, VIEW), 0.0, 1.0);
	s.fresnel = sea_fresnel(s.nv) * mix(smoothstep(0.0, 0.004, bed_down), 1.0, far);
	s.mu_view = sea_refracted_cos(clamp(dot(radial_view, VIEW), 0.0, 1.0));
	vec3 l_view = (VIEW_MATRIX * vec4(star_dir_world, 0.0)).xyz;
	s.mu_sun = sea_refracted_cos(clamp(dot(radial_view, l_view), 0.0, 1.0));
	s.roughness = sqrt(min(sqrt(s.lobe.x + s.lobe.y), 0.5 * asin(max(s.nv, 0.02)) + 0.02));
	s.sky_sigma = 2.0 * sqrt(s.lobe.x);
	s.foam = foam;

	// --- the bed through it ---
	vec3 tilt = s.n_view - radial_view;
	vec2 step_uv = vec2(tilt.x, -tilt.y) * (0.25 * min(bed_down, 3.0)) * vec2(PROJECTION_MATRIX[0][0], PROJECTION_MATRIX[1][1]) * 0.5 / max(surface_dist, 0.5);
	vec2 uv = SCREEN_UV + step_uv * (1.0 - far);
	float moved = river_bed_distance(uv, INV_PROJECTION_MATRIX);
	if (moved < surface_dist || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		uv = SCREEN_UV;
	} else {
		bed_down = mix(clamp((moved - surface_dist) * mu_air, 0.0, 40.0), bed_down, max(far, known));
	}
	vec3 bed = textureLod(river_screen, uv, 0.0).rgb;
	// The sun gathered on the bed by the ripples over it.
	if (footprint < 0.12 && bed_down > 0.03 && bed_down < 2.5) {
		vec3 c = river_octave(sea_wrap + up * 3.0, 0.5, vel * 0.8, 1.3, footprint, 1.0, 21u);
		float net = 1.0 - smoothstep(0.0, 0.85, length(c - up * dot(c, up)));
		bed *= 1.0 + (net * net * 1.5 - 0.28) * (RIVER_SLOPE < -0.5 ? 0.5 : 1.0) * smoothstep(0.03, 0.3, bed_down) * (1.0 - smoothstep(1.0, 2.5, bed_down)) * smoothstep(0.1, 0.5, dot(sea_radial_world, star_dir_world))
				* (1.0 - smoothstep(0.05, 0.12, footprint));
	}
	vec3 b = backscatter_per_m * vec3(0.205, 0.422, 1.0) * (marsh ? 0.2 : 1.0);
	silt *= 1.0 + 1.2 * white;
	vec3 take = mix(absorption_per_m, river_absorption, fresh) + b;
	float path = bed_down * (1.0 / max(s.mu_sun, 0.25) + 1.0 / max(s.mu_view, 0.25));
	vec3 loose_matter = lake ? lake_mud : marsh ? marsh_mud : vec3(silt);
	take = marsh ? (lake ? lake_absorption : marsh_absorption) + b : take;
	vec3 through = exp(-(take + loose_matter) * path);
	vec3 r_inf = ((marsh ? 0.33 * b : sea_deep_reflectance() * (absorption_per_m + b)) + 0.5 * (marsh ? vec3(1.0) : silt_color) * loose_matter) / (take + loose_matter);
	vec3 water = r_inf * (1.0 - through);
	// (Its bed: dark, then the sea's sand.)
	vec3 far_body = mix(silt_color * 0.35, bed_color * 0.8, marsh ? 1.0 : smoothstep(0.0, 48.0 + wide, past)) * through + water;
	float body = max(far, known);

	// --- the air in front ---
	vec3 world_dir = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	vec3 air;
	vec3 t;
	air_between(SCREEN_UV, FRAGCOORD.xy, world_dir, surface_dist, air, t);

	float transmit = (1.0 - s.fresnel) * (1.0 - foam);
	// The clouds' shadow: the aerial pass lays it on what it draws over, not on this water, drawn after it.
	if (clouds_on) {
		t *= cloud_shade(world_dir * surface_dist);
		air *= cloud_air;
	}
	ALBEDO = (mix(water, far_body, body) * transmit + foam_albedo * foam * heaped) * t;
	sea_foam_v = foam;
	sea_crest_v = 0.0;
	METALLIC = 0.0;
	ROUGHNESS = s.roughness;
	SPECULAR = 0.0;
	NORMAL = s.n_view;
	sea_wind_view = s.wind_view;
	sea_lobe = s.lobe;
	sea_air_t = t;
	float from_table = 0.0;
	vec3 sky = sea_sky(s, VIEW, VERTEX, INV_VIEW_MATRIX, from_table);
	if (marsh) {
		vec2 opens = lake ? lake_open : marsh_open;
		vec3 back_way = reflect(-VIEW, s.n_view);
		float bare_sky = smoothstep(opens.x, opens.y, dot(back_way, radial_view)), clear = 0.0;
		vec4 seen = vec4(0.0);
		if (lake && surface_dist < 900.0) {
			// (A ray the ripples send under the water goes along it.)
			seen = lake_mirror(VERTEX, normalize(back_way + radial_view * max(0.004 - dot(back_way, radial_view), 0.0)), PROJECTION_MATRIX, INV_PROJECTION_MATRIX, clear);
		}
		sky = mix((lake ? lake_trees : marsh_trees) * dot(sky, vec3(0.30, 0.55, 0.15)), sky, max(bare_sky, clear));
		sky = mix(sky, seen.rgb, seen.a);
	}
	EMISSION = bed * through * (transmit * (1.0 - body)) * t + air + sky * (s.fresnel * (1.0 - foam)) * t;
}


void light() {
	vec3 glint = vec3(0.0);
	sea_light(NORMAL, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, DIFFUSE_LIGHT, glint);
	// A river seen from above with a high sun mirrors it over its whole width: held to about half a sandbank's light, or it
	// is a blank ribbon. With the sun low it keeps all its fire.
	vec3 white = LIGHT_COLOR * ATTENUATION * mix(4.0, 0.05, smoothstep(0.12, 0.45, dot(NORMAL, LIGHT))) + 1e-6;
	SPECULAR_LIGHT += glint / (1.0 + glint / white);
}
