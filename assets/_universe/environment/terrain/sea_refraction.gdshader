shader_type spatial;
// Technique A of the ocean bench (docs/SEA.md, Optics): the level sea as an "alpha-1 transparent". Drawn in the
// transparent pass right after the aerial perspective (render_priority -99 > -100) with ALPHA = 1, so the order
// between sea chunks does not matter, writing its depth so the dust, the smoke and every later transparent sort
// against it. It reads the opaque frame — the sea bed as the ground drew it, before any air — and its depth:
//   - the bed seen through the water, moved by the ripples (refraction), absorbed along its path through the water
//     (Beer-Lambert per channel, on the depth the depth buffer gives for the point shown);
//   - the air between the eye and the surface added by itself, from the aerial pass's own table (aerial_lut, the
//     same uniforms, handed over by AtmosphereRenderer.share_aerial), and the wind's dust over it: the sea and the
//     land next to it get the same haze.
// Near only: past the table (50 km) the air would have to be marched per pixel, and from afar the bed cannot be
// told from bed_color. Toward body/sea_far_distance_m the bed's picture fades into technique C's analytic bed
// (sea_far_distance_m, set by PlanetTerrain), where PlanetTerrain hands the chunk C (sea_surface): no step.
render_mode blend_mix, depth_draw_always, cull_back;

#include "res://assets/_universe/environment/terrain/sea_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/aerial_lut.gdshaderinc"
#include "res://scenes/planet/rivers/river_plume.gdshaderinc"

// PlanetTerrain reads this name in the shader's code: the ground under this sea loses its air-side gloss (the bed
// seen through the water is the ground's picture; its wet sheen under water was a second, wrong mirror).
const bool SEA_GROUND_MATTE = true;
// SeaWaveDriver reads this name too (ocean step 5): this sea reads the depth buffer, so it may draw the swash over the
// beach as a lifted shell (shore_shell).
const bool SEA_SHELL_OK = true;

uniform sampler2D sea_screen : hint_screen_texture, filter_linear;
uniform sampler2D sea_depth_texture : hint_depth_texture, filter_nearest;
// Share of the sky over the camera (AtmosphereRenderer, as the aerial pass's).
uniform float open_sky : hint_range(0.0, 1.0) = 1.0;

group_uniforms refraction;
// How far the ripples move the bed's picture (1 = a flat bed seen through water of index 1.333).
uniform float refraction_strength : hint_range(0.0, 4.0) = 1.0;
// Where PlanetTerrain hands the chunks technique C (m, body/sea_far_distance_m; 0 = never): the bed's picture
// fades into C's bed_color from 60 % to 90 % of it.
uniform float sea_far_distance_m = 0.0;
group_uniforms;

// The wind's dust over the sky the sea mirrors (1), as the aerial pass lays it over the dome; 0 = scatter() alone
// (the bench's comparison, step 3's sea).
uniform int mirror_dust : hint_range(0, 1) = 1;

group_uniforms shore_a;
// Ocean step 5: the sand the breaking sea holds up, as a scattering coefficient (1/m) where the sea is fully broken
// (the inner surf zone; 0.6 of it in the swash). 0 = clear water everywhere (step 4).
uniform float surf_turbidity_per_m : hint_range(0.0, 20.0) = 3.0;
// Ocean step 6 (shore_v6): the same where the stirred sand is thickest (just behind a breaking front, in a plume).
uniform float surf_turbidity_v6_per_m : hint_range(0.0, 20.0) = 1.0;
// Ocean step 5: the sun focused on the bed by the waves (Nova body/sea_caustics), and how strongly.
uniform int caustics_on : hint_range(0, 1) = 0;
uniform float caustic_strength : hint_range(0.0, 2.0) = 1.0;
// Share of the light on the bed that came straight from the sun (the rest, the sky's, is not focused).
uniform float caustic_sun_share : hint_range(0.0, 1.0) = 0.7;
group_uniforms;


void vertex() {
	SEA_VERTEX
}


// Distance from the eye of the opaque surface drawn at [param uv] (the sky: very far).
float sea_bed_distance(vec2 uv, mat4 inv_projection) {
	float raw = texture(sea_depth_texture, uv).r;
	if (raw <= 0.0) {
		return 1e9;
	}
	vec4 p = inv_projection * vec4(uv * 2.0 - 1.0, raw, 1.0);  // reverse-Z: NDC = (uv * 2 - 1, depth)
	return length(p.xyz / p.w);
}


void fragment() {
	vec3 sea_dx = dFdx(sea_wrap);
	vec3 sea_dy = dFdy(sea_wrap);
	// Ocean step 5: over the beach the mesh is a shell lifted over the bed; the swash reaches up to SEA_SWASH_TOP_M.
	bool swash = shore_shell == 1 && shore_swash == 1 && shore_mode > 0 && sea_waves > 0 && sea_depth < 4.0;
	// The near mesh's depth is a 32 m bathymetry: its waterline is the depth test's (it is cut only well inland).
	float cut = sea_patch > 0.5 ? -0.5 : 0.0;
	if (swash) {
		cut = -SEA_SWASH_TOP_M - (sea_patch > 0.5 ? SEA_SHELL_M : 0.0);
	}
	vec3 from_eye = (INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz;
	if (sea_depth <= cut || sea_handed_over(VERTEX, VIEW_MATRIX) || river_stands(from_eye)) {
		discard;
	}
	float surface_dist = length(VERTEX);
	vec3 radial_view0 = normalize((VIEW_MATRIX * vec4(sea_radial_world, 0.0)).xyz);
	float mu_air = max(dot(radial_view0, VIEW), 1e-3);
	float bed_dist = sea_bed_distance(SCREEN_UV, INV_PROJECTION_MATRIX);

	// --- the shore's own water level under the drawn surface (ocean step 5) ---
	// The drawn surface stands sea_drawn_h over the still water, sea_lift of it the shell's. The bed under it is where
	// the depth buffer says, its height known to the millimetre. The water there: the sea's surface (the waves and the
	// infragravity level near the shore), or the swash's thin lens over the beach, or nothing (the pixel shows the dry
	// ground: discarded). The pixel's ray is followed from the drawn point to that surface.
	vec3 wrap = sea_wrap;
	float depth = sea_depth;
	float film = -1.0;       // the swash's thickness here when this is the swash's lens (m), else -1
	float edge_foam = 0.0;
	if (swash) {
		float z_bed = sea_drawn_h - max(bed_dist - surface_dist, 0.0) * mu_air;
		// Over the computed beach (step 6) the swash runs up its face (shore_face): the wet sand's own slope, the same front.
		ShoreSite site = shore_site(sea_wrap, shore_v6 == 1 && shore_face > 0.0 ? shore_face : length(sea_grad));
		vec4 st = shore_runup_stats(site.beta);
		float level;
		float front = shore_front(site, shore_time, st, level);
		level *= 1.0 - smoothstep(0.0, 2.0 * max(st.z, 0.05), -z_bed);  // the infragravity level fades offshore
		front = max(front, level);
		// Step 6b, over a computed beach: behind the berm's crest (the near mesh knows its distance inland) no run-up
		// reaches the hollow of the back-beach (it would have to top the crest): the still water only.
		if (shore_v6 == 1 && shore_dean.x > 0.0 && sea_beach.x < 1e5 && sea_beach.x > shore_crest_x) {
			level = 0.0;
			front = 0.0;
		}
		float open_h = sea_drawn_h - sea_lift + level;  // the sea's own surface here
		float lens = shore_film(z_bed, level, front);
		float zs = open_h;
		if (z_bed >= open_h) {
			if (lens <= 0.0) {
				discard;  // dry: the ground as drawn, with its own air
			}
			film = lens;
			zs = z_bed + lens;
			// The front's foam: a band of bubbles at the leading edge, brighter while it runs up.
			float level_b;
			float before = shore_front(site, shore_time - 0.5, st, level_b);
			float edge_w = 0.25 * site.beta + 0.002;
			edge_foam = exp(-max(front - z_bed, 0.0) / edge_w) * (front > before ? 1.0 : 0.45);
			if (shore_v6 == 1) {
				// Step 6: the front's bubbles in patches along the shore (a bore's edge is not a ruled line).
				// Step 6b: never below half (the moving waterline must read from the ankle), and a little wider.
				edge_foam = exp(-max(front - z_bed, 0.0) / (1.6 * edge_w)) * (front > before ? 1.0 : 0.55);
				edge_foam *= 0.5 + 0.5 * smoothstep(0.35, 0.7, shore_vnoise(sea_wrap * (512.0 / 8192.0), 512));
			}
		} else if (lens > 0.0) {
			zs = max(open_h, z_bed + lens);
		}
		// Along the ray from the drawn point to the water's surface (positive: farther).
		float along = (sea_drawn_h - zs) / mu_air;
		along = clamp(along, -surface_dist * 0.9, max(bed_dist - surface_dist, 0.0));
		vec3 step_view = normalize(VERTEX) * along;
		vec3 step_model = transpose(mat3(MODEL_MATRIX)) * (INV_VIEW_MATRIX * vec4(step_view, 0.0)).xyz;
		wrap = sea_wrap + step_model;
		surface_dist += along;
		depth = max(zs - z_bed, 0.0);
		float nearer = surface_dist / max(length(VERTEX), 1e-3);
		sea_dx *= nearer;
		sea_dy *= nearer;
		vec4 clip = PROJECTION_MATRIX * vec4(VERTEX + step_view, 1.0);
		DEPTH = clip.z / clip.w;
	} else {
		DEPTH = FRAGCOORD.z;
	}
	vec3 surface_view = normalize(VERTEX) * surface_dist;
	SeaSurface s = sea_surface_at(VIEW, MODEL_MATRIX, VIEW_MATRIX, sea_dx, sea_dy, wrap, depth);
	if (film >= 0.0) {
		// The swash's lens: thin water, its edge white with bubbles; the Fresnel of a film (it mirrors like deep water).
		s.foam = max(s.foam, 0.85 * edge_foam * smoothstep(0.35, 0.65, shore_foam_pattern(wrap, -normalize(sea_grad
				+ vec3(1e-6)), 0.4, shore_time)));
	}

	// The bed shown behind this pixel, moved by the ripples' tilt: a sideways step of (1 - 1/n) x tilt x depth at
	// the bed, on the screen. A step onto something in front of the water (a rock, a leg) is not taken.
	float bed_down = clamp((bed_dist - surface_dist) * mu_air, 0.0, 1e4);  // vertical depth of the bed point shown
	vec3 tilt = s.n_view - s.radial_view;
	vec2 step_uv = vec2(tilt.x, -tilt.y) * (0.25 * refraction_strength * min(bed_down, 4.0))
			* vec2(PROJECTION_MATRIX[0][0], PROJECTION_MATRIX[1][1]) * 0.5 / max(surface_dist, 0.5);
	vec2 uv = SCREEN_UV + step_uv;
	float moved_dist = sea_bed_distance(uv, INV_PROJECTION_MATRIX);
	if (moved_dist < surface_dist || any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) {
		uv = SCREEN_UV;
	} else {
		bed_down = clamp((moved_dist - surface_dist) * mu_air, 0.0, 1e4);
	}
	vec3 bed = textureLod(sea_screen, uv, 0.0).rgb;
	if (sea_patch > 0.5 && shore_soft_m > 0.0) {
		// The near mesh's edge: from the depth the depth buffer shows under it, not its coarse bathymetry.
		s.fresnel *= smoothstep(0.0, shore_soft_m, bed_down) / max(smoothstep(0.0, shore_soft_m, depth), 1e-3);
		s.fresnel = min(s.fresnel, sea_fresnel(s.nv));
	}
	// Ocean step 5: the sun focused on the bed by the waves over it (caustics), on the sunlit share of the bed's light:
	// the Laplacian of the surface where the bed's refracted sun ray crossed it.
	vec3 dbg_caustic = vec3(1.0, -1.0, 0.0);  // debug 16: the caustic factor, the sun's height, |Laplacian| / 10
	if (caustics_on == 1 && sea_waves > 0 && bed_down > 0.01 && bed_down < 6.0) {
		vec3 up_m = normalize(sea_up_model);
		vec3 sun_m = transpose(mat3(MODEL_MATRIX)) * star_dir_world;
		float mu_s = dot(sun_m, up_m);
		dbg_caustic.y = mu_s;
		if (mu_s > 0.05) {
			vec3 bed_view = normalize(VERTEX) * (surface_dist + bed_down / mu_air);
			vec3 bed_off = transpose(mat3(MODEL_MATRIX)) * (INV_VIEW_MATRIX * vec4(bed_view - surface_view, 0.0)).xyz;
			vec3 sun_h = sun_m - up_m * mu_s;
			float sin_r = length(sun_h) / SEA_IOR;
			float tan_r = sin_r / sqrt(max(1.0 - sin_r * sin_r, 1e-4));
			vec3 pc = wrap + bed_off + (length(sun_h) > 1e-5 ? normalize(sun_h) * (tan_r * bed_down) : vec3(0.0));
			float lap = sea_wave_laplacian(pc, up_m, length(abs(sea_dx) + abs(sea_dy)), bed_down);
			if (sea_waves == 4) {
				lap += sea_ripple_curve(pc, sea_dx, sea_dy, bed_down);
			}
			// Step 6b: in a few decimetres of water near the eye the light network comes from the capillary ripples
			// (12.5 and 3 cm), not from the waves: their Laplacian too (four more ripple evaluations, near only).
			if (shore_v6 == 1 && fine_ripple_share > 0.0 && bed_down < 0.6 && surface_dist < 25.0) {
				lap += smoothstep(25.0, 10.0, surface_dist) * sea_fine_laplacian(pc, up_m, MODEL_MATRIX, s.fine_lobe,
						bed_down);
			}
			float caustic = shore_caustic(bed_down, lap);
			dbg_caustic = vec3(caustic, mu_s, clamp(0.1 * abs(lap), 0.0, 1.0));
			bed *= max(1.0 + caustic_sun_share * caustic_strength * (caustic - 1.0) * smoothstep(0.05, 0.2, mu_s), 0.0);
		}
	}

	// Through the water: the light that lit the pictured bed came down through it too (the ground drew it dry).
	vec3 b = backscatter_per_m * vec3(0.205, 0.422, 1.0);
	float path = bed_down * (1.0 / max(s.mu_sun, 0.2) + 1.0 / max(s.mu_view, 0.2));
	// Ocean step 5: where the sea breaks it stirs the sand up (and the swash carries it): suspended sand scatters
	// (surf_turbidity_per_m at full surf), the water turns a milky beige-green and hides the bed under a few decimetres.
	float turbid = surf_turbidity_per_m * max(s.surf, film >= 0.0 ? 0.6 : 0.0);
	if (shore_v6 == 1) {
		// Ocean step 6: the sand stirred up behind each breaking front, settling over the wave's period, in drifting
		// plumes, thinning seaward with the breaking itself (no edge), a little in the swash's thin lens.
		turbid = surf_turbidity_v6_per_m * max(s.stir, film >= 0.0 ? 0.3 : 0.0) * shore_plume(wrap, shore_time);
	}
	// Where a river comes in, its water and its silt.
	float silt;
	float fresh = river_plume(from_eye, wrap, silt);
	vec3 take = mix(absorption_per_m, river_absorption, fresh) + b;
	vec3 through = exp(-(take + turbid + silt) * path);
	// The water's own colour, lit by Godot (ALBEDO): clear water's, and the stirred sand's (half its light back up).
	// Step 6: grains in suspension with the surf's bubbles send back about as much as the sand itself (0.9 of the bed's
	// colour): the stirred water hides the bed without turning darker than it (step 5's half made brown patches).
	vec3 r_inf = (sea_deep_reflectance() * (absorption_per_m + b) + (shore_v6 == 1 ? 0.9 : 0.5) * bed_color * turbid
			+ 0.5 * silt_color * silt) / max(take + turbid + silt, vec3(1e-6));
	vec3 water = sea_bubbled(r_inf * (1.0 - through), s.bubbles);
	// Toward technique C's chunks: C's analytic bed instead of the picture.
	float analytic = sea_far_distance_m > 0.0
			? smoothstep(0.6 * sea_far_distance_m, 0.9 * sea_far_distance_m, surface_dist) : 0.0;
	vec3 c_through;
	vec3 c_body = sea_bubbled(river_sea_column(bed_color, depth, s.mu_sun, s.mu_view, fresh, silt, c_through), s.bubbles);

	// The air between the eye and the surface, as the aerial pass has it for the ground next to the sea.
	vec3 world_dir = normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz);
	vec3 air;
	vec3 air_t;
	if (surface_dist < aerial_lut_distance) {
		aerial_lut_at(SCREEN_UV, surface_dist, air, air_t);
	} else {
		air = scatter(vec3(0.0), world_dir, surface_dist, view_steps, light_steps, air_t);
	}
	air *= open_sky;
	float dust_t = 1.0;
	vec3 dust = vec3(0.0);
	if (dust_density > 0.0 || dust_far_density > 0.0) {
		dust = dust_march(world_dir, surface_dist, FRAGCOORD.xy, dust_t) * open_sky;
	}
	vec3 t = air_t * dust_t;
	// The clouds' shadow: the aerial pass lays it on what it draws over, not on this water, drawn after it.
	vec3 lit = t;
	if (clouds_on) {
		lit *= cloud_shade(world_dir * surface_dist);
		air *= cloud_air;
	}

	// The whitecaps: white and matte where they lie, taking from the water what they cover.
	float transmit = (1.0 - s.fresnel) * (1.0 - s.foam);
	ALBEDO = (mix(water, c_body, analytic) * transmit + foam_albedo * s.foam) * lit;
	sea_foam_v = s.foam;
	sea_crest_v = s.crest * transmit;
	METALLIC = 0.0;
	ROUGHNESS = s.roughness;
	// The sky's reflection, through the air in front: the atmosphere's own sky, or Godot's radiance map (its F0 is a
	// single number: the air's mean).
	SPECULAR = sky_reflection == 0
			? sea_specular_for(s.fresnel * dot(t, vec3(0.2126, 0.7152, 0.0722)), s.roughness, s.nv) : 0.0;
	NORMAL = s.n_view;
	sea_wind_view = s.wind_view;
	sea_lobe = s.lobe;
	sea_air_t = lit;
	EMISSION = bed * through * (transmit * (1.0 - analytic)) * lit + air * dust_t + dust;
	float from_table = 0.0;
	vec3 sky = sky_reflection == 1 || sea_debug == 2 ? sea_sky(s, VIEW, surface_view, INV_VIEW_MATRIX, from_table)
			: vec3(0.0);
	// The mirrored ray crosses the same wind dust as the dome's sky (aerial_perspective: sky x its transmittance +
	// its light), marched from the eye along the mirrored direction: the dome's own dust there, what a mirror at the
	// eye's feet shows. Without it a sea under a dusty sky mirrored a clear one (at the beach of Tarsis 4, 10 h, 7 m/s:
	// the dome 1 degree over the horizon is 2.6 times scatter() alone in red, the water showed scatter() alone).
	// The sky table (ocean step 5, sea_sky_blur) already holds that dust: marched only where the sky is.
	if ((sky_reflection == 1 || sea_debug == 2) && mirror_dust == 1 && (dust_density > 0.0 || dust_far_density > 0.0)
			&& from_table < 0.999) {
		float mirror_t;
		vec3 mirror_light = dust_march(sea_mirror_dir(s, VIEW, INV_VIEW_MATRIX), max(dust_range, dust_far_range),
				FRAGCOORD.xy, mirror_t);
		sky = mix(sky * mirror_t + mirror_light, sky, from_table);
	}
	if (sky_reflection == 1) {
		EMISSION += sky * (s.fresnel * (1.0 - s.foam)) * t;
	}
	if (sea_debug > 0) {
		ALBEDO = vec3(0.0);
		SPECULAR = 0.0;
		EMISSION = sea_debug == 8 || sea_debug == 9 ? sea_sky_debug(s, VIEW, surface_view, INV_VIEW_MATRIX)
				: sea_debug_color(s, VIEW, sky);
		if (sea_debug == 11) {
			EMISSION = air * dust_t + dust;
		} else if (sea_debug == 12) {
			EMISSION = sky * (s.fresnel * (1.0 - s.foam)) * t;
		} else if (sea_debug == 13) {
			EMISSION = bed * through * (transmit * (1.0 - analytic)) * t;
		} else if (sea_debug == 14) {
			EMISSION = vec3(s.foam);
		} else if (sea_debug == 15) {
			EMISSION = vec3(2.0 * s.sky_sigma);
		} else if (sea_debug == 16) {
			EMISSION = vec3(0.25 * dbg_caustic.x, max(dbg_caustic.y, 0.0), dbg_caustic.z);
		}
	}
	ALPHA = 1.0;
}


void light() {
	if (sea_debug == 0) {
		sea_light(NORMAL, VIEW, LIGHT, LIGHT_COLOR, ATTENUATION, DIFFUSE_LIGHT, SPECULAR_LIGHT);
	}
}
