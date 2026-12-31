// Where two grounds of a chunk's palette meet (terrain_biome.gdshaderinc, NOVA). The vertices say how much of each ground
// lies within its transition's reach (PlanetChunk.nova_soft_weights): a smooth ramp, hundreds of metres to kilometres
// wide. Here the ramp is broken up as real ground is: tongues, patches and islands of one ground in the other, from
// hundreds of metres down to a few paces.

// Each octave: how many of its patches fit in WRAP (1 024, 341, 114 and 34 m wide; a whole number, or a seam would show where
// tri_pos wraps), its share of the noise. It shows whole up to FRONTIER_NEAR of its own patches from the camera and is gone
// by FRONTIER_FAR (finer than a few pixels there).
const int FRONTIER_OCTAVES = 4;
const float FRONTIER_CELLS[4] = float[](8.0, 24.0, 72.0, 240.0);
const float FRONTIER_SHARE[4] = float[](0.36, 0.28, 0.21, 0.15);
const float FRONTIER_NEAR = 24.0;
const float FRONTIER_FAR = 70.0;
// The noise multiplies a ground's weight by 2^-FRONTIER_FORCE to 2^FRONTIER_FORCE. Its octaves gather around their middle:
// stretched, so that a ground really gives way to the other.
const float FRONTIER_FORCE = 3.0;
const float FRONTIER_STRETCH = 3.2;
// Each octave is bent by those above it (cells per unit of noise): the lattice of a value noise shows without it.
const float FRONTIER_BEND = 2.0;
// Under about this share a ground fades to nothing whatever the noise says: a band has no edge.
const float FRONTIER_EDGE = 0.03;
// A ground whose weight, whatever its height image says, stays under this share of the strongest one's is not drawn at all:
// none of its textures is read.
const float FRONTIER_SKIP = 0.02;


// The weights [param w] of the palette's grounds [param ids] at [param p] (tri_pos), [param dist] metres from the camera,
// broken up into patches; 0 for a ground too faint to be worth drawing. Untouched away from a transition.
// Plain arrays: indexing a vector with a loop variable is not portable to every backend.
float[4] frontier_weights(float w[4], float ids[4], vec3 p, float dist) {
	if (max(max(w[0], w[1]), max(w[2], w[3])) > 0.996) {
		return w;
	}
	float shown[FRONTIER_OCTAVES];
	for (int k = 0; k < FRONTIER_OCTAVES; k++) {
		shown[k] = FRONTIER_SHARE[k]
				* (1.0 - smoothstep(FRONTIER_NEAR, FRONTIER_FAR, dist * FRONTIER_CELLS[k] / WRAP));
	}
	float sharp[4];
	float strongest = 0.0;
	for (int i = 0; i < 4; i++) {
		if (w[i] < 0.004 || ids[i] < 0.5) {
			w[i] = 0.0;
			continue;
		}
		// Each ground has its own noise, a whole number of cells away: the pattern still wraps where the textures do.
		vec3 own = vec3(41.0, 13.0, 29.0) * ids[i];
		float n = 0.0;
		for (int k = 0; k < FRONTIER_OCTAVES; k++) {
			if (shown[k] > 0.0) {
				n += (nova_noise(p * (FRONTIER_CELLS[k] / WRAP) + own + FRONTIER_BEND * n, FRONTIER_CELLS[k]) - 0.5) * shown[k];
			}
		}
		w[i] *= w[i] / (w[i] + FRONTIER_EDGE) * exp2(FRONTIER_FORCE * clamp(n * FRONTIER_STRETCH, -1.0, 1.0));
		sharp[i] = nova_param(int(ids[i]), 1).w;
		// Its height image multiplies a weight by 0.5 to 1.5 later (terrain_biome): the strongest at its least.
		strongest = max(strongest, pow(w[i] * 0.5, sharp[i]));
	}
	for (int i = 0; i < 4; i++) {
		if (w[i] > 0.0 && pow(w[i] * 1.5, sharp[i]) < strongest * FRONTIER_SKIP) {
			w[i] = 0.0;
		}
	}
	return w;
}
