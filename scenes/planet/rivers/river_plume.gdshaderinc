// Where a river comes to the sea (RiverWater): the same water on both sides of the line, whoever draws it, the river's surface or the sea's. Fresh and
// full of silt at its mouth, it runs on into the sea as a plume that spreads, thins and clears. Needs sea_common.gdshaderinc before it.
const int RIVER_MOUTHS = 6;
// The mouths nearest the eye: where each stands from the eye (world axes, m) and the river's half width there; the way it goes and its silt (1/m).
uniform vec4 river_mouth[RIVER_MOUTHS];
uniform vec4 river_mouth_way[RIVER_MOUTHS];
uniform int river_mouths = 0;
// What fresh water takes from the light (1/m): a little tea in it. The colour of the silt.
uniform vec3 river_absorption = vec3(0.42, 0.13, 0.17);
uniform vec3 silt_color : source_color = vec3(0.60, 0.53, 0.38);


// How much of the water at [param at] (from the eye, world axes, m; [param wrap]: sea_wrap there) is a river's (0..1), and in [param silt] what it carries (1/m).
float river_plume(vec3 at, vec3 wrap, out float silt) {
	float fresh = 0.0;
	float torn = 2.0;
	silt = 0.0;
	for (int i = 0; i < river_mouths; i++) {
		vec3 q = at - river_mouth[i].xyz;
		float hw = river_mouth[i].w;
		vec3 way = river_mouth_way[i].xyz;
		float x = dot(q, way), reach = 9.0 * hw + 60.0;
		float y = length(q - way * x) / (1.05 * hw + 0.26 * max(x, 0.0));
		if (x < -3.0 * hw || x > 5.0 * reach || y > 1.6) {
			continue;
		}
		if (torn > 1.5) {
			torn = 1.4 * (length(sea_noise_slope(wrap / 64.0, 128, 31u)) - 0.75);
		}
		// A clean jet at the mouth, then its edges go to rags.
		float open = smoothstep(0.0, 4.0 * hw, x);
		y += 0.30 * torn * open;
		float f = exp(-max(x, 0.0) / reach) * smoothstep(-3.0 * hw, 0.0, x) * (1.0 - smoothstep(mix(0.85, 0.35, open), 1.15, y));
		if (f > fresh) {
			fresh = f;
			silt = river_mouth_way[i].w * f * f;
		}
	}
	return fresh;
}


// Does the river's own surface stand whole over the sea at [param at] (RiverNetNative.Water)? Well within its edges: nothing of the sea is missed.
bool river_stands(vec3 at) {
	for (int i = 0; i < river_mouths; i++) {
		vec3 q = at - river_mouth[i].xyz;
		float hw = river_mouth[i].w, x = dot(q, river_mouth_way[i].xyz);
		if (x > 0.0 && x < 34.0 + 0.7 * hw && length(q - river_mouth_way[i].xyz * x) < 0.6 * hw) {
			return true;
		}
	}
	return false;
}


// How far past the shore (m) [param at] is, before a mouth or in it: under 0, that much before it. -1e4: near none. [param wide]: the river's half width.
float river_past_shore(vec3 at, out float wide) {
	wide = 1.0;
	for (int i = 0; i < river_mouths; i++) {
		vec3 q = at - river_mouth[i].xyz;
		float hw = river_mouth[i].w, x = dot(q, river_mouth_way[i].xyz);
		if (x > -60.0 - 2.0 * hw && x < 100.0 + 3.0 * hw && length(q - river_mouth_way[i].xyz * x) < 1.5 * hw + 4.0) {
			wide = hw;
			return x;
		}
	}
	return -1e4;
}


// sea_water_column, of a water that is [param fresh] of it a river's, with [param silt] in it.
vec3 river_sea_column(vec3 bed, float depth, float mu_sun, float mu_view, float fresh, float silt, out vec3 through) {
	vec3 b = backscatter_per_m * vec3(0.205, 0.422, 1.0);
	vec3 take = mix(absorption_per_m, river_absorption, fresh) + b;
	through = exp(-(take + silt) * max(depth, 0.0) * (1.0 / max(mu_sun, 0.2) + 1.0 / max(mu_view, 0.2)));
	return bed * through + (sea_deep_reflectance() * (absorption_per_m + b) + 0.5 * silt_color * silt) / (take + silt) * (1.0 - through);
}
