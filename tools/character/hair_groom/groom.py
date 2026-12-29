#!/usr/bin/env python3
"""Hair, eyebrows and eyelashes for the character bank, generated.

    python3 tools/character/hair_groom/groom.py build/character/human_bank.npz build/character/vitruvian_raw.npz .
    ... --only=eyebrows,eyelashes   # those again in a finished bank, all the rest as it is

Reads the bank (build_vitruvian_bank.py, after refit_outfits.py) and the raw export (the eyebrow and eyelash
strands of the Vitruvian model), and writes back into the bank the worn assets of kinds `hair`, `eyebrows`,
`eyelashes` and `beard` -- replacing those a previous run made, leaving the outfits alone -- with their catalogue
entries (bank + assets/_universe/characters/human/human_catalogue.json, append-only) and textures.json.
The shell's dot texture is made by make_textures.py.

A hair style is two meshes:

  part 0, style "shell"   the scalp's own triangles, lifted in a few layers and cut by a strand noise: the
                          hair seen end-on. A buzz cut is only that, taller; under longer hair it is what
                          keeps the skin from showing between the cards.
  part 1, style "strands" guide strands grown on the scalp: a strand leaves its root along the style's flow
                          (combed back, parted, away from the crown...), gives way to gravity, stays out of
                          the head, the neck and the shoulders, and may curl. The game makes the hairs from
                          them (HairStrands): thin strands around each guide, one mesh per style.

A beard is a thin shell over the zones it covers (jaw, moustache, chin) under hairs grown there, combed down
the cheeks and sideways under the nose. Eyebrows are grown along the lines of the model's own strands (12 styles),
as full, as high and as slanted as FFHQ's photos show them, eyelashes on its lash curves; both over wide faint
strips that shade the skin (human_hair_strands.gdshader shade_strips). Those hairs ride the skin (style "hairs":
every vertex bound to the 3 head vertices nearest to it, the rule the outfits use), so they follow every face and
move with it.

Vertex colours carry what the shaders need: R = how far along its strand a vertex is (a shorter cut clips
there), G = a random value per strand, B = the layer (0 = against the head, 1 = the outermost; an eyebrow's
hair: how far along the brow it grows, 0 = its head, 1 = its tail), A = the density of the hair at the root (the
hairline fades).
"""
import json
import os
import sys

import numpy as np
from scipy.spatial import cKDTree

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "human_bank"))
from build_human_bank import tangents, vertex_normals  # noqa: E402
from beard_zones import zones_at  # noqa: E402
from catalogue_guard import guard  # noqa: E402

TEX_REL = "assets/_universe/characters/human/hair"
CATALOGUE_REL = "assets/_universe/characters/human/human_catalogue.json"
OWN_KINDS = ("hair", "eyebrows", "eyelashes", "beard")
SEED = 20261113

# --- the hairline ----------------------------------------------------------------------------------------
# The scalp is what lies above a line drawn around the skull, seen from its centre: high on the forehead,
# dipping in front of the ears, low on the nape. Heights are the sine of the elevation.
SKULL_BELOW_TOP = 0.115  # the skull's centre under the top of the head (m)
SKULL_BEHIND = 0.015  # ... and behind the body's axis (m)
HAIRLINE_FRONT = 0.50
HAIRLINE_NAPE = -0.55
HAIRLINE_FADE = 0.10  # the hair thins out over this much height above the line
EAR_BOX = ((0.080, 1.0), (1.585, 1.66), (-0.07, 0.0))  # |x|, y, z of the ears (kept bare)

# --- styles ----------------------------------------------------------------------------------------------
# id, gender (who is offered it at random: any / male / female), then:
#   shells, shell_h   layers of the scalp shell and its height (m)
#   cards             0 = shell only (a buzz cut); else the style has hair, of GUIDES guide strands
#   top, side         strand length (m) on top of the head and at the hairline's level
#   flow              the comb's direction field (see Head.flow)
#   lift              how upright a strand leaves the scalp, 0 (lying) .. 1 (standing)
#   gravity, comb     pulls on the strand's direction: down, and along the flow
#   comb_reach        share of the strand the comb acts on (past it, only gravity); 2 = all of it, fading
#   stiff             how much a strand keeps its direction from one segment to the next
#   volume            clearance (m) of the outermost layer over the head
#   frizz             random sway per segment
#   curl, pitch       radius (m) and wavelength (m) of the curls; 0 = straight
#   seg               segments of a strand (the guides get two more, or strand_seg)
#   atlas             kind of hair: straight, wavy or curly (STRAND_KINDS)
#   strand_seg        segments of a guide strand (default: seg + 2): curls need many
#   children          hairs the game makes around each guide (default STRAND_CHILDREN)
#   front             length factor over the forehead (default 1): under 1 keeps the hair out of the eyes
#   top_only          roots only where the skull is at least this high (a crest), -1 = everywhere
#   tie               (x, y, z) from the skull's centre where the hair is gathered, with tail or bun
STYLES = [
    dict(id="buzz", gender="any", shells=8, shell_h=0.0045, cards=0),
    dict(id="short_crop", gender="any", shells=2, shell_h=0.004, cards=900, top=0.035, side=0.016, flow="crown",
         lift=0.30, gravity=0.35, comb=0.7, stiff=0.5, volume=0.008, frizz=0.08, seg=3, atlas="straight"),
    dict(id="side_part", gender="male", shells=2, shell_h=0.004, cards=900, top=0.075, side=0.022, flow="part",
         lift=0.26, gravity=0.4, comb=1.0, stiff=0.5, volume=0.010, frizz=0.05, seg=4, atlas="straight"),
    dict(id="swept_back", gender="any", shells=2, shell_h=0.004, cards=900, top=0.11, side=0.05, flow="back",
         lift=0.20, gravity=0.25, comb=1.2, stiff=0.5, volume=0.008, frizz=0.03, seg=4, atlas="straight"),
    dict(id="bob", gender="female", shells=2, shell_h=0.003, cards=800, top=0.24, side=0.17, flow="part_centre",
         lift=0.22, gravity=1.0, comb=0.8, stiff=0.5, volume=0.012, frizz=0.04, seg=6, atlas="straight",
         fringe=0.042, comb_reach=0.3),
    dict(id="medium_wavy", gender="any", front=0.7, shells=2, shell_h=0.003, cards=800, top=0.30, side=0.24, flow="part_centre",
         lift=0.24, gravity=1.0, comb=0.7, stiff=0.5, volume=0.018, frizz=0.06, seg=8, atlas="wavy",
         curl=0.005, pitch=0.07, comb_reach=0.3),
    dict(id="long_straight", gender="female", front=0.8, shells=2, shell_h=0.003, cards=850, top=0.46, side=0.40, flow="part_centre",
         lift=0.20, gravity=1.1, comb=0.8, stiff=0.5, volume=0.012, frizz=0.03, seg=9, atlas="straight",
         comb_reach=0.25),
    dict(id="ponytail", gender="female", shells=2, shell_h=0.003, cards=700, top=0.13, side=0.13, flow="tie",
         lift=0.10, gravity=0.0, comb=1.6, stiff=0.3, volume=0.007, frizz=0.03, seg=5, atlas="straight",
         tie=(0.0, 0.035, -0.105), tail=0.30, fixed=True),
    dict(id="bun", gender="female", shells=2, shell_h=0.003, cards=700, top=0.13, side=0.13, flow="tie",
         lift=0.10, gravity=0.0, comb=1.6, stiff=0.3, volume=0.007, frizz=0.03, seg=5, atlas="straight",
         tie=(0.0, 0.075, -0.085), bun=0.042, fixed=True),
    dict(id="curly", gender="any", front=0.45, strand_seg=16, shells=2, shell_h=0.004, cards=900, top=0.14, side=0.11,
         flow="crown", lift=0.35, gravity=0.7, comb=0.4, stiff=0.5, volume=0.022, frizz=0.05, seg=6,
         atlas="curly", curl=0.008, pitch=0.045),
    dict(id="afro", gender="any", front=0.85, strand_seg=12, children=5, shells=3, shell_h=0.006, cards=1150, top=0.10,
         side=0.085, flow="crown", lift=0.7, gravity=0.0, comb=0.05, stiff=0.3, volume=0.045, frizz=0.95, seg=4,
         atlas="curly"),
    dict(id="crest", gender="any", shells=8, shell_h=0.0035, cards=550, top=0.085, side=0.07, flow="back",
         lift=0.75, gravity=0.1, comb=0.5, stiff=0.7, volume=0.020, frizz=0.12, seg=4, atlas="straight",
         top_only=0.72),
]
# The catalogue is append-only (an appearance stores positions): "none" first, then STYLES in order.

# Levels of detail: (error in metres, share of the triangles kept). Ribbons are loose strips the engine's
# simplifier cannot merge, so a style thins itself out: triangles are ordered so that any first share of
# them is a fair sample -- strands shuffled, shell layers from the cap up by halves. A level shows once its
# error is under a pixel (~3 m for 4 mm at 1080p).
CARD_LODS = ((0.004, 0.5), (0.010, 0.25), (0.025, 0.125))
# Eyebrows and eyelashes: some 1 700 to 4 100 strips and 1 050, of which the 48 first are their shade (shade_strips), kept
# at every level. Few hairs are left to a far eye, each as wide as those it stands for: too few made black blots of it.
BROW_LODS = ((0.003, 0.4), (0.008, 0.15), (0.020, 0.05))
LASH_LODS = ((0.003, 0.5), (0.008, 0.25), (0.020, 0.12))
# --- beards ----------------------------------------------------------------------------------------------
# id, the zones it covers, shell layers, height (m) at full length, density
BEARDS = [
# cards, hair: strands of beard hair grown (each then gets BEARD_CHILDREN hairs) and their length (m); 0 cards = the shell alone
    dict(id="full", zones=("jaw", "moustache", "chin"), layers=3, height=0.004, density=1.0, cards=1100, hair=0.022),
    dict(id="moustache", zones=("moustache",), layers=2, height=0.002, density=1.0, cards=260, hair=0.016),
    dict(id="goatee", zones=("moustache", "chin"), layers=3, height=0.003, density=1.0, cards=520, hair=0.020),
    dict(id="stubble", zones=("jaw", "moustache", "chin"), layers=3, height=0.0016, density=0.7, cards=0),
]
# The catalogue is append-only: "none" first, then BEARDS in order.

FACE_HALF_WIDTH = 0.072  # what hangs in front of the face is kept this far from the middle (m)
FACE_TOP = 1.662  # ... under this height: the brows (hair may lie on the forehead)
FACE_TOP_FRINGE = 1.648  # ... or, under a fringe, just above the eyes

# --- strands ---------------------------------------------------------------------------------------------
GUIDES = 2400  # guide strands per style
STRAND_CHILDREN = 5  # hairs the game makes around each guide
# Per kind of hair: how far from its guide a hair's root may be (m), how much of that is left at the tip (under 1 =
# the hairs of a guide gather into a lock, over 1 = they spread), and how far a hair strays along its length (m).
STRAND_KINDS = {"straight": (0.004, 0.8, 0.0008), "wavy": (0.005, 0.6, 0.002), "curly": (0.003, 0.7, 0.001),
                "afro": (0.006, 1.0, 0.004)}

BEARD_CHILDREN = 4  # hairs around each grown strand of a beard
# --- eyebrows ----------------------------------------------------------------------------------------------
# An eyebrow's hairs lie along the skin, 5-11 mm long and ~0.1 mm thick, 300 to 1 000 to a brow. The model's 12 styles
# are a few dozen dashes of 2-7 mm each: what is kept of them is the line they draw (brow_line) and how full one is
# next to another. How hair lies in a brow is what FFHQ's photos show: where it is on 1 614 brows (how dark against the
# skin, along the brow and across it), which way it lies on 3 430 (the direction of the fine detail). Grown evenly
# between two edges and crossing at 27 degrees, a brow was a rubber stamp with a square head.
BROW_SEGMENTS = 3  # of a hair
# Hairs on each brow for a style of 100 dashes, and how they follow the dashes (1 = as many times more, 0 = the same for
# all): the thinnest style had a third of the fullest one's hairs, where one photo in ten is that thin.
BROW_HAIRS = 1120
BROW_HAIRS_POWER = 0.75
# How far past the model's dashes a brow goes at its head and at its tail, over its length: 24 mm out from the pupil a woman's
# is still 0.39 as dark as at its arch, a man's 0.55 (500 people of FFHQ each, 17 to 45 years, their brows followed one by
# one), and ours, longer by 0.19 at the tail, were 0.22 and 0.35: 3 mm short, and cut off square. At the head a woman's is half
# as dark 16 mm in from the pupil: ours is at 16.5.
BROW_PAST = (0.035, 0.4)
# How much higher than the model's dashes a brow runs (mm), at stations out from the pupil (mm, the face's front view): the
# mean of the styles, as often as each is worn, drawn and read by PhotoBrows.line, then runs where FFHQ's do (1 000 people of
# 17 to 45 years; over its height at the pupil, 8, 16 and 22 mm out: +1.1, +0.4 and -2.1 mm for women, +0.6, 0.0 and -2.4
# for men). The model's own tails hang 1 to 3 mm lower: a rounder brow is an older and a sadder one. To be set on brows drawn,
# not on this line: a brow's hairs grow past it, downwards at its tail, and are read there.
BROW_RAISE_AT = (6.0, 8.0, 10.0, 12.0, 14.0, 16.0, 18.0, 20.0, 22.0, 24.0, 28.0)
BROW_RAISE = (0.45, 0.9, 1.5, 2.0, 2.6, 3.1, 3.45, 4.05, 5.0, 6.3, 9.5)
BROW_PUPIL = 31.0  # mm from the middle of the face
# No tail falls faster than so many mm a mm (FFHQ's by 0.55, 0.7 at their very end); past the dashes' end it goes on as
# steep as it was there.
BROW_STEEPEST = 0.75
# Along the brow, 0 at its head (by the nose) .. 1 at its tail: the stations of the tables below.
BROW_AT = np.linspace(0.0, 1.0, 11)
# How much hair there is, over the body's: a brow comes in at once and goes out slowly from its middle on. (From a fifth of its
# darkness to four fifths in 7.5 mm for a woman's, 8.5 for a man's, each of FFHQ's by itself: all laid over each other, which do
# not start at the same place, they seem to take a third of their length, and ours, grown so, faded out in a wisp by the nose.)
BROW_FULL = (0.42, 0.86, 1.04, 1.09, 1.08, 0.97, 0.74, 0.58, 0.54, 0.47, 0.25)
# How much of the model's own unevenness along the brow each style keeps, 0..1 (its dashes leave holes a brow has not).
BROW_UNEVEN = 0.35
# Half the height (mm) over which the hairs' middles are spread: a dome, thick in the middle, thin at both edges, and coming to a
# point at its tail. That of the thickest brows; how near an edge a hair is goes with it (COLOR.r: |u| * BROW_EDGE's), for the
# shader to leave out those past the person's own thickness (human_hair_strands.gdshaderinc female_plucked, male_plucked).
# FFHQ's, each brow followed by itself, are at half their darkness 7.3, 6.5, 5.1 and 4.0 mm thick for women at 12 mm in from
# the pupil, over it, 12 and 22 mm out, 8.5, 8.1, 7.8 and 7.0 for men: a woman's brow thins out, a man's does not.
BROW_HALF = (4.6, 5.7, 6.3, 6.4, 6.3, 6.3, 6.2, 6.1, 5.8, 4.9, 2.4)
BROW_EDGE = (0.70, 0.88)  # at the head, at the tail
# Which way the hairs lie, deg from the brow's line (+ = up), at the brow's lower edge and at its upper one.
BROW_WAY_LOW = (74.0, 44.0, 24.0, 12.0, 6.0, 4.0, 7.0, 11.0, 15.0, 17.0, 17.0)
BROW_WAY_HIGH = (74.0, 34.0, 8.0, -7.0, -12.0, -13.0, -11.0, -7.0, -5.0, -3.0, -2.0)
BROW_HEAD = 0.18  # ... of the line as it is from here on, for those before
BROW_WAY_SPREAD = 6.0  # deg, how far one hair strays from the way of its neighbours
BROW_BEND = 20.0  # deg, how much a hair turns down towards the tail from its root to its tip
BROW_LENGTH = (4.2, 5.6, 7.2, 8.4, 9.2, 9.2, 8.8, 8.2, 7.4, 6.6, 5.6)  # mm
BROW_LENGTH_SPREAD = (0.65, 1.15)
BROW_LIFT = (0.0003, 0.0008)  # height off the skin at the root and at the tip (m)
# Hairs gather in small tufts: so many of them to one, each drawn at its tip so far towards the tuft's own hair. Little: drawn by
# half, straying by 9 degrees and rooted at random, they were strokes with bare skin between, and a woman of 35 had an old man's
# brow. What is between 0.2 and 0.8 mm wide in a brow, over its darkness: 0.084 and 0.111 on the sharp photos of FFHQ's women of 18 to
# 30 and of 30 to 45 years, 0.108 on men's; ours 0.125, 0.148 and 0.107 so, 0.083, 0.096 and 0.081 since (2026-12-27).
BROW_TUFT = 6
BROW_TUFT_PULL = 0.15
# The down under a brow and around it blurs its edges: so many more hairs, over a half height so many times the
# brow's, so long over its hairs; they are finer (the density at the root, COLOR.a: human_hair_strands' hairline).
BROW_DOWN = 0.25
BROW_DOWN_REACH = 1.35
BROW_DOWN_LENGTH = 0.6
BROW_DOWN_FINE = 0.45
BROW_FINE = (0.4, 0.75)  # ... that of the others: no two are as thick (what they leave uncovered is BROW_SHADE_DARK's)
# Under them all the skin is in the shade, softly: wide see-through strips laid along the brow, the first of its
# mesh (human_hair_strands.gdshader shade_strips), as many on each brow; so long (over the brow), so high over the
# hairs' half height, and how dark together at the fullest (0..1, for a style of 100 dashes). Without it each hair was
# a pen's stroke on bare skin.
BROW_SHADES = 24
BROW_SHADE_LENGTH = 0.30
BROW_SHADE_HALF = 1.25
BROW_SHADE_DARK = 0.5
# A brow shorter than BROW_MIN_LENGTH (m, from its head to its tail along the face's width) is stretched to
# BROW_SPAN, how far from the middle of the face a brow's head and its tail are (m; the medians of the model's
# other styles). One model style (Eyebrows009) is 21 mm from above the pupil outwards: grown as it came it read
# as a brow cut in half, the others span 33 to 41 mm.
BROW_MIN_LENGTH = 0.033
BROW_SPAN = (0.015, 0.0525)
RIBBON_SEGMENTS = 4
# --- eyelashes ----------------------------------------------------------------------------------------------
# The model's lashes are as many and as long as real ones (112 of 6-11 mm on an upper lid, 94 of 4-6 mm on a lower one),
# each a hair ~0.1 mm thick at its root and none at its tip. Drawn thick and three times over, to make the dark line
# FFHQ's photos show along the upper lid (0.07 to 0.11 of the skin's light, men and women, fair or dark), they were
# false lashes on every face, and from 3 m on the eye was a black hole. That line is a shade laid along the lid
# (lid_shade), the lashes hairs over it: some UPPER_LASH_COPIES more of them, a little shorter, leaning their own way.
UPPER_LASH_COPIES = 3
UPPER_LASH_JITTER = 0.0003  # m, at the root
UPPER_LASH_LEAN = 0.10  # share of its length a copy's tip is off the lash it copies
UPPER_LASH_SHORTEST = 0.6
EYEBALL = (0.0335, 1.6346, 0.0474)  # the left one's centre, on the base head (m)
EYEBALL_RADIUS = 0.01265
LID_EDGE = 0.0022  # m: the skin this near to it is the lids' edges
# At the eye's outer corner the model's lashes fan out over each other, all as long: from the front, 4 mm of black wedge
# past the eye, a painted cat's eye on everyone. From LASH_CORNER of the lid outwards they shorten to so much of
# themselves at the corner, and so many of them go: LASH_STYLES' corner.
LASH_CORNER = 0.66
# The styles, in the catalogue's order: bare lashes; and a mascara's, each a little longer (and thicker: the game's
# CharacterMaterials.HAIR_WIDTH_BY_STYLE), nearly as long at the eye's outer corner as before it, gathered by LASH_CLUMP towards
# their tips. lower: how long the lower lid's are, of the model's, and how fine (COLOR.a: human_hair_strands' hairline_width) --
# bare ones are hardly seen on most photos.
LASH_STYLES = [
    dict(id="eyelashes", length=1.0, corner=(0.42, 0.55), clump=0.0, lower=(0.7, 0.4)),
    dict(id="mascara", length=1.12, corner=(0.85, 0.2), clump=0.35, lower=(0.85, 0.42)),
]
LASH_CLUMP = 3
# The strips of shade along a lid (each eye has two), how long one is over the lid, how high half of it is (m) and how
# dark they are together, on the upper lid and on the lower.
LID_SHADES = 12
LID_SHADE_LENGTH = 0.35
LID_SHADE_HALF = (0.0020, 0.0006)
LID_SHADE_DARK = (0.78, 0.12)
# ... and how much of that there is, from the eye's inner corner on: few lashes grow there, and short ones. On FFHQ's bare eyes the
# line's light is 0.19 of the skin's a fifth of the way along the lid and 0.11 at its middle.
LID_SHADE_ALONG = ((0.0, 0.12, 0.25, 0.4), (0.25, 0.35, 0.75, 1.0))
LID_SHADE_AT = (0.0, 0.0, 0.0008)  # where it is from the lashes' roots (m): before the lid's edge
SHADE_WIDEST = 0.010  # m: the half height of a strip of shade is COLOR.a times this (human_hair_strands.gdshader)


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)


def smoothstep(a, b, x):
    t = np.clip((x - a) / (b - a), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


class Head:
    """The body as the groom sees it: the scalp to root strands on, and a surface to keep them out of."""

    def __init__(self, bank):
        self.verts = bank["base"].astype(np.float64)
        zones = [str(z) for z in bank["zone_names"]]
        vptr, iptr = bank["zone_vertex_ptr"], bank["zone_index_ptr"]
        body_vertex = bank["body_vertex"]
        every = bank["body_index"].astype(np.int64).copy()
        for z in range(len(zones)):
            every[iptr[z]:iptr[z + 1]] += vptr[z]
        self.normals = vertex_normals(self.verts, body_vertex[every])
        f = zones.index("Face")
        self.face_render = np.arange(vptr[f], vptr[f + 1])  # render vertices of the face zone
        self.face_compact = body_vertex[self.face_render]
        self.face_uv = bank["body_uv"][self.face_render]
        self.face_tris = bank["body_index"][iptr[f]:iptr[f + 1]].reshape(-1, 3).astype(np.int64)  # zone-local
        self.face_ids = np.unique(self.face_compact)
        self.face_tree = cKDTree(self.verts[self.face_ids])
        top = self.verts[self.face_ids, 1].max()
        self.centre = np.array([0.0, top - SKULL_BELOW_TOP, -SKULL_BEHIND])
        self.head_bone = [str(b) for b in bank["bone_names"]].index("Head")
        # Where hair grows, 0..1 per compact vertex.
        self.scalp = np.zeros(len(self.verts))
        p = self.verts[self.face_ids]
        u = unit(p - self.centre)
        azimuth = np.arctan2(u[:, 0], u[:, 2])  # 0 = the front
        self.scalp[self.face_ids] = np.clip((u[:, 1] - self.hairline(azimuth)) / HAIRLINE_FADE, 0.0, 1.0)
        ear = (np.abs(p[:, 0]) > EAR_BOX[0][0]) & (p[:, 1] > EAR_BOX[1][0]) & (p[:, 1] < EAR_BOX[1][1]) \
            & (p[:, 2] > EAR_BOX[2][0]) & (p[:, 2] < EAR_BOX[2][1])
        self.scalp[self.face_ids[ear]] = 0.0
        # What strands must stay out of: the head and neck, and the shoulders under long hair.
        solid = [self.face_ids]
        for name in ("Torso", "Arms"):
            if name in zones:
                z = zones.index(name)
                ids = np.unique(body_vertex[vptr[z]:vptr[z + 1]])
                solid.append(ids[self.verts[ids, 1] > 1.15])
        self.solid_ids = np.unique(np.concatenate(solid))
        self.solid_tree = cKDTree(self.verts[self.solid_ids])

    @staticmethod
    def hairline(azimuth):
        front = (1.0 + np.cos(azimuth)) / 2.0
        temples = 0.10 * np.exp(-((np.abs(azimuth) - 1.15) / 0.35) ** 2)
        return HAIRLINE_NAPE + (HAIRLINE_FRONT - HAIRLINE_NAPE) * front ** 1.6 + temples

    def surface(self, points):
        """Signed distance to the body (m, > 0 outside), its normal there and the nearest surface point."""
        d, i = self.solid_tree.query(points, k=4)
        w = 1.0 / (d + 1e-4)
        w /= w.sum(1, keepdims=True)
        ids = self.solid_ids[i]
        q = (self.verts[ids] * w[..., None]).sum(1)
        n = unit((self.normals[ids] * w[..., None]).sum(1))
        return ((points - q) * n).sum(1), n, q

    def height(self, points):
        """How high on the skull a point is: 1 at the top, 0 level with its centre."""
        return unit(points - self.centre)[:, 1]

    def flow(self, kind, points, style):
        """The comb: the direction (world, unit) hair is brushed towards at each point."""
        rel = points - self.centre
        if kind == "back":
            f = np.tile(np.array([0.0, -0.25, -1.0]), (len(points), 1))
        elif kind == "tie":
            f = self.centre + np.array(style["tie"]) - points
        elif kind in ("part", "part_centre"):
            part_x = 0.028 if kind == "part" else 0.0
            side = np.where(rel[:, 0] >= part_x, 1.0, -1.0)
            f = np.stack([side * 0.95, np.full(len(points), -0.7), np.full(len(points), -0.2)], 1)
            fringe = style.get("fringe", 0.0)
            if fringe > 0.0:  # the front falls forward over the forehead
                front = smoothstep(0.03, 0.07, rel[:, 2])[:, None] * (np.abs(rel[:, 0]) < 0.06)[:, None]
                f = f * (1.0 - front) + np.array([0.0, -0.8, 0.75]) * front
        else:  # "crown": away from the whorl at the back of the top, with a twist
            crown = self.centre + np.array([0.012, 0.10, -0.055])
            away = unit(points - crown)
            f = away + 0.3 * np.cross(np.array([0.0, 1.0, 0.0]), away)
        return unit(f)

    def roots(self, count, style, rng):
        """Random points of the scalp, denser where the hair is: positions, normals, density, face triangle."""
        tris = self.face_compact[self.face_tris]
        density = self.scalp[tris].mean(1)
        centre_height = self.height(self.verts[tris].mean(1))
        top_only = style.get("top_only", -1.0)
        if top_only > -1.0:
            density = density * smoothstep(top_only - 0.06, top_only + 0.02, centre_height) \
                * (np.abs(self.verts[tris].mean(1)[:, 0]) < 0.034)
        a, b, c = self.verts[tris[:, 0]], self.verts[tris[:, 1]], self.verts[tris[:, 2]]
        weight = np.linalg.norm(np.cross(b - a, c - a), axis=1) * density
        pick = rng.choice(len(tris), size=count, p=weight / weight.sum())
        r1, r2 = np.sqrt(rng.random(count)), rng.random(count)
        bary = np.stack([1.0 - r1, r1 * (1.0 - r2), r1 * r2], 1)
        position = (self.verts[tris[pick]] * bary[..., None]).sum(1)
        normal = unit((self.normals[tris[pick]] * bary[..., None]).sum(1))
        return position, normal, (self.scalp[tris[pick]] * bary).sum(1)


def grow(head, style, rng):
    """Guide strands of a style: (strands, points, 3), each strand's layer 0..1 and its root's density."""
    count = style["cards"]
    root, normal, density = head.roots(count, style, rng)
    height = np.clip(head.height(root), 0.0, 1.0)
    length = (style["side"] + (style["top"] - style["side"]) * smoothstep(0.25, 0.85, height)) * rng.uniform(0.8, 1.1, count)
    rel = root - head.centre
    # Over the forehead hair is worn shorter, or it hangs in the eyes.
    length *= 1.0 + (style.get("front", 1.0) - 1.0) * smoothstep(0.035, 0.07, rel[:, 2]) * (np.abs(rel[:, 0]) < 0.07)
    fringe = style.get("fringe", 0.0)
    if fringe > 0.0:
        front = (rel[:, 2] > 0.045) & (np.abs(rel[:, 0]) < 0.06)
        length[front] = fringe * rng.uniform(0.85, 1.1, front.sum())
    seg = style["seg"]
    step = length / seg
    layer = rng.random(count)
    clear = 0.0015 + style["volume"] * layer
    comb = head.flow(style["flow"], root, style)
    comb -= normal * (comb * normal).sum(1, keepdims=True)  # along the scalp
    direction = unit(normal * style["lift"] + unit(comb) * (1.0 - style["lift"]))
    down = np.array([0.0, -1.0, 0.0])
    point = root.copy()
    points = [point.copy()]
    for k in range(seg):
        t = (k + 1) / seg
        want = direction * style["stiff"] + down * style["gravity"] * (0.4 + 0.6 * t) \
            + head.flow(style["flow"], point, style) * style["comb"] * max(0.0, 1.0 - t / style.get("comb_reach", 2.0)) \
            + rng.normal(size=(count, 3)) * style["frizz"]
        point = point + unit(want) * step[:, None]
        for _pass in range(2):
            distance, out, _q = head.surface(point)
            point = point + out * np.maximum(clear * min(1.0, 0.5 + 0.5 * t * seg) - distance, 0.0)[:, None]
        direction = unit(point - points[-1])
        points.append(point.copy())
    strands = np.stack(points, 1)
    if style.get("curl", 0.0) > 0.0:
        strands = curl(head, strands, style, rng, clear)
    # Hair frames a face, it does not hang across it: what falls in front of it is drawn aside, to the
    # side its root is on. A fringe stops above the eyes.
    top = FACE_TOP_FRINGE if fringe > 0.0 else FACE_TOP
    rel = strands - head.centre
    across = (rel[..., 2] > 0.04) & (strands[..., 1] < top) & (np.abs(rel[..., 0]) < FACE_HALF_WIDTH)
    aside = np.where(root[:, 0] >= 0.0, 1.0, -1.0)[:, None] * FACE_HALF_WIDTH * (1.0 + 0.12 * layer[:, None])
    strands[..., 0] = np.where(across, aside, strands[..., 0])
    return strands, layer, density


def curl(head, strands, style, rng, clear):
    """Wind each strand around its own path: a helix that opens from the root."""
    count, n, _ = strands.shape
    tangent = unit(np.gradient(strands, axis=1))
    e1 = unit(np.cross(tangent, np.array([0.0, 1.0, 0.0]) + 1e-3))
    e2 = np.cross(tangent, e1)
    arc = np.concatenate([np.zeros((count, 1)), np.cumsum(np.linalg.norm(np.diff(strands, axis=1), axis=2), 1)], 1)
    phase = rng.uniform(0.0, 2.0 * np.pi, (count, 1))
    angle = arc * (2.0 * np.pi / style["pitch"]) * rng.uniform(0.8, 1.25, (count, 1)) + phase
    radius = style["curl"] * smoothstep(0.0, 0.03, arc) * rng.uniform(0.6, 1.3, (count, 1))
    out = strands + (np.cos(angle) * radius)[..., None] * e1 + (np.sin(angle) * radius)[..., None] * e2
    flat = out.reshape(-1, 3)
    distance, normal, _q = head.surface(flat)
    flat += normal * np.maximum(np.repeat(clear, n) * 0.5 - distance, 0.0)[:, None]
    out = flat.reshape(count, n, 3)
    out[:, 0] = strands[:, 0]
    return out


def gathered(head, style, rng):
    """The hair past its tie: a tail hanging from it, or a bun wound around it. Strands, layers."""
    tie = head.centre + np.array(style["tie"])
    outward = unit(tie - head.centre)
    if "tail" in style:
        count, seg = 420, 9
        spread = rng.normal(size=(count, 3)) * 0.008
        point = tie + spread
        direction = unit(outward * 0.9 + np.array([0.0, 0.25, 0.0]) + rng.normal(size=(count, 3)) * 0.12)
        length = style["tail"] * rng.uniform(0.75, 1.05, count)
        points = [point.copy()]
        for k in range(seg):
            t = (k + 1) / seg
            want = direction * 0.55 + np.array([0.0, -1.0, 0.0]) * (0.35 + 0.9 * t) + rng.normal(size=(count, 3)) * 0.05
            point = point + unit(want) * (length / seg)[:, None]
            distance, out, _q = head.surface(point)
            point = point + out * np.maximum(0.012 - distance, 0.0)[:, None]
            direction = unit(point - points[-1])
            points.append(point.copy())
        return np.stack(points, 1), rng.random(count)
    radius = style["bun"]
    count, seg = 400, 10
    centre = tie + outward * radius * 0.6
    axis = unit(outward + rng.normal(size=(count, 3)) * 0.35)
    e1 = unit(np.cross(axis, rng.normal(size=(count, 3))))
    e2 = np.cross(axis, e1)
    shift = rng.uniform(-0.75, 0.75, (count, 1)) * radius  # each loop a parallel of the ball
    ring = np.sqrt(np.maximum(radius ** 2 - shift ** 2, 1e-8)) * rng.uniform(0.95, 1.08, (count, 1))
    start = rng.uniform(0.0, 2.0 * np.pi, (count, 1))
    angle = start + np.linspace(0.0, 1.0, seg + 1)[None, :] * rng.uniform(1.6, 3.2, (count, 1))
    points = centre + axis[:, None, :] * shift[:, None, :] + (np.cos(angle) * ring)[..., None] * e1[:, None, :] \
        + (np.sin(angle) * ring)[..., None] * e2[:, None, :]
    return points, rng.random(count)


def shuffled(index, block, rng):
    """A triangle list with its blocks of `block` triangles (one strand each) in random order."""
    blocks = index.reshape(-1, block * 3)
    return blocks[rng.permutation(len(blocks))].reshape(-1)


def bound(head, verts, uv, colour, index, lods=(), normal=None, refs=None):
    """The arrays of a worn asset whose every vertex rides the 3 head vertices nearest to it, unless told which (refs)."""
    if refs is None:
        _d, three = head.face_tree.query(verts, k=3)
        refs = head.face_ids[three]
    offsets = verts - head.verts[refs].mean(1)
    return finish(head, refs, np.full((len(verts), 3), 1.0 / 3.0), offsets, verts, uv, colour, index, lods, normal)


def finish(head, refs, weights, offsets, verts, uv, colour, index, lods=(), normal=None):
    """The arrays of a worn asset. normal: the normals it is lit with, kept as given (ribbons of hair are lit
    as the volume they make, not each as the flat strip it is); None = the mesh's own, made at bake time."""
    n = len(verts)
    lit = vertex_normals(verts, index) if normal is None else unit(normal)
    bones = np.zeros((n, 4), dtype=np.uint8)
    bones[:, 0] = head.head_bone
    bone_weights = np.zeros((n, 4), dtype=np.float32)
    bone_weights[:, 0] = 1.0
    return {
        "refs": refs.astype(np.int32), "weights": weights.astype(np.float32), "offsets": offsets.astype(np.float32),
        "scale_pairs": np.full((3, 2), -1, dtype=np.int32), "scale_ref": np.ones(3, dtype=np.float32),
        "vertex": np.arange(n, dtype=np.int32), "uv": uv.astype(np.float32), "index": index.astype(np.int32),
        "tangent": tangents(verts, lit, uv, index),
        "normal": (np.zeros((0, 3)) if normal is None else lit).astype(np.float32),
        "bones": bones, "bone_weights": bone_weights, "delete": np.zeros(0, dtype=np.int32),
        "color": np.clip(np.round(colour * 255.0), 0, 255).astype(np.uint8),
        "lods": np.array(lods, dtype=np.float32).reshape(-1),
    }


def shell(head, density, layers, height, rng, first=0.0005):
    """The skin's own triangles where `density` (per compact vertex) is not zero, lifted in layers."""
    tris = head.face_tris[(density[head.face_compact[head.face_tris]] > 0.004).any(1)]
    used = np.unique(tris)
    local = np.full(len(head.face_render), -1, dtype=np.int64)
    local[used] = np.arange(len(used))
    compact = head.face_compact[used]
    n = len(used)
    grain = rng.random(n)
    refs, offsets, verts, uvs, colours, index = [], [], [], [], [], []
    for layer in range(layers):
        t = layer / max(layers - 1, 1)  # 0 = the cap against the skin, 1 = the hairs' tips
        lift = first + (height - first) * (layer / max(layers - 1, 1)) if layers > 1 else first
        refs.append(np.repeat(compact[:, None], 3, 1))
        offsets.append(head.normals[compact] * lift)
        verts.append(head.verts[compact] + head.normals[compact] * lift)
        uvs.append(head.face_uv[used])
        colours.append(np.stack([np.zeros(n), grain, np.full(n, t), density[compact]], 1))
        index.append(local[tris].reshape(-1) + layer * n)
    weights = np.tile(np.array([1.0, 0.0, 0.0]), (n * layers, 1))
    # The cap first, then the tips, then the layers between: from afar the first ones are enough.
    order = [0] + ([layers - 1] if layers > 1 else []) + ([layers // 2] if layers > 2 else [])
    order += [k for k in range(layers) if k not in order]
    lods = []
    if layers > 3:
        lods.append((0.003, 3.0 / layers))
    if layers > 1:
        lods.append((0.008, 1.0 / layers))
    return finish(head, np.concatenate(refs), weights, np.concatenate(offsets), np.concatenate(verts),
                  np.concatenate(uvs), np.concatenate(colours), np.concatenate([index[k] for k in order]), lods)


def hair_style(head, style, rng):
    """The parts of a hair style: [(arrays, style name, texture base name)]."""
    density = head.scalp.copy()
    top_only = style.get("top_only", -1.0)
    parts = []
    if top_only > -1.0:  # a crest: the sides keep a shadow of stubble
        parts.append((shell(head, head.scalp * 0.9, 3, 0.0015, rng), "shell", "hair_shell"))
        ids = head.face_ids
        strip = smoothstep(top_only - 0.06, top_only + 0.02, head.height(head.verts[ids])) * (np.abs(head.verts[ids, 0]) < 0.036)
        density = np.zeros_like(head.scalp)
        density[ids] = head.scalp[ids] * strip
    parts.append((shell(head, density, style["shells"], style["shell_h"], rng), "shell", "hair_shell"))
    if style["cards"] == 0:
        return parts
    parts.append((strand_asset(head, style, rng), "strands", None))
    return parts


def strand_asset(head, style, rng):
    """The hair itself: guide strands grown on the scalp. The game makes the hairs from them (HairStrands:
    a few thin strands around each guide, as one mesh shared by everyone who wears the style) and fits the
    whole to a head by where the guides' roots land on it -- so only the roots are bound to the head."""
    grown = dict(style, cards=GUIDES, seg=style.get("strand_seg", max(style["seg"] + 2, 4)))
    strands, layer, root_density = grow(head, grown, rng)
    size = strands.shape[1]
    cut = np.full(len(strands), 0.0 if style.get("fixed", False) else 1.0)  # tied hair is not cut shorter
    longest = max(style["top"], style["side"]) * 1.1
    if "tie" in style:
        extra, extra_layer = gathered(head, style, rng)
        extra = np.stack([resample(strand, size) for strand in extra])
        strands = np.concatenate([strands, extra])
        layer = np.concatenate([layer, extra_layer])
        root_density = np.concatenate([root_density, np.ones(len(extra))])
        cut = np.concatenate([cut, np.full(len(extra), 1.0 if "tail" in style else 0.0)])
        longest = max(longest, style.get("tail", 0.0) * 1.05)
    order = rng.permutation(len(strands))  # any first share of the guides is a fair sample
    strands, layer, root_density, cut = strands[order], layer[order], root_density[order], cut[order]
    roots = strands[:, 0]
    _d, three = head.face_tree.query(roots, k=3)
    refs = head.face_ids[three]
    kind = STRAND_KINDS["afro" if style["id"] == "afro" else style["atlas"]]
    colour = np.stack([cut, rng.random(len(strands)), layer, root_density], 1)
    empty = np.zeros(0, dtype=np.int32)
    return {
        "refs": refs.astype(np.int32), "weights": np.full((len(roots), 3), 1.0 / 3.0, dtype=np.float32),
        "offsets": (roots - head.verts[refs].mean(1)).astype(np.float32),
        "scale_pairs": np.full((3, 2), -1, dtype=np.int32), "scale_ref": np.ones(3, dtype=np.float32),
        "vertex": empty, "uv": np.zeros((0, 2), dtype=np.float32), "index": empty,
        "tangent": np.zeros((0, 4), dtype=np.float32), "bones": np.zeros((0, 4), dtype=np.uint8),
        "bone_weights": np.zeros((0, 4), dtype=np.float32), "delete": empty,
        "color": np.clip(np.round(colour * 255.0), 0, 255).astype(np.uint8),
        "lods": np.zeros(0, dtype=np.float32), "normal": np.zeros((0, 3), dtype=np.float32),
        "strand_points": strands.reshape(-1, 3).astype(np.float32),
        "_meta": {"strand_size": int(size), "strand_params": {
            "children": style.get("children", STRAND_CHILDREN), "clump": kind[0], "clump_tip": kind[1], "frizz": kind[2], "longest": float(longest),
            "centre": [float(c) for c in head.centre]}},
    }


def beard_hairs(head, zones, beard, rng):
    """The hairs of a beard: short strands rooted where it grows, combed down the cheeks and the chin and
    sideways under the nose."""
    density = np.max([zones[name] for name in beard["zones"]], axis=0) * beard["density"]
    tris = head.face_compact[head.face_tris]
    a, b, c = head.verts[tris[:, 0]], head.verts[tris[:, 1]], head.verts[tris[:, 2]]
    weight = np.linalg.norm(np.cross(b - a, c - a), axis=1) * density[tris].mean(1)
    count, seg = beard["cards"], 3
    pick = rng.choice(len(tris), size=count, p=weight / weight.sum())
    r1, r2 = np.sqrt(rng.random(count)), rng.random(count)
    bary = np.stack([1.0 - r1, r1 * (1.0 - r2), r1 * r2], 1)
    root = (head.verts[tris[pick]] * bary[..., None]).sum(1)
    normal = unit((head.normals[tris[pick]] * bary[..., None]).sum(1))
    root_density = (density[tris[pick]] * bary).sum(1)
    under_nose = ((zones["moustache"][tris[pick]] * bary).sum(1) > 0.5)[:, None]
    side = np.where(root[:, 0] >= 0.0, 1.0, -1.0)
    down = np.stack([side * 0.25, np.full(count, -1.0), np.full(count, 0.1)], 1)
    sideways = np.stack([side * 1.3, np.full(count, -0.55), np.full(count, 0.05)], 1)
    comb = unit(np.where(under_nose, sideways, down))
    length = beard["hair"] * np.where(under_nose[:, 0], 0.75, 1.0) * rng.uniform(0.65, 1.1, count)
    layer = rng.random(count)
    clear = 0.0008 + 0.0035 * layer
    direction = unit(normal * 0.4 + comb * 0.6)
    point = root.copy()
    points = [point.copy()]
    for k in range(seg):
        want = direction * 0.6 + comb * 0.45 + rng.normal(size=(count, 3)) * 0.14
        point = point + unit(want) * (length / seg)[:, None]
        distance, out, _q = head.surface(point)
        point = point + out * np.maximum(clear - distance, 0.0)[:, None]
        direction = unit(point - points[-1])
        points.append(point.copy())
    strands = np.stack(points, 1)
    # A few hairs around each: a beard is dense.
    spread = [strands] + [strands + rng.normal(0.0, 0.0012, (count, 1, 3)) + rng.normal(0.0, 0.0005, (count, seg + 1, 3))
                          for _child in range(BEARD_CHILDREN - 1)]
    strands = np.concatenate(spread)
    total, n = len(strands), seg + 1
    skin = np.repeat(np.tile(normal, (BEARD_CHILDREN, 1))[:, None], n, 1)
    layer, root_density = np.tile(layer, BEARD_CHILDREN), np.tile(root_density, BEARD_CHILDREN)
    arc = np.concatenate([np.zeros((total, 1)), np.cumsum(np.linalg.norm(np.diff(strands, axis=1), axis=2), 1)], 1)
    colour = np.stack([np.clip(arc / (beard["hair"] * 1.15), 0.0, 1.0), np.broadcast_to(rng.random((total, 1)), (total, n)),
                       np.broadcast_to(layer[:, None], (total, n)), np.broadcast_to(root_density[:, None], (total, n))], 2)
    return skinned_strands(head, strands, colour, skin, CARD_LODS, rng)


def skinned_strands(head, strands, colour, normal, lods, rng=None, refs=None):
    """Hairs that ride the skin -- a beard, eyebrows, eyelashes -- for human_hair_strands.gdshader: each a
    strip of two vertices per point, both at the point (the shader gives the strip its width, across the
    line of sight). UV.x = the side, UV.y = along the hair; the tangent is the hair's direction; `normal`
    what it is lit with. Every vertex rides the 3 skin vertices nearest to it, or those told for its point (refs). The
    hairs are drawn in a random order (rng), or as they come (None: already in one)."""
    count, n, _ = strands.shape
    verts = np.repeat(strands[:, :, None, :], 2, 2).reshape(-1, 3)
    along = np.broadcast_to(np.linspace(0.0, 1.0, n)[None, :, None], (count, n, 2))
    side = np.broadcast_to(np.array([0.0, 1.0])[None, None, :], (count, n, 2))
    uv = np.stack([side, along], 3).reshape(-1, 2)
    colours = np.repeat(colour[:, :, None, :], 2, 2).reshape(-1, 4)
    normals = np.repeat(normal[:, :, None, :], 2, 2).reshape(-1, 3)
    direction = np.repeat(unit(np.gradient(strands, axis=1))[:, :, None, :], 2, 2).reshape(-1, 3)
    base = (np.arange(count)[:, None] * n + np.arange(n - 1)[None, :]) * 2
    quad = np.stack([base, base + 2, base + 1, base + 1, base + 2, base + 3], 2).reshape(-1).astype(np.int32)
    index = quad if rng is None else shuffled(quad, (n - 1) * 2, rng)
    ridden = None if refs is None else np.repeat(refs[:, :, None, :], 2, 2).reshape(-1, 3)
    arrays = bound(head, verts, uv, colours, index, lods, normals, ridden)
    arrays["tangent"] = np.concatenate([direction, np.ones((len(direction), 1))], 1).astype(np.float32)
    return arrays


def beard_zones(head):
    """Per compact vertex, how much each zone of a beard grows there, 0..1: jaw (cheeks, jaw line and under
    it), moustache, chin (beard_zones.py)."""
    moustache, chin, cheeks, neck = zones_of(head).T
    return {"jaw": np.maximum(cheeks, neck), "moustache": moustache, "chin": chin}


def zones_of(head):
    """Per compact vertex, how much of each of BeardCut.ZONES (moustache, chin, cheeks, neck) grows there: (n, 4)."""
    zones = np.zeros((len(head.verts), 4))
    zones[head.face_ids] = zones_at(head.verts[head.face_ids], head.normals[head.face_ids])
    return zones


def resample(points, n, upto=1.0):
    """A polyline at n points evenly spaced along it -- along its first `upto` share only, if under 1."""
    arc = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))])
    at = np.linspace(0.0, arc[-1] * upto, n)
    return np.stack([np.interp(at, arc, points[:, c]) for c in range(3)], 1)


def strand_set(points, ptr, a, b):
    return np.stack([resample(points[ptr[i]:ptr[i + 1]].astype(np.float64), RIBBON_SEGMENTS + 1) for i in range(a, b)])


def stretched_brow(head, model):
    """The model's brow strands, a brow shorter than BROW_MIN_LENGTH stretched to BROW_SPAN and laid back on
    the skin; a brow long enough comes back untouched."""
    model = model.copy()
    for side in (-1.0, 1.0):
        on = np.sign(model[:, 0, 0]) == side
        if not on.any():
            continue
        ax = np.abs(model[on, 0, 0])
        lo, hi = np.percentile(ax, [2, 98])
        if hi - lo >= BROW_MIN_LENGTH or hi - lo < 1e-6:
            continue
        roots = model[on, 0].copy()
        roots[:, 0] = side * (BROW_SPAN[0] + (ax - lo) * (BROW_SPAN[1] - BROW_SPAN[0]) / (hi - lo))
        for _pass in range(3):  # the forehead curves: back at the height off the skin the model had
            distance, normal, _q = head.surface(roots)
            roots -= normal * distance[:, None]
        distance, normal, _q = head.surface(model[on, 0])
        roots += head.surface(roots)[1] * distance[:, None]
        model[on] += (roots - model[on, 0])[:, None]
    return model


def brow_line(head, roots):
    """The line one brow's dashes draw, from its head to its tail: points on the skin, evenly along it, with how far
    along each is (m), and how full the model has it there over its mean."""
    ax = np.abs(roots[:, 0])
    side = np.sign(np.median(roots[:, 0]))
    lo, hi = np.percentile(ax, [1, 99])
    at = np.linspace(lo, hi, 41)
    # The middle height of the dashes near each point: a curve fitted through them, the nearest counting most (a mean
    # alone flattens the ends, where a brow's tail goes down).
    line = np.zeros((len(at), 3))
    for k, x in enumerate(at):
        w = np.exp(-0.5 * ((ax - x) / (0.14 * (hi - lo))) ** 2)
        for axis in (1, 2):
            line[k, axis] = np.polyval(np.polyfit(ax - x, roots[:, axis], 2, w=np.sqrt(w)), 0.0)
    line[:, 0] = side * at
    line[:, 1] += 0.001 * np.interp(at * 1000.0 - BROW_PUPIL, BROW_RAISE_AT, BROW_RAISE)
    slope = np.gradient(line[:, 1], at)
    fall = np.where(at * 1000.0 > BROW_PUPIL, np.maximum(slope, BROW_STEEPEST * np.tanh(slope / BROW_STEEPEST)), slope)
    line[1:, 1] = line[0, 1] + np.cumsum(0.5 * (fall[1:] + fall[:-1]) * np.diff(at))
    # ... and on past its ends, the way it goes there.
    before = line[0] - (line[4] - line[0]) / 4.0 * np.linspace(40.0 * BROW_PAST[0], 0.0, 4)[:-1, None]
    after = line[-1] + (line[-1] - line[-5]) / 4.0 * np.linspace(0.0, 40.0 * BROW_PAST[1], 6)[1:, None]
    line = np.concatenate([before, line, after])
    for _pass in range(3):
        distance, normal, _q = head.surface(line)
        line -= normal * distance[:, None]
    line = resample(line, len(at))
    arc = np.linspace(0.0, np.linalg.norm(np.diff(line, axis=0), axis=1).sum(), len(at))
    nearest = arc[np.argmin(np.abs(ax[:, None] - np.abs(line[None, :, 0])), axis=1)] / arc[-1]
    full = np.exp(-0.5 * ((np.linspace(0.0, 1.0, len(at))[:, None] - nearest[None]) / 0.08) ** 2)
    # (A dash near an end has half its share past it.)
    full = full.sum(1) / np.exp(-0.5 * ((np.linspace(0.0, 1.0, 41)[:, None] - np.linspace(0.0, 1.0, 201)[None]) / 0.08) ** 2).sum(1)
    return line, arc, full / full.mean()


def brow_hairs(head, roots, count, down, rng):
    """count hairs of the brow whose dashes start at `roots`, or of the down about it: (hairs, points, 3), the skin's
    normals under them, how near the brow's edge each is, 0..1, and how far along it, 0 (its head) .. 1."""
    line, arc, uneven = brow_line(head, roots)
    share = arc / arc[-1]
    full = np.interp(share, BROW_AT, BROW_FULL) * uneven ** BROW_UNEVEN
    upto = np.concatenate([[0.0], np.cumsum(0.5 * (full[1:] + full[:-1]))])
    # (Dealt out evenly, not at random, which leaves bare holes between the hairs: Roberts' two-dimensional sequence.)
    even = (rng.random(2) + np.arange(1, count + 1)[:, None] * (0.7548776662466927, 0.5698402909980532)) % 1.0
    s = np.interp(even[:, 0] * upto[-1], upto, share)
    if down:  # past both ends too
        s = s + rng.normal(0.0, 0.04, count)
    # -1 the lower edge .. 1 the upper: a dome (as many as a beta law of 2 and 2 has: what is under v is v^2 (3 - 2 v)).
    u = 2.0 * (0.5 - np.sin(np.arcsin(1.0 - 2.0 * even[:, 1]) / 3.0)) - 1.0
    at = np.clip(s, 0.0, 1.0)
    half = np.interp(at, BROW_AT, BROW_HALF) * 0.001 * (BROW_DOWN_REACH if down else 1.0)
    length = np.interp(at, BROW_AT, BROW_LENGTH) * 0.001 * rng.uniform(*BROW_LENGTH_SPREAD, count) * (BROW_DOWN_LENGTH if down else 1.0)
    way = np.interp(at, BROW_AT, BROW_WAY_LOW) * (0.5 - 0.5 * u) + np.interp(at, BROW_AT, BROW_WAY_HIGH) * (0.5 + 0.5 * u)
    way = np.radians(way + rng.normal(0.0, BROW_WAY_SPREAD * (1.6 if down else 1.0), count))
    middle = np.stack([np.interp(at, share, line[:, axis]) for axis in range(3)], 1)
    # (At its head a line may climb: the hairs there stand up from the way the brow goes on.)
    tangent = np.gradient(line, axis=0)
    tangent = unit(np.stack([np.interp(np.maximum(at, BROW_HEAD), share, tangent[:, axis]) for axis in range(3)], 1))
    _d, normal, _q = head.surface(middle)
    up = unit(np.cross(normal, tangent))
    up *= np.sign(up[:, 1:2] + 1e-9)
    along = unit(tangent - normal * (tangent * normal).sum(1, keepdims=True))
    middle = middle + up * (u * half)[:, None] + along * ((s - at) * arc[-1])[:, None]
    # From the hair's middle back to its root, then on to its tip, turning down as it goes.
    bend = np.radians(BROW_BEND) * rng.uniform(0.5, 1.5, count)
    steps = np.stack([np.cos(way[:, None] + bend[:, None] * (0.5 - (np.arange(BROW_SEGMENTS) + 0.5) / BROW_SEGMENTS)),
                      np.sin(way[:, None] + bend[:, None] * (0.5 - (np.arange(BROW_SEGMENTS) + 0.5) / BROW_SEGMENTS))], 2)
    plane = np.concatenate([np.zeros((count, 1, 2)), np.cumsum(steps, axis=1)], 1) * (length / BROW_SEGMENTS)[:, None, None]
    plane -= plane.mean(1, keepdims=True)
    strands = middle[:, None] + along[:, None] * plane[..., :1] + up[:, None] * plane[..., 1:]
    leaders = rng.permutation(count)[:max(count // BROW_TUFT, 1)]
    leader = leaders[np.argmin(np.linalg.norm(middle[:, None] - middle[leaders][None], axis=2), axis=1)]
    pull = BROW_TUFT_PULL * rng.random((count, 1)) * np.linspace(0.0, 1.0, BROW_SEGMENTS + 1)[None, :]
    strands += (strands[leader] - strands) * pull[..., None]
    flat = strands.reshape(-1, 3)
    lift = np.tile(BROW_LIFT[0] + (BROW_LIFT[1] - BROW_LIFT[0]) * np.linspace(0.0, 1.0, BROW_SEGMENTS + 1), count)
    for _pass in range(2):
        distance, normal, _q = head.surface(flat)
        flat = flat + normal * (lift - distance)[:, None]  # lying on the skin, never under it
    edge = np.abs(u) * np.interp(at, (0.0, 1.0), BROW_EDGE) * (BROW_DOWN_REACH if down else 1.0)
    return flat.reshape(strands.shape), normal.reshape(strands.shape), np.clip(edge, 0.0, 1.0), at


def shade_strips(head, line, half, dark, count, length, points, on_skin=True):
    """`count` strips of shade along a line on the skin (human_hair_strands.gdshader shade_strips): (count, points, 3), the
    skin's normals there, and their vertex colours (B = the root of how opaque, A = the half height over SHADE_WIDEST). half (m) and
    dark (0..1, all the strips together) at a share of the line; length: a strip's, over the line's. on_skin: laid down
    on the skin, else left where the line is (a lid's edge: the skin nearest to it may be the lid's inside)."""
    arc = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(line, axis=0), axis=1))])
    middle = (np.arange(count) + 0.5) / count
    at = np.clip(middle[:, None] + np.linspace(-0.5, 0.5, points)[None] * length, 0.0, 1.0)
    strips = np.stack([np.interp(at, arc / arc[-1], line[:, axis]) for axis in range(3)], 2)
    flat = strips.reshape(-1, 3)
    distance, normal, _q = head.surface(flat)
    if on_skin:
        flat = flat + normal * (0.5 * BROW_LIFT[0] - distance)[:, None]
    # (Each point of the line lies under count * length strips, at half their strength on the average.)
    opaque = 1.0 - (1.0 - np.clip(dark(middle), 0.0, 0.95)) ** (1.0 / max(0.5 * count * length, 1.0))
    colour = np.zeros((count, points, 4))
    colour[..., 1] = 0.3
    colour[..., 2] = np.sqrt(opaque)[:, None]
    colour[..., 3] = np.clip(half(at) / SHADE_WIDEST, 0.0, 1.0)
    return flat.reshape(strips.shape), normal.reshape(strips.shape), colour


def brow_shade(head, roots):
    """The strips of shade under the brow whose dashes start at `roots`."""
    line, _arc, _uneven = brow_line(head, roots)
    fullest = BROW_SHADE_DARK * (len(roots) / 100.0) ** (0.5 * BROW_HAIRS_POWER)
    return shade_strips(head, line, lambda t: np.interp(t, BROW_AT, BROW_HALF) * 0.001 * BROW_SHADE_HALF,
                        lambda t: fullest * np.interp(t, BROW_AT, BROW_FULL), BROW_SHADES, BROW_SHADE_LENGTH, BROW_SEGMENTS + 1)


def eyebrows(head, raw, style, rng):
    a, b = raw["brow_style_ptr"][style], raw["brow_style_ptr"][style + 1]
    model = stretched_brow(head, strand_set(raw["brow_points"], raw["brow_strand_ptr"], a, b))
    parts, normals, colours, shades = [], [], [], []
    for side in (-1.0, 1.0):
        roots = model[np.sign(model[:, 0, 0]) == side, 0]
        shades.append(brow_shade(head, roots))
        for down in (False, True):
            count = int(round(BROW_HAIRS * (len(roots) / 100.0) ** BROW_HAIRS_POWER * (BROW_DOWN if down else 1.0)))
            strands, normal, edge, along = brow_hairs(head, roots, count, down, rng)
            fine = np.full(count, BROW_DOWN_FINE) if down else rng.uniform(*BROW_FINE, count)
            # (A finer hair is kept by the shader where its random value is under 1.4 times that density, and 0.1.)
            ident = rng.random(count) * np.minimum(fine * 1.4 + 0.1, 1.0)
            colour = np.stack([edge, ident, along, fine], 1)[:, None].repeat(BROW_SEGMENTS + 1, 1)
            parts.append(strands)
            normals.append(normal)
            colours.append(colour)
    strands, normal, colour = np.concatenate(parts), np.concatenate(normals), np.concatenate(colours)
    order = rng.permutation(len(strands))  # any first share of the hairs is a fair sample (BROW_LODS, the shader's lod_share)
    strands, normal, colour = (np.concatenate([part[k] for part in shades] + [own[order]])
                               for k, own in enumerate((strands, normal, colour)))
    return [(skinned_strands(head, strands, colour, normal, BROW_LODS), "hairs", None)]


def clumped(strands, share):
    """`strands`, one beside the other along a lid, with their tips drawn together by LASH_CLUMP: `share` of the way at the tip."""
    order = np.argsort([abs(strand[0, 0]) for strand in strands])
    out = np.stack(strands)
    along = np.linspace(0.0, 1.0, out.shape[1])[None, :, None] ** 2
    for k in range(0, len(order), LASH_CLUMP):
        own = order[k:k + LASH_CLUMP]
        out[own] += (out[own].mean(0, keepdims=True) - out[own]) * along * share
    return list(out)


def eyelashes(head, raw, style, rng):
    ptr, points = raw["lash_ptr"], raw["lash_points"]
    lashes = [points[ptr[i]:ptr[i + 1]].astype(np.float64) for i in range(len(ptr) - 1)]
    # The two lids' roots lie at two heights: split at the widest gap between them.
    heights = np.sort([lash[0, 1] for lash in lashes])
    gap = int(np.argmax(np.diff(heights)))
    split = 0.5 * (heights[gap] + heights[gap + 1])
    shades, strands, fine = [], [], []
    (corner_length, corner_gone), (lower_length, lower_fine) = style["corner"], style["lower"]
    t = np.linspace(0.0, 1.0, RIBBON_SEGMENTS + 1)[:, None]
    for side in (-1.0, 1.0):
        for lid, half, dark in zip((1.0, -1.0), LID_SHADE_HALF, LID_SHADE_DARK):
            own = [lash for lash in lashes if np.sign(lash[0, 0]) == side and np.sign(lash[0, 1] - split) == lid]
            roots = np.array(sorted((lash[0] for lash in own), key=lambda root: abs(root[0])))
            smooth = np.stack([np.convolve(np.pad(roots[:, axis], 4, mode="edge"), np.ones(9) / 9.0, mode="valid") for axis in range(3)], 1)
            shades.append(shade_strips(head, smooth + np.array(LID_SHADE_AT), lambda at, h=half: h * smoothstep(-0.05, 0.12, at) * smoothstep(1.08, 0.75, at),
                                       lambda at, d=dark: d * np.interp(at, *LID_SHADE_ALONG), LID_SHADES, LID_SHADE_LENGTH,
                                       RIBBON_SEGMENTS + 1, on_skin=False))
            inner, outer = np.abs(roots[:, 0]).min(), np.abs(roots[:, 0]).max()
            first = len(strands)
            for lash in own:
                lash = lash[0] + (lash - lash[0]) * style["length"]
                corner = float(smoothstep(LASH_CORNER, 1.0, (abs(lash[0, 0]) - inner) / (outer - inner)))
                short = 1.0 - (1.0 - corner_length) * corner
                if rng.random() >= corner_gone * corner:
                    strands.append(resample(lash, RIBBON_SEGMENTS + 1, short * (1.0 if lid > 0.0 else lower_length)))
                for _copy in range(UPPER_LASH_COPIES if lid > 0.0 and rng.random() >= corner_gone * corner else 0):
                    copy = resample(lash, RIBBON_SEGMENTS + 1, short * rng.uniform(UPPER_LASH_SHORTEST, 1.0))
                    length = np.linalg.norm(np.diff(copy, axis=0), axis=1).sum()
                    strands.append(copy + rng.normal(0.0, UPPER_LASH_JITTER, (1, 3)) + t * rng.normal(0.0, UPPER_LASH_LEAN * length, (1, 3)))
            if style["clump"] > 0.0:
                strands[first:] = clumped(strands[first:], style["clump"])
            fine += [1.0 if lid > 0.0 else lower_fine] * (len(strands) - len(fine))
    order = rng.permutation(len(strands))  # any first share of them is a fair sample
    strands, fine = np.stack(strands)[order], np.array(fine)[order]
    print(f"{style['id']}: {len(strands)} from {len(lashes)}, lids split {(heights[gap + 1] - heights[gap]) * 1000:.1f} mm apart")
    count, n, _ = strands.shape
    _d, normal, _q = head.surface(strands[:, 0])
    # (A finer hair is kept by the shader where its random value is under 1.4 times that density, and 0.1.)
    colour = np.stack([np.zeros(count), rng.random(count) * np.minimum(fine * 1.4 + 0.1, 1.0), np.ones(count), fine], 1)[:, None].repeat(n, 1)
    normal = np.repeat(normal[:, None], n, 1)
    strands, normal, colour = (np.concatenate([part[k] for part in shades] + [own]) for k, own in enumerate((strands, normal, colour)))
    # Each lash rides, whole, the edge of the lid it grows from: its tip, bound to the skin beside it, stayed up on the
    # socket as the lid came down. (A shade follows the lid's line point by point.)
    _d, three = head.face_tree.query(strands.reshape(-1, 3), k=3)
    refs = head.face_ids[three].reshape(len(strands), n, 3)
    refs[-count:] = lid_edge(head, strands[-count:, 0])[:, None]
    return [(skinned_strands(head, strands, colour, normal, LASH_LODS, refs=refs), "hairs", None)]


def lid_edge(head, points):
    """The 3 skin vertices nearest to each point, of those that lie on an eyeball (LID_EDGE): the edges of the lids."""
    skin = head.verts[head.face_ids]
    gap = np.min([np.linalg.norm(skin - np.array(EYEBALL) * [side, 1.0, 1.0], axis=1) for side in (-1.0, 1.0)], 0) - EYEBALL_RADIUS
    edge = head.face_ids[(gap > 0.0) & (gap < LID_EDGE)]
    return edge[cKDTree(head.verts[edge]).query(points, k=3)[1]]


def brow_style(head, raw, slot):
    if raw["brow_style_ptr"][slot + 1] == raw["brow_style_ptr"][slot]:
        sys.exit(f"eyebrow style {raw['brow_styles'][slot]} has no strand: run export_vitruvian.py again")
    parts = eyebrows(head, raw, slot, np.random.default_rng(SEED + 100 + slot))
    print(f"eyebrows {slot:2d}: {len(parts[0][0]['uv']) // (2 * (BROW_SEGMENTS + 1)) - 2 * BROW_SHADES} hairs, {len(parts[0][0]['uv'])} vertices")
    return parts


def lashes(head, raw, slot):
    return eyelashes(head, raw, LASH_STYLES[slot], np.random.default_rng(SEED + 200))


def lash_entries():
    """The catalogue's eyelashes."""
    return [{"id": style["id"], "gender": "any"} for style in LASH_STYLES]


def again(kinds, bank, raw, head, root):
    """The bank's eyebrows or eyelashes (`kinds`) made again where they are, a style of lashes it has not yet after its last
    asset, its other assets untouched."""
    make = {"eyebrows": lambda slot: brow_style(head, raw, slot), "eyelashes": lambda slot: lashes(head, raw, slot)}
    if not set(kinds) <= set(make):
        sys.exit(f"--only={','.join(kinds)}: only {' and '.join(make)} can be made again by themselves")
    meta = json.loads(str(bank["asset_meta_json"]))
    if "eyelashes" in kinds:
        guard(os.path.join(root, CATALOGUE_REL), {"assets": {"eyelashes": lash_entries()}}, ["assets/eyelashes"])
        there = {m["slot"] for m in meta if m["kind"] == "eyelashes"}
        meta += [{"kind": "eyelashes", "slot": slot, "part": 0, "id": style["id"], "gender": "any", "style": "hairs"}
                 for slot, style in enumerate(LASH_STYLES) if slot not in there]
        bank["asset_meta_json"] = np.array(json.dumps(meta))
        listed = json.loads(str(bank["assets_json"]))
        listed["eyelashes"] = lash_entries()
        bank["assets_json"] = np.array(json.dumps(listed))
        cat_path = os.path.join(root, CATALOGUE_REL)
        runtime = json.load(open(cat_path))
        runtime["assets"]["eyelashes"] = lash_entries()
        json.dump(runtime, open(cat_path, "w"), indent=1)
    for i, m in enumerate(meta):
        if m["kind"] not in kinds:
            continue
        for key in [k for k in bank if k.startswith(f"asset{i}_")]:
            del bank[key]
        for k, v in make[m["kind"]](m["slot"])[0][0].items():
            bank[f"asset{i}_{k}"] = v


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    bank_path, raw_path, root = sys.argv[1], sys.argv[2], sys.argv[3]
    bank = dict(np.load(bank_path, allow_pickle=True))
    raw = np.load(raw_path, allow_pickle=True)
    head = Head(bank)
    only = [a.split("=", 1)[1] for a in sys.argv[4:] if a.startswith("--only=")]
    if only:
        again(only[0].split(","), bank, raw, head, root)
        np.savez_compressed(bank_path, **bank)
        return
    textures_path = os.path.join(os.path.dirname(os.path.abspath(bank_path)), "textures.json")
    old_textures = json.load(open(textures_path)) if os.path.exists(textures_path) else {}
    old_meta = json.loads(str(bank["asset_meta_json"])) if "asset_meta_json" in bank else []

    # What other tools put in the bank stays, in order; ours are made again.
    assets = []
    for i, m in enumerate(old_meta):
        prefix = f"asset{i}_"
        arrays = {k[len(prefix):]: bank[k] for k in list(bank) if k.startswith(prefix)}
        if m["kind"] not in OWN_KINDS:
            assets.append((arrays, m, old_textures.get(str(i), {})))
    for key in [k for k in bank if k.startswith("asset") and k != "assets_json"]:
        del bank[key]

    catalogue = {"hair": [{"id": "none", "gender": "any"}], "eyebrows": [], "eyelashes": [], "beard": []}

    def add(kind, slot, entry, parts):
        for part, (arrays, style_name, texture) in enumerate(parts):
            m = {"kind": kind, "slot": slot, "part": part, "id": entry["id"], "gender": entry["gender"], "style": style_name}
            m.update(arrays.pop("_meta", {}))
            assets.append((arrays, m, {"albedo": f"res://{TEX_REL}/{texture}.png"} if texture else {}))
        catalogue[kind].append(entry)

    for slot, style in enumerate(STYLES, start=1):
        rng = np.random.default_rng(SEED + slot)
        parts = hair_style(head, style, rng)
        add("hair", slot, {"id": style["id"], "gender": style["gender"]}, parts)
        print(f"hair {style['id']:14s}: " + ", ".join(
            f"{name} {len(a['strand_points'])} guide points" if name == "strands" else f"{name} {len(a['index']) // 3} triangles"
            for a, name, _t in parts))
    for slot in range(len(raw["brow_styles"])):
        add("eyebrows", slot, {"id": str(raw["brow_styles"][slot]).lower(), "gender": "any"}, brow_style(head, raw, slot))
    catalogue["beard"] = [{"id": "none", "gender": "any"}]
    zones = beard_zones(head)
    for slot, beard in enumerate(BEARDS, start=1):
        density = np.max([zones[name] for name in beard["zones"]], axis=0) * beard["density"]
        beard_rng = np.random.default_rng(SEED + 300 + slot)
        parts = [(shell(head, density, beard["layers"], beard["height"], beard_rng), "shell", "hair_shell")]
        if beard["cards"] > 0:
            parts.append((beard_hairs(head, zones, beard, beard_rng), "hairs", None))
        add("beard", slot, {"id": beard["id"], "gender": "male"}, parts)
        print(f"beard {beard['id']:10s}: " + ", ".join(f"{len(a['index']) // 3}" for a, _n, _t in parts) + " triangles")
    for slot, entry in enumerate(lash_entries()):
        add("eyelashes", slot, entry, lashes(head, raw, slot))

    guard(os.path.join(root, CATALOGUE_REL), {"assets": catalogue}, ["assets/" + kind for kind in catalogue])
    textures_map, meta = {}, []
    for i, (arrays, m, textures) in enumerate(assets):
        for k, v in arrays.items():
            bank[f"asset{i}_{k}"] = v
        textures_map[str(i)] = textures
        meta.append(m)
    bank["asset_meta_json"] = np.array(json.dumps(meta))
    all_assets = json.loads(str(bank["assets_json"]))
    all_assets.update(catalogue)
    bank["assets_json"] = np.array(json.dumps(all_assets))
    np.savez_compressed(bank_path, **bank)
    json.dump(textures_map, open(textures_path, "w"), indent=1)
    cat_path = os.path.join(root, CATALOGUE_REL)
    runtime = json.load(open(cat_path))
    runtime["assets"].update(catalogue)
    runtime.pop("strand_luminance", None)
    json.dump(runtime, open(cat_path, "w"), indent=1)
    print(f"{len(STYLES)} hair styles, {len(catalogue['eyebrows'])} eyebrows, eyelashes: {len(assets)} assets in {bank_path}")


if __name__ == "__main__":
    main()
