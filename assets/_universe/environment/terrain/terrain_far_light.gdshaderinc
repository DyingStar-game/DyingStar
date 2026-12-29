// How a planet's ground lights itself from afar — shared by EVERY ground material of a chunk
// (terrain_biome, planet_surface, rocky_ground), so a far body is lit whole.
//
// Distant chunks live on the celestial layer, where NO Godot light reaches them (the per-player sun is
// masked off, the star's OmniLight is ineffective at ~3e10 m). So the ground lights ITSELF from the real
// star direction and EMITS it, faded in with distance so near ground (blend 0) keeps the Godot per-player
// sun and its shadows. Only terrain_biome used to: every other ground stayed black from afar —
// Sandbox's corundum outcrops (planet_surface) and the lunar ground (rocky_ground), whole regions of
// black squares where the stars did not show through (2026-10-06).
//
// The per-chunk values (planet_terrain.gd, _assemble_visual_chunk) are instance uniforms at FIXED
// indices. A chunk with several surfaces — sand and a corundum outcrop — has ONE instance buffer, laid
// out by its first material: with indices left to each shader's declaration order, the others read
// their values from the wrong slots ("More than one material in instance export the same instance
// shader uniform ... with different indices", in every client log).

// Chunk origin wrapped to WRAP metres (fposmod(chunk_center, 8192)): triplanar coordinates are built
// from chunk-LOCAL vertex positions plus this small offset, float32-precise at every octave.
instance uniform vec3 chunk_origin_mod : instance_index(0);
// World-space direction from THIS planet to the star, computed in double precision on the CPU (exact at
// ~3e10 m, where a float32 world position would not be).
instance uniform vec3 star_dir_world : instance_index(1);
// Full planet-LOCAL chunk centre (the chunk's position under the planet): chunk_center_local + VERTEX is
// the planet-local vertex, ~4.5e6 m and float32-precise, so its direction is the TRUE radial 'up'.
instance uniform vec3 chunk_center_local : instance_index(2);
// The air of a far body, seen through (AtmosphereLod, level DISC): xyz the column's scattering,
// Eddington's gamma x vertical optical depth per channel; w 1 = on. 0 = no air, or the player's own
// body, whose air AtmosphereRenderer draws.
instance uniform vec4 far_air_scattering : instance_index(3);
// The column's vertical absorption optical depth, per channel.
instance uniform vec3 far_air_absorption : instance_index(4);
// What lights the chunk (PlanetTerrain._ease_sunlight): x how much of Godot's sun it takes (ALBEDO is dimmed by it), y the
// least of the star's light it emits itself. (1, 0) near, (1, 1) on the celestial layer, between the two for a moment as a
// body changes from one to the other: at once, the whole ground flashed.
instance uniform vec2 chunk_sunlight : instance_index(8) = vec2(1.0, 0.0);
// How far a chunk still stands on its parent's shape: 1 when it has just replaced it, easing to 0
// (PlanetTerrain, LOD_MORPH_MS). CUSTOM2.xyz holds each vertex's step to that shape (meshes without it read 0),
// CUSTOM2.w the edges it lies on; lod_morph_edges the edges allowed to move (PlanetTerrain._lod_morph_edges).
instance uniform float lod_morph : instance_index(5);
instance uniform int lod_morph_edges : instance_index(6);


// The step a ground vertex takes toward its parent's shape: none on an edge facing a settled neighbour.
vec3 lod_morph_step(vec4 custom2) {
	int edges = int(custom2.w + 0.5);
	return (edges & ~lod_morph_edges) == 0 ? custom2.xyz * lod_morph : vec3(0.0);
}

group_uniforms far_lighting;
// Past radial_blend_far the shading is on the smooth planet radial — a clean great-circle terminator
// instead of the wandering vertex normals of coarse chunks; below radial_blend_near the ground is the
// Godot sun's. Blended by CAMERA distance, so it only kicks in when the planet is a distant disc.
uniform float radial_blend_near : hint_range(0.0, 10000000.0, 10000.0) = 100000.0;
uniform float radial_blend_far : hint_range(0.0, 40000000.0, 10000.0) = 250000.0;
uniform float star_light_energy : hint_range(0.0, 8.0, 0.1) = 2.0;
uniform vec3 star_light_color : source_color = vec3(1.0, 0.95, 0.85);
group_uniforms;


// Camera -> point distance (view space is camera-relative: float32-precise at any world position).
// [param surface] is the chunk-local surface point (VERTEX + CUSTOM0.xyz).
float far_light_cam_dist(mat4 modelview, vec3 surface) {
	return length((modelview * vec4(surface, 1.0)).xyz);
}


// The TRUE smooth sphere normal, world space: the planet-local point rotated by the model's linear part
// (w = 0 drops the ~3e10 translation, so no float32 blow-up).
vec3 far_light_radial(mat4 model, vec3 surface) {
	return normalize((model * vec4(chunk_center_local + surface, 0.0)).xyz);
}


// How far the far lighting has taken over, 0 near, 1 far.
float far_light_blend(float cam_dist) {
	return smoothstep(radial_blend_near, radial_blend_far, cam_dist);
}


// How much of Godot's sun the ground takes: what the star's light it emits (far_light_emission) leaves. Taking all of it
// as well, the ground 100 to 250 km off was lit twice as one came down from orbit, and dimmed again. On the celestial
// layer no sun reaches it: whole there, for the sky's light.
float far_light_sun_share(float cam_dist) {
	if (chunk_sunlight.x >= 1.0 && chunk_sunlight.y >= 1.0) {
		return 1.0;
	}
	return 1.0 - max(far_light_blend(cam_dist), chunk_sunlight.y);
}


// A far body's ground of albedo [param ground] seen through its air: the column's albedo (Eddington,
// conservative: AtmosphereLod.column_albedo is its twin), lit at [param mu_star] (cosine of the star's
// height), dimmed by what the column absorbs on the way down and back up to [param mu_view].
vec3 far_air(vec3 ground, float mu_star, float mu_view) {
	vec3 scattered = (1.0 - ground) * far_air_scattering.xyz;
	vec3 albedo = (ground + scattered) / (1.0 + scattered);
	float air_masses = 1.0 / max(mu_star, 0.05) + 1.0 / max(mu_view, 0.05);
	return albedo * exp(-far_air_absorption * air_masses);
}


// The light this ground EMITS from afar: [param albedo] lit by the star on the smooth [param radial]
// (world space), through the body's air when it has some, faded in by [param cam_dist].
// [param view] is VIEW_MATRIX and [param vertex_view] the fragment's VERTEX (view space).
vec3 far_light_emission(vec3 albedo, vec3 radial, float cam_dist, mat4 view, vec3 vertex_view) {
	float blend = max(far_light_blend(cam_dist), chunk_sunlight.y);
	float mu_star = max(dot(radial, star_dir_world), 0.0);
	vec3 seen = albedo;
	if (far_air_scattering.w > 0.0 && blend > 0.0) {
		float mu_view = dot((view * vec4(radial, 0.0)).xyz, -normalize(vertex_view));
		seen = far_air(albedo, mu_star, mu_view);
	}
	return seen * star_light_color * (mu_star * star_light_energy * blend);
}
