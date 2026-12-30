// 1 on a chunk kept on screen only until the finer chunks that replace it have all come (PlanetTerrain,
// stand-ins): a coarser shape of the same ground, which stands metres over the real one where the ground
// is hollow. The ground is drawn two-sided, so from underneath such a chunk was a ceiling over the player:
// what is seen of it from below is not drawn.
// Index 13 is also sea_common's sea_patch_e2, which only the sea's near mesh reads: that mesh is no chunk.
instance uniform float lod_stand_in : instance_index(13);
// The ground's outward normal at a vertex, in view space: it says which way up a triangle is. Set by the vertex().
varying vec3 ground_up_view;


// Is the fragment at [param view_pos] (view space) the underside of a stand-in chunk? From its
// triangle's own plane, not from the vertices: a coarse chunk's triangles are tens of kilometres wide, and
// a camera standing under the middle of one sees all three of its corners from above, beyond the horizon.
bool stand_in_underside(vec3 view_pos) {
	vec3 face = cross(dFdx(view_pos), dFdy(view_pos));
	face *= sign(dot(face, ground_up_view));
	return lod_stand_in > 0.5 && dot(face, view_pos) > 0.0;
}
