// The shadow of a canyon's refined chunk (CanyonLines; PlanetTerrain._canyon_shadow_twin): the chunk's own
// mesh, cast by a twin instance that draws nothing but its shadow (SHADOWS_ONLY) with this plain shader, while the chunk
// itself casts none. The same triangles, so the same shadows; but the terrain shader, run in each shadow cascade, was
// 13 ms of the frame on the rim and 35 ms on the floor for the refined chunks (RTX 4080, 2026-11-29); this one costs about
// 1 ms. Two-sided like the ground, and moved like it during an LOD morph (terrain_far_light.gdshaderinc's
// lod_morph_step: the same instance uniforms, set on the twin by PlanetTerrain).
shader_type spatial;
render_mode unshaded, cull_disabled;

instance uniform float lod_morph : instance_index(5);
instance uniform int lod_morph_edges : instance_index(6);

void vertex() {
	int edges = int(CUSTOM2.w + 0.5);
	VERTEX += (edges & ~lod_morph_edges) == 0 ? CUSTOM2.xyz * lod_morph : vec3(0.0);
}

void fragment() {
	ALBEDO = vec3(0.0);
}
