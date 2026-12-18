// Close-range texture detail of the viscous lava (Kankan's mat_rock_lava_1 / mat_rock_lava_2).
// From afar the procedural look of viscous_lava_appearance.gdshaderinc is kept as it is: these maps only fade in
// under detail_fade_end_m. detail_mode = 0 (the default of a bare ShaderMaterial) never samples them.

// 0 = procedural only, 1 = cooled ropy crust (lava 1) everywhere, 2 = cracked crust (lava 2) everywhere,
// 3 = both, lava 2 while the crust is still hot and lava 1 once it has cooled.
uniform int detail_mode = 0;
// Cooled ropy crust (mat_rock_lava_1): its emission holds the thin glowing seams.
uniform sampler2D crust_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
uniform sampler2D crust_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D crust_roughness : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D crust_emission : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
// Cracked crust (mat_rock_lava_2): the glow of its cracks is painted in the albedo, read back as a crack mask.
uniform sampler2D crack_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable, hint_default_black;
uniform sampler2D crack_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// Size of one tile of each texture, in metres.
uniform float crust_tile_m = 4.0;
uniform float crack_tile_m = 4.0;
// Distance from the eye (m) where the textures start to fade out, and where only the procedural look is left.
uniform float detail_fade_start_m = 40.0;
uniform float detail_fade_end_m = 120.0;
// Up close the textures and the crust plates follow the lava with a two-phase flow map: each phase slides with
// the local velocity for flow_cycle_s seconds, then fades out while the other one, half a cycle apart, takes
// over. (The far look slides by the accumulated displacement, which shears more and more over an eruption.)
uniform float flow_cycle_s = 4.0;
// Speed of the textures, as a fraction of the lava's speed.
uniform float detail_drift = 0.5;
// Brightness of lava 2's cracks and lava 1's seams, multiplied by the heat.
uniform float crack_glow = 3.0;
uniform float seam_glow = 4.0;
// Heat (0..1) under which the crust is drawn with lava 1 rather than lava 2 (mode 3).
uniform float crust_cool_heat = 0.2;
// Strength of the texture normals (0 = flat).
uniform float detail_normal_strength = 1.0;
// How much lava 1's folds tear the edges of the crust plates (0 = the smooth procedural edge).
uniform float plate_edge_tear = 0.06;
// Contrast of the folded skin on the molten lava (0 = flat glow, 1 = full folds).
uniform float molten_skin = 1.0;
// Up close heat and crust are read this far (m) off the pixel, along a noise: read in place, their linear
// interpolation over the field's cells draws the crust's boundaries as straight segments.
uniform float heat_warp_m = 1.0;

// The second flow phase reads every map rotated and rescaled, so the two blended phases do not tile alike.
const mat2 DETAIL_ROTATION = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
const float DETAIL_SECOND_SCALE = 0.73;

struct FlowPhases {
	vec2 a; // Position (m) seen by phase a, slid back along the flow.
	vec2 b;
	vec2 jitter_a; // Random jump of the textures at each restart of the phase, so the restart does not show.
	vec2 jitter_b;
	float mix_b; // Weight of phase b: 1 when a restarts, 0 half a cycle later.
};

FlowPhases flow_phases(vec2 metres, vec2 velocity, float time) {
	float cycle = time / max(flow_cycle_s, 0.1);
	float ta = fract(cycle);
	float tb = fract(cycle + 0.5);
	vec2 travel = velocity * detail_drift * flow_cycle_s;
	float na = floor(cycle);
	float nb = floor(cycle + 0.5);
	FlowPhases f;
	f.a = metres - travel * ta;
	f.b = metres - travel * tb;
	f.jitter_a = vec2(hash21(vec2(na, 3.1)), hash21(vec2(na, 7.7))) * 17.0;
	f.jitter_b = vec2(hash21(vec2(nb, 5.3)), hash21(vec2(nb, 9.9))) * 17.0;
	f.mix_b = abs(2.0 * ta - 1.0);
	return f;
}

// Blend of a field read by both phases, its spread kept (a plain mix narrows it mid-cycle: the crust would breathe).
float flow_blend(float a, float b, float mix_b, float mean) {
	float m = mix(a, b, mix_b);
	return mean + (m - mean) / sqrt(mix_b * mix_b + (1.0 - mix_b) * (1.0 - mix_b));
}

struct DetailUV {
	vec2 a;
	vec2 b;
	vec2 dxa;
	vec2 dya;
	vec2 dxb;
	vec2 dyb;
	float mix_b;
};

DetailUV detail_uv(FlowPhases f, float tile_m) {
	DetailUV d;
	d.a = (f.a + f.jitter_a) / tile_m;
	d.b = DETAIL_ROTATION * (f.b + f.jitter_b) / tile_m * DETAIL_SECOND_SCALE;
	d.dxa = dFdx(d.a);
	d.dya = dFdy(d.a);
	d.dxb = dFdx(d.b);
	d.dyb = dFdy(d.b);
	d.mix_b = f.mix_b;
	return d;
}

vec4 detail_read(sampler2D map, DetailUV d) {
	return mix(textureGrad(map, d.a, d.dxa, d.dya), textureGrad(map, d.b, d.dxb, d.dyb), d.mix_b);
}

// Tangent-space normal in -1..1 (OpenGL convention, as Godot expects), the second read rotated back.
vec3 detail_normal_read(sampler2D map, DetailUV d) {
	vec2 a = textureGrad(map, d.a, d.dxa, d.dya).xy * 2.0 - 1.0;
	vec2 b = textureGrad(map, d.b, d.dxb, d.dyb).xy * 2.0 - 1.0;
	b = transpose(DETAIL_ROTATION) * b;
	vec2 xy = mix(a, b, d.mix_b) * detail_normal_strength;
	return normalize(vec3(xy, sqrt(max(0.0, 1.0 - dot(xy, xy)))));
}

float detail_fade(float view_m) {
	if (detail_mode == 0) { return 0.0; }
	return 1.0 - smoothstep(detail_fade_start_m, detail_fade_end_m, view_m);
}

// The procedural plates' noise, domain-warped: grain is value noise on an axis-aligned grid, whose iso-lines
// show straight segments once the plates' edges are made sharp up close. Same layout, give or take 0.8 m.
float plate_noise(vec2 p) {
	vec2 warp = vec2(noise2(p * 0.6), noise2(p * 0.6 + vec2(31.7, 11.3))) - 0.5;
	return grain((p + warp * 1.6) * 0.78);
}

// The field state used for the look: up close, read at a noise-warped position (see heat_warp_m).
vec4 warped_state(vec2 metres, vec4 state, float view_m) {
	float detail = detail_fade(view_m);
	if (detail <= 0.0 || heat_warp_m <= 0.0) { return state; }
	vec2 warp = vec2(grain(metres * 0.5), grain(metres * 0.5 + vec2(17.3, 5.1))) - 0.5;
	return state_at(field_coordinates(metres + warp * 3.0 * heat_warp_m * detail));
}

// Close look of the lava. heat and crust as in lava_appearance, threshold its crust threshold (crust where the
// plates' noise exceeds it), melt the colour of the molten lava. The outputs replace the procedural ones where
// the fade allows it.
void lava_detail(FlowPhases flow, float heat, float crust, float threshold, vec3 melt,
		out vec3 albedo, out vec3 emission, out float roughness, out vec3 normal_ts) {
	DetailUV crust_uv = detail_uv(flow, crust_tile_m);
	DetailUV crack_uv = detail_uv(flow, crack_tile_m);
	float hot_crust = detail_mode == 2 ? 1.0 : (detail_mode == 1 ? 0.0 : smoothstep(crust_cool_heat * 0.5, crust_cool_heat * 1.5, heat));

	// Lava 1: cooled ropy crust, its seams glowing while some heat is left. Its roughness map carries the
	// folds of the ropes (mean 0.58), reused as the skin of the molten lava and to tear the plates' edges.
	vec3 rope_albedo = detail_read(crust_albedo, crust_uv).rgb;
	float rope_roughness = detail_read(crust_roughness, crust_uv).r;
	vec3 rope_normal = detail_normal_read(crust_normal, crust_uv);
	// Cooled crust (heat 0: every deposit, most of a flow's end): the general path below gives exactly these
	// values then (lava 2 weighs 0, cooling closes the plates over the melt, nothing glows), at twice the cost.
	if (heat <= 0.0 && hot_crust <= 0.0) {
		albedo = rope_albedo;
		emission = vec3(0.0);
		roughness = rope_roughness;
		normal_ts = normalize(normalize(rope_normal));
		return;
	}
	float fold = clamp(0.5 + (rope_roughness - 0.58) * 9.0, 0.0, 1.0);
	vec3 seam = detail_read(crust_emission, crust_uv).rgb;
	float seam_level = max(seam.r, max(seam.g, seam.b));
	vec3 rope_emission = melt * seam_level * seam_glow * smoothstep(0.0, 0.25, heat);

	// Lava 2: cracked crust. The red of its albedo is the crack; hot lava opens the cracks wider.
	vec3 plate = detail_read(crack_albedo, crack_uv).rgb;
	vec3 plate_normal = detail_normal_read(crack_normal, crack_uv);
	float crack_field = clamp((plate.r - plate.b) * 1.6, 0.0, 1.0);
	float opening = mix(0.85, 0.15, clamp(heat * (1.0 - 0.5 * crust), 0.0, 1.0));
	float crack = smoothstep(opening, opening + 0.2, crack_field);
	vec3 plate_rock = plate.bbb * vec3(1.15, 1.05, 1.0) + vec3(0.012, 0.011, 0.010);
	vec3 plate_albedo = mix(plate_rock, melt * 0.22, crack);
	vec3 plate_emission = melt * crack * heat * crack_glow;

	vec3 crust_albedo_c = mix(rope_albedo, plate_albedo, hot_crust);
	vec3 crust_emission_c = mix(rope_emission, plate_emission, hot_crust);
	float crust_roughness_c = mix(rope_roughness, mix(0.88, 0.45, crack), hot_crust);
	vec3 crust_normal_c = normalize(mix(rope_normal, plate_normal, hot_crust));

	// Crust plates carried by the flow phases, with sharp, torn edges and an incandescent rim against the melt.
	float plates = flow_blend(plate_noise(flow.a), plate_noise(flow.b), flow.mix_b, 0.5);
	float edge = plates + (fold - 0.5) * plate_edge_tear;
	float rock = smoothstep(threshold - 0.012, threshold + 0.012, edge);
	float rim = rock * (1.0 - smoothstep(0.0, 0.05, edge - threshold));
	// Cooling crust closes over the melt around the procedural look's mid-point (heat 0.065), sharp and torn.
	rock = mix(rock, 1.0, 1.0 - smoothstep(0.055, 0.075, heat + (fold - 0.5) * 0.06));
	crust_emission_c += melt * heat * rim * 0.8;

	// Molten lava: a folded skin, darker and cooler in the hollows of the folds, brighter on the crests.
	float skin = mix(1.0, fold, molten_skin);
	vec3 molten_emission = mix(melt, vec3(1.0, 0.45, 0.05), skin * skin * 0.35 * heat) * heat * 1.5 * mix(0.35, 1.35, skin);
	vec3 molten_albedo = mix(vec3(0.03, 0.02, 0.018), melt * 0.22, mix(1.0, skin, 0.6));
	vec3 molten_normal = normalize(mix(vec3(0.0, 0.0, 1.0), rope_normal, 0.6 * molten_skin));

	albedo = mix(molten_albedo, crust_albedo_c, rock);
	emission = mix(molten_emission, crust_emission_c, rock);
	roughness = mix(mix(0.6, 0.38, skin), crust_roughness_c, rock);
	normal_ts = normalize(mix(molten_normal, crust_normal_c, rock));
}

// Cleanup fade. Once the eruption is over the simulation removes the cooled lava, each cell on its own
// (opacity, phase.b, from 1 down to 0). The lava first weathers towards the volcano's ash, then breaks up into
// patches that uncover the ground: dissolving it straight away punched grey holes, cell-shaped, in the black flow.
// The functions below work the same near and far, so they do not depend on detail_mode.
// Colour the dust gives the cooled lava as it fades (it never reaches it fully).
uniform vec3 weathered_color : source_color = vec3(0.27, 0.26, 0.25);
// Opacity under which the fading lava breaks up into patches; above it, it only weathers.
uniform float fade_breakup = 0.6;
// Size (m) of the patches the fading lava breaks into.
uniform float fade_patch_m = 5.0;
// The opacity is read up to this far (m) off the pixel, along a noise: read in place, its linear interpolation
// over the field's cells drew the fade's boundaries as straight segments.
uniform float fade_warp_m = 4.0;

// Opacity of the lava at metres; opacity is the value read in place.
float lava_cover(vec2 metres, float opacity) {
	if (opacity >= 0.999 || fade_warp_m <= 0.0) { return opacity; }
	vec2 warp = vec2(noise2(metres * 0.11), noise2(metres * 0.11 + vec2(41.3, 7.9))) - 0.5;
	return phase_at(field_coordinates(metres + warp * 2.0 * fade_warp_m)).b;
}

// True where the fading lava has gone (cover from lava_cover). Below 1 the patch noise never reaches a full cover.
bool lava_dissolved(vec2 metres, float cover) {
	if (cover >= fade_breakup) { return false; }
	float patches = (grain(metres / max(fade_patch_m, 0.1)) - 0.5) * 2.4 + 0.5 + (grain(metres * 1.7) - 0.5) * 0.3;
	return clamp(patches, 0.0, 0.999) >= cover / max(fade_breakup, 0.01);
}

// Weathering of the fading lava: dust settles on it in patches, not on lava still hot (heat 0..1, a fading cell
// that a new flow warmed up). It stays short of the colour: the lava's own relief still shows, and a light layer
// would outline every step of the mesh.
void lava_weathered(vec2 metres, float cover, float heat, inout vec3 albedo, inout float roughness) {
	if (cover >= 0.999 || thermal_view) { return; }
	float progress = (1.0 - cover) / max(1.0 - fade_breakup, 0.01);
	float dust = smoothstep(0.15, 1.0, progress + (grain(metres * 0.35) - 0.5) * 1.2) * 0.8;
	dust *= 1.0 - smoothstep(0.0, 0.25, heat);
	albedo = mix(albedo, weathered_color * (0.75 + grain(metres * 4.0) * 0.5), dust);
	roughness = mix(roughness, 0.95, dust);
}

// View-space normal from a tangent-space one, on a field whose texture U runs along the patch's +x and V along +z.
vec3 detail_view_normal(vec3 normal_ts, vec3 surface_normal, vec3 patch_x_view) {
	vec3 t = normalize(patch_x_view - surface_normal * dot(surface_normal, patch_x_view));
	vec3 b = cross(surface_normal, t); // = the patch's -z, Godot's binormal for V running along +z.
	return normalize(t * normal_ts.x + b * normal_ts.y + surface_normal * normal_ts.z);
}

// The view-space normal Godot would make of a NORMAL_MAP value (normal_map_depth 1), to keep the far look unchanged.
vec3 godot_normal_map(vec3 normal_map, vec3 normal, vec3 tangent, vec3 binormal) {
	vec2 xy = normal_map.xy * 2.0 - 1.0;
	float z = sqrt(max(0.0, 1.0 - dot(xy, xy)));
	return normalize(tangent * xy.x + binormal * xy.y + normal * z);
}
