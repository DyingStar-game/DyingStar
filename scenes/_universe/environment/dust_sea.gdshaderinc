// The corundum dust sea (Sandbox), marched by aerial_perspective.gdshader between the eye and whatever
// was drawn: ONE medium seen from below, from inside, from above and from orbit by the same march. White
// and opaque from above (the 1-2 um grains scatter nearly all the light, Mie), a heavy overcast from
// inside, its dust reaching down to the ground in the basins. Ported from the October cloud layer
// (wip/weather, cloud_layer.gdshaderinc), the sea only: no storm grid, no tears.
//
// The numbers come from the atmosphere model (services weather, Nova-Atmo): visibility ~1 km inside, the
// top near 3 300 m, the base at 500 m with a tenth of the dust under it. DustSea (GDScript) pushes them; the
// extinction is uniform from the base to a billowed top (and from the ground to the base), so the light under
// it follows the two-stream estimate DustLight uses for the near dust (1 / (1 + 3/4 (1 - g) tau)).
//
// Frame: the planet's, relative to an anchor on the reference sphere under the eye (DustSea, re-laid as
// the eye travels): sea_frame takes a world direction there, sea_cam is the camera. No astronomic
// coordinate reaches float32. Needs atmosphere_common.gdshaderinc and weather_common.gdshaderinc first.

// 0 = nothing drawn and no cost.
uniform int sea_on = 0;
uniform mat3 sea_frame = mat3(1.0);
uniform vec3 sea_cam = vec3(0.0);
uniform vec3 sea_up = vec3(0.0, 1.0, 0.0);
// The anchor sphere's radius (m): the planet's reference radius, so every height below is an altitude.
uniform float sea_radius = 6356000.0;
// The mean top (m), the lowest ground the march goes down to (m), the extinction inside (1/m, weather
// included), and the ground the multiple scattering bounces on (m, the eye's basin).
uniform float sea_top = 3300.0;
uniform float sea_floor = -3000.0;
uniform float sea_beta = 0.0039;
uniform float sea_ground = -500.0;
// The sea's base (m over the reference sphere): under it the dust is sea_below_share of the sea's (the model
// holds the base, services weather sandbox.toml [sea] below_share), the change sea_base_edge m soft.
uniform float sea_base = 500.0;
uniform float sea_below_share = 1.0;
uniform float sea_base_edge = 150.0;
// The top denser than the inside (an IMAGE choice: the domes read as shapes, not as a soft fog): the
// extinction rises by sea_top_boost over the last sea_top_scale metres under the billowed top.
uniform float sea_top_boost = 2.0;
uniform float sea_top_scale = 150.0;
// The surface: a heavy fluid's (DustSeaFlow), read around the eye from three maps of the flow, each four times the one
// before (R metres over the mean top, G its streaks 0..1, B how stirred it is 0..1, A the height, m over the mean top,
// under which the cliffs hide the sun), past them from the open sea's pattern, sea_swell_m high. The plane they are laid
// in: its axes in the planet frame, and where the anchor stands on it; each map's centre (m) and span (m).
uniform int sea_flow_on = 0;
uniform sampler2D sea_flow_near : filter_linear, repeat_disable;
uniform sampler2D sea_flow_mid : filter_linear, repeat_disable;
uniform sampler2D sea_flow_wide : filter_linear, repeat_disable;
uniform vec3 sea_flow_x = vec3(1.0, 0.0, 0.0);
uniform vec3 sea_flow_z = vec3(0.0, 0.0, 1.0);
uniform vec2 sea_flow_origin = vec2(0.0);
uniform vec3 sea_flow_near_at = vec3(0.0, 0.0, 2048.0);
uniform vec3 sea_flow_mid_at = vec3(0.0, 0.0, 8192.0);
uniform vec3 sea_flow_wide_at = vec3(0.0, 0.0, 32768.0);
// The pattern's ride on the wind (sea_pattern): direction x, z, its origin across and along; and its time (s).
uniform vec4 sea_flow_drift = vec4(1.0, 0.0, 0.0, 0.0);
uniform float sea_flow_time = 0.0;
uniform float sea_swell_m = 38.0;
uniform float sea_billow_m = 22.0;
uniform float sea_streak_m = 26.0;
// How fast the dust thins out over the calm surface (m), what being stirred adds to it, and the softness of the cliffs'
// shadow (m of height: the light the grains pass on blurs its edge).
uniform float sea_edge_m = 0.7;
uniform float sea_stir_m = 5.0;
uniform float sea_shadow_soft_m = 30.0;
// The sea's own noise (DustSea): smooth, three octaves.
uniform sampler3D sea_noise : filter_linear_mipmap, repeat_enable;
// The colour: white grains (sea_white), tinted by the rock they were lifted from (the planet map,
// DustSeaMap: the ground's dust albedo, equirectangular in the planet frame) by sea_rock_tint inside and
// sea_edge_tint at its top (what is seen from above: the white sea, barely tinted); brighter and darker patches on sea_colour_noise_m.
uniform sampler2D sea_map : filter_linear, repeat_enable;
uniform int sea_map_on = 0;
uniform vec3 sea_white = vec3(0.96, 0.95, 0.93);
uniform float sea_rock_tint = 0.3;
uniform float sea_edge_tint = 0.12;
uniform float sea_colour_noise_m = 9000.0;
uniform vec3 sea_noise_offset = vec3(0.0);
// The light BEFORE the air (the star's colour at the sun's energy at the top of the air): the air over
// each sample is read there (sea_air), the sun rises and sets along the planet, not with the eye. The
// ambient term: the sky's own glow over the sea.
uniform vec3 sea_sun = vec3(1.0);
uniform vec3 sea_ambient = vec3(0.02);
// The multiply scattered light's weight (1 = the two-stream radiance) and the direct beam's.
uniform float sea_ms_gain = 0.85;
// The eye's adaptation under the sea (DustSea.UNDER_GAIN): all the sea's light scaled, the land in it too.
uniform float sea_eye_gain = 1.0;
// The direct beam's weight over the dust's phase, and the light the hollows between the domes keep (0..1):
// the domes' relief, read at grazing angles from a plateau's edge (an IMAGE choice).
uniform float sea_direct_gain = 1.5;
uniform float sea_crease_floor = 0.4;
// How much steeper than it is the light takes the surface (1 = as it is; an IMAGE choice: its folds read at noon too).
uniform float sea_relief = 1.0;
// The share of the air's own tint the eye discounts on the sea (DustSea.NEUTRAL_LIGHT): the sea reads white,
// not in the colour of the sunlight that crossed the air.
uniform float sea_neutral = 0.0;
// The colours of the grains' own scattering on the direct beam (dust_sea_mie.gdshaderinc, DustSeaMie): the
// glory around the eye's shadow on the sunlit top, the iridescence of the thin edges near the sun. 0 = white.
uniform float sea_mie_fore_strength = 0.5;
uniform float sea_mie_back_strength = 1.0;
// Quality: the most steps a ray takes, how far it looks inside the shell (m), the angle one pixel spans
// (rad), and the rays averaged per pixel (more from high up, where the jitter alone left a grain).
uniform int sea_steps = 48;
uniform float sea_far = 300000.0;
uniform float sea_pixel_rad = 0.0005;
uniform int sea_rays = 1;
// Seen from far (an orbit: one pixel spans sea_far_from_m to sea_far_full_m of sea and more), the sea drawn as the
// eye reads it there, not as a flat white glare over half the planet (the user, 2026-12-05): its light times
// sea_far_gain, its colour tinted sea_far_tint toward the rock it was lifted from, brighter and darker swirls of
// sea_far_vary on sea_far_vary_m (the noise's period; the swirls are about a fourteenth of it, sea_far_offset
// anchored on the planet), and thinned over ground less than sea_far_coast_m under its top (0 = not), the coasts
// fading into the land. All of it 0 while a pixel spans under sea_far_from_m: the sea seen from the ground and from
// inside it is unchanged.
uniform float sea_far_from_m = 600.0;
uniform float sea_far_full_m = 2500.0;
uniform float sea_far_gain = 1.0;
uniform float sea_far_tint = 0.12;
// And toward sea_far_colour by sea_far_colour_share: the dust's own cream, as the ground's dust reads.
uniform vec3 sea_far_colour = vec3(0.82, 0.75, 0.64);
uniform float sea_far_colour_share = 0.0;
uniform float sea_far_vary = 0.0;
uniform float sea_far_vary_m = 1500000.0;
uniform vec3 sea_far_offset = vec3(0.0);
uniform float sea_far_coast_m = 0.0;
// From far too (2026-12-05, a trial): the sea's top as billows that the sun lights and shades (sea_far_billow, 0 =
// flat as before), domes of about sea_far_vary_m / sea_far_billow_k (an integer: the noise stays anchored), drawn
// sea_far_billow_h_m high; the light shaped like a dusty body's (sea_far_lunar, 0 = Lambert as before: bright up to
// the day/night line, which comes crisper); the sky's glow over it gone sooner past that line (sea_far_crisp).
uniform float sea_far_billow = 0.0;
uniform int sea_far_billow_k = 64;
uniform float sea_far_billow_h_m = 10000.0;
uniform float sea_far_lunar = 0.0;
uniform float sea_far_crisp = 0.0;

// The heights (m) of the taps toward the sun.
const vec3 SEA_SUN_TAPS = vec3(7.0, 26.0, 85.0);
// The highest the surface reaches over the mean top (m): a swell, what the wind piles against a cliff, its veil.
const float SEA_HIGHEST_M = 140.0;
const float SEA_EDGE_FAR_M = 4.0;
const float SEA_HASTE = 8.0;
// The open pattern past the flow's maps, no finer than this many texels of the widest (DustSeaFlowShaders, OPEN_TEXELS).
const float SEA_OPEN_TEXELS = 3.0;
// The two-stream factor 3/4 (1 - g) for corundum's g = 0.7 (DustLight.G).
const float SEA_TWO_STREAM = 0.225;
// Over this height over the shell (m) the ray's crossings come from the exact sphere, not the parabola.
const float SEA_EXACT_SPAN_M = 50000.0;


// The height (m) of [param q] (planet frame, relative to the anchor) over the anchor's sphere, without
// subtracting two radii of millions of metres in float32.
float sea_altitude(vec3 q) {
	float w = dot(q, sea_up);
	float s2 = max(dot(q, q) - w * w, 0.0);
	return (2.0 * sea_radius * w + w * w + s2) / (sqrt((sea_radius + w) * (sea_radius + w) + s2) + sea_radius);
}


// The air's transmittance toward the sun over [param q] ([param sun_q] in the planet frame), [param mu]
// the sun's height there. The planet's bulk is the terminator, sharp, as in scatter().
vec3 sea_air(vec3 q, vec3 sun_q, out float mu) {
	vec3 n = normalize(q + sea_up * sea_radius);
	mu = dot(n, sun_q);
	float r = planet_radius + clamp(sea_altitude(q), 0.0, atmosphere_top);
	float horizon = -sqrt(max(r * r - planet_radius * planet_radius, 0.0)) / r;
	if (mu < horizon) {
		return vec3(0.0);
	}
	if (use_transmittance_lut) {
		return texture(transmittance_lut, transmittance_lut_uv(r, mu)).rgb;
	}
	vec3 p = planet_center + (n * sea_frame) * r;  // n back in the world: the frame is a rotation
	float to_top = ray_sphere(p, to_star, planet_radius + atmosphere_top).y;
	return exp(-optical_depth(p, to_star, max(to_top, 0.0), light_steps));
}


// The planet map's coordinates of [param q] (PlanetData.direction_to_uv).
vec2 sea_map_uv(vec3 q) {
	vec3 d = normalize(q + sea_up * sea_radius);
	return vec2(0.5 + atan(-d.z, d.x) / (2.0 * PI_F), 0.5 - asin(clamp(d.y, -1.0, 1.0)) / PI_F);
}


// Adds to [param sum] what the flow's map [param map] laid at [param at] (centre, span) says at [param p], for the share
// [param left] of the point no nearer map has taken; its last tenth fades into the next map.
void sea_flow_read(sampler2D map, vec3 at, vec2 p, inout vec4 sum, inout float left) {
	vec2 u = (p - at.xy) / at.z;
	float w = left * (1.0 - smoothstep(0.37, 0.46, max(abs(u.x), abs(u.y))));
	if (w > 0.0) {
		sum += textureLod(map, u + 0.5, 0.0) * w;
		left -= w;
	}
}


// The sea's surface at [param p] (m, the flow's plane): x metres over the mean top, y its streaks (0..1), z how stirred
// it is (0..1), w the height (m over the mean top) under which the cliffs hide the sun. [param open_m]: the swell's
// height where the maps end.
vec4 sea_surface(vec2 p, float blur, float open_m) {
	vec4 s = vec4(0.0);
	float left = 1.0;
	if (sea_flow_on == 1) {
		sea_flow_read(sea_flow_near, sea_flow_near_at, p, s, left);
		if (left > 0.0) {
			sea_flow_read(sea_flow_mid, sea_flow_mid_at, p, s, left);
		}
		if (left > 0.0) {
			sea_flow_read(sea_flow_wide, sea_flow_wide_at, p, s, left);
		}
	}
	if (left > 0.001) {
		// No finer than the widest map just inside: its edge does not show.
		float texel = sea_flow_on == 1 ? SEA_OPEN_TEXELS * sea_flow_wide_at.z / float(textureSize(sea_flow_wide, 0).x) : 0.0;
		vec4 m = sea_pattern(sea_noise, p, sea_flow_time, sea_flow_drift, max(blur, texel));
		float h = m.x * open_m + ((m.w - 0.5) * sea_billow_m + (m.y - 0.5) * sea_streak_m) * open_m / max(sea_swell_m, 1.0);
		s += vec4(h, m.y, 0.0, -200.0) * left;
	}
	return s;
}


vec2 sea_plane(vec3 q) {
	return vec2(dot(q, sea_flow_x), dot(q, sea_flow_z)) + sea_flow_origin;
}


// The surface's slope where [param q] stands, along the sun's way: how much more (> 0) or less of the sun it takes than
// a flat sea, for a sun [param sun_q] of height [param mu]. Read at the pixel's own scale, at least a grain's.
float sea_tilt(vec3 q, vec3 sun_q, float mu, float blur, float open_m) {
	vec2 p = sea_plane(q);
	vec2 s = vec2(dot(sun_q, sea_flow_x), dot(sun_q, sea_flow_z));
	float l = max(length(s), 1e-4);
	float e = max(5.0, 1.5 * blur);
	float slope = (sea_surface(p - s / l * e, blur, open_m).x - sea_surface(p + s / l * e, blur, open_m).x) / (2.0 * e);
	slope *= sea_relief;
	return (mu + slope * l) / sqrt(1.0 + slope * slope);
}


// How fast the dust thins out over the surface (m, e-fold): a skin where it is calm, a boiling veil where it is stirred,
// never under half a pixel, up to SEA_EDGE_FAR_M: thicker, it would add dust over the sea seen from far.
float sea_edge(float stir, float blur) {
	return max(sea_edge_m + sea_stir_m * stir, min(0.5 * blur, SEA_EDGE_FAR_M));
}


// The extinction [param over] metres over the surface, in units of the sea's own: thinning out over it by e every
// [param edge] metres, densest under it.
float sea_profile(float over, float edge) {
	return over > 0.0 ? (1.0 + sea_top_boost) * exp(-over / edge) : 1.0 + sea_top_boost * exp(over / sea_top_scale);
}


// Its integral over the height, so that a step takes exactly the dust it crosses, however long it is.
float sea_profile_sum(float over, float edge) {
	return over > 0.0 ? sea_top_boost * sea_top_scale + (1.0 + sea_top_boost) * edge * (1.0 - exp(-over / edge))
			: over + sea_top_boost * sea_top_scale * exp(over / sea_top_scale);
}


// The sea's optical depth per unit of extinction between heights [param lo] and [param hi] (m): full over
// the base, sea_below_share under it (DustSea.depth_between).
float sea_depth_between(float lo, float hi) {
	float over_base = max(hi - max(lo, sea_base), 0.0);
	float under_base = max(min(hi, sea_base) - lo, 0.0);
	return over_base + sea_below_share * under_base;
}


// The share of the sea's extinction at height [param alt] (m): 1 over the base, sea_below_share under it.
float sea_base_share(float alt) {
	return mix(sea_below_share, 1.0, smoothstep(sea_base - sea_base_edge, sea_base + sea_base_edge, alt));
}


// The MEAN of that share between heights [param a] and [param b] (a step of the march): read at one point, a
// step crossing the base took all of it or a tenth, and looking up from a basin the base drew rings around the
// zenith where the steps' count across it changed (2026-11-26).
float sea_base_mean(float a, float b) {
	float lo = min(a, b);
	float hi = max(a, b);
	return hi - lo > 1.0 ? sea_depth_between(lo, hi) / (hi - lo) : sea_base_share(lo);
}


// A lobe's table at [param u] (0..1 across it): the sample index and the blend to the next, linear, faded to
// white at the lobe's far end so nothing shows a seam.
vec2 sea_mie_index(float u) {
	float f = clamp(u * float(SEA_MIE_SAMPLES) - 0.5, 0.0, float(SEA_MIE_SAMPLES - 1));
	float i = min(floor(f), float(SEA_MIE_SAMPLES - 2));
	return vec2(i, f - i);
}


// The colour of the light the grains scatter toward the eye at [param cos_sun] from the sun (DustSeaMie.tint):
// the forward lobe's iridescence near the sun, the glory around the antisolar point, white between.
vec3 sea_mie_tint(float cos_sun) {
	float angle = degrees(acos(clamp(cos_sun, -1.0, 1.0)));
	vec3 c = vec3(1.0);
	if (angle < SEA_MIE_FORE_DEG) {
		float u = angle / SEA_MIE_FORE_DEG;
		vec2 k = sea_mie_index(u);
		c = mix(mix(SEA_MIE_FORE[int(k.x)], SEA_MIE_FORE[int(k.x) + 1], k.y), vec3(1.0), smoothstep(SEA_MIE_FORE_FADE, 1.0, u));
		c = mix(vec3(1.0), c, sea_mie_fore_strength);
	} else if (180.0 - angle < SEA_MIE_BACK_DEG) {
		float u = (180.0 - angle) / SEA_MIE_BACK_DEG;
		vec2 k = sea_mie_index(u);
		c = mix(mix(SEA_MIE_BACK[int(k.x)], SEA_MIE_BACK[int(k.x) + 1], k.y), vec3(1.0), smoothstep(SEA_MIE_BACK_FADE, 1.0, u));
		c = mix(vec3(1.0), c, sea_mie_back_strength);
	}
	return c;
}


// The stretch of the ray along which alt(t) = c + rise t + k t² is under zero: [t1, t2], or (-1, -1).
// Solved on the stable form (the small root as c / q): k is 1e-7.
vec2 sea_span_below(float c, float rise, float k) {
	float disc = rise * rise - 4.0 * k * c;
	if (disc < 0.0) {
		return vec2(-1.0);
	}
	float sq = sqrt(disc);
	float q = -0.5 * (rise + (rise >= 0.0 ? sq : -sq));
	if (abs(q) < 1e-9) {
		return vec2(-1.0);
	}
	float t1 = q / k;
	float t2 = c / q;
	return vec2(min(t1, t2), max(t1, t2));
}


// The stretch of the ray from [param o] (planet frame, from the CENTRE) along [param d] inside the
// sphere of radius [param r_s], for an eye far from the shell.
vec2 sea_sphere_span(vec3 o, vec3 d, float r_s) {
	float b = dot(o, d);
	float c = dot(o, o) - r_s * r_s;
	float disc = b * b - c;
	if (disc < 0.0) {
		return vec2(-1.0);
	}
	float sq = sqrt(disc);
	return vec2(-b - sq, -b + sq);
}


// The optical depth from [param q] to the sun through the sea around it: three taps, at SEA_SUN_TAPS metres of height
// along the sun's ray. What a bank throws on the hollow behind it.
float sea_sun_depth(vec3 q, vec3 sun_q, float mu, float blur, float open_m) {
	float depth = 0.0;
	float walked = 0.0;
	for (int i = 0; i < 3; i++) {
		float reach = SEA_SUN_TAPS[i] / max(mu, 0.12);
		vec3 p = q + sun_q * reach;
		vec4 s = sea_surface(sea_plane(p), max(blur, reach * 0.12), open_m);
		depth += sea_profile(sea_altitude(p) - sea_top - s.x, sea_edge(s.z, blur) + reach * 0.02) * (reach - walked);
		walked = reach;
	}
	return depth * sea_beta;
}


// How far the sea is seen at a pixel spanning [param pixel_m] metres (the pixel alone, not the step: a long
// grazing step from a plateau's edge is still seen near): 0 near (unchanged), 1 from an orbit.
float sea_far_share(float pixel_m) {
	return smoothstep(sea_far_from_m, sea_far_full_m, pixel_m);
}


// A value noise with quintic interpolation (0..1): its slopes are smooth, where the noise texture's trilinear
// filter gives flat facets, and the billows lit by them came out as square steps.
float sea_bhash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.71, 0.113, 0.419));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}


// Periodic every [param per] cells: the billows are read on the planet's coordinate wrapped like sea_far_offset.
float sea_bnoise(vec3 x, float per) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	vec3 a = mod(i, per);
	vec3 b = mod(i + 1.0, per);
	return mix(mix(mix(sea_bhash(a), sea_bhash(vec3(b.x, a.y, a.z)), f.x),
			mix(sea_bhash(vec3(a.x, b.y, a.z)), sea_bhash(vec3(b.x, b.y, a.z)), f.x), f.y),
			mix(mix(sea_bhash(vec3(a.x, a.y, b.z)), sea_bhash(vec3(b.x, a.y, b.z)), f.x),
			mix(sea_bhash(vec3(a.x, b.y, b.z)), sea_bhash(b), f.x), f.y), f.z);
}


// The billows' height (0..1) at [param p] (in billow cells): broad rounded swells, smaller domes crowding on
// their tops.
float sea_billow_h(vec3 p) {
	float per = float(sea_far_billow_k);
	float big = sea_bnoise(p, per);
	float mid = sea_bnoise(p * 3.0 + vec3(3.0, 1.0, 7.0), per * 3.0);
	float small = sea_bnoise(p * 7.0 + vec3(5.0, 9.0, 2.0), per * 7.0);
	big = big * big * (3.0 - 2.0 * big);
	return 0.6 * big + 0.28 * mid * (0.3 + 0.7 * big) + 0.12 * small * big;
}


// From far: how much brighter (> 1) or darker the sun makes the sea at [param q] than on a flat top, for its billows
// and its dusty body's light. [param n] the up there, [param sun_q] the sun, [param d] the view ray, [param mu] the
// sun's height, [param far] sea_far_share.
float sea_far_light(vec3 q, vec3 n, vec3 sun_q, vec3 d, float mu, float far) {
	float r = 1.0;
	float mu_flat = max(mu, 0.0);
	if (sea_far_billow > 0.0) {
		vec3 t1 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
		vec3 t2 = cross(n, t1);
		float k = float(sea_far_billow_k);
		vec3 p = (q / sea_far_vary_m + sea_far_offset) * k;
		float e = 0.05;
		float h0 = sea_billow_h(p);
		float step_m = e * sea_far_vary_m / k;
		vec3 g = (t1 * (sea_billow_h(p + t1 * e) - h0) + t2 * (sea_billow_h(p + t2 * e) - h0))
				* (sea_far_billow_h_m / step_m);
		vec3 nb = normalize(n - g);
		// A billow's top still in the sun a little past the line, its flank turned away dark.
		float bumped = max(dot(nb, sun_q), 0.0) * smoothstep(-0.06, 0.0, mu);
		float shade = min(bumped / max(mu_flat, 0.06), 3.0);
		// The hollows between the domes darker: less sky, more shadow.
		shade *= 0.72 + 0.56 * h0;
		r = mix(1.0, shade, clamp(sea_far_billow, 0.0, 1.0) * far);
	}
	if (sea_far_lunar > 0.0 && mu_flat > 0.0) {
		// Lommel-Seeliger over Lambert: 2 / (mu + mu_view), 1 for a sun and an eye overhead.
		float mu_v = max(dot(n, -d), 0.05);
		r *= mix(1.0, min(2.0 / (mu_flat + mu_v), 1.5), sea_far_lunar * far);
	}
	return r;
}


// The dust's colour at [param q], [param over] metres over the top: white grains tinted by the rock
// they came from, more at the top's edge (the thin dust over the plateaus' feet), varied in patches
// where the eye can see them ([param blur]).
vec3 sea_albedo(vec3 q, float over, float blur, float far) {
	vec3 rock = sea_map_on == 1 ? texture(sea_map, sea_map_uv(q)).rgb : sea_white;
	float tint = mix(sea_rock_tint, sea_edge_tint, smoothstep(-400.0, 0.0, over));
	float swirl = 1.0;
	if (far > 0.0) {
		// From far: tinted toward its rock, and in swirls (a noise read through another, coarser one).
		tint = mix(tint, sea_far_tint, far);
		if (sea_far_vary > 0.0) {
			vec3 nf = q / sea_far_vary_m + sea_far_offset;
			vec3 warp = vec3(texture(sea_noise, nf * 0.37 + vec3(0.31, 0.72, 0.13)).r,
					texture(sea_noise, nf * 0.37 + vec3(0.83, 0.17, 0.59)).r,
					texture(sea_noise, nf * 0.37 + vec3(0.47, 0.91, 0.27)).r) - 0.5;
			float v = texture(sea_noise, nf + warp * 0.6).r - 0.5;
			swirl = 1.0 + 2.0 * v * sea_far_vary * far;
			tint = clamp(tint - v * sea_far_vary * far, 0.0, 1.0);
		}
	}
	vec3 base = mix(mix(sea_white, rock, tint), sea_far_colour, sea_far_colour_share * far) * swirl;
	if (orbit_on > 0.0 && far > 0.0) {
		// From an orbit: the currents' dark and bright dust (orbit_view.gdshaderinc).
		base = mix(base, orbit_dust(orbit_currents_at(normalize(q + sea_up * sea_radius), blur).r), far * orbit_on);
	}
	float w = 1.0 - smoothstep(250.0, 700.0, blur);
	if (w <= 0.0) {
		return base;
	}
	vec3 nq = q / sea_colour_noise_m + sea_noise_offset;
	float shade = 1.0 + (texture(sea_noise, nq * 2.3 + vec3(0.71, 0.29, 0.13)).r - 0.5) * 0.3 * w;
	vec3 hue = mix(vec3(1.0), mix(vec3(0.94, 0.97, 1.05), vec3(1.05, 1.0, 0.93),
			texture(sea_noise, nq * 0.7 + vec3(0.19, 0.83, 0.41)).r), w);
	return base * shade * hue;
}


// The sea between the camera and [param limit] metres along [param dir] (world): the light it scatters toward the eye
// (returned), its transmittance in [param trans], and how far that light comes from in [param reach] (m: the air in
// front of the sea is laid by the caller). Only the stretch of the ray inside the shell (the floor to the highest
// surface, the planet curving away included) is marched: over the surface each step goes as far as the surface allows
// (a height field), inside it as far as the dust lets see. Lit by the direct beam left (the banks around, the cliffs'
// shadow) and by the multiply scattered light: the two-stream radiance, E mu0 (1 + 3/4 (1-g) tau_below) /
// (1 + 3/4 (1-g) tau_total), white at the top, a quarter of it at the bottom of a basin (the Eddington profile of a
// conservative layer).
vec3 sea_march_ray(vec3 dir, float limit, float jitter, out float trans, out float reach) {
	trans = 1.0;
	reach = 0.0;
	vec3 light = vec3(0.0);
	vec3 d = sea_frame * dir;
	float rise = dot(d, sea_up);
	float k = max((1.0 - rise * rise) / (2.0 * sea_radius), 1e-12);
	float c0 = sea_altitude(sea_cam);
	float top = sea_top + SEA_HIGHEST_M;
	vec2 under_top;
	vec2 under_floor;
	if (c0 > SEA_EXACT_SPAN_M) {
		vec3 o = sea_up * sea_radius + sea_cam;
		under_top = sea_sphere_span(o, d, sea_radius + top);
		under_floor = sea_sphere_span(o, d, sea_radius + sea_floor);
	} else {
		under_top = sea_span_below(c0 - top, rise, k);
		under_floor = sea_span_below(c0 - sea_floor, rise, k);
	}
	if (under_top.y <= 0.0) {
		return light;
	}
	float t_a = max(under_top.x, 0.0);
	float t_b = under_top.y;
	if (under_floor.y > t_a && under_floor.x < t_b) {
		if (under_floor.x <= t_a) {
			t_a = max(t_a, under_floor.y);
		} else {
			t_b = min(t_b, under_floor.x);
		}
	}
	t_b = min(t_b, min(limit, t_a + sea_far));
	if (t_b <= t_a) {
		return light;
	}
	// Grazing rays (the horizon from a plateau's edge) skim kilometres of banks and take more steps.
	int budget = max(sea_steps, 8) + int(float(sea_steps) * 1.5 * pow(1.0 - abs(rise), 16.0));
	// Past the flow's maps the depth under the sea is known only where the ray meets the ground: the swell sinks there
	// where that ground stands near the top. From far, the sea thins over ground less than sea_far_coast_m under its top.
	float open_m = sea_swell_m;
	float coast = 1.0;
	if (limit < 1e11) {
		float depth_under = sea_top - sea_altitude(sea_cam + d * limit);
		open_m *= smoothstep(-20.0, 90.0, depth_under);
		if (sea_far_coast_m > 0.0) {
			float ground_px = limit * sea_pixel_rad;
			if (orbit_on > 0.0 && depth_under > 0.0 && ground_px > sea_far_from_m) {
				vec3 ground_n = normalize(sea_cam + d * limit + sea_up * sea_radius);
				depth_under += (orbit_currents_at(ground_n, ground_px).g - 0.6) * orbit_coast_m * orbit_on;
			}
			coast = smoothstep(0.0, sea_far_coast_m, depth_under);
		}
	}
	float phase = dust_phase(dot(dir, to_star));
	vec3 mie = sea_mie_tint(dot(dir, to_star));
	vec3 sun_q = sea_frame * to_star;
	float tau_top_m = 1.0 / max(sea_beta * (1.0 + sea_top_boost), 1e-6);  // one optical depth at the top (m)
	vec3 albedo = vec3(-1.0);
	float inside = 0.3 + 0.4 * jitter;
	float tau_sum = 0.0;
	float met = 0.0;
	vec3 lit_last = vec3(-1.0);
	float far_l = -1.0;
	float tilt = -2.0;
	float tilt_at = 0.0;
	float t = t_a;
	// The surface where the step starts: read at the end of the step before.
	vec3 q = sea_cam + d * t;
	float alt = sea_altitude(q);
	vec4 s = sea_surface(sea_plane(q), max(t * sea_pixel_rad, 0.5), open_m);
	for (int i = 0; i < budget; i++) {
		if (t >= t_b) {
			break;
		}
		float blur = max(t * sea_pixel_rad, 0.5);
		float over = alt - sea_top - s.x;
		float edge = sea_edge(s.z, blur);
		float dt;
		// A ray that skims a bank spends its steps there: they lengthen as they run out, or the land showed under the
		// sea behind the bank, in thin slits.
		float haste = float(i) / float(budget);
		haste = 1.0 + SEA_HASTE * haste * haste;
		if (over > 5.0 * edge) {
			// Over the surface: as far as it allows, its slopes counted (a bank rising toward the ray); a step that
			// went through it comes back to where it met it.
			dt = min(max((over - 5.0 * edge) / (max(-rise, 0.0) + 0.5), max(0.004 * t, 1.5) * haste), t_b - t);
			q = sea_cam + d * (t + dt);
			alt = sea_altitude(q);
			s = sea_surface(sea_plane(q), max(t * sea_pixel_rad, 0.5), open_m);
			float after = alt - sea_top - s.x;
			if (after < 0.0) {
				dt = max(dt * over / (over - after) - min(0.02 * dt, 4.0 * edge / max(-rise, 0.05)), 0.0);
				q = sea_cam + d * (t + dt);
				alt = sea_altitude(q);
				s = sea_surface(sea_plane(q), max(t * sea_pixel_rad, 0.5), open_m);
			}
			t += dt;
			if (after >= 0.0) {
				continue;
			}
			over = alt - sea_top - s.x;
			edge = sea_edge(s.z, blur);
		}
		// Inside: about half an optical depth a step, never past the surface it climbs to nor the base it nears.
		dt = clamp(0.5 / max(sea_beta * sea_base_share(alt) * sea_profile(over, edge), 1e-6), max(2.0, blur), 700.0);
		if (rise > 0.02) {
			dt = min(dt, max(0.5 * -over / rise, edge));
			if (alt < sea_base) {
				dt = min(dt, max((sea_base - alt) / rise, sea_base_edge));
			}
		} else if (rise < -0.02 && over > -2.0 * sea_top_scale) {
			dt = min(dt, max((0.4 * sea_top_scale + max(over, 0.0)) / -rise, 2.0));
		}
		// A crest is not stepped over: a skimming ray sees each bank.
		dt = min(min(dt, over > -2.0 * sea_top_scale ? (4.0 + 0.012 * t) * haste : 40.0 + 0.05 * t), t_b - t);
		float ts = t + dt * inside;
		q = sea_cam + d * (t + dt);
		float alt_b = sea_altitude(q);
		vec4 s_b = sea_surface(sea_plane(q), blur, open_m);
		float over_b = alt_b - sea_top - s_b.x;
		float far = sea_far_share(ts * sea_pixel_rad);
		// The dust crossed: the profile's mean between the two ends.
		float mean = abs(over_b - over) > 0.05 ? (sea_profile_sum(over_b, edge) - sea_profile_sum(over, edge)) / (over_b - over)
				: sea_profile(over, edge);
		float sigma = sea_beta * sea_base_mean(alt, alt_b) * mean * mix(1.0, coast, far);
		over = mix(over, over_b, inside);
		alt = mix(alt, alt_b, inside);
		s = mix(s, s_b, inside);
		q = sea_cam + d * ts;
		// A thick step looked down on is seen about one optical depth in, whatever the jitter put its sample at.
		vec3 n = normalize(q + sea_up * sea_radius);
		float rise_q = dot(d, n);
		float over_l = over;
		if (sigma * dt > 1.0 && rise_q < 0.0 && c0 > alt - over) {
			over_l = max(over, -tau_top_m * max(-rise_q, 0.05));
		}
		if (albedo.x < 0.0) {
			albedo = sea_albedo(q, over, blur, far);
		}
		float depth_l = max(-over_l, 0.0);
		// Over the sample to the top (the base's thinner dust taken off under it), and from the ground up to it.
		float column = sea_beta * (sea_profile_sum(1e6, edge) - sea_profile_sum(over_l, edge)
				- (1.0 - sea_below_share) * max(sea_base - alt, 0.0));
		float below = sea_beta * sea_depth_between(sea_ground, alt);
		float mu;
		vec3 air = sea_air(q, sun_q, mu);
		air = mix(air, vec3(dot(air, vec3(0.2126, 0.7152, 0.0722))), mix(sea_neutral, orbit_neutral, far * orbit_on));
		// The banks' own shadows, near enough to be seen.
		float shade = 1.0 - smoothstep(60.0, 220.0, blur);
		float to_sun = column / max(mu, 0.05);
		if (shade > 0.0 && mu > -0.02 && depth_l < 260.0) {
			to_sun = mix(to_sun, sea_sun_depth(q, sun_q, mu, blur, open_m), shade * (1.0 - smoothstep(160.0, 260.0, depth_l)));
		}
		// In the dust the cliffs' shadow is its surface's, whatever the depth.
		float cliffs = smoothstep(-sea_shadow_soft_m, sea_shadow_soft_m, max(alt - sea_top, s.x) - s.w);
		cliffs = mix(cliffs, 1.0, smoothstep(100.0, 300.0, depth_l));
		float beam = exp(-to_sun) * cliffs;
		// The light the grains pass on to each other: it wraps around the banks, and thins in their shadow.
		float soft = mix(sea_crease_floor, 1.0, exp(-0.3 * max(to_sun - column / max(mu, 0.05), 0.0))) * mix(0.3, 1.0, cliffs);
		soft = mix(soft, 1.0, smoothstep(200.0, 500.0, depth_l));
		// Inside, the banks overhead keep some of the sky out, down to where the light is even (a basin's fog is dim).
		soft *= mix(1.0, sea_crease_floor, smoothstep(0.0, 175.0, depth_l) * (1.0 - smoothstep(350.0, 700.0, depth_l)));
		// A thick cloud's face takes the sun by its slope: bright toward it, dim turned away. Read again as the ray
		// goes on, for the bank behind the crest it crossed.
		if (tilt < -1.0 || ts > tilt_at + 6.0 + 0.01 * ts) {
			tilt = mu > -0.05 && shade > 0.0 ? mix(mu, sea_tilt(q, sun_q, mu, blur, open_m), shade) : mu;
			tilt_at = ts;
		}
		float sunward = mix(max(mu, 0.0), max(tilt, 0.0), 1.0 - smoothstep(60.0, 300.0, depth_l));
		float multi = sunward * (1.0 + SEA_TWO_STREAM * below) / (1.0 + SEA_TWO_STREAM * (below + column));
		if (far_l < 0.0) {
			far_l = far > 0.0 && (sea_far_billow > 0.0 || sea_far_lunar > 0.0) ? sea_far_light(q, n, sun_q, d, mu, far) : 1.0;
			if (orbit_on > 0.0 && far > 0.0) {
				far_l *= mix(1.0, orbit_swell_light(n, sun_q, blur), far * orbit_on);
			}
		}
		float dusk = mix(-0.25, -0.03, clamp(sea_far_crisp, 0.0, 1.0) * far);
		float thick = 1.0 + 0.35 * (s.y - 0.5);
		vec3 lit = sea_eye_gain * albedo * thick * (sea_sun * air * (sea_direct_gain * phase * beam * mie + sea_ms_gain * multi * soft) * far_l
				+ sea_ambient * mix(0.55, 1.0, exp(-0.02 * depth_l)) * smoothstep(dusk, 0.05, mu))
				* mix(1.0, mix(sea_far_gain, orbit_sea_gain, orbit_on), far);
		// The next step starts where this one ends.
		s = s_b;
		alt = alt_b;
		float step_t = exp(-sigma * dt);
		float seen = trans * (1.0 - step_t);
		light += seen * lit;
		met += seen * ts;
		trans *= step_t;
		tau_sum += sigma * dt;
		lit_last = lit;
		t += dt;
		if (trans < 0.02) {
			light /= max(1.0 - trans, 0.5);
			met /= max(1.0 - trans, 0.5);
			trans = 0.0;
			break;
		}
	}
	// Steps run out before the end of the stretch: the rest is taken as the dust met so far, lit as the last.
	if (trans > 0.0 && t < t_b && lit_last.x >= 0.0) {
		float rest = exp(-tau_sum / max(t - t_a, 1.0) * (t_b - t));
		light += trans * (1.0 - rest) * lit_last;
		met += trans * (1.0 - rest) * t;
		trans *= rest;
	}
	reach = met / max(1.0 - trans, 1e-4);
	return light;
}


// The sea for one pixel: sea_rays rays, each with its own jitter (stratified), averaged.
vec3 sea_march(vec3 dir, float limit, vec2 pixel, out float trans, out float reach) {
	trans = 1.0;
	reach = 0.0;
	if (sea_on == 0 || sea_beta <= 0.0) {
		return vec3(0.0);
	}
	int rays = clamp(sea_rays, 1, 4);
	float jitter = dust_jitter(pixel);
	vec3 light = vec3(0.0);
	float sum_t = 0.0;
	for (int i = 0; i < rays; i++) {
		float tr;
		float at;
		light += sea_march_ray(dir, limit, fract(jitter + float(i) / float(rays)), tr, at);
		sum_t += tr;
		reach += at / float(rays);
	}
	trans = sum_t / float(rays);
	return light / float(rays);
}
