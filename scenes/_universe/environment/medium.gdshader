shader_type spatial;
// The medium: the dust drawn as volumes -- the dust walls (WeatherPhenomena) and a volcano's smoke (VolcanoPlume) --
// in ONE full-screen pass (MediumPass), drawn after the aerial pass and before every other transparent thing.
//
// Each was its own transparent object, and Godot sorts those one by one, by the distance of their box: two volumes
// that cross have no right order, and a wall behind a plume was drawn over it (2026-12-01). Here every volume is
// walked along the same ray, each with its own steps (the same numbers as dust_wall_volume.gdshader and
// plume.gdshader, through wall_medium.gdshaderinc and plume_medium.gdshaderinc), and what each step shows is put in
// one of BINS slices of the ray by its distance. The slices are then laid front to back: what is nearer hides what
// is farther, whichever volume it belongs to. Within one slice the walls are laid before the smoke.
//
// Only where two volumes' stretches of the ray overlap (crossing): elsewhere, most of the screen, each volume is
// summed as its own shader summed it and the volumes are laid in the order the ray enters them, which is exact and
// costs what the separate shaders cost. Writing every step to a slice picked at run time is slow on a GPU (the array
// lives in memory, not in registers): done everywhere, the pass cost a quarter more than the separate shaders.
//
// Premultiplied output (blend_premul_alpha). The air between the eye and the dust (air_between) is laid over each
// volume at its own distance, as their own shaders lay it, or once over the slices where they cross: where the
// pass took over from the separate shaders, the picture changed less (2026-12-02).
render_mode unshaded, blend_premul_alpha, depth_test_disabled, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "res://scenes/planet/weather/dust_sea_light.gdshaderinc"
#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"
#include "res://scenes/planet/weather/wall_medium.gdshaderinc"
#include "res://assets/_universe/environment/terrain/volcano/plume_medium.gdshaderinc"

uniform sampler2D medium_depth : hint_depth_texture, filter_nearest, repeat_disable;
// The share of the dust sea's extinction each volume is fogged by (dust_sea_light.gdshaderinc's sea_fog_share):
// the walls' WeatherPhenomena.SEA_FOG_SHARE, the smoke the whole of it (plume.gdshader).
uniform float medium_wall_fog_share = 0.4;
uniform float medium_plume_fog_share = 1.0;
// The box round the plume's puffs (VolcanoPlume._update_smoke_bounds, the plume's frame): a ray that misses it skips
// the puffs, as the plume's own box drew only where it stood.
uniform vec3 plume_box_center = vec3(0.0);
uniform vec3 plume_box_size = vec3(0.0);

// Slices of the ray between the nearest volume's entry and the farthest one's exit.
const int BINS = 16;
// A wall's cover is shown as smoothstep(0, WALL_OPAQUE, cover), as dust_wall_volume.gdshader shows it: nearly opaque
// is opaque (the star behind must not shine through it), and its thin dust a little denser.
const float WALL_OPAQUE = 0.93;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

// sea_fog (dust_sea_light.gdshaderinc) with the share of the sea's extinction given: each volume has its own.
float sea_fog_at(float distance_m, float alt, float share) {
	if (sea_beta <= 0.0) {
		return 1.0;
	}
	float low = min(alt, sea_eye_alt);
	float high = max(alt, sea_eye_alt);
	float under = high - low > 1.0 ? clamp(sea_light_depth(low, min(high, sea_top)) / (high - low), 0.0, 1.0)
			: (low < sea_top ? (low < sea_base ? sea_below_share : 1.0) : 0.0);
	return exp(-sea_beta * share * distance_m * under);
}

void fragment() {
	vec4 toward = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 1.0, 1.0);
	vec3 view_dir = normalize(toward.xyz / toward.w);
	float depth = textureLod(medium_depth, SCREEN_UV, 0.0).r;
	float scene_t = 1e12;
	if (depth > 0.0) {
		vec4 vp = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
		scene_t = length(vp.xyz / vp.w);
	}
	float jitter = fract(52.9829189 * fract(dot(FRAGCOORD.xy, vec2(0.06711056, 0.00583715))));

	// Each volume's stretch of the ray (metres from the eye), and the whole of them.
	float lo = 1e20;
	float hi = -1.0;
	float wall_in[WALLS];
	float wall_out[WALLS];
	for (int k = 0; k < WALLS; k++) {
		wall_in[k] = 0.0;
		wall_out[k] = -1.0;
		if (k >= wall_count) {
			continue;
		}
		vec3 eye = wall_from_view[k][3].xyz;
		vec3 dir = mat3(wall_from_view[k]) * view_dir;
		vec3 inv = 1.0 / dir;
		vec3 t_low = (vec3(-0.5) - eye) * inv;
		vec3 t_high = (vec3(0.5) - eye) * inv;
		vec3 t_near = min(t_low, t_high);
		vec3 t_far = max(t_low, t_high);
		float t_in = max(max(t_near.x, max(t_near.y, t_near.z)), 0.0);
		float t_out = min(min(t_far.x, min(t_far.y, t_far.z)), scene_t);
		if (t_out > t_in) {
			wall_in[k] = t_in;
			wall_out[k] = t_out;
			lo = min(lo, t_in);
			hi = max(hi, t_out);
		}
	}
	vec3 ro = plume_from_view[3].xyz;
	vec3 rd = mat3(plume_from_view) * view_dir;
	uint hits[7];
	for (int word = 0; word < 7; word++) {
		hits[word] = 0u;
	}
	float t0 = 1e20;
	float t1 = -1.0;
	bool through_box = false;
	if (plume_on) {
		vec3 inv = 1.0 / rd;
		vec3 t_low = (plume_box_center - 0.5 * plume_box_size - ro) * inv;
		vec3 t_high = (plume_box_center + 0.5 * plume_box_size - ro) * inv;
		vec3 t_near = min(t_low, t_high);
		vec3 t_far = max(t_low, t_high);
		float box_in = max(max(t_near.x, max(t_near.y, t_near.z)), 0.0);
		float box_out = min(t_far.x, min(t_far.y, t_far.z));
		through_box = box_out > box_in && box_in < scene_t;
	}
	if (through_box) {
		for (int i = 0; i < plume_puff_count; i++) {
			if (plume_puff_b[i].x <= 0.03) {
				continue;
			}
			vec4 s = plume_puff_a[i];
			vec3 oc = ro - s.xyz;
			float bb = dot(oc, rd);
			float h = bb * bb - dot(oc, oc) + s.w * s.w;
			if (h <= 0.0) {
				continue;
			}
			h = sqrt(h);
			float tn = max(-bb - h, 0.0);
			float tf = -bb + h;
			if (tf <= 0.0 || tn >= scene_t) {
				continue;
			}
			hits[i / 32] |= 1u << uint(i % 32);
			t0 = min(t0, tn);
			t1 = max(t1, tf);
		}
		t1 = min(t1, scene_t);
		if (t1 > t0) {
			lo = min(lo, t0);
			hi = max(hi, t1);
		}
	}
	if (hi <= lo) {
		discard;
	}
	float width = max((hi - lo) / float(BINS), 1.0);
	bool plume_crossed = through_box && t1 > t0;
	// Whether two volumes' stretches of the ray overlap.
	bool crossing = false;
	for (int i = 0; i < wall_count; i++) {
		if (wall_out[i] <= wall_in[i]) {
			continue;
		}
		if (plume_crossed && max(wall_in[i], t0) < min(wall_out[i], t1)) {
			crossing = true;
		}
		for (int j = i + 1; j < wall_count; j++) {
			if (wall_out[j] > wall_in[j] && max(wall_in[i], wall_in[j]) < min(wall_out[i], wall_out[j])) {
				crossing = true;
			}
		}
	}

	// Crossing, the slices: rgb what they show (premultiplied), a what they let through. One set for every volume: a
	// step is laid behind what its slice already holds.
	vec4 slices[BINS];
	if (crossing) {
		for (int b = 0; b < BINS; b++) {
			slices[b] = vec4(0.0, 0.0, 0.0, 1.0);
		}
	}
	// Not crossing, each volume summed alone (the walls, then the smoke at WALLS): rgb what it shows, a what it lets
	// through; the distance it is seen at, weighted; where the ray enters it.
	vec4 alone[WALLS + 1];
	float alone_seen[WALLS + 1];
	float alone_in[WALLS + 1];
	for (int k = 0; k <= WALLS; k++) {
		alone[k] = vec4(0.0, 0.0, 0.0, 1.0);
		alone_seen[k] = 0.0;
		alone_in[k] = 1e20;
	}

	// The walls (dust_wall_volume.gdshader's march, t in metres from the eye).
	for (int k = 0; k < wall_count; k++) {
		float t_in = wall_in[k];
		float t_out = wall_out[k];
		if (t_out <= t_in) {
			continue;
		}
		vec3 eye = wall_from_view[k][3].xyz;
		vec3 dir = mat3(wall_from_view[k]) * view_dir;
		vec3 size = wall_size[k].xyz;
		float stride_m = max(wall_step_m, t_in * wall_step_far);
		vec3 sun = normalize(wall_sun[k].xyz);
		float toward_sun = max(dot(normalize(dir * size), sun), 0.0);
		float glow = 1.0 + wall_forward * toward_sun * toward_sun * toward_sun * toward_sun;
		float thick = wall_extinction * wall_form[k].w;
		float open_air = wall_tint[k].a;
		float through = 1.0;
		vec3 summed = vec3(0.0);
		float seen = 0.0;
		vec3 colour = wall_tint[k].rgb;
		vec3 light_here = vec3(wall_sun[k].w);
		float t = t_in + jitter * stride_m;
		int dense = 0;
		float sunlit = 1.0;
		float sky = 1.0;
		for (int i = 0; i < wall_steps; i++) {
			if (t >= t_out) {
				break;
			}
			float at_t = t;
			vec3 u = eye + dir * t;
			float d = wall_density(u, k);
			float stride = d <= 0.002 ? wall_thin_stride : (d < 0.03 ? 0.5 : 1.0);
			t += stride_m * stride;
			if (d > 0.002) {
				vec3 m = u * size;
				float alt = (u.y + 0.5) * size.y + wall_size[k].w;
				if (dense % max(wall_light_every, 1) == 0) {
					float shade = 0.0;
					float reach = wall_sun_step_m;
					for (int j = 0; j < wall_sun_steps; j++) {
						shade += wall_density_coarse((m + sun * reach * 1.5) / size, k) * reach;
						reach *= 2.0;
					}
					sunlit = exp(-shade * thick * 0.6);
					sky = mix(0.25, 1.0, exp(-wall_density_coarse((m + vec3(0.0, wall_sun_step_m * 2.5, 0.0)) / size, k) * 1.5));
					colour = wall_colour_at(u, k);
					light_here = sea_light(alt, sun.y, sunlit, glow, sky,
							wall_sun[k].w * (wall_ambient * sky + (1.0 - wall_ambient) * sunlit * glow * wall_sun_tint[k].rgb));
				}
				dense++;
				float flash = 0.0;
				for (int j = 0; j < WALL_SPARKS; j++) {
					vec4 spark = wall_sparks[k * WALL_SPARKS + j];
					vec3 away = (m - spark.xyz) / wall_spark_reach_m;
					flash += spark.w * exp(-dot(away, away));
				}
				float taken = (1.0 - exp(-d * thick * stride_m * stride)) * sea_fog_at(t, alt, medium_wall_fog_share);
				vec3 shown = colour * light_here + wall_spark_glow_colour * wall_spark_power * flash;
				int b = clamp(int((at_t - lo) / width), 0, BINS - 1);
				if (crossing) {
					slices[b].rgb += shown * (slices[b].a * taken);
					slices[b].a *= 1.0 - taken;
				}
				summed += shown * (through * taken);
				seen += through * taken * t;
				through *= 1.0 - taken;
				if (through < 0.01) {
					break;
				}
			}
		}
		// Shown as dust_wall_volume.gdshader shows it (WALL_OPAQUE), none from a cave (open_air): its cover set to
		// that, its light with it. Crossing, the slices it lies in are scaled alike (with a wall laid before it in
		// the same slices: two walls crossing a plume on one pixel, seldom).
		float cover = 1.0 - through;
		float shown_alpha = clamp(smoothstep(0.0, WALL_OPAQUE, cover) * open_air, 0.0, 1.0);
		float boost = cover > 0.001 ? shown_alpha / cover : 0.0;
		if (crossing) {
			for (int b = 0; b < BINS; b++) {
				slices[b] = vec4(slices[b].rgb * boost, 1.0 - min((1.0 - slices[b].a) * boost, 1.0));
			}
		}
		alone[k] = vec4(summed * boost, 1.0 - shown_alpha);
		alone_seen[k] = cover > 0.001 ? seen / cover : t_in;
		alone_in[k] = t_in;
	}

	// The smoke (plume.gdshader's march, t in metres from the eye: the plume's frame is a turn and a shift of the
	// camera's).
	if (plume_crossed) {
		vec3 summed = vec3(0.0);
		float seen = 0.0;
		float shows = 1.0;
		float pix_angle = 2.0 / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
		float fine = max(t0 * 0.0022, 12.0);
		float coarse = fine * 3.0;
		float t = t0 + coarse * jitter;
		bool inside = false;
		int empty = 0;
		float mu = dot(rd, plume_sun_dir);
		float phase = min(mix(plume_phase_hg(mu, 0.55), plume_phase_hg(mu, -0.2), 0.35) * 12.566, 1.9);
		float trans = 1.0;
		for (int st = 0; st < plume_max_steps; st++) {
			if (t > t1 || trans < 0.04) {
				break;
			}
			vec3 p = ro + rd * t;
			float pix = t * pix_angle;
			fine = max(t * 0.0022, 12.0);
			coarse = fine * 3.0;
			uint near[7];
			for (int word = 0; word < 7; word++) {
				near[word] = 0u;
				uint bits = hits[word];
				while (bits != 0u) {
					int bit = plume_first_bit(bits);
					int i = word * 32 + bit;
					bits &= bits - 1u;
					vec4 sphere = plume_puff_a[i];
					float centre_t = dot(sphere.xyz - ro, rd);
					if (abs(t - centre_t) <= sphere.w * 1.4) {
						near[word] |= 1u << uint(bit);
					}
				}
			}
			if (!inside) {
				if (plume_field_light(p, near, pix) > 0.001) {
					inside = true;
					empty = 0;
					t = max(t - coarse, t0);
				} else {
					t += coarse;
				}
				continue;
			}
			float rho = 0.0;
			float w_sun = 0.0;
			float w_sky = 0.0;
			float w_shade = 0.0;
			float w_cloud = 0.0;
			float w_size = 0.0;
			float w_under = 0.0;
			for (int word = 0; word < 7; word++) {
				uint bits = near[word];
				while (bits != 0u) {
					int i = word * 32 + plume_first_bit(bits);
					bits &= bits - 1u;
					vec4 s = plume_puff_a[i];
					vec3 rel = plume_puff_relative(p, s, plume_puff_b[i].w);
					float d2 = dot(rel, rel);
					if (d2 >= 1.0) {
						continue;
					}
					vec4 pb = plume_puff_b[i];
					vec4 pc = plume_puff_c[i];
					vec3 q = plume_puff_q(rel, pb, pc);
					float texel = plume_texel_m(s.w);
					float k1 = plume_resolve(pix, texel);
					float k2 = plume_resolve(pix, texel / 3.3);
					float n = k1 > 0.0 ? textureLod(plume_billow_tex, q, 0.0).r : 0.5;
					n = mix(0.5, n, k1);
					float n2 = k2 > 0.0 ? textureLod(plume_billow_tex, q * 3.3 + 0.37, 0.0).r : 0.5;
					float billow = smoothstep(0.18, 0.82, n) * (1.0 - 0.28 * k2) + smoothstep(0.2, 0.8, n2) * 0.28 * k2;
					float r = plume_carve(1.0 - sqrt(d2), billow, pb, plume_soft_of(pix, s.w));
					if (r <= 0.0) {
						continue;
					}
					rho += r;
					w_sun += r * pc.x;
					w_sky += r * pc.y * mix(0.25, 1.0, rel.y * 0.5 + 0.5) * mix(0.15, 1.0, billow);
					w_shade += r * pb.y;
					w_cloud += r * pb.w;
					w_size += r * s.w;
					w_under += r * mix(1.0, 0.2, clamp(rel.y * 0.5 + 0.5, 0.0, 1.0));
				}
			}
			if (rho <= 0.001) {
				empty++;
				if (empty > 4) {
					inside = false;
				}
				t += fine;
				continue;
			}
			empty = 0;
			float inv = 1.0 / rho;
			float shade = w_shade * inv;
			float cloudy = w_cloud * inv;
			float size = w_size * inv;
			float probe = size * 0.22;
			vec3 to_vent = vec3(0.0, plume_vent_y, 0.0) - p;
			vec3 probe_dir = plume_vent_probe ? normalize(to_vent) : plume_sun_dir;
			float probe_shade = plume_field_light(p + probe_dir * probe, near, pix) * probe;
			float probe_t = exp(-probe_shade * plume_sigma * 0.3);
			float sun_t = (plume_vent_probe ? 1.0 : probe_t) * w_sun * inv;
			float vent_t = plume_vent_probe ? probe_t : 1.0;
			sun_t *= mix(1.0, 1.0 - exp(-rho * 3.0), 0.5);
			float sky_t = exp(-rho * plume_sigma * size * 0.16) * w_sky * inv;
			vec3 albedo = mix(plume_ash_dark, plume_ash_light, smoothstep(0.1, 0.9, shade));
			albedo = mix(albedo, plume_ash_warm, 0.45 * smoothstep(0.6, 0.95, shade) * (1.0 - cloudy));
			albedo = mix(albedo, plume_cloud_tint, cloudy);
			vec3 light = plume_sun_color * sun_t * phase + plume_sky_color * mix(0.05, 1.0, sky_t);
			light += plume_sun_color * plume_multi_scatter * mix(0.3, 1.0, sky_t);
			light += plume_ground_color * (1.0 - smoothstep(0.0, 1500.0, p.y)) * 0.3;
			float reach2 = dot(to_vent, to_vent) / (plume_lava_reach * plume_lava_reach);
			light += vec3(1.0, 0.3, 0.07) * plume_glow * plume_lava_fill * vent_t * (w_under * inv) / (1.0 + reach2);
			light += plume_flash_tint * plume_flash_inner * (1.0 - smoothstep(0.2, 1.0, max(p.y, 0.0) / max(plume_flash_reach, 1.0)));
			vec3 src = albedo * light;
			src += vec3(1.0, 0.27, 0.05) * plume_glow * exp(-max(p.y, 0.0) / 130.0) * 0.8;
			float stride = fine * mix(5.0, 1.0, clamp(rho * 3.0, 0.0, 1.0));
			float step_t = exp(-rho * plume_sigma * stride);
			float taken = (1.0 - step_t) * sea_fog_at(t, plume_vent_alt_m + p.y, medium_plume_fog_share);
			if (crossing) {
				int b = clamp(int((t - lo) / width), 0, BINS - 1);
				slices[b].rgb += src * (slices[b].a * taken);
				slices[b].a *= 1.0 - taken;
			}
			summed += src * (shows * taken);
			seen += shows * taken * t;
			shows *= 1.0 - taken;
			trans *= step_t;
			t += stride;
		}
		alone[WALLS] = vec4(summed, shows);
		alone_seen[WALLS] = shows < 0.999 ? seen / (1.0 - shows) : t0;
		alone_in[WALLS] = t0;
	}

	// Laid front to back: the slices, the air over them at the distance they are seen at; or the volumes in the order
	// the ray enters them, the air over each at its own distance.
	vec3 world_dir = normalize((INV_VIEW_MATRIX * vec4(view_dir, 0.0)).xyz);
	vec3 col = vec3(0.0);
	float through = 1.0;
	vec3 air_light;
	vec3 air_t;
	if (crossing) {
		float seen_t = 0.0;
		for (int b = 0; b < BINS; b++) {
			col += through * slices[b].rgb;
			seen_t += through * (1.0 - slices[b].a) * (lo + (float(b) + 0.5) * width);
			through *= slices[b].a;
		}
		float covered = 1.0 - through;
		if (covered >= 0.002) {
			air_between(SCREEN_UV, FRAGCOORD.xy, world_dir, seen_t / covered, air_light, air_t);
			col = col * air_t + air_light * covered;
		}
	} else {
		float after = -1.0;
		for (int n = 0; n <= WALLS; n++) {
			int next = -1;
			for (int k = 0; k <= WALLS; k++) {
				if (alone_in[k] > after && alone_in[k] < 1e19 && (next < 0 || alone_in[k] < alone_in[next])) {
					next = k;
				}
			}
			if (next < 0) {
				break;
			}
			after = alone_in[next];
			float covered = 1.0 - alone[next].a;
			if (covered >= 0.0005) {
				air_between(SCREEN_UV, FRAGCOORD.xy, world_dir, alone_seen[next], air_light, air_t);
				col += through * (alone[next].rgb * air_t + air_light * covered);
			}
			through *= alone[next].a;
		}
	}
	float alpha = 1.0 - through;
	if (alpha < 0.002) {
		discard;
	}
	ALBEDO = col;
	ALPHA = alpha;
}
