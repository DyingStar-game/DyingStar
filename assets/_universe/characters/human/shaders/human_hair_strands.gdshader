// Hair as hairs -- a head of hair (HairStrands), a beard, eyebrows, eyelashes: each a strip of two vertices per point, with no width of its own.
// The vertex shader gives it one across the line of sight: its true width plus a soft edge of
// expand_pixels, so a hair always shows its full width and thousands of them read as hair, where ribbons
// textured with hair read as ribbons. A hair thinner than a pixel covers the pixel only partly (its alpha
// says how much), as a real one does: from afar, many of them add up to the mass of the hair.
//
// UV.x = the side of the strip (0 or 1), UV.y = along the hair (0 root .. 1 tip). TANGENT = the hair's
// direction. NORMAL = away from the skull: the hair is lit as the volume it makes. A head of hair's own mesh
// (HairStrands.PACKED_FORMAT, 20 bytes a vertex instead of 32) has no UV nor tangent: CUSTOM0 = the direction
// and how far along (that is how it is told from the head's eyebrows, lashes and beard, whose CUSTOM0 reads 0),
// the side is the vertex's parity; vertex() puts them back where the rest reads them (strip_uv for UV).
// COLOR: R = how far
// along the style's longest strand (a shorter cut clips there), G = a random value per hair, B = the layer
// (0 against the head .. 1 outermost), A = the hair's density at the root.
//
// Drawn as in TressFX (AMD; its Godot port by Ismail Ivanov, MIT -- see HUMAN_SHADERS_LICENSE.md): the
// solid core of each hair writes depth in a pre-pass, then the whole strip is blended over it with its soft
// edge. Lit as a hair fibre is (human_hair_bsdf.gdshaderinc): Marschner's three highlights -- R white
// towards the root, TT through the hair against the light, TRT in its colour towards the tip -- and the
// light scattered between the hairs.
shader_type spatial;
render_mode cull_disabled, depth_prepass_alpha, diffuse_burley, specular_schlick_ggx;

#include "res://assets/_universe/characters/human/shaders/human_hair_strands.gdshaderinc"
