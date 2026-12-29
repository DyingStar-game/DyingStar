// What human_hair_strands.gdshader and human_hair_portrait.gdshader (HAIR_PORTRAIT) share: all but how a hair's points are found.
// The air and the wind's dust between the eye and the hair (air_between, its uniforms copied by
// AtmosphereRenderer.share_air), laid through FOG: hair is see-through and writes no depth at its edges, so the
// aerial pass hazed the ground behind it and none of it -- a bright halo round every head in a storm.
#include "res://scenes/_universe/environment/atmosphere_common.gdshaderinc"
#include "res://scenes/_universe/environment/weather_common.gdshaderinc"
#include "res://scenes/_universe/environment/dust_layer.gdshaderinc"
#include "res://scenes/_universe/environment/air_between.gdshaderinc"
// The dust sea fades the hair as the aerial pass fades the body under it (sea_fog_near_eye; DustSea values
// sent by AtmosphereRenderer with the air): a head stayed crisp over a body the sea had hidden.
#include "res://scenes/planet/weather/dust_sea_light.gdshaderinc"

#include "res://assets/_universe/characters/human/shaders/human_hair_bsdf.gdshaderinc"
#include "res://assets/_universe/characters/human/shaders/human_lamp.gdshaderinc"

// Width of a hair (m) at its root.
uniform float hair_width : hint_range(0.0001, 0.005) = 0.0008;
// Share of that width left at the tip, 0..1.
uniform float tip_width : hint_range(0.0, 1.0) = 0.45;
// Share of that width left to the hairs where the hair thins out (the hairline), 0..1: lower = a softer,
// finer hairline, 1 = as thick as the rest.
uniform float hairline_width : hint_range(0.0, 1.0) = 0.35;
// Soft edge added on each side of a hair (pixels): wider = smoother edges, a little more blur.
uniform float expand_pixels : hint_range(0.3, 2.0) = 0.7;
// 1 = a hair a pixel wide or more has no soft edge: the viewport's own smoothing (MSAA, TAA: HairPortrait.smooths) does it,
// each sample taking the hair in front of it. Laid over one another, soft edges are hidden by any hair drawn after them,
// though it lies behind: a dotted dark line between two light hairs.
uniform float whole_edges : hint_range(0.0, 1.0) = 0.0;
// The least a hair's strip is opaque, 0..1, however thin and far, for hairs that drop with distance
// (levels of detail) without lod_compensate: what is left must cover more; lower = hair thins out with distance.
uniform float min_coverage : hint_range(0.0, 1.0) = 0.6;
// Share of a hair's length over which its tip fades out, 0..1 (no hard stubs at the ends).
uniform float tip_fade : hint_range(0.0, 1.0) = 0.15;
// 1 = this is a beard: as grey as the avatar's beard (hair_look.y), not as its hair.
uniform float is_beard : hint_range(0.0, 1.0) = 0.0;
// 1 = these are eyebrows: they take their own colour when the avatar has one (brow_colour), and their own grey (hair_look.x).
uniform float is_brow : hint_range(0.0, 1.0) = 0.0;
// Of a brow's hairs, those that stay at its head (x), all of them from this far along it on (y): it grows out of bare skin there. Whole from
// its first hair on, it began by a square end, 10 mm from the middle of the face where photos' are full at 17 to 20 (440 of FFHQ's faces
// and the studio's 30 people beside their characters, 2026-12-28), which hardened everybody's look.
const vec2 BROW_HEAD = vec2(0.25, 0.25);
// How much darker than the hair colour, 0..1 (0 = the hair colour itself).
uniform float darken : hint_range(0.0, 1.0) = 0.0;
// What that leads to, linear (at 1, whatever the hair's colour).
uniform vec3 darkest = vec3(0.012, 0.01, 0.009);
// How much of the head's grey these hairs take, 0..1 (hair_look.z), neither a beard's nor eyebrows: eyelashes hardly turn
// grey -- at 1 an old man's lashes were as white as his hair.
uniform float grey_share : hint_range(0.0, 1.0) = 1.0;
// How many real hairs one drawn hair stands for, where the hair turns grey: a head's are drawn far wider than a
// hair and each is the mean of that many, white or coloured by chance; at 1 (a beard's, a brow's: hairs one sees
// one by one) each is white or coloured. Higher = a smoother grey, lower = more contrast from a hair to the next.
uniform float hairs_per_strand : hint_range(1.0, 30.0) = 10.0;
// Share of their length these hairs keep on a man (hair_look.w), 0..1: a man's lashes are shorter and less curled
// than the model's, a woman's made-up ones; all of it everywhere at 1.
uniform float male_kept : hint_range(0.0, 1.0) = 1.0;
// These hairs' width on a woman over a man's (hair_look.w), and their least opacity's: a woman's brows are finer, more
// often shaped, her lashes thicker, more often made up.
uniform float female_width : hint_range(0.0, 2.0) = 1.0;
// How far out from the middle of the brow a woman's hairs go and a man's (eyebrows' COLOR.r: how near its edge a hair is), 0..1, at the
// brow's head (x) and at its tail (y), for brows as thick as usual (brow_colour.a makes them half as thick to twice): lower = a
// narrower brow; 1.2 = all of its hairs. A man's is as thick all along, a woman's thins out.
uniform vec2 female_plucked = vec2(1.2);
uniform vec2 male_plucked = vec2(1.2);
// Strength of the highlights (R, TT and TRT together), 0..2: 1 = Karis' hair, 0 = matt (eyelashes). 0.7 with
// the hairs' shade on each other (extinction_scale 0.06) keeps the hair's median brightness of the former
// lighting, on which hair_colour() and the photo reader were set (FFHQ): higher = glossier, brighter hair.
uniform float spec_strength : hint_range(0.0, 2.0) = 0.7;
// Strength of the light through the hair (TT: blond hair glowing against the sun), 0..2.
uniform float transmission : hint_range(0.0, 2.0) = 1.0;
// How many hairs' worth of pigment the light through the hair crosses (TT), 1..6: 1 = a lone hair's, right where a
// volume stops the light on its way (a head of hair). Hairs with none (a beard) take all of a light from the side
// or from behind, each as if it stood alone: a black beard turned white on that side, its moustache against the
// sun. Higher = dark hair lets nothing through, fair hair a dimmer, deeper glow.
uniform float through_hairs : hint_range(1.0, 6.0) = 1.0;
// How rough the hair's surface is, 0..1: lower = thinner, brighter highlight bands (glossy, combed hair),
// higher = broad, soft ones (dry, frizzy hair). The bands' width is roughness^2 radians.
uniform float roughness : hint_range(0.1, 1.0) = 0.4;
// Tilt of a hair's scales (deg): shifts the white highlight towards the root by twice this and the coloured
// one towards the tip by four times -- why combed hair shows two bands. A real hair's: 2..4.
uniform float cuticle_tilt : hint_range(0.0, 10.0) = 3.0;
// How far light wraps around the hair's volume, 0..1: 0 = a hard terminator, higher = softer, fuller hair.
uniform float wrap : hint_range(0.0, 1.0) = 0.45;
// How much lighter or darker one hair may be than its neighbour, 0..1 (HairPortrait sets a head's own, whose locks part it).
uniform float strand_variation : hint_range(0.0, 1.0) = 0.4;
// How much warmer or ashier one hair may be than its neighbour, 0..1: a head of hair of one flat tint is a wig's.
uniform float tint_variation : hint_range(0.0, 1.0) = 0.5;
// The style's longest strand (m; 0 = not a head of hair: COLOR.r is the share of it), and how much lighter long
// hair is at 45 cm from its root than at 10, 0..1: its ends are years older, and the sun has had them that long.
uniform float style_length = 0.0;
uniform float tip_lighten : hint_range(0.0, 1.0) = 0.3;
// How dark the hair gets against the head and at its roots, 0..1 (0 = flat): hairs with no volume of their
// own (a beard, eyebrows); a head of hair is shaded by its volume.
uniform float inner_shadow : hint_range(0.0, 1.0) = 0.35;

// ── The light the hair stops (HairVolume, one per style; set by CharacterMaterials) ─────────────────────────
// R = extinction (1/m), G = optical depth from outside (the six axes' mean), in the mesh's frame.
uniform sampler3D density_volume : filter_linear, repeat_disable;
// 1 = density_volume is set: the hairs shade each other through it.
uniform float has_volume = 0.0;
uniform vec3 volume_origin = vec3(0.0);
uniform vec3 volume_size = vec3(1.0);
// Side of a cell of the volume (m): the march's step towards a light.
uniform float volume_cell = 0.01;
// How much light the hairs stop, as a share of their strips' cross-section, 0..0.5: lower = light reaches
// deeper into the hair (brighter, flatter), higher = the hair under the surface is darker (deeper, fuller
// hair). Light scattered forward goes on through a hair, so far less is stopped than the strips cover.
uniform float extinction_scale : hint_range(0.0, 0.5) = 0.06;
// How much the ambient light is dimmed inside the hair, 0..1 (0 = not at all).
uniform float ambient_shade : hint_range(0.0, 1.0) = 1.0;
// How much deeper in colour the light gets inside the hair, 0..1: 0 = the hair's colour throughout,
// higher = warmer, more saturated depths (1 turns blond orange).
uniform float deep_tint : hint_range(0.0, 1.0) = 0.35;

// ── Levels of detail that keep the coverage (a head of hair; set by CharacterMaterials) ─────────────────
// The engine draws the first share of the hairs (HairStrands.LODS, by the mesh's distance and the
// viewport's mesh_lod_threshold). The shader works out a share that is never more than the engine's, and
// changes smoothly: hairs past it are dropped, those left are widened by as much -- the hair covers as much
// at any distance, and no level pops in.
// 1 = the parameters below are set.
uniform float lod_compensate = 0.0;
// The style's number of hairs, and of vertices per hair (they are laid out hair after hair, in LOD order).
uniform int hair_count = 1;
uniform int vertices_per_hair = 2;
// The hairs' box in the mesh's frame (the engine measures the distance to it).
uniform vec3 lod_box_origin = vec3(0.0);
uniform vec3 lod_box_size = vec3(0.0);
// The levels: their error (m) and the share of the hairs they keep.
uniform vec4 lod_errors = vec4(1.0);
uniform vec4 lod_shares = vec4(1.0);
// The share of the hairs the mesh has at its finest (a HairPortrait's in the world: half).
uniform float lod_most : hint_range(0.0, 1.0) = 1.0;
// 1 = the same for hairs of a face (eyebrows, eyelashes), one point at a time by its own distance: they are a surface of the
// head's mesh, whose box is where the body rests, and have none of their own.
uniform float lod_by_point = 0.0;
// 1 = nothing is seen of these hairs but the shadow they cast: a HairPortrait's are drawn in their place (a beard's: a
// surface of the head's mesh, whose other surfaces are seen).
uniform float shadow_only = 0.0;
// How much nearer the eye than they are the hairs are drawn (m), at the same place in the picture: straight from one of
// its points to the next, a hair of a brow sinks into the skin wherever the face made bulges between them, and the
// brow had holes in it.
uniform float towards_eye : hint_range(0.0, 0.003) = 0.0;
// The first strips of the mesh are not hairs but the shade a brow or the lashes lay on the skin (groom.py's
// shade_strips): wide and see-through, COLOR.a = their half height (of SHADE_WIDEST, m), COLOR.b = the root of how opaque.
uniform int shade_strips = 0;
// How much darker than the hair colour that shade is, 0..1: a brow's is its hairs', the lashes' line is dark on anyone.
uniform float shade_darken : hint_range(0.0, 1.0) = 0.25;
const float SHADE_WIDEST = 0.01;
// The last of the hairs drawn (this share of them) get finer and finer instead of going at once.
const float LOD_FADE = 0.2;
// The game view's mesh_lod_threshold (pixels), set by RenderApplier.
global uniform float mesh_lod_threshold;

// ── Motion (HairMotion: a head of hair's guides follow simulated strands; a beard swings) ────────────────────
// Per guide (HairMotionBinding, set by CharacterMaterials): its length (m), its strand_free code, the two simulated
// strands it follows (a * 64 + b) and the first's weight. TEXTURE_WIDTH (256) guides a row.
uniform sampler2D motion_binding : filter_nearest, repeat_disable;
// 1 = motion_binding is set: this head of hair may move.
uniform float has_motion = 0.0;
// The style's guides (the hairs are made child after child over them: a hair's guide is its rank modulo this).
uniform int guide_count = 1;
// How far from its root a loose hair stays put (m), and over how far past that its motion comes in (m).
uniform float fixed_length : hint_range(0.0, 0.3) = 0.07;
uniform float free_blend : hint_range(0.0, 0.2) = 0.05;
// How far from its root a beard's hair stays put (m): only the end of a long beard swings.
uniform float beard_fixed : hint_range(0.0, 0.2) = 0.05;
// Every moving avatar's row (HairMotion): per simulated strand, its SAMPLES points' displacements from rest (xyz, m,
// in the mesh's frame), evenly over its free part: the first where it stops staying put, the last its tip; a = that
// free part's length (m; 0 = not given).
global uniform sampler2D hair_motion_rows : filter_nearest, repeat_disable;
const int MOTION_SAMPLES = 8;
// The most a hair's swing is a simulated strand's, when it is the longer of the two.
const float MOTION_REACH = 1.5;

// ── Per avatar ──────────────────────────────────────────────────────────────────────────────────────
// Linear hair colour (CharacterAppearance.hair_colour); a = the share of the hairs shown, 1 = all: those of a
// HairPortrait and those of the shared mesh take turns (HumanAppearance._take_turns). Index 9, the characters' 8..11.
instance uniform vec4 hair_colour : instance_index(9) = vec4(0.1, 0.07, 0.05, 1.0);
// x = how grey the eyebrows are, 0..1, y = the grey hair_colour has mixed in already: the beard's on the meshes that hold one, else the
// hair's, z = how grey the hair is, w = how much of a man the body is, 0..1.
instance uniform vec4 hair_look : instance_index(11) = vec4(0.0);
// rgb = the eyebrows' pigment, linear (CharacterAppearance.brow_pigment: without the grey, unlike hair_colour), a = 0 when
// the brows are the hair's colour, else 1 + how many of their hairs are there (brow_density, 0 .. 255) + how thick they are
// (brow_thickness, 0 .. 0.99). Index 6.
instance uniform vec4 brow_colour : instance_index(6) = vec4(0.1, 0.07, 0.05, 0.0);
// HairMotion. A head of hair: x = its row in hair_motion_rows + 1, or 0 and yzw = its swing as one (m, in the mesh's
// frame, at 10 cm past the fixed length; all 0 = still). A beard: xyz = its swing (likewise past beard_fixed), w = its
// length (m).
instance uniform vec4 hair_motion : instance_index(15) = vec4(0.0);

// How white the first hairs to turn are, 0..1, where they are seen one by one, and the share of grey from which they are all white.
const vec2 FIRST_GREYS = vec2(0.12, 0.45);
// A white hair's colour (sRGB): what CharacterAppearance.hair_colour mixes into the pigment's with the grey.
const vec3 WHITE_HAIR = vec3(0.72, 0.71, 0.69);
const vec3 LUMINANCE = vec3(0.2126, 0.7152, 0.0722);

vec3 to_srgb(vec3 c) {
	return mix(c * 12.92, 1.055 * pow(max(c, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

vec3 to_linear(vec3 c) {
	return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), c));
}

// The pigment (sRGB) of hair of this colour (linear, hair_colour), back from under its grey.
vec3 without_grey(vec3 colour) {
	return clamp((to_srgb(colour) - WHITE_HAIR * hair_look.y) / max(1.0 - hair_look.y, 0.08), vec3(0.0), vec3(1.0));
}

// The point in the mesh's frame (the volume's), and the view-to-mesh rotation (a light's direction), for light().
varying vec3 model_pos;
varying mat3 view_to_model;
// The hair's direction, in view space, for light().
varying vec3 hair_direction;
// How far a hair is pushed out from where its style has it, 0..1 (none of it up to the first of these, in m, all from the
// second): how much what was worked out there of the hair over it is no longer so. Long hair laid on a back is pushed onto
// it, layer under layer, those that saw no light among them: from the neck down it was black, on a blonde (until 2026-12-27).
varying float strayed;
const vec2 STRAYS = vec2(0.006, 0.025);
// The light such hair gets past the hairs over it, 0..1: as light, at 0.5, as the back of the head it hangs from.
const float STRAYED_LIGHT = 0.5;
// UV, or what stands for it in a packed head of hair (read in place of UV everywhere).
varying vec2 strip_uv;
// The hair's true half width and its drawn half width (true + soft edge), in pixels.
varying float true_half;
varying float drawn_half;
// How opaque a strip of shade is (shade_strips); 0 = a hair.
varying float skin_shade;
// How much of what tells a hair from the next is seen, 1 (one by one) towards 0: a pixel shows the mean of the hairs in it.
// Drawn in full from any distance, a white head sparkled as soon as anything moved.
varying float told_apart;
// The size of a pixel (m) up to which two hairs are told apart, of the shared mesh's and of a HairPortrait's, and two locks.
const float HAIR_SEEN = 0.0016;
const float FINE_HAIR_SEEN = 0.0009;
const float LOCK_SEEN = 0.0022;

#ifdef HAIR_PORTRAIT
// ── A head of hair seen close (HairPortrait; HairPortraitNative.Build makes the tables) ─────────────────
// The guide strands: a row each, evenly along it; xyz = how far from its root it is there (m), a = its length (m).
uniform sampler2D portrait_guides : filter_linear, repeat_disable;
// They come in HAIR_LAYERS equal layers, the deepest first, so that the soft edge of a hair is laid over those under it.
const int HAIR_LAYERS = 32;
// The hairs, HAIR_TEXELS each, HAIRS_A_ROW a row: [root (m, from the skull's centre), share of its guides' length],
// [root from its first guide's, whose lock it is in, and how strongly it is drawn to it at the tip 0..1], [its three
// guides, where its wisp's middle is from it (WISP_REACH, 8 bits an axis)], [the second and third guides' weights,
// its width over the others' in hundredths + how solid it is inside the hair 0..0.99, how far it strays (m)], [random value, layer 0..1, where it is in its lock, in its big lock, the
// big lock's and the wisp's random values (6 bits each), how far along the style's longest strand it ends].
uniform sampler2D portrait_hairs : filter_nearest, repeat_disable;
// The skull's centre in the mesh's frame (m).
uniform vec3 portrait_centre = vec3(0.0);
// How much lighter or darker one lock may be than the next, 0..1.
uniform float lock_variation : hint_range(0.0, 1.0) = 0.3;
// How far a lock's middle stands over its edges (m).
uniform float lock_relief : hint_range(0.0, 0.01) = 0.003;
// How much another way each lock catches the light, 0..1 (its hairs' direction turned by as many radians): higher =
// highlights more broken from a lock to the next.
uniform float lock_turn : hint_range(0.0, 0.5) = 0.25;
// How far out of its volume the hair takes its light (m): these thin hairs lie under the surface of the wide strips the
// volume was made of; 0 = as deep as they lie, darker.
uniform float volume_lift : hint_range(0.0, 0.02) = 0.006;
// How much nearer one another a hair's points are at its root than evenly along it (the power of their share of it):
// long hair turns over the top of the head within two centimetres, where a point a centimetre drew corners. 1 = evenly.
uniform float root_points : hint_range(1.0, 2.0) = 1.0;
// The coils its hairs wind in over their guides' way: how wide from their middle (m), how long one is (m), and how many a hair
// has points for.
uniform vec3 coil = vec3(0.0, 0.01, 10.0);
// A drawn hair is this many side by side: long curls take so many points that their hairs are few, and wide.
uniform float sub_hairs : hint_range(1.0, 6.0) = 1.0;
#ifdef HAIR_ON_SKIN
// (A beard's have a sixth: [the skin triangle it grows on -- its vertices' places in portrait_skin, 12 bits each -- and the
// weights of the last two, the skin's normal there (octahedral, 12 bits an axis)].)
const int HAIR_TEXELS = 6;
// The skin the beard grows on (BeardSkinNative), a vertex a texel: where it is in the tables' frame (first row), and where
// the face has it now.
uniform sampler2D portrait_skin : filter_nearest, repeat_disable;
// How far along a hair (m) it turns with the skin it is rooted in: past that it goes along, and keeps its own way.
const float TURNS_WITH_SKIN = 0.012;
// The length (m) from which a hair comes out of the skin as a head's does; shorter, sooner.
const float ROOT_FADES = 0.02;
// How dark hair is in the furrows between two locks, 0..1 (0 = as light as on top of them); higher = locks that stand out more.
uniform float lock_shade : hint_range(0.0, 1.0) = 0.7;
const vec3 lock_parts = vec3(1.0, 1.0, 0.7);
#else
const int HAIR_TEXELS = 5;
// From where the light gets to each place in the hair, past the hairs that lie over it (HairCover): a = the share of the ways
// it may come from that are free, 0..1, rgb = how much more of them on which side, -1..1. And where its cells are (m, in the
// mesh's frame).
uniform sampler3D portrait_cover : filter_linear, repeat_disable;
uniform vec3 cover_origin = vec3(0.0);
uniform vec3 cover_size = vec3(1.0);
// How dark hair is under other hair, 0..1 (0 = as light as on top): what parts a lock from the one it lies on. Photos' hair is
// as contrasted from one lock to the next as from one hair to the next; higher = locks that stand out more.
uniform float cover_shade : hint_range(0.0, 1.0) = 0.45;
// What the hair in the light gets for it: 1.9 keeps a head as light as it is from farther off, where nothing shades it so.
uniform float cover_gain : hint_range(1.0, 4.0) = 1.9;
// How much of lock_variation is a lock's, a big lock's and a wisp's: the light of hair changes over centimetres.
uniform vec3 lock_parts = vec3(0.3, 2.4, 0.2);
// How much of it a lock's highlights have as well, 0..1 (0 = its colour alone, which hardly shows on dark hair).
uniform float lock_shine : hint_range(0.0, 1.0) = 0.0;
// Short hair lies in no such locks: it has SHORT_LOCKS of that up to the first of these lengths (m), all of it from the
// second. With all of it, a fair head cropped short was a leopard's.
const vec2 LOCKS_FROM = vec2(0.04, 0.16);
const float SHORT_LOCKS = 0.2;
#endif
const int HAIRS_A_ROW = 512;
const float WISP_REACH = 0.004;
// Within how far of where it is rooted (m) a hair comes out of the skin.
const float ROOT_SPREAD = 0.001;
// How far from its root (m) a hair's coils are as wide as they get.
const float COIL_OPENS = 0.012;
const float COIL_LOOSE = 0.3;
// Hairs thinner than a pixel are left out, but for as many as they are pixels wide, times this: tips are finer still.
const float THINNED = 1.2;
// The size of a pixel over a hair's length from which that hair is drawn less and less bent, and from which straight.
const vec2 STRAIGHT_FROM = vec2(0.08, 0.3);

// x = how much light gets to a hair where it lies in its lock, y = how light its lock's hair is, z = how many real
// hairs a drawn one stands for, w = how far along the hair (m: COLOR.r is 0 all along it).
varying vec4 lock_look;
#ifndef HAIR_ON_SKIN
// What of portrait_cover is where the hair is (its rgb in the mesh's frame).
varying vec4 free_ways;
#endif
// 1 = this hair is hardly longer than its strip is wide, and drawn straight, its ends as they are (vertex()).
varying float straight;
#ifdef HAIR_ON_SKIN
// How far past the edge of a lamp's light on its skin this hair still has some, as a cosine: as far as it stands off the skin.
varying float stands_off;
#endif

// The light that gets into a furrow between two locks ([param open]: lock_look.x), with what bounces off the hairs round it:
// fair hair fills its own, dark hair does not -- white coily hair was black and white specks.
// (Never under 0: at the rim of a sliver of a triangle MSAA reads it outside, and a light under 0 was a black pixel in a stubble.)
float furrow_light(float open, vec3 colour) {
	float gets_in = max(open, 0.0);
	return gets_in / max(1.0 - min(dot(colour, LUMINANCE) * 1.4, 0.85) * (1.0 - gets_in), 0.05);
}

#ifndef HAIR_ON_SKIN
// The same of a hair of which [param free] is how free the light's way to it is, 0..1 (free_ways). The less, the fewer pixels a
// lock is wide: what of it is seen between two hairs of the next changed at every step.
float covered_light(float free, vec3 colour) {
	float seen = min(told_apart * LOCK_SEEN / FINE_HAIR_SEEN, 1.0);
	return furrow_light(pow(clamp(free, 0.02, 1.0), 2.0 * cover_shade * seen), colour) * pow(cover_gain, seen);
}
#endif

// Three values 0..1, the same for the same number.
vec3 hash_of(uint n) {
	uvec3 x = uvec3(n, n + 7919u, n + 104729u) * 2654435761u;
	x ^= x >> uvec3(15u);
	x *= 2246822519u;
	x ^= x >> uvec3(13u);
	return vec3(x & uvec3(0xFFFFFFu)) / 16777216.0;
}

#ifdef HAIR_ON_SKIN
// The axes of a triangle of skin: along its first side, across it, off the skin.
mat3 skin_axes(vec3 a, vec3 b, vec3 c) {
	vec3 along = normalize(b - a);
	vec3 off = normalize(cross(b - a, c - a));
	return mat3(along, cross(off, along), off);
}

// The direction packed in 24 bits (BeardPortraitNative.PackWay).
vec3 way_of(uint packed) {
	vec2 e = vec2(uvec2(packed, packed >> 12u) & uvec2(4095u)) / 4095.0 * 2.0 - 1.0;
	vec3 n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
	float under = max(-n.z, 0.0);
	n.xy -= vec2(n.x >= 0.0 ? under : -under, n.y >= 0.0 ? under : -under);
	return normalize(n);
}
#endif

// Where guide [param guide] is at [param t] of its length (0..1), from its root.
vec3 guide_at(float guide, float t) {
	vec2 size = vec2(textureSize(portrait_guides, 0));
	return textureLod(portrait_guides, vec2((t * (size.x - 1.0) + 0.5) / size.x, (guide + 0.5) / size.y), 0.0).xyz;
}

// Where a hair is at [param t] of its length (0..1), from its root: between its three guides, drawn towards the tip to
// its wisp's middle and to its lock's, straying a little its own way. [param wound]: its coils, how wide (m), how far it turns
// over its guide's length (rad), and that length (m); [param from]: where each axis starts to turn (rad).
vec3 hair_at(float t, vec3 guides, vec3 weights, vec4 lock, vec3 wisp, float stray, float ident, vec3 wound, vec3 from) {
	vec3 between = guide_at(guides.x, t) * weights.x;
	if (weights.y > 0.001) {
		between += guide_at(guides.y, t) * weights.y;
	}
	if (weights.z > 0.001) {
		between += guide_at(guides.z, t) * weights.z;
	}
	float drawn = lock.w * smoothstep(0.05, 0.85, t);
	vec3 there = mix(between + wisp * smoothstep(0.05, 0.6, t), guide_at(guides.x, t) - lock.xyz, drawn);
	vec3 phase = fract(ident * vec3(13.71, 37.43, 71.93)) * 6.2832;
	vec3 waves = vec3(3.0) + fract(ident * vec3(91.7, 53.1, 29.3)) * 6.0;
	there += stray * t * sin(phase + t * waves);
	if (wound.x > 0.0) {
		// (The three axes at one pace: a ring, in a plane of its own.)
		there += wound.x * smoothstep(0.0, COIL_OPENS, t * wound.z) * sin(from + t * wound.y);
	}
	return there;
}
#endif

// The share of the hairs drawn when an error of [allowed] metres is under a pixel: 1 up to half the first
// level's error, then down to each level's share at the error where the engine switches to it -- never more
// than the engine draws, eased in between (log-linear).
float lod_share(float allowed) {
	float from_error = lod_errors.x * 0.5;
	if (allowed <= from_error) {
		return 1.0;
	}
	float from_share = 1.0;
	for (int i = 0; i < 4; i++) {
		if (allowed < lod_errors[i]) {
			float t = clamp(log(allowed / from_error) / log(lod_errors[i] / from_error), 0.0, 1.0);
			return from_share * pow(lod_shares[i] / from_share, t);
		}
		from_error = lod_errors[i];
		from_share = lod_shares[i];
	}
	return from_share;
}

// A simulated strand's displacement at its sample [param j], as the swing of a hair whose free part is [param free]
// m long: a strand swings about where it stops staying put, so its points move as far as they are from there -- a
// short hair given a long strand's displacement as it is was drawn several times its length.
vec3 motion_sample(int strand, int j, int row, float free) {
	vec4 d = texelFetch(hair_motion_rows, ivec2(strand * MOTION_SAMPLES + j, row), 0);
	return d.xyz * (d.a > 0.0 ? min(free / d.a, MOTION_REACH) : 1.0);
}

// Where a head of hair's hair is moved to: past its guide's fixed length, as the two simulated strands it follows
// are, at the same share of their free part. [param tangent] turns with it.
vec3 hair_moved(vec3 rest, inout vec3 tangent, int guide, float share, int row) {
	vec4 b = texelFetch(motion_binding, ivec2(guide % 256, guide / 256), 0);
	float free_from = b.y < 0.0 ? fixed_length * -b.y : b.y;
	float weight = smoothstep(free_from, free_from + free_blend, share * b.x);
	if (weight <= 0.0) {
		return rest;
	}
	int pair = int(b.z + 0.5);
	int sa = pair / 64;
	int sb = pair - sa * 64;
	// The simulated strands' samples span their free part, from where they stop staying put to their tip.
	float free = max(b.x - free_from, 1e-3);
	float at = clamp((share * b.x - free_from) / free, 0.0, 1.0) * float(MOTION_SAMPLES - 1);
	int j = min(int(at), MOTION_SAMPLES - 2);
	float u = at - float(j);
	vec3 d0 = mix(motion_sample(sb, j, row, free), motion_sample(sa, j, row, free), b.w);
	vec3 d1 = mix(motion_sample(sb, j + 1, row, free), motion_sample(sa, j + 1, row, free), b.w);
	// The strand's turn between its samples, over their spacing.
	tangent = normalize(tangent + weight * (d1 - d0) / (free / float(MOTION_SAMPLES - 1)));
	return rest + mix(d0, d1, u) * weight;
}

// Where a hair swinging as one goes: [param past] m past where it stops staying put, turned about there towards
// [param swing] (the sine of the turn: m of swing per m past). A turn, not a shift: shifted, a hair hanging down
// grew by as much as it swung down (a jump's landing drew it up to 80 % longer) -- so only the swing across the
// hair counts, and what it moves aside it gives up along itself.
vec3 hair_swung(vec3 tangent, vec3 swing, float past) {
	vec3 along = normalize(tangent);
	vec3 aside = swing - along * dot(swing, along);
	float sine = length(aside);
	if (sine < 1e-5) {
		return vec3(0.0);
	}
	float turned = min(sine, 0.9);
	return past * (aside * (turned / sine) - along * (1.0 - sqrt(1.0 - turned * turned)));
}

void vertex() {
#ifdef HAIR_PORTRAIT
	int points = vertices_per_hair / 2;
	int hair = VERTEX_ID / vertices_per_hair;
	ivec2 texel = ivec2((hair % HAIRS_A_ROW) * HAIR_TEXELS, hair / HAIRS_A_ROW);
	vec4 rooted = texelFetch(portrait_hairs, texel, 0);
	vec4 lock = texelFetch(portrait_hairs, texel + ivec2(1, 0), 0);
	vec4 guides = texelFetch(portrait_hairs, texel + ivec2(2, 0), 0);
	vec4 look = texelFetch(portrait_hairs, texel + ivec2(3, 0), 0);
	vec4 own = texelFetch(portrait_hairs, texel + ivec2(4, 0), 0);
	float point = float((VERTEX_ID % vertices_per_hair) / 2) / float(points - 1);
	strip_uv = vec2(float(VERTEX_ID % 2), pow(point, root_points));
	vec3 weights = vec3(1.0 - look.x - look.y, look.xy);
	float along_hair = strip_uv.y * rooted.w;
	float grown = textureLod(portrait_guides, vec2(0.0, (guides.x + 0.5) / float(textureSize(portrait_guides, 0).y)), 0.0).a;
	// The size of a pixel (m) at the skull's centre: one measure for all of a hair. (Looking down on long hair from close by, the
	// skull is behind the eye.)
	float whole = (PROJECTION_MATRIX[3][3] > 0.5 ? 2.0 : max(-(MODELVIEW_MATRIX * vec4(portrait_centre, 1.0)).z, 0.05) * 2.0)
			/ abs(PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
	// A hair hardly longer than its strip is wide goes straight from its root to its tip: each of its points' own way
	// swung the strip's ends about, and a stubble covered five times its share of the skin from 6 m.
	straight = smoothstep(STRAIGHT_FROM.x, STRAIGHT_FROM.y, whole / max(grown * rooted.w, 0.0001));
	// One shorter than a pixel is drawn a pixel long, and covers as much less of it.
	float stretched = max(whole / max(grown * rooted.w, 0.0001), 1.0);
	float half_step = 0.5 / float(points - 1);
	float step = mix(half_step * root_points * pow(max(point, half_step), root_points - 1.0), 1.0, straight);
	uint packed = uint(guides.w);
	vec3 wisp = (vec3(uvec3(packed, packed >> 8u, packed >> 16u) & uvec3(255u)) / 127.5 - 1.0) * WISP_REACH;
	// A wisp's hairs coil together, but for COIL_LOOSE of them, each with a turn of its own.
	vec3 wound = vec3(0.0);
	vec3 from = vec3(0.0);
	if (coil.x > 0.0) {
		vec3 loose = hash_of(uint(own.x * 65521.0) + 31u);
		uint of = uint(own.z) >> 18u;
		vec3 shared = hash_of(loose.x < COIL_LOOSE ? uint(own.x * 65521.0) : of * 131u + uint(guides.x));
		wound = vec3(coil.x * (0.5 + 0.9 * shared.x + 0.2 * loose.y), min(grown / (coil.y * (0.8 + 0.5 * shared.y)), coil.z) * 6.2832, grown);
		from = (hash_of(of * 173u + uint(guides.x) + 7u) + (loose - 0.5) * 0.25) * 6.2832;
	}
	vec3 before = hair_at(max(along_hair - step, 0.0), guides.xyz, weights, lock, wisp, look.w, own.x, wound, from);
	vec3 after = hair_at(min(along_hair + step, mix(1.0, rooted.w, straight)), guides.xyz, weights, lock, wisp, look.w, own.x, wound, from);
	// (Its root where it is rooted: the mean of the two is a quarter of a segment on, and partings were 8 mm wide.)
	vec3 from_root = strip_uv.y > 0.0 ? mix(0.5 * (before + after), after * strip_uv.y * stretched, straight) : vec3(0.0);
#ifdef HAIR_ON_SKIN
	vec4 grows = texelFetch(portrait_hairs, texel + ivec2(5, 0), 0);
	vec3 outward = way_of(uint(grows.w));
#else
	vec3 outward = normalize(rooted.xyz + from_root);
#endif
	uint tag = uint(own.z);
	// Where it is in its lock and in its big lock (0 between two of them, 1 in the middle), and the values of the big
	// lock and of the wisp; the lock's is its guide's.
	vec4 within = vec4(uvec4(tag, tag >> 6u, tag >> 12u, tag >> 18u) & uvec4(63u)) / 63.0;
	vec3 mine = hash_of(uint(guides.x));
	// Hair comes out of the skin evenly: it falls into locks over the first centimetres.
	float gathered = smoothstep(0.0, min(0.05, 0.6 * grown), along_hair * grown);
	VERTEX = portrait_centre + rooted.xyz + from_root
			+ outward * (lock_relief * gathered * (0.5 * within.x + 0.5 * within.y - 0.5));
	told_apart = min(FINE_HAIR_SEEN / whole, 1.0);
	float lock_seen = min(LOCK_SEEN / whole, 1.0);
	vec3 turned = (mine - 0.5) + (hash_of(uint(within.z * 63.0 + 0.5) + 977u) - 0.5);
	TANGENT = normalize(after - before + outward * 1e-6);
	TANGENT = normalize(TANGENT + turned * lock_turn * lock_seen * gathered * (1.0 - straight));
#ifdef HAIR_ON_SKIN
	// Carried by its triangle of skin.
	uvec2 packed_skin = uvec2(grows.xy);
	ivec3 at_skin = ivec3(uvec3(packed_skin.x, packed_skin.x >> 12u, packed_skin.y) & uvec3(4095u));
	vec3 share_skin = vec3(0.0, float(packed_skin.y >> 12u) / 4095.0, grows.z);
	share_skin.x = 1.0 - share_skin.y - share_skin.z;
	mat3 skin_rest = mat3(texelFetch(portrait_skin, ivec2(at_skin.x, 0), 0).xyz, texelFetch(portrait_skin, ivec2(at_skin.y, 0), 0).xyz,
			texelFetch(portrait_skin, ivec2(at_skin.z, 0), 0).xyz);
	mat3 skin_now = mat3(texelFetch(portrait_skin, ivec2(at_skin.x, 1), 0).xyz, texelFetch(portrait_skin, ivec2(at_skin.y, 1), 0).xyz,
			texelFetch(portrait_skin, ivec2(at_skin.z, 1), 0).xyz);
	mat3 turned_skin = skin_axes(skin_now[0], skin_now[1], skin_now[2]) * transpose(skin_axes(skin_rest[0], skin_rest[1], skin_rest[2]));
	vec3 from_skin = VERTEX - skin_rest * share_skin;
	float reach_skin = length(from_skin) / TURNS_WITH_SKIN;
	vec3 near_skin = from_skin / max(reach_skin, 1.0);
	VERTEX = skin_now * share_skin + from_skin + turned_skin * near_skin - near_skin;
	TANGENT = normalize(mix(turned_skin * TANGENT, TANGENT, smoothstep(1.0, 3.0, reach_skin)));
	outward = turned_skin * outward;
#endif
	NORMAL = outward;
	COLOR = vec4(own.w * strip_uv.y, own.x, own.y, min(fract(look.z) / 0.98, 1.0));
#ifndef HAIR_ON_SKIN
	free_ways = textureLod(portrait_cover, (VERTEX - cover_origin) / cover_size, 0.0);
	free_ways.xyz = (free_ways.xyz * 255.0 - 128.0) / 127.0;
	// (Half the ways are free over flat hair: as light as that, seen from anywhere.)
	float furrow = 2.0 * free_ways.w;
#else
	float shade = lock_shade * lock_seen;
	float furrow = (1.0 - shade * (1.0 - smoothstep(0.0, 0.5, within.x))) * (1.0 - shade * (1.0 - smoothstep(0.0, 0.35, within.y)));
	// (What the furrow loses the crest gets: over its mean, or a head was a third darker than from farther off.)
	furrow /= (1.0 - 0.25 * shade) * (1.0 - 0.175 * shade);
	furrow = mix(1.0, furrow, gathered);
#endif
	float varied = lock_variation * lock_seen;
#ifndef HAIR_ON_SKIN
	varied *= mix(SHORT_LOCKS, 1.0, smoothstep(LOCKS_FROM.x, LOCKS_FROM.y, grown));
#endif
	lock_look = vec4(furrow, max(1.0 + 2.0 * varied * dot(vec3(mine.x, within.z, within.w) - 0.5, lock_parts), 0.2), 1.0,
			along_hair * grown);
#ifdef HAIR_ON_SKIN
	// (Short hair comes out of the skin in as much less of its length: a stubble was lost there.)
	lock_look.w *= max(ROOT_FADES / max(grown * rooted.w, 0.0005), 1.0);
	stands_off = min(sqrt(15.0 * along_hair * grown), 0.35);
#endif
#else
	if (dot(CUSTOM0.xyz, CUSTOM0.xyz) > 0.25) {
		TANGENT = CUSTOM0.xyz;
		strip_uv = vec2(float(VERTEX_ID % 2), CUSTOM0.w);
	} else {
		strip_uv = UV;
	}
#endif
	model_pos = VERTEX;
#ifdef HAIR_PORTRAIT
	model_pos += outward * volume_lift;
	int guide = int(guides.x);
	// (How far along its guide, whose way it goes: a hair cut shorter, or a small one of the hairline, does not swing like all of it.)
	float along_guide = along_hair;
#else
	int guide = (VERTEX_ID / vertices_per_hair) % guide_count;
	float along_guide = strip_uv.y;
#endif
	// (A portrait's guides past the style's are of hair too short to move.)
	bool may_move = has_motion > 0.5 && guide < guide_count;
	vec3 styled = VERTEX;
	if (may_move && hair_motion.x > 0.5) {
		VERTEX = hair_moved(VERTEX, TANGENT, guide, along_guide, int(hair_motion.x + 0.5) - 1);
	} else if (may_move && dot(hair_motion.yzw, hair_motion.yzw) > 0.0) {
		// Farther off, the hair swings as one (HairMotion's pendulum: yzw, m at 10 cm past the fixed length).
		vec4 b = texelFetch(motion_binding, ivec2(guide % 256, guide / 256), 0);
		float past = max(along_guide * b.x - (b.y < 0.0 ? fixed_length * -b.y : b.y), 0.0);
		VERTEX += hair_swung(TANGENT, hair_motion.yzw * (smoothstep(0.0, free_blend, past) / 0.1), past);
	} else if (is_beard > 0.5 && hair_motion.w > 0.0) {
		// A long beard's end swings: past beard_fixed, as much as it is past it.
		float past = max(COLOR.r * hair_motion.w - beard_fixed, 0.0);
		VERTEX += hair_swung(TANGENT, hair_motion.xyz * (smoothstep(0.0, free_blend, past) / 0.1), past);
	}
	strayed = smoothstep(STRAYS.x, STRAYS.y, dot((VERTEX - styled).xz, NORMAL.xz) / max(length(NORMAL.xz), 0.01));
#if defined(HAIR_PORTRAIT) && !defined(HAIR_ON_SKIN)
	free_ways = mix(free_ways, vec4(0.5 * NORMAL, 0.5), strayed);
	lock_look.x = mix(lock_look.x, 1.0, strayed);
#endif
	view_to_model = inverse(mat3(MODEL_MATRIX)) * mat3(INV_VIEW_MATRIX);
	vec3 at = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 along = normalize((MODELVIEW_MATRIX * vec4(TANGENT, 0.0)).xyz);
	// Across the line of sight (an orthographic camera looks down -Z everywhere).
	bool flat_view = PROJECTION_MATRIX[3][3] > 0.5;
	vec3 to_eye = flat_view ? vec3(0.0, 0.0, 1.0) : normalize(-at);
	vec3 across = cross(along, to_eye);
	across = length(across) > 1e-4 ? normalize(across) : vec3(1.0, 0.0, 0.0);
	// The size of a pixel at the hair, in metres. abs(): the engine flips the projection's Y when it renders
	// to a texture -- which it always does -- and a negative size made every hair's true width negative: all
	// of them drawn a pixel wide at min_coverage, however near.
	float pixel = (flat_view ? 2.0 : -at.z * 2.0) / abs(PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
#ifndef HAIR_PORTRAIT
	told_apart = min(HAIR_SEEN / pixel, 1.0);
#endif
	float widen = 1.0;
#ifdef HAIR_PORTRAIT
	bool dropped = rooted.w <= 0.0;  // no place was found for this one: its row is empty
#else
	bool dropped = false;
#endif
	if (lod_compensate > 0.5 && !flat_view) {
		// The engine's measure: the camera's distance to the box (world axes), the mesh's largest scale.
		vec3 half_box = 0.5 * lod_box_size;
		vec3 to_box = mat3(INV_VIEW_MATRIX) * (MODELVIEW_MATRIX * vec4(lod_box_origin + half_box, 1.0)).xyz;
		vec3 reach = abs(MODEL_MATRIX[0].xyz) * half_box.x + abs(MODEL_MATRIX[1].xyz) * half_box.y
				+ abs(MODEL_MATRIX[2].xyz) * half_box.z;
		float distance = length(max(abs(to_box) - reach, vec3(0.0)));
		float scale = max(length(MODEL_MATRIX[0].xyz), max(length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz)));
		float allowed = mesh_lod_threshold * distance * 2.0 / abs(PROJECTION_MATRIX[0][0] * VIEWPORT_SIZE.x * scale);
		float share = min(lod_share(allowed), lod_most);
#ifdef HAIR_PORTRAIT
		int layer = hair_count / HAIR_LAYERS;
		float rank = (float(VERTEX_ID / vertices_per_hair % layer) + 0.5) / float(layer);
#else
		float rank = (float(VERTEX_ID / vertices_per_hair) + 0.5) / float(hair_count);
#endif
		dropped = rank > share;
		widen = 1.0 / share;
	}
#ifndef HAIR_PORTRAIT
	if (lod_by_point > 0.5 && !flat_view) {
		float scale = max(length(MODEL_MATRIX[0].xyz), max(length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz)));
		float allowed = mesh_lod_threshold * length(at) * 2.0 / abs(PROJECTION_MATRIX[0][0] * VIEWPORT_SIZE.x * scale);
		// (The strips of shade come first and are never thinned.)
		float hairs = float(hair_count - shade_strips);
		float share = max(lod_share(allowed) * float(hair_count) - float(shade_strips), 1.0) / hairs;
		float rank = (float(VERTEX_ID / vertices_per_hair - shade_strips) + 0.5) / hairs;
		// (Two points of a hair may not agree: it thins between them, where a dropped one's points go elsewhere.)
		widen = clamp((share - rank) / (LOD_FADE * share), 0.0, 1.0) / (share * (1.0 - 0.5 * LOD_FADE));
	}
#endif
#ifdef HAIR_PORTRAIT
	// (With COLOR.a how solid it is.) A hair comes out of the skin thin.
	float fine = floor(look.z) * 0.01 * mix(mix(0.6, 1.0, smoothstep(0.0, 0.003, lock_look.w)), 1.0, straight) / stretched;
#else
	// Where the hair thins out (the hairline: COLOR.a, the density at the root) its hairs are finer too.
	float fine = mix(hairline_width, 1.0, smoothstep(0.2, 0.9, COLOR.a));
#endif
	true_half = 0.5 * hair_width * mix(female_width, 1.0, hair_look.w) * fine * widen * mix(1.0, tip_width, strip_uv.y) / pixel;
#ifndef HAIR_PORTRAIT
	int strip = VERTEX_ID / vertices_per_hair;
	skin_shade = strip < shade_strips ? COLOR.b * COLOR.b : 0.0;
	// (COLOR.b: how far along the brow a hair is.)
	int strips = max(shade_strips / 2, 1);
	float along_brow = strip < shade_strips ? (float(strip % strips) + 0.5) / float(strips) : COLOR.b;
	if (is_brow * brow_colour.a > 0.5) {
		// Its head empties first (the shade by the nose stays there, whatever the hairs), its tail as its middle: on 6 132 people of
		// FFHQ, a brow that lacks hairs lacks as many there. What is left shades the skin less.
		float left = pow((floor(brow_colour.a) - 1.0) / 255.0, mix(1.7, 1.0, smoothstep(0.0, 0.35, along_brow)));
		left *= mix(BROW_HEAD.x, 1.0, smoothstep(0.0, BROW_HEAD.y, along_brow));
		// (As much by finer hairs as by fewer: with fewer alone, those that stayed were strokes on bare skin.)
		float there = sqrt(left);
		dropped = dropped || (strip >= shade_strips && fract(COLOR.g * 77.71) >= there);
		skin_shade *= left;
		true_half *= mix(0.8, 1.0, left) * there;
	}
	vec2 of_sex = mix(female_plucked, male_plucked, hair_look.w);
	float plucked = mix(of_sex.x, of_sex.y, along_brow);
	if (is_brow * brow_colour.a > 0.5) {
		plucked *= exp2(2.0 * fract(brow_colour.a) / 0.99 - 1.0);
	}
	if (skin_shade > 0.0) {
		true_half = COLOR.a * SHADE_WIDEST * min(plucked, 1.0) / pixel;
	} else if (is_brow > 0.5) {
		true_half *= 1.0 - smoothstep(plucked - 0.1, plucked + 0.1, COLOR.r);
	}
#else
	skin_shade = 0.0;
	// Never under a pixel but where hairs are seen one by one (COLOR.a: the hairline, the flyaways): seen through, a hair
	// hides none of those behind it, and every one of the forty layers of a short cut was lit. Fewer of them instead, as
	// many as cover as much (the whole hair by one measure, its root's from the skull's centre: all its points or none).
	float wide = hair_width * mix(female_width, 1.0, hair_look.w) * floor(look.z) * 0.01 * widen / (whole * stretched);
	dropped = dropped || fract(own.x * 97.3) > mix(1.0, wide * THINNED, COLOR.a);
	// (A little over: a hair of a pixel but for the rounding was drawn as one that is thinner.)
	true_half = max(true_half, 0.505 * COLOR.a);
#ifdef HAIR_ON_SKIN
	lock_look.z = max(2.0 * true_half * pixel / hair_width, 1.0);
#else
	lock_look.z = max(2.0 * true_half * pixel / 0.00003, 1.0);
#endif
#endif
	// A hair under a pixel is drawn a pixel wide and covers it partly (fragment()).
	drawn_half = true_half > 0.0 ? max(true_half, 0.5) + expand_pixels : 0.0;
#if defined(HAIR_PORTRAIT) && !defined(HAIR_ON_SKIN)
	// One seen by itself has its soft edge on either side of its own, not past it: over bare skin it was twice as wide as it is.
	drawn_half = mix(max(true_half - 0.5 * expand_pixels, 0.0) + expand_pixels, drawn_half, COLOR.a);
#endif
	if (whole_edges > 0.5 && true_half >= 0.5) {
		drawn_half = true_half;
	}
	at += across * (strip_uv.x - 0.5) * 2.0 * drawn_half * pixel;
#ifdef HAIR_PORTRAIT
	dropped = dropped || fract(own.x * 57.31) >= hair_colour.a;
#else
	// (Brows and lashes have no portrait, and share the instance of a beard that has one.)
	bool takes_turns = is_beard > 0.5 || lod_by_point < 0.5;
	dropped = dropped || (!IN_SHADOW_PASS && (shadow_only > 0.5 || (takes_turns && fract(COLOR.g * 57.31) >= hair_colour.a)));
#endif
	if (!IN_SHADOW_PASS && !flat_view) {
		at *= 1.0 - towards_eye / max(length(at), 10.0 * towards_eye + 1e-4);
	}
	// A dropped hair: all its vertices on one point, nothing drawn.
	POSITION = dropped ? vec4(0.0, 0.0, 2.0, 1.0) : PROJECTION_MATRIX * vec4(at, 1.0);
}

void fragment() {
	vec3 air_light;
	vec3 air_t;
	air_between(SCREEN_UV, FRAGCOORD.xy, normalize((INV_VIEW_MATRIX * vec4(VERTEX, 0.0)).xyz), length(VERTEX),
			air_light, air_t);
	float air_cover = 1.0 - dot(air_t, vec3(1.0 / 3.0));
	FOG = vec4(air_cover > 1e-4 ? air_light / air_cover : vec3(0.0), air_cover);
	float ident = COLOR.g;
#ifdef HAIR_PORTRAIT
	float hairs_stood_for = lock_look.z;
	float between_hairs = 1.0;
	if (sub_hairs > 1.5) {
		// Which of the hairs side by side, each its own shade and ending in its own place, a little shade between them.
		float across = strip_uv.x * sub_hairs;
		ident = fract(ident + floor(across) * 0.38197);
		hairs_stood_for /= sub_hairs;
		between_hairs = 1.0 - 0.45 * smoothstep(0.25, 0.5, abs(fract(across) - 0.5)) * smoothstep(1.0, 3.0, 2.0 * drawn_half / sub_hairs);
	}
#else
	float hairs_stood_for = hairs_per_strand;
#endif
#ifndef HAIR_PORTRAIT
	// The hairline thins out: fewer hairs where the hair is sparse. (A portrait's table has as many as the hair is dense: none to leave out.)
	if (skin_shade <= 0.0 && ident > COLOR.a * 1.4 + 0.1) {
		discard;
	}
#endif
	// Coverage across the strip: 1 inside the hair, fading out over the soft edge. A hair under a pixel is
	// drawn a pixel wide (plus the edge) and covers only its share of that: summed across the strip, as
	// much as its true width.
	float dist = abs(strip_uv.x - 0.5) * 2.0 * drawn_half;
	float cover = whole_edges > 0.5 && true_half >= 0.5 ? 1.0 : clamp((drawn_half - dist) / expand_pixels, 0.0, 1.0);
#if defined(HAIR_PORTRAIT) && !defined(HAIR_ON_SKIN)
	// (One seen by itself hides as much as it is wide, whatever its soft edge.)
	float hides = min(2.0 * true_half / max(2.0 * drawn_half - expand_pixels, 0.01), 1.0);
	cover *= true_half < 0.5 ? hides : mix(hides, 1.0, COLOR.a);
#else
	if (true_half < 0.5) {
		// Where the hair thins out (the hairline) its hairs are finer, the floor lower: the skin shows through.
		float floor_cover = lod_compensate + lod_by_point > 0.5 ? 0.0 : min_coverage * mix(female_width, 1.0, hair_look.w)
				* mix(0.35, 1.0, smoothstep(0.2, 0.9, COLOR.a));
		cover *= max(2.0 * true_half / (1.0 + expand_pixels), floor_cover);
	}
#endif
	// The tip fades.
	// A man's share of these hairs' length (male_kept): they end sooner along the strip, tapering there.
	float strip_end = mix(1.0, male_kept, hair_look.w);
#ifndef HAIR_PORTRAIT
	if (strip_uv.y > strip_end) {
		discard;
	}
#endif
	float tip = tip_fade > 0.0 ? 1.0 - smoothstep(strip_end - max(tip_fade, 1.0 - strip_end), strip_end, strip_uv.y) : 1.0;
#ifdef HAIR_PORTRAIT
	// (Read where the pixel's middle is, past the end of a hair as short as that.)
	tip = mix(tip, 1.0, straight);
#endif
	ALPHA = cover * tip;
#ifndef HAIR_PORTRAIT
	if (skin_shade > 0.0) {
		// A dome across and along: no edge anywhere. (Never under 0: at the rim of a sliver of a triangle MSAA reads its UV
		// far outside it, and a shade opaque a hundred times over was a white pixel, a white disc with the glow.)
		vec2 dome = max(1.0 - (strip_uv * 2.0 - 1.0) * (strip_uv * 2.0 - 1.0), vec2(0.0));
		ALPHA = skin_shade * dome.x * dome.x * dome.y;
		// (White hairs shade nothing: painted under them, on a dark skin, theirs was a pale blue film. The lashes go by the head's
		// hair, whose grey is not the beard's: a mesh that holds both has the beard's colour.)
		ALPHA *= 1.0 - 0.8 * smoothstep(0.08, 0.35, dot(is_brow * brow_colour.a > 0.5
				? mix(brow_colour.rgb, to_linear(WHITE_HAIR), hair_look.x)
				: to_linear(mix(without_grey(hair_colour.rgb), WHITE_HAIR, hair_look.z)), LUMINANCE));
	}
#endif
#ifdef HAIR_PORTRAIT
	// No two come out of the skin in line: along a parting their ends made a comb.
	ALPHA *= mix(smoothstep(0.0, 0.0006, lock_look.w - ROOT_SPREAD * fract(ident * 41.3)), 1.0, straight);
#endif
	ALPHA *= sea_fog_near_eye(length(VERTEX));
	bool own_pigment = is_brow * brow_colour.a > 0.5;
	vec3 coloured = own_pigment ? brow_colour.rgb : hair_colour.rgb;
	float pigmented = 1.0;
	float grey = is_brow > 0.5 ? hair_look.x : is_beard > 0.5 ? hair_look.y : hair_look.z * grey_share;
	if (max(grey, hair_look.y) > 0.001) {
		// Greying hair is white hairs among coloured ones, not every hair a little greyer. The pigment's colour
		// back from under the grey (CharacterAppearance.hair_colour mixes them, in sRGB), then this kind's shade
		// (its own grey) as the mean of its hairs: that share of them white, the others the pigment's.
		// Seen from too far to tell a hair from the next, the head is the shade it was.
		vec3 pigment_srgb = own_pigment ? to_srgb(brow_colour.rgb) : without_grey(coloured);
		vec3 pigment = to_linear(pigment_srgb);
		vec3 white = to_linear(WHITE_HAIR);
		vec3 shade = to_linear(mix(pigment_srgb, WHITE_HAIR, grey));
		float lighter = dot(white - pigment, LUMINANCE);
		// A blond's hairs are as light as white ones: their share cannot be told from the shade, it is the grey's.
		float share = mix(grey, clamp(dot(shade - pigment, LUMINANCE) / max(lighter, 1e-3), 0.0, 1.0),
				smoothstep(0.03, 0.12, lighter));
		// A drawn hair stands for several (hairs_per_strand): as many of them white as chance gives it, its
		// colour their mean -- drawn all white or all coloured, a head's wide hairs were a zebra's stripes.
		// (And seen from farther off, all the hairs of a pixel theirs: a grey head three metres away was striped black.)
		float chance = (fract(ident * 157.6) + fract(ident * 311.7 + 0.37) - 1.0) / 0.408;
		// (Hairs seen one by one, a beard's, the brows': the first ones to turn are grey yet, and thin. White all at once, a
		// dozen of them lay on a dark beard like bits of string.)
		float whites = hairs_stood_for < 1.5 ? step(fract(ident * 157.6), share) * mix(FIRST_GREYS.x, 1.0, smoothstep(0.0, FIRST_GREYS.y, share))
				: clamp(share + sqrt(share * (1.0 - share) / hairs_stood_for) * chance, 0.0, 1.0);
		whites = mix(share, whites, told_apart);
		// Nearly white, the pigment under the grey is no longer known: the shade itself.
		float known = own_pigment ? 1.0 : 1.0 - smoothstep(0.9, 1.0, hair_look.y);
		coloured = mix(shade, mix(pigment, white, whites), known);
		pigmented = mix(1.0 - grey, 1.0 - whites, known);
	}
	// The blackest hair's own colour, no lighter: its grey comes from the highlights (hair_highlights' white one), each
	// hair catching the light a little differently. Held at 0.02 it was all of dark hair's colour: every head darker
	// than a mid brown was the same anthracite, 0.28 of the skin's light where photos' black hair is 0.03 (184 FFHQ
	// faces remade, 2026-12-13); 0.07 with this.
	vec3 base = mix(max(coloured, vec3(0.004, 0.0035, 0.003)), darkest, skin_shade > 0.0 ? shade_darken : darken);
	base *= 1.0 + (ident - 0.5) * 2.0 * strand_variation * told_apart;
#ifdef HAIR_PORTRAIT
	// (White hair has little of it left to tell its locks apart by: its patches were a cow's.)
	base *= mix(1.0, lock_look.y, mix(0.3, 1.0, pigmented)) * between_hairs;
#endif
	base *= 1.0 + (fract(ident * 7.31) - 0.5) * 2.0 * tint_variation * told_apart * pigmented * vec3(0.1, 0.0, -0.16);
	base *= 1.0 + tip_lighten * pigmented * smoothstep(0.1, 0.45, COLOR.r * style_length) * vec3(1.0, 0.94, 0.8);
	if (has_volume > 0.5) {
		// The ambient light that gets in between the hairs to this one.
		float depth = texture(density_volume, (model_pos - volume_origin) / volume_size).g;
		AO = mix(1.0, mix(exp(-extinction_scale * depth), STRAYED_LIGHT, strayed), ambient_shade);
#ifdef HAIR_ON_SKIN
		AO *= furrow_light(lock_look.x, base);
#elif defined(HAIR_PORTRAIT)
		AO *= covered_light(lock_look.x, base);
#endif
		ALBEDO = base;
	} else {
		// Darker against the head and at the roots, where light does not reach between the hairs.
		float lit = mix(1.0 - inner_shadow, 1.0, max(COLOR.b, is_brow)) * mix(1.0 - inner_shadow, 1.05, smoothstep(0.0, 0.5, strip_uv.y));
		ALBEDO = base * lit;
	}
	// Lit as the volume the hair makes, whichever side of a strip is seen.
	NORMAL = FRONT_FACING ? NORMAL : -NORMAL;
	hair_direction = normalize(TANGENT);
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}

// The light scattered between the hairs (diffuse) and the three highlights. The skull blocks the light
// from behind (head_block): without it, the far side's hairs would glow through the head wherever shadows
// are off (remote avatars far away).
// With a volume, the light that reaches this hair through the others (through): the highlights take it as it
// is; the scattered light gets in deeper -- it has gone round the hairs -- and deepens in colour on its way.
void light() {
#ifdef HAIR_ON_SKIN
	// (A stubble lies in its skin's own shade: lit as far past its edge as long hair, it was white grains under every unshaven chin.)
	float head_block = smoothstep(-stands_off, 0.2 - 0.29 * stands_off, dot(NORMAL, LIGHT));
#elif defined(HAIR_PORTRAIT)
	// (Tighter: a light from behind reached down the front of the crown, and stood a white tuft on dark hair.)
	float head_block = smoothstep(-0.35, 0.1, dot(NORMAL, LIGHT));
#else
	float head_block = smoothstep(-0.6, 0.05, dot(NORMAL, LIGHT));
#endif
	float through = 1.0;
	if (has_volume > 0.5) {
		vec3 dir = normalize(view_to_model * LIGHT) * volume_cell;
		vec3 from = (model_pos - volume_origin) / volume_size;
		dir /= volume_size;
		// Eight cells in four steps, longer and longer: the density is as smooth as the cells are wide.
		float tau = textureLod(density_volume, from + 0.5 * dir, 0.0).r + textureLod(density_volume, from + 1.5 * dir, 0.0).r
				+ 2.0 * textureLod(density_volume, from + 3.0 * dir, 0.0).r + 4.0 * textureLod(density_volume, from + 6.0 * dir, 0.0).r;
		// (Not past 0..1: at the rim of a sliver of a triangle MSAA reads it outside, and the root of a light under 0 is a black pixel.)
		through = mix(exp(-extinction_scale * tau * volume_cell), STRAYED_LIGHT, clamp(strayed, 0.0, 1.0));
	}
	vec3 lit = lamp_colour(LIGHT_COLOR, LIGHT_IS_AREA, LIGHT_AREA_DIFFUSE_MULTIPLIER, dot(NORMAL, LIGHT)) * ATTENUATION * head_block;
#ifdef HAIR_ON_SKIN
	lit *= furrow_light(lock_look.x, ALBEDO);
#elif defined(HAIR_PORTRAIT)
	lit *= covered_light(free_ways.w + dot(free_ways.xyz, normalize(view_to_model * LIGHT)), ALBEDO);
#endif
	DIFFUSE_LIGHT += lit * hair_scatter(hair_direction, NORMAL, LIGHT, wrap) * sqrt(through)
			* hair_scatter_tint(ALBEDO, through, deep_tint);
#if defined(HAIR_PORTRAIT) && !defined(HAIR_ON_SKIN)
	lit *= mix(1.0, lock_look.y, lock_shine);
#endif
	SPECULAR_LIGHT += lit * through * hair_highlights(hair_direction, VIEW, LIGHT, ALBEDO, roughness,
			radians(cuticle_tilt), spec_strength, transmission, through_hairs);
}
