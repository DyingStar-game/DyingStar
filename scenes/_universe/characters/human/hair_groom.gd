class_name HairGroom
extends RefCounted

## Grows a head of hair from its settings (HairCut) on the neutral head (HairHead), in the game: guide
## strands and the shell of hair under them, as the HumanAssetData that HumanBuilder and HairStrands take.
## The rules are tools/character/hair_groom/groom.py's (which made the fixed styles before): roots drawn on
## the scalp where hair grows, strands leaving it combed along a flow, pulled down by gravity, kept out of
## the head and the shoulders, curled, drawn aside off the face; a tail or a bun past a tie.
##
## Deterministic -- its own random numbers, seeded by the cut -- so a cut is the same hair everywhere. One
## set of assets per distinct cut, cached (CAPACITY); safe from the bake workers.

## Guide strands of a head of hair at density 0.5 (the game makes HairStrands' hairs around each).
const GUIDES: int = 2400
const CAPACITY: int = 24
## The hairline fades in over this width (m) across it: a gradient of thinning hairs, not a line.
const HAIRLINE_WIDTH: float = 0.02
## Where a raised hairline's fade starts under its raised line (m): its middle where groom.HAIRLINE_FADE put it.
const RAISED_LINE_LEAD: float = 0.004
## Over the forehead it takes longer where hair is drawn hair by hair (HairPortrait), and on the shade of the scalp under it: how far
## under the line its first hairs grow (m), and over how much (m) they come to be as many as behind. Combed back from there, hair hides
## the skin from a fifth to four fifths over 9 mm of a photo (22 women with their hair tied; the middle of it where it was), where over
## HAIRLINE_WIDTH it did over 5: the edge of a wig. The shared mesh's hairs, three times as wide, would be a comb's teeth there.
const FRONT_FADE := Vector2(0.0125, 0.045)
## No hairline is an even curve: how far one strays to either side (m), over what length along it (m), and how much its fade is longer
## or shorter from one place to the next (0..1).
const LINE_STRAYS := Vector3(0.006, 0.024, 0.4)
## The same at the nape, from NAPE_FROM.x to NAPE_FROM.y m behind the skull's middle on: how far up its edge goes at the most (m), and over
## what width it fades (m) where hair is drawn hair by hair.
const NAPE_FROM := Vector2(0.01, 0.05)
const NAPE_STRAYS: float = 0.012
const NAPE_FADE: float = 0.03
## What hangs in front of the face is kept this far from the middle (m) and under FACE_TOP (groom.py).
const FACE_HALF_WIDTH: float = 0.072
const FACE_TOP_FROM_CENTRE: float = 0.0306  # above the brows, from the skull's centre (groom FACE_TOP)
## A curtain: long hair parted (in the middle or on a side) and worn loose without a fringe falls from its parting
## over the forehead's corners, and leaves it bare in an arch; combed back off the whole forehead as short hair is,
## it bared a rectangle as wide as the face. From a top of CURTAIN_LENGTH.x (m) on, wholly at .y: shorter, a hair
## does not reach from the parting to the temple. It then hangs beside the eyes CURTAIN_COVER (m) nearer the middle
## than FACE_HALF_WIDTH, back to it CURTAIN_COVER_FADE (m) under the brows; a hair that would fall across the face
## before it is past its edge is combed to that edge, CURTAIN_ABOVE (m, for the outermost layer) over the brows at
## most. On ten photos of women wearing a parting (2026-12-13) the forehead is bare 0.70 of half a face's height in
## the middle, 0.47 at 4.2 cm from it and 0.21 at 5.2 cm; our renders of them 0.73, 0.56 and 0.45, and 0.67, 0.43
## and 0.21 with the curtain.
const CURTAIN_LENGTH: Vector2 = HairCut.CURTAIN_LENGTH
const CURTAIN_COVER: float = 0.01
const CURTAIN_COVER_FADE: float = 0.04
const CURTAIN_ABOVE: float = 0.012
## Long hair stands off the top of the head by this much more (m, at no volume and at the most; the outermost
## layer), from a point TOP_VOLUME_FROM of the way up the skull to TOP_VOLUME_FULLY: its roots lift it there, and
## its weight lays it against the sides. Laid as close on top as on the sides, a head of long hair was the skull's own height
## -- 1.08 of half a face's height over the brows where 30 FFHQ women's loose hair stands 1.16 (2026-12-13).
const TOP_VOLUME := Vector2(0.004, 0.02)
const TOP_VOLUME_FROM: float = 0.6
const TOP_VOLUME_FULLY: float = 0.92
const FRINGE_TOP_FROM_CENTRE: float = 0.0166  # just above the eyes, under a fringe (groom FACE_TOP_FRINGE)
## A fringe's section: the hairs rooted this far forward of the skull's centre (m) or more, over the forehead's
## width. They are cut to the fringe's length, measured at FRINGE_FRONT (where the section started before): a hair
## rooted behind it has that much farther to go (FRINGE_REACH per metre), and ends level with the others. On a
## parted head they fall over the forehead, the others aside (FRINGE_FALLS: from, fully). Started at FRINGE_FRONT,
## the section was the hairline's thin edge, and its hairs fell fully forward from 7 cm only: a parted fringe was a
## few strands across a bare forehead.
const FRINGE_FROM: float = 0.037
const FRINGE_FRONT: float = 0.045
const FRINGE_REACH: float = 1.4
const FRINGE_FALLS := Vector2(0.033, 0.041)
## The way a fringe falls, and how far aside with it from a side parting (_fringe_aside): over its wide side, over its
## narrow one. Straight down from the line, as from the whorl, it was a row of spikes with bare skin on one side.
const FRINGE_WAY := Vector3(0.0, -0.8, 0.75)
const FRINGE_ASIDE := Vector2(0.95, 0.5)
## Hair long enough for a curtain wears its fringe swept (style "sweep"): from a side parting over the forehead to the
## far temple, from a middle one to both sides unless the fringe covers the forehead (HairCut.fringe from FRINGE_CUT.x,
## wholly at .y: then it is cut straight across). It is a curtain that falls lower -- to FRINGE_SWEPT.x (m from the
## skull's centre) at the edge of the face for the least fringe, .y for the most -- and as long as the hair, up to
## FRINGE_SWEPT_LENGTH (m). Most of FFHQ's women's fringes are so; ours were all cut at mid-forehead (2026-12-25).
const FRINGE_CUT := Vector2(0.45, 0.65)
const FRINGE_SWEPT := Vector2(0.036, 0.0)
const FRINGE_SWEPT_LENGTH: float = 0.17
## ... and the fuller it is, the more it falls before it goes aside: this much steeper at the parting than straight to
## where it is going (a share of it, for the most fringe). Straight all the way, the fullest left half a forehead bare.
const FRINGE_SWEPT_DROP: float = 0.9
## A fringe hangs over bare skin, where the rest of the hair lies on hair: its section gets FRINGE_SHARE of the
## guides (taken from the rest of the head, which keeps the others), by rooting up to FRINGE_GAIN_MAX times more of
## them there. By its area alone it had 1 to 3 in a hundred -- 23 to 76 guides: the teeth of a rake down the
## forehead.
const FRINGE_SHARE: float = 0.1
const FRINGE_GAIN_MAX: float = 6.0
const TIE_PONYTAIL := Vector3(0.0, 0.035, -0.105)  # from the skull's centre
## The combs that part the hair, and how far from the middle of the head (m) each does.
const PARTINGS: Dictionary = {"part_centre": 0.0, "part_left": 0.028, "part_right": -0.028}
## A parting ends at the whorl: over this far behind it (m) the hair turns from combed aside to falling down the
## back of the head. Parted all the way down, long hair opened as a curtain on the nape (seen from behind, as a
## player sees their own character).
const PART_FADE: float = 0.045
## ... and is closed by the time it gets there: it starts to turn PART_LEAD (m) in front of the whorl. The top of the
## skull is flat from 1 cm in front of its centre to 6 cm behind: parted all along it, a head of hair showed the
## parting in its outline, two humps with a valley between them -- the top of a heart (up to 17 mm deep on the
## reference looks of 2026-12-24, where photos of parted hair show a dome).
const PART_LEAD: float = 0.065
## Hair leaves a parting lying on the scalp: how far it stands off the head comes in over PART_RISE (m) from the line,
## from PART_FLAT of it at the line itself (0..1; higher = a deeper furrow).
const PART_RISE: float = 0.07
const PART_FLAT: float = 0.12
## Past its parting, hair falls straight back within this far of the middle of the head (m) and spreads a little beyond:
## it covers the end of the line instead of opening on it.
const PART_CLOSED: float = 0.05
## ... and piles up over it: this much nearer the top of the volume than its own layer (0..1).
const PART_PILED: float = 0.6
## ... but stands off the middle of the head by this share only of what it does beside it (0..1), a height it comes to
## from PART_BEHIND_FROM (m) in front of the whorl to PART_BEHIND_TO behind it. At its whole height there, reached on
## the way to the whorl, it went up in a step where the parting stops: two lobes over the top of the head, 4.1 mm of a
## valley between them (median of 47 random women's partings, up to 23) where 74 FFHQ women's make 2.4; so, 2.3 (2026-12-24).
const PART_BEHIND: float = 0.8
const PART_BEHIND_FROM: float = 0.065
const PART_BEHIND_TO: float = 0.02
## Without a fringe the front is combed back, off the forehead: from how far in front of the skull's centre (m), and by
## where fully. Long hair without a parting is so from its whorl on, by its length on top (m): combed forward from the
## whorl and back from the forehead, the two met in a ridge across the top of the head.
const COMBED_BACK := Vector2(0.02, 0.06)
const COMBED_BACK_LONG := Vector2(-0.055, -0.01)
const COMBED_BACK_LENGTH := Vector2(0.1, 0.18)
## ... and which way (aside, up, forward), other hair and that long hair: combed as much up and aside, its volume at the
## middle, it stood 3 cm over the skull, in two mounds, where the hair of FFHQ's women stands about one.
const COMBED_BACK_WAY := Vector3(0.6, 0.25, -0.8)
const COMBED_BACK_WAY_LONG := Vector3(0.4, -0.15, -0.8)
## How far from the middle (m) hair combed off the forehead goes aside as much as it does: between the two sides it goes
## straight back. Aside from the middle itself, every short cut had a small parting over the nose.
const FRONT_ASIDE: float = 0.035
## Along its line the scalp is seen, not the shade of the hair over it: the cap's vertices carry how far they are from the line
## (COLOR.r: up to x (m), either way from 0.5) and past its end (COLOR.g: from -y / 8 to y (m)), and its shader draws the line
## (human_hair_scalp.gdshader). Shaded as under the hair, or by the cap's vertices alone, 8 mm apart, it was an orange stripe.
const PART_TOLD := Vector2(0.02, 0.16)
## Hair without a parting goes away from its whorl, turning round it by this much of its way out everywhere, and by WHORL_SWIRL
## more at its middle, down to nothing WHORL_OVER (m) from it: the first hairs go round before they leave. Straight out from
## it, they left a crater, bare in its middle, with a rim of light.
const WHORL_TWIST: float = 0.3
const WHORL_SWIRL: float = 2.5
const WHORL_OVER: float = 0.05
## A hair stands off the head by this share of what it has run from its root at most (0..1): it rises as it goes. Pushed to
## the top of its volume at its first step, the hair at the whorl came out of the scalp like a fountain, and turned
## sharply on itself.
const ROOT_RISE: float = 0.5
## A hair stands off the head by this share of its own length at most (0..1), whatever the volume: 13 mm of coils
## floated 4 cm over the skull, the cap of a mushroom over shaved sides.
const VOLUME_OF_LENGTH: float = 0.4
## Hair up to CLING_LENGTH.x (m) on top follows the head's curve -- combed and held by its neighbours, it bends with
## it -- and past .y it hangs from the head's widest point, its weight taking over: let go everywhere, short hair
## stuck out over the temples and the ears, a brim round the head. CLING_REACH (m): farther off the head, a hair is no
## longer lying on it.
const CLING_LENGTH := Vector2(0.06, 0.2)
const CLING_REACH: float = 0.05
## Long hair (CLING_LENGTH) worn loose and unparted lies on itself on top of the head (style "laid"). A strand of the
## layers over LAID_OUTER.x stands only .y as far above it as its own would have it: the highest are few, and each showed
## alone over the outline, up to 12 mm higher than the others. It lies flat where it whorls, nothing being under it there:
## LAID_WHORL less of its volume at the whorl, all of it from LAID_RISE (m) away; at its full volume from the first step it
## sprang up round the whorl, a small fountain (2026-12-26). Hairs that fold back on themselves there, where the front combed
## back meets the whorl's, are left to it: held to 60 degrees a step, they went on forward and hung over the forehead.
const LAID_OUTER := Vector2(0.55, 0.4)
const LAID_WHORL: float = 0.8
const LAID_RISE: float = 0.08
## Short sides under a parted top (sides under SWEPT_SIDES.x of the top, 0..1; none past .y) are combed back over the
## ears as much as down, up to a top of SWEPT_TOP.x (m), none past .y: combed straight down, a man's side parting was
## a bowl.
const SWEPT_SIDES := Vector2(0.45, 0.65)
const SWEPT_TOP := Vector2(0.15, 0.22)
## Under the neck (this far under the skull's centre, m), a hair the body stops short of SHOULDER_STOPS of its step
## has landed on a shoulder or on the back: it goes on down the slope it landed on, a whole step at a time, never
## sideways, and over a level shoulder to the front or to the back -- the side of SHOULDER_Z (from the centre, m)
## it landed on, as its neighbours do -- to fall from its edge. Left to the push of the body alone, the
## rest of its length piled up where it landed (a dark knot on each shoulder) or crept out along the neutral
## body's spread arm (wisps flying level from a body whose arms hang). The body's own push keeps SHOULDER_SIDEWAYS
## of its sideways part there (_clear_of_head): down the slope from the neck to the shoulder, hairs ran slantwise
## across those hanging down the back.
const SHOULDER_SIDEWAYS: float = 0.5
const SHOULDER_BELOW: float = 0.13
const SHOULDER_Z: float = -0.035
const SHOULDER_STOPS: float = 0.7
## How much a level shoulder sends a hair on across it (against 1 for a wall's own slope), and down.
const SHOULDER_OVER := Vector2(0.3, 0.15)
## Where a hair lands on the body it bends, it does not fold: under LANDING_BELOW (m under the skull's centre) its
## points are drawn towards the middle of their neighbours, this many times.
const LANDING_BELOW: float = 0.08
const LANDING_ROUNDS: int = 2
## The front hairline: its height (sine of the elevation from the skull's centre) at the azimuths LINE_AZIMUTH (rad)
## from the middle of the forehead to behind the ear, where the bank's own line (the nape) takes over. A man's goes
## level to the temples' corners, then drops; a woman's (LINE_ROUND, HairCut.round_line) curves down from the start.
## From where the hair begins over the brows and beside the face on 3,850 FFHQ portraits of people with short hair (a
## young man's is as square as an older one's, only 8 mm lower: HairCut.low_line).
const LINE_AZIMUTH: Array[float] = [0.0, 0.15, 0.3, 0.45, 0.6, 0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.35, 1.6, 1.9]
const LINE_SQUARE: Array[float] = [0.785, 0.795, 0.81, 0.82, 0.825, 0.82, 0.79, 0.72, 0.55, 0.3, 0.12, -0.09, -0.2, -0.37]
const LINE_ROUND: Array[float] = [0.755, 0.755, 0.745, 0.715, 0.665, 0.595, 0.52, 0.425, 0.31, 0.205, 0.105, -0.04, -0.2, -0.37]
## The hairline's slope is taken over this much either side (rad).
const LINE_SLOPE_OVER: float = 0.1
## How far a low hairline (HairCut.low_line 1) brings the front line down (sine of the elevation): ~3 cm, short
## of the bank's own line (0.28 under the front line, groom.HAIRLINE_FRONT), where the scalp ends.
const LOW_LINE_DROP: float = 0.25
const TIE_BUN := Vector3(0.0, 0.075, -0.085)
## The ears kept bare: the scalp (hair_head.res, groom.py's EAR_BOX left bare) still holds the top of each ear and the
## front of its hollow, where short hair's shell drew a dark patch inside the ear. An ear is the ellipse EAR_CENTRE (z,
## y from the skull's centre, m), EAR_HALF (half-width, half-height, m), leaning back by EAR_TILT (rad), fitted on the
## bank's ear (its vertices lie 2 mm apart, the scalp's 9): hair starts at EAR_FADE.x of it and is whole at .y. The
## bank's ear targets, used before, also stretch the skull above the ear: they left 2 cm bare over it.
const EAR_CENTRE := Vector2(-0.0188, -0.0241)
const EAR_HALF := Vector2(0.0169, 0.0282)
const EAR_TILT: float = 0.37
const EAR_FADE := Vector2(1.02, 1.2)
const EAR_FROM_MIDDLE: float = 0.055
## And no hair under the ear's overhang: the shell, lifted a few mm off the scalp, came out through the front of the
## ear where it hangs close over the head. A scalp vertex is bare when a vertex of the ear (off the scalp, moved by
## Ears_Rot past EAR_PINNA of its largest move) lies above it within EAR_OVERHANG.x along its normal and
## EAR_OVERHANG.y across.
const EAR_PINNA: float = 0.2
const EAR_OVERHANG := Vector2(0.012, 0.005)
## A top bun's tie: on top of the head (the scalp's highest point is 0.115 m above the skull's centre).
const TIE_TOP_BUN := Vector3(0.0, 0.112, -0.005)
## A ponytail (_ponytail): its hairs, how many of them go round its base, over the band that ties it, over what length of it (m),
## how far off its middle (m) and how far round (rad).
const TAIL_HAIRS: int = 420
const TAIL_WRAP: int = 36
const TAIL_BAND: float = 0.012
const TAIL_BAND_OUT: float = 0.0125
const TAIL_BAND_ROUND: float = 3.2
## Half as wide as it is at the tie (m), and where it is fullest with the least (x) and the most volume (y): there from TAIL_FULL
## of its length on, and TAIL_THIN of it narrower again at its tip.
const TAIL_TIED: float = 0.011
const TAIL_WIDE := Vector2(0.018, 0.03)
const TAIL_FULL: float = 0.35
const TAIL_THIN: float = 0.5
## Its hairs end between these shares of its length, more of them near the second: it thins out to its tip. All about as long,
## it ended square, like a broom.
const TAIL_ENDS_FROM: float = 0.45
const TAIL_ENDS_TO: float = 1.05
## How far it goes on out of its tie before its weight has it (m), how far each of its hairs strays at its tip (m), and the
## segments of the line they follow.
const TAIL_BENDS: float = 0.035
const TAIL_STRAY: float = 0.006
const TAIL_LINE: int = 16
## Coils do not hang from a tie: they stand round it in a ball (a puff), its radius x (m) and y of the tail's length, z (m) at
## most; its middle is that much of its radius out of the tie.
const PUFF := Vector3(0.03, 0.2, 0.075)
const PUFF_OUT: float = 0.8
## Drawn to a tie, hair keeps this much of its curl: past it, a tail has it all.
const TIED_CURL: float = 0.4
## The loose hairs of a tied head are this long at most (m): as long as the tail's, a few hung down the nape in a strap.
const TIED_LOOSE: float = 0.14
## A tied hair is as long as it takes to reach its tie over the head: this many times the straight way there (the way round
## a head is up to 1.25 times as long, with the hair's own height over it). All of 13 cm long, those of the forehead stopped
## in the air behind the crown, and stood there as a point over the others.
const TIED_REACH: float = 1.45
## Hair combed back falls straight down behind the head, from this far behind its middle on (m: x fully, y not at all). Combed
## back there too, all of it went to the middle of the nape, and hung from it like a tail.
const BACK_FALLS := Vector2(-0.08, 0.0)
## A top bun is a twisted coil: its hairs spiral round a flattened ring sitting on the tie -- the ring's radius and
## the coil's thickness, as shares of the bun's size, and how flat it is (its height over its width).
const TOP_BUN_RING: float = 0.42
const TOP_BUN_COIL: float = 0.58
const TOP_BUN_FLAT: float = 1.0
## Hairs wound in a top bun (a coil is more surface than a low bun's ball: twice its hairs).
const TOP_BUN_HAIRS: int = 800
## A quiff (HairCut.Part.UP): its front hairs' lift off the scalp and stiffness at full quiff, and how much of
## their weight it holds up (style "quiff": 0 = none).
const QUIFF_LIFT: float = 0.95
const QUIFF_STIFF: float = 0.95
const QUIFF_HOLD: float = 1.0
## Where a quiff stands: from this far in front of the skull's centre (m), whole past the second.
const QUIFF_Z := Vector2(-0.01, 0.035)
## How long (m) the hair of a quiff may be and stand whole, and from when it does not at all: its weight has it fall with the rest. Held
## up whatever its length, it stood 6 cm above the crown at 15 cm, 17 at 20 and 40 at the longest: a peacock's tail round the head, on
## one random young woman in fifty too (2026-12-26).
const QUIFF_STANDS := Vector2(0.16, 0.22)
## Flyaways (HairCut.flyaways 1): the share of hairs that escape the cut, plus this times how far the root is into
## the hairline's fade (1 at its edge); their lift, weight, comb, stiffness and added frizz.
const FLYAWAY_SHARE: float = 0.015
const FLYAWAY_EDGE: float = 0.25
const FLYAWAY_LIFT: float = 0.2
const FLYAWAY_GRAVITY: float = 0.9
const FLYAWAY_COMB: float = 0.15
const FLYAWAY_STIFF: float = 0.3
const FLYAWAY_FRIZZ: float = 0.35
## A flyaway keeps by the head as short hair does (CLING_REACH), this strongly (0..1): let go, one out of a cut of 40 cm
## stood in a loop 5 cm over it.
const FLYAWAY_CLING: float = 0.35
## How much of a flyaway's random push carries from one step of its growth to the next (0..1; the cut's own hairs:
## 0, a push drawn anew at each step -- a coil's kinks). Drawn anew, a flyaway of a few long steps was a broken
## line down the forehead, turning 39 degrees at a tenth of its points; carried, it bends one way, then another.
const FLYAWAY_CARRY: float = 0.7
## A flyaway's length, as a share of the cut's (drawn between the two).
const FLYAWAY_LENGTH := Vector2(0.25, 0.8)
## It keeps the cut's length, or this one (m) at least where that is short: a tied head's wisps -- but no more than
## LOOSE_OVER times a loose cut's: hairs of 5 cm out of a cut of 1.5 were springs stuck in it.
const LOOSE_LEAST: float = 0.06
const LOOSE_OVER: float = 1.5
## Above the forehead a flyaway is a short wisp, this long at most (m, by its layer): as long as the cut, it lay
## down the forehead to the brows, a dark line across the face. Those of the temples and the back keep their length.
const FLYAWAY_FRONT := Vector2(0.015, 0.04)
## Along the hairline grow the short fine hairs that never grow out. Where the hair's density at the root is under
## BABY_EDGE (0..1, in the hairline's fade), a share of the hairs -- all of them at its very edge, none at
## BABY_EDGE -- are no longer than BABY_LENGTH (m, at the edge .. at BABY_EDGE): without them a hairline is the rim
## of a wig, every hair of it as long as the cut. Longer than HairCut.SHELL_ONLY_BELOW: none is left out for it.
const BABY_EDGE: float = 0.6
## Hair this long (m) keeps from the eye 63 % of what the skin under it would send back, twice as long 86 %, and so on (Beer's
## law: 200 hairs of 0.08 mm a square centimetre, half laid down, and the light goes through them twice, in and out): a man's
## sides clipped at 3 mm are his skin, darkened. Hidden whole at any length, a buzz cut was a black cap painted on the skull,
## where FFHQ's dark-haired men have grey sides that darken upwards (0.04 to 0.28 of the forehead's light).
const HIDES_OVER: float = 0.0044
## The skull's radius (m), for how far apart two places of the scalp are (_shell).
const SCALP_RADIUS: float = 0.095
## From this length on (m) hair is all strands; shorter, the fewer the shorter it is, down to none at HairCut.SHAVED_BELOW. As many
## of them a few millimetres long, each far wider than a hair, were black flecks on the skin, and ended all on one line.
const STRANDS_ALL_FROM: float = 0.013
## Over sides as short as FADED_SIDES_FROM (m), and less and less up to FADED_SIDES_TO, the hair grows longer evenly all the way
## up the head, between these angles (rad, 0 the ears .. PI / 2 the top) and by this power: a barber's fade, its ends one under
## the other. As over longer sides, slowly then fast, all the hair of the top ended on one line, a cap set on the clipped sides.
const FADE_FROM: float = 0.2
const FADE_TO: float = 1.4
const FADE_CURVE: float = 1.2
const FADED_SIDES_FROM: float = 0.008
const FADED_SIDES_TO: float = 0.02
## The back of the head, from the first of these to the second (m behind the skull's middle), is cut so over sides longer than that,
## up to these lengths (m): two centimetres of hair stood out from under eight, a bowl on the back of one man's head in ten.
const FADED_BEHIND := Vector2(0.025, 0.065)
const FADED_BACK := Vector2(0.025, 0.045)
const BABY_LENGTH := Vector2(0.014, 0.04)
## Baldness from the crown (HairCut.crown_bald 1): how far round it no hair grows, and over what the hair comes back (m).
const BALD_CROWN: float = 0.085
const BALD_FADE: float = 0.025
## Under this much baldness the crown is thin, not bare: at once bare, the least of it was a hole two centimetres wide.
const BALD_BARE: float = 0.3
## From this much baldness to that, it goes forward too, up to BALD_REACH (m) from the crown: no man keeps a band of thick
## hair along the forehead before a bald crown, the front thins out and goes, and a horseshoe is left (FFHQ).
const BALD_FORWARD := Vector2(0.45, 0.85)
const BALD_REACH: float = 0.12
## How much of the comb a quiff's hairs are spared at the root (none at the tip): they stand, then lie back.
const QUIFF_COMB_DELAY: float = 1.0
## A guide is drawn with more points than it is grown with (_smoothed), on the smooth curve through them: no
## further apart than DRAW_SPACING (m) -- a hair goes round the head and the shoulders (~8 cm) in turns of ~13
## degrees -- nor than a CURL_POINTS-th of a turn of its curl, up to MAX_DRAW_SEGMENTS segments (HairStrands makes
## two triangles per segment and hair). Grown as drawn (3 cm steps on long hair, 4 or 5 a turn of a curl), hair
## fell in straight lines with corners, and curls were squares (2026-12-11) -- as they still were at 32 segments
## at most, 4.6 to 5.7 points a turn on a long curly or coily head: a zigzag from the side (2026-12-12).
## A head of hair is GUIDES guides of BUDGET_DRAW_SEGMENTS segments at most: drawn with more, it has as many fewer
## guides, and costs the vertices (and the video memory) of straight hair -- curls fill a head with half the hairs.
## A curl too tight for its hair's length to draw (a coil grown long, a curly head tied flat: 12 segments) is
## opened until a turn has MIN_CURL_POINTS points: fewer turns, each of them round.
## Short hair stands on the head instead of lying on the hair under it, and a hair of 15 mm covers little: a top of
## SHORT_BELOW.x (m) has SHORT_GUIDES times the guides, one of .y and longer no more, within the same budget (its
## hairs are a few segments each). At GUIDES a short top was sparse bristles over a visible skull; past 2 cm the
## hairs cover each other and more of them show little.
const SHORT_BELOW := Vector2(0.012, 0.03)
const SHORT_GUIDES: float = 2.0
## Wavy hair waves in locks: hairs lying together bend together. CURL_TOGETHER.x of a hair's wave is its place's
## (how far from the whorl a point is sets where the wave is there, at a common pitch), the rest its own (a phase
## and a pitch drawn per hair, counted along it), up to a curl of .y; none past .z, where each hair coils by
## itself. Counted along each hair from its root, two wavy hairs crossing a place were out of step there by their
## roots' distance: a fringe was a lattice of ropes with the forehead between them.
## CURL_LOCKS: the waves do not run level round the head, they shift from one lock to the next -- by .z of a pitch
## at most, over half a cycle of .x (across the head) and .y (front to back) cycles per metre, by the place too.
## How far along a hair the comb holds it (m), then its weight takes over: a share of the cut's length, between
## COMB_REACH_MIN and COMB_REACH_MAX. It was the whole hair up to 18 cm and a third of it past that: a mid-length
## cut with a parting was combed sideways to its tips and stood out from the head in wings, where the same cut
## 1 cm longer fell.
const COMB_OVER: float = 0.054
const COMB_REACH_MIN: float = 0.3
const COMB_REACH_MAX: float = 2.0
## A crest or a quiff is held by its comb to the tip up to this length (m), and over its first third past it, as
## they were: left to its weight past COMB_OVER, it falls apart in spikes.
const COMB_HELD_BELOW: float = 0.18
const CURL_TOGETHER := Vector3(0.85, 0.45, 0.8)
## Coily hair is wound on itself all along: its guides go this share of its length (style "coily"), and the rest is in the
## coils of their own (style "curl") and of each hair (HairPortrait.COIL). They stand out from the head and hold their way
## (COIL_LIFT, COIL_STIFF, over straight hair's), bent a little at random (COIL_FRIZZ). As long as the hair and bent more
## (0.85) to reach no farther, they were loops of 2 to 3 cm with corners: wire, where a photo has a cloud of coils.
const COIL_SHRINK: float = 0.55
const COIL_LIFT: float = 0.55
const COIL_STIFF: float = 0.4
const COIL_FRIZZ: float = 0.3
## Cut to a dome, as coily hair is worn: none stands farther off the head than COIL_DOME.x (m) and .y of its length, a hair of
## the deepest layer COIL_DOME_DEEP of that; from COIL_DOME_UNDER (m, from the skull's centre) up, whole at COIL_DOME_WHOLE:
## what hangs lower is not on the head. A few locks stood out of the others by as much again, and the top was ragged.
const COIL_DOME := Vector2(0.008, 0.45)
const COIL_DOME_DEEP: float = 0.7
const COIL_DOME_UNDER: float = -0.09
const COIL_DOME_WHOLE: float = -0.03
const CURL_LOCKS := Vector3(7.0, 6.0, 0.35)
const DRAW_SPACING: float = 0.018
const CURL_POINTS: float = 9.0
const MAX_DRAW_SEGMENTS: int = 64
const BUDGET_DRAW_SEGMENTS: int = 32
const MIN_CURL_POINTS: float = 6.0
## A tied head of hair's segments (the scalp's hairs lie flat to the tie; a bun's wind round it), and the most and
## the spacing (m) of a tail's, which hangs.
const TIED_DRAW_SEGMENTS: int = 12
const TAIL_DRAW_SEGMENTS: int = 16
const TAIL_DRAW_SPACING: float = 0.025
## How hairs gather around their guide (HairStrands): clump (m), clump_tip, frizz (m), per kind of hair.
const KINDS: Array = [[0.004, 0.92, 0.0008], [0.005, 0.75, 0.002], [0.003, 0.7, 0.001], [0.006, 1.0, 0.004]]

const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/HairGroomNative.cs"
## The style's knobs handed to the C# twin, in its order (HairGroomNative's constants).
const NATIVE_STYLE: Array[String] = ["top", "side", "strand_seg", "lift", "gravity", "comb", "comb_reach", "stiff", "volume",
		"frizz", "curl", "pitch", "front", "fringe", "tail", "bun", "guides", "clump", "clump_tip", "kind_frizz", "quiff",
		"flyaways", "loose_len", "draw_seg", "frizz_carry", "curl_together", "curtain", "top_volume", "cling", "swept",
		"shaved", "sweep", "swept_to", "swept_drop", "domed", "dome", "tail_wide", "tail_curl", "puff", "puff_wide", "laid"]
const FLOWS: Array[String] = ["crown", "part_centre", "part_left", "part_right", "back", "tie"]
## Where guides() starts its random numbers, for every cut.
const GUIDES_STATE: int = 2166136261

static var _native: Object = null  # HairGroomNative, made on the main thread (adopt_native), configured on first use
static var _native_ready: bool = false
static var _cache: Dictionary = {}  # cut key -> Array[HumanAssetData]
static var _order: Array[String] = []  # least recently used first
static var _mutex := Mutex.new()
static var _ears := PackedFloat32Array()  # _off_ears(), per scalp vertex

var _head: HairHead
var _state: int = 0
var _use_native: bool = true


## A fresh C# twin when DyingStar.dll carries it, else null. Main thread (C# objects are made there).
static func native_instance() -> Object:
	var script: Script = NativeScript.load_usable(NATIVE_PATH, ["Configure", "Strands", "ShortStrands"])
	return script.new() if script != null else null


## Keep [param native] (native_instance(), main thread) for the bake workers.
static func adopt_native(native: Object) -> void:
	_mutex.lock()
	if _native == null:
		_native = native
	_mutex.unlock()


## The C# twin as it is (made by adopt_native), for loops that need no head (HairStrands); null without one.
static func native_twin() -> Object:
	_mutex.lock()
	var out: Object = _native
	_mutex.unlock()
	return out


## The C# twin, configured with [param head] on first use; null without one.
static func _configured_native(head: HairHead) -> Object:
	_mutex.lock()
	if _native != null and not _native_ready:
		_native.call("Configure", head.scalp_vertex, head.scalp_position, head.scalp_normal, head.scalp_triangles,
				head.centre, head.crown, head.sdf, head.sdf_origin, head.sdf_cell, head.sdf_size)
		_native_ready = true
	var out: Object = _native
	_mutex.unlock()
	return out


## The assets of [param cut]: [shell, strands] (strands absent under HairCut.SHELL_ONLY_BELOW), made on
## first use (any thread); the CAPACITY last ones are kept, with the mesh made of them (HairStrands), and those that are worn.
static func assets_for(cut: HairCut) -> Array[HumanAssetData]:
	var key: String = cut.key()
	_mutex.lock()
	var found: Variant = _cache.get(key)
	if found != null:
		_order.erase(key)
		_order.append(key)
		_mutex.unlock()
		return found
	_mutex.unlock()
	var made: Array[HumanAssetData] = HairGroom.new(HairHead.shared()).grow(cut)
	var dropped: Array = []  # let go of outside the mutex: a mesh goes with it
	_mutex.lock()
	if _cache.has(key):  # another worker made it meanwhile: keep one
		made = _cache[key]
	else:
		_cache[key] = made
		_order.append(key)
		while _order.size() > CAPACITY:
			var old: String = _order.pop_front()
			dropped.append(_cache[old])
			_cache.erase(old)
	_mutex.unlock()
	return made


func _init(head: HairHead) -> void:
	_head = head


# --- random numbers: the same on every machine and in the C# twin ---------------------------------------

func _seed(bytes: PackedByteArray) -> void:
	var h: int = 2166136261  # FNV-1a
	for b in bytes:
		h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	_state = h


func _uniform() -> float:
	_state = (_state * 1664525 + 1013904223) & 0xFFFFFFFF
	return float(_state) / 4294967296.0


func _range(a: float, b: float) -> float:
	return a + (b - a) * _uniform()


func _normal() -> float:
	return (_uniform() + _uniform() + _uniform() + _uniform() - 2.0) * 1.7320508


func _normal3() -> Vector3:
	return Vector3(_normal(), _normal(), _normal())


# --- the style: the settings turned into groom.py's knobs ------------------------------------------------

## groom.py's style knobs for [param cut].
static func style_of(cut: HairCut) -> Dictionary:
	var top: float = cut.top_length()
	var c: float = cut.curl
	var coily: float = smoothstep(0.75, 1.0, c)
	var curly: float = smoothstep(0.15, 0.7, c)
	var long_hair: float = smoothstep(0.03, 0.25, top)
	var s := {}
	s["top"] = top
	s["side"] = cut.side_length()
	s["seg"] = clampi(int(top / 0.03) + 3, 4, 12)
	s["strand_seg"] = mini(int(s["seg"]) + 2 + roundi(c * 8.0), 18)
	s["lift"] = lerpf(0.25, 0.12, smoothstep(0.03, 0.2, top)) + 0.1 * curly + COIL_LIFT * coily
	s["gravity"] = lerpf(0.35, 1.1, long_hair) * (1.0 - 0.95 * coily)
	s["comb"] = lerpf(0.7, 1.0, smoothstep(0.03, 0.12, top)) * (1.0 - 0.9 * coily)
	s["comb_reach"] = clampf(COMB_OVER / top, COMB_REACH_MIN, COMB_REACH_MAX)
	if cut.part == HairCut.Part.UP or cut.part == HairCut.Part.CREST:
		s["comb_reach"] = COMB_REACH_MIN if top > COMB_HELD_BELOW else COMB_REACH_MAX
	s["stiff"] = 0.5 + COIL_STIFF * coily
	s["volume"] = lerpf(0.007, 0.016, cut.volume) + 0.03 * coily
	s["top_volume"] = lerpf(TOP_VOLUME.x, TOP_VOLUME.y, cut.volume) * long_hair * (1.0 - coily)
	s["frizz"] = 0.03 + 0.04 * c + COIL_FRIZZ * coily
	s["curl"] = 0.0 if c < 0.15 else lerpf(0.004, 0.009, curly) * (1.0 - 0.7 * coily)
	s["pitch"] = lerpf(0.08, 0.045, curly) * (1.0 - 0.6 * coily)
	s["curl_together"] = CURL_TOGETHER.x * (1.0 - smoothstep(CURL_TOGETHER.y, CURL_TOGETHER.z, c))
	s["front"] = (lerpf(1.0, 0.75, smoothstep(0.1, 0.3, top)) if cut.fringe < 0.02 else 1.0) * (1.0 - 0.45 * curly)
	s["fringe"] = lerpf(0.02, 0.07, cut.fringe) if cut.fringe >= 0.02 else 0.0
	s["flow"] = ["crown", "part_centre", "part_left", "part_right", "back", "back", "back"][cut.part]
	var parted: bool = cut.part == HairCut.Part.CENTRE or cut.part == HairCut.Part.LEFT or cut.part == HairCut.Part.RIGHT
	s["curtain"] = smoothstep(CURTAIN_LENGTH.x, CURTAIN_LENGTH.y, top) if parted else 0.0
	s["sweep"] = 0.0
	s["swept_to"] = lerpf(FRINGE_SWEPT.x, FRINGE_SWEPT.y, cut.fringe)
	s["swept_drop"] = FRINGE_SWEPT_DROP * cut.fringe
	if cut.fringe >= 0.02:
		if cut.part == HairCut.Part.CENTRE:
			s["curtain"] *= 1.0 - smoothstep(FRINGE_CUT.x, FRINGE_CUT.y, cut.fringe)
		s["sweep"] = s["curtain"]
	s["swept"] = (1.0 - smoothstep(SWEPT_SIDES.x, SWEPT_SIDES.y, cut.sides)) * (1.0 - smoothstep(SWEPT_TOP.x, SWEPT_TOP.y, top)) \
			if parted else 0.0
	s["cling"] = (1.0 - smoothstep(CLING_LENGTH.x, CLING_LENGTH.y, top)) * (1.0 - coily)
	s["laid"] = 0.0 if parted else smoothstep(CLING_LENGTH.x, CLING_LENGTH.y, top) * (1.0 - coily)
	s["quiff"] = 0.0
	if cut.part == HairCut.Part.UP:  # the front swept up off the forehead, then back
		var stands: float = 1.0 - smoothstep(QUIFF_STANDS.x, QUIFF_STANDS.y, top)
		s["quiff"] = lerpf(0.5, 1.0, cut.volume) * stands
		s["front"] = lerpf(s["front"], 1.3, stands)
		s["laid"] = float(s["laid"]) * (1.0 - stands)
		s["fringe"] = 0.0
	if cut.part == HairCut.Part.CREST:  # a strip along the middle, standing
		s["lift"] = 0.75
		s["gravity"] = 0.1
		s["comb"] = 0.5
		s["stiff"] = 0.7
		s["cling"] = 0.0
		s["laid"] = 0.0
	s["tie"] = cut.tie
	s["coily"] = coily if cut.tie == HairCut.Tie.LOOSE else 0.0
	s["flyaways"] = cut.flyaways
	s["loose_len"] = maxf(top, LOOSE_LEAST if cut.tie != HairCut.Tie.LOOSE else minf(LOOSE_LEAST, top * LOOSE_OVER))
	s["shaved"] = HairCut.SHELL_ONLY_BELOW if cut.shell_only() else HairCut.SHAVED_BELOW
	if cut.tie != HairCut.Tie.LOOSE:
		s["flow"] = "tie"
		s["top"] = 0.13
		s["side"] = 0.13
		s["seg"] = 5
		s["strand_seg"] = 7
		s["lift"] = 0.1
		s["gravity"] = 0.0
		s["comb"] = 1.6
		s["comb_reach"] = 2.0
		s["stiff"] = 0.3
		s["front"] = 1.0
		s["fringe"] = 0.0
		s["curtain"] = 0.0
		s["sweep"] = 0.0
		s["top_volume"] = 0.0
		s["cling"] = 0.7
		s["laid"] = 1.0
		s["tail"] = maxf(top * 0.9, 0.12)
		s["tail_wide"] = lerpf(TAIL_WIDE.x, TAIL_WIDE.y, cut.volume)
		s["tail_curl"] = s["curl"]
		s["curl"] = float(s["curl"]) * TIED_CURL
		s["puff"] = coily if cut.tie == HairCut.Tie.PONYTAIL else 0.0
		s["puff_wide"] = minf(PUFF.x + PUFF.y * float(s["tail"]), PUFF.z)
		s["loose_len"] = minf(float(s["loose_len"]), TIED_LOOSE)
		s["bun"] = 0.03 + 0.015 * smoothstep(0.1, 0.5, top)
		if cut.tie == HairCut.Tie.TOP_BUN:  # a top knot: larger, the more so with the volume
			s["bun"] = (0.028 + 0.012 * smoothstep(0.1, 0.5, top)) * lerpf(0.9, 1.3, cut.volume)
	else:
		for key: String in ["top", "side", "loose_len", "shaved"]:
			s[key] = float(s[key]) * lerpf(1.0, COIL_SHRINK, coily)
	s["domed"] = 0.0 if cut.part == HairCut.Part.UP or cut.part == HairCut.Part.CREST else s["coily"]
	s["dome"] = COIL_DOME.x + COIL_DOME.y * float(s["top"])
	s["draw_seg"] = _draw_segments(s, cut.tie)
	if float(s["curl"]) > 0.0:
		var longest: float = maxf(float(s["top"]), float(s["tail"]) if cut.tie == HairCut.Tie.PONYTAIL else 0.0)
		s["pitch"] = maxf(float(s["pitch"]), longest * MIN_CURL_POINTS / float(s["draw_seg"]))
	# How hairs gather round a guide: straight -> wavy -> curly -> coily.
	var k: float = c * 3.0
	var i: int = mini(int(k), 2)
	var f: float = k - i
	s["clump"] = lerpf(KINDS[i][0], KINDS[i + 1][0], f)
	s["clump_tip"] = lerpf(KINDS[i][1], KINDS[i + 1][1], f)
	s["kind_frizz"] = lerpf(KINDS[i][2], KINDS[i + 1][2], f)
	var short: float = 1.0 - smoothstep(SHORT_BELOW.x, SHORT_BELOW.y, float(s["top"]))
	s["guides"] = roundi(GUIDES * lerpf(0.6, 1.4, cut.density)
			* minf(lerpf(1.0, SHORT_GUIDES, short), float(BUDGET_DRAW_SEGMENTS) / float(s["draw_seg"])))
	return s


## The segments a guide of style [param s] is drawn with (DRAW_SPACING): what it is grown with when that is
## enough, else a multiple of 4 (HairStrands' far levels of detail draw every second or fourth point).
static func _draw_segments(s: Dictionary, tie: int) -> int:
	var grown: int = int(s["strand_seg"])
	var want: int = grown
	if tie == HairCut.Tie.PONYTAIL:
		want = clampi(ceili(float(s["tail"]) / TAIL_DRAW_SPACING), TIED_DRAW_SEGMENTS, TAIL_DRAW_SEGMENTS)
		if float(s["tail_curl"]) > 0.0:
			want = clampi(ceili(float(s["tail"]) * MIN_CURL_POINTS / float(s["pitch"])), want, BUDGET_DRAW_SEGMENTS)
	elif tie != HairCut.Tie.LOOSE:
		want = TIED_DRAW_SEGMENTS
	else:
		var spacing: float = DRAW_SPACING
		if float(s["curl"]) > 0.0:
			spacing = minf(spacing, float(s["pitch"]) / CURL_POINTS)
		want = mini(ceili(float(s["top"]) / spacing), MAX_DRAW_SEGMENTS)
	return grown if want <= grown else (want + 3) / 4 * 4


# --- growing --------------------------------------------------------------------------------------------

## [shell, strands]: the assets of [param cut]. [param native]: the strands in C# when it is there (the
## GDScript below is its reference: tests compare them).
func grow(cut: HairCut, native: bool = true) -> Array[HumanAssetData]:
	_use_native = native
	_seed(cut.to_bytes())
	var style: Dictionary = style_of(cut)
	var out: Array[HumanAssetData] = [_shell(cut, style, _scalp_density(cut, true))]
	if not cut.shell_only():
		var strands: HumanAssetData = _strands(cut, style, _scalp_density(cut))
		if strands != null:
			out.append(strands)
	return out


## How much hair grows at each scalp vertex for this cut: the hairline raised by its recession (more at the
## temples), the crown bald. [param fine]: for hair drawn hair by hair and for its shade, whose edge fades over more (FRONT_FADE).
func _scalp_density(cut: HairCut, fine: bool = false) -> PackedFloat32Array:
	var ears: PackedFloat32Array = _off_ears(_head)
	var bald: float = cut.crown_bald * BALD_CROWN
	var bare: float = smoothstep(0.0, BALD_BARE, cut.crown_bald)
	var forward: float = smoothstep(BALD_FORWARD.x, BALD_FORWARD.y, cut.crown_bald) * BALD_REACH
	var line_points: PackedVector3Array = _front_points(cut)
	var strays := FastNoiseLite.new()
	strays.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	strays.seed = hash([cut.round_line, roundi(cut.low_line * 255.0), roundi(cut.recession * 255.0)])
	strays.frequency = 1.0 / LINE_STRAYS.y
	strays.fractal_octaves = 2
	var fade: Vector2 = FRONT_FADE if fine else Vector2(RAISED_LINE_LEAD, HAIRLINE_WIDTH)
	var out := PackedFloat32Array()
	out.resize(_head.scalp_vertex.size())
	for v in out.size():
		var p: Vector3 = _head.scalp_position[v]
		var rel: Vector3 = (p - _head.centre).normalized()
		# The bank's hairline sits ~3 cm low at the front for FFHQ's (a bare forehead of 0.94 eye distances
		# under hair worn without a fringe): the front line replaces it there.
		var azimuth: float = absf(atan2(rel.x, rel.z))
		var front: float = _front_line(azimuth, cut.round_line) - LOW_LINE_DROP * cut.low_line
		var bank_line: float = rel.y - _head.scalp_above[v]
		var line: float = maxf(bank_line, front) + _receded(rel, cut.recession)
		# How far inside the hairline (m), across it: the line is level over the forehead and falls steeply at the
		# temples, where the height over it says nothing of how near it is.
		var slope: float = (_front_line(azimuth + LINE_SLOPE_OVER, cut.round_line) - _front_line(azimuth - LINE_SLOPE_OVER, cut.round_line)) \
				/ (2.0 * LINE_SLOPE_OVER) if front > bank_line else 0.0
		var level: float = maxf(Vector2(rel.x, rel.z).length(), 0.1)
		var across: float = (p - _head.centre).length() / Vector2(level, slope / level).length()
		var above: float = (rel.y - line) * across
		if front > bank_line and above > 0.0 and above < fade.y:
			# (True near the line alone: over a temple, where it falls, that made two bare patches of the top of the head.)
			above = maxf(above, _off_line(rel, line_points) * (p - _head.centre).length())
		# The nape's edge strays as well, and thins out over more: a straight line from ear to ear was a cap's.
		var behind: float = smoothstep(-NAPE_FROM.x, -NAPE_FROM.y, p.z - _head.centre.z)
		var nape: float = behind * NAPE_STRAYS * (0.5 + strays.get_noise_3dv(p))
		var d: float = smoothstep(nape, nape + lerpf(HAIRLINE_WIDTH, NAPE_FADE if fine else HAIRLINE_WIDTH, behind), _head.scalp_edge[v])
		if above < 2.0 * fade.y:
			var frontal: float = smoothstep(0.0, 0.05, front - bank_line)
			var from: float = lerpf(-RAISED_LINE_LEAD, -fade.x - LINE_STRAYS.x * strays.get_noise_3dv(p), frontal)
			var over: float = lerpf(HAIRLINE_WIDTH, fade.y * (1.0 + LINE_STRAYS.z * strays.get_noise_3dv(p + Vector3.ONE)), frontal)
			d = minf(d, smoothstep(from, from + over, above))
		if bald > 0.0:
			d *= lerpf(1.0, smoothstep(bald, bald + BALD_FADE, _from_crown(p, forward)), bare)
		d *= ears[v]
		out[v] = d
	return out


## How far (m) [param p] of the scalp is from a bald crown's middle, which goes on [param forward] m towards the forehead
## along the middle of the head.
func _from_crown(p: Vector3, forward: float) -> float:
	var near: float = p.distance_to(_head.crown)
	var at: Vector3 = p - _head.centre
	var crown: Vector3 = _head.crown - _head.centre
	var ahead: float = (atan2(at.z, at.y) - atan2(crown.z, crown.y)) * at.length()
	if forward <= 0.0 or ahead <= 0.0:
		return near
	return minf(near, Vector2(asin(clampf(at.x / at.length(), -1.0, 1.0)) * at.length(), maxf(ahead - forward, 0.0)).length())


## How much higher (0..1 of the skull) a hairline receded by [param recession] is at [param rel] (from the skull's centre, one
## long): the most at the temples.
static func _receded(rel: Vector3, recession: float) -> float:
	return recession * (0.12 + 0.22 * smoothstep(0.25, 0.75, absf(rel.x)) * smoothstep(-0.2, 0.4, rel.z))


## The front hairline of [param cut] on the left half of a skull one unit round, from the middle back.
static func _front_points(cut: HairCut) -> PackedVector3Array:
	var out := PackedVector3Array()
	for k in LINE_AZIMUTH.size() - 1:
		for step in 3:
			var azimuth: float = lerpf(LINE_AZIMUTH[k], LINE_AZIMUTH[k + 1], step / 3.0)
			var height: float = _front_line(azimuth, cut.round_line) - LOW_LINE_DROP * cut.low_line
			for _receding in 2:  # (it recedes by where it is)
				var level: float = sqrt(maxf(1.0 - height * height, 0.0))
				var at := Vector3(sin(azimuth) * level, height, cos(azimuth) * level)
				height = minf(_front_line(azimuth, cut.round_line) - LOW_LINE_DROP * cut.low_line + _receded(at, cut.recession), 0.999)
			var level: float = sqrt(1.0 - height * height)
			out.append(Vector3(sin(azimuth) * level, height, cos(azimuth) * level))
	return out


## How far [param rel] (from the skull's centre, one long) is from [param line] (_front_points), the skull one unit round.
static func _off_line(rel: Vector3, line: PackedVector3Array) -> float:
	var there := Vector3(absf(rel.x), rel.y, rel.z)
	var nearest: float = INF
	for k in line.size() - 1:
		nearest = minf(nearest, there.distance_squared_to(Geometry3D.get_closest_point_to_segment(there, line[k], line[k + 1])))
	return sqrt(nearest)


## The front hairline's height at [param azimuth] (rad, either side): LINE_ROUND when [param round_line], else LINE_SQUARE.
static func _front_line(azimuth: float, round_line: bool) -> float:
	var heights: Array[float] = LINE_ROUND if round_line else LINE_SQUARE
	var a: float = clampf(absf(azimuth), LINE_AZIMUTH[0], LINE_AZIMUTH[-1])
	var k: int = 1
	while a > LINE_AZIMUTH[k]:
		k += 1
	return remap(a, LINE_AZIMUTH[k - 1], LINE_AZIMUTH[k], heights[k - 1], heights[k])


## Per scalp vertex of [param head], 1 off the ears to 0 on them (EAR_HALF, EAR_OVERHANG), worked out once (any thread).
static func _off_ears(head: HairHead) -> PackedFloat32Array:
	_mutex.lock()
	if _ears.size() != head.scalp_vertex.size():
		var keep := PackedFloat32Array()
		keep.resize(head.scalp_vertex.size())
		for v in keep.size():
			var at: Vector3 = head.scalp_position[v] - head.centre
			var on_ear: Vector2 = (Vector2(at.z, at.y) - EAR_CENTRE).rotated(-EAR_TILT) / EAR_HALF
			keep[v] = smoothstep(EAR_FADE.x, EAR_FADE.y, on_ear.length()) if absf(at.x) > EAR_FROM_MIDDLE else 1.0
		var morph: HumanMorph = HumanMorph.shared()
		var base: PackedVector3Array = morph.bank.base
		var pinna := PackedVector3Array()
		var rot_slot: int = morph.bank.target_index("Ears_Rot")
		if rot_slot != -1:
			var turned: PackedVector3Array = morph.with_target(base, rot_slot, 1.0)
			var most := 0.0
			for c in base.size():
				most = maxf(most, turned[c].distance_to(base[c]))
			var scalp := {}
			for c in head.scalp_vertex:
				scalp[c] = true
			for c in base.size():
				if not scalp.has(c) and turned[c].distance_to(base[c]) > EAR_PINNA * most:
					pinna.append(base[c])
		for v in head.scalp_vertex.size():
			if keep[v] <= 0.0:
				continue
			var p: Vector3 = base[head.scalp_vertex[v]]
			var n: Vector3 = head.scalp_normal[v]
			for e in pinna:
				var d: Vector3 = e - p
				var up: float = d.dot(n)
				if up > -0.001 and up < EAR_OVERHANG.x and (d - n * up).length() < EAR_OVERHANG.y:
					keep[v] = 0.0
					break
		_ears = keep
	var out: PackedFloat32Array = _ears
	_mutex.unlock()
	return out


## The comb (unit): where hair is brushed towards at [param p] (groom.Head.flow).
func _flow(kind: String, p: Vector3, style: Dictionary) -> Vector3:
	var rel: Vector3 = p - _head.centre
	var f: Vector3
	var front_side: float = smoothstep(-FRONT_ASIDE, FRONT_ASIDE, rel.x) * 2.0 - 1.0
	match kind:
		"back":
			var falls: float = 1.0 - smoothstep(BACK_FALLS.x, BACK_FALLS.y, rel.z)
			f = Vector3(0.0, -0.25, -1.0) * (1.0 - falls) + Vector3(0.0, -1.0, -0.25) * falls
		"tie":
			f = _head.centre + _tie_point(style["tie"]) - p
		"part_centre", "part_left", "part_right":
			var part_x: float = PARTINGS[kind]
			var side: float = 1.0 if rel.x >= part_x else -1.0
			front_side = side
			var swept: float = style["swept"]
			f = Vector3(side * 0.95, -0.7, -0.2) * (1.0 - swept) + Vector3(side * 0.6, -0.35, -0.85) * swept
			var behind: float = _past_parting(p)
			f = f * (1.0 - behind) + Vector3(pow(clampf(rel.x / PART_CLOSED, -1.0, 1.0), 3.0) * 0.2, -1.0, -0.25) * behind
			if style["fringe"] > 0.0:  # the front falls forward over the forehead
				var front: float = smoothstep(FRINGE_FALLS.x, FRINGE_FALLS.y, rel.z) * (1.0 if absf(rel.x) < 0.06 else 0.0) \
						* (1.0 - float(style["sweep"]))
				f = f * (1.0 - front) + (FRINGE_WAY + Vector3(_fringe_aside(kind, rel.x), 0.0, 0.0)) * front
		_:  # "crown": away from the whorl, with a twist
			var away: Vector3 = (p - _head.crown).normalized()
			# Along the head, never off it: beside the skull, away from the whorl is out into the air, and a long
			# hair was combed there level, up to 6 cm off the head before it fell -- arches of stiff hairs standing
			# over the top of long hair worn without a parting (2026-12-14).
			var off_head: Vector3 = rel.normalized()
			away = (away - off_head * maxf(away.dot(off_head), 0.0)).normalized()
			var swirl: float = WHORL_SWIRL * (1.0 - smoothstep(0.0, WHORL_OVER, p.distance_to(_head.crown)))
			f = away + WHORL_TWIST * Vector3.UP.cross(away) + swirl * off_head.cross(away)
	if style["fringe"] <= 0.0 and kind != "back" and kind != "tie":
		# Without a fringe the front is combed back and aside, off the forehead (FFHQ: a bare forehead of
		# ~0.8 eye distances under hair worn without one).
		var long_back: float = smoothstep(COMBED_BACK_LENGTH.x, COMBED_BACK_LENGTH.y, float(style["top"])) if kind == "crown" else 0.0
		var from: Vector2 = COMBED_BACK.lerp(COMBED_BACK_LONG, long_back)
		var front: float = smoothstep(from.x, from.y, rel.z) * (1.0 if absf(rel.x) < 0.07 else 0.0) * (1.0 - float(style["curtain"]))
		var way: Vector3 = COMBED_BACK_WAY.lerp(COMBED_BACK_WAY_LONG, long_back)
		f = f * (1.0 - front) + Vector3(front_side * way.x, way.y, way.z) * front
	return f.normalized()


## How far aside a fringe is thrown for FRINGE_WAY down and forward, [param x] m from the middle of a head combed as
## [param flow]: 0 where it is not parted.
static func _fringe_aside(flow: String, x: float) -> float:
	if not PARTINGS.has(flow):
		return 0.0
	var part_x: float = PARTINGS[flow]
	if part_x == 0.0:
		return 0.0
	var side: float = 1.0 if x >= part_x else -1.0
	return side * (FRINGE_ASIDE.x if side * part_x < 0.0 else FRINGE_ASIDE.y)


## Where the hair of [param style] (style_of) is parted on [param head]: how far the line is from the middle of the head
## (x), and how far in front of the skull's centre it stops (y), m; Vector2.INF where it is not parted.
static func parting_of(style: Dictionary, head: HairHead) -> Vector2:
	if not PARTINGS.has(style["flow"]):
		return Vector2.INF
	return Vector2(PARTINGS[style["flow"]], head.crown.z - head.centre.z + PART_LEAD - PART_FADE * 0.5)


## How far a parting is closed at [param p], 0 (combed aside) .. 1 (the whorl and behind it).
func _past_parting(p: Vector3) -> float:
	return smoothstep(-PART_LEAD, PART_FADE - PART_LEAD, _head.crown.z - p.z)


## Where a tied head of hair is gathered, from the skull's centre.
static func _tie_point(tie: int) -> Vector3:
	match tie:
		HairCut.Tie.PONYTAIL:
			return TIE_PONYTAIL
		HairCut.Tie.TOP_BUN:
			return TIE_TOP_BUN
	return TIE_BUN


## A flyaway's knobs: left to fall from its root (the natural whorl's comb, little of it), soft and frizzy, not
## drawn to the tie.
static func _loose_style(style: Dictionary) -> Dictionary:
	var s: Dictionary = style.duplicate()
	s["flow"] = "crown"
	s["lift"] = FLYAWAY_LIFT
	s["gravity"] = FLYAWAY_GRAVITY
	s["comb"] = FLYAWAY_COMB
	s["stiff"] = FLYAWAY_STIFF
	s["frizz"] = float(style["frizz"]) + FLYAWAY_FRIZZ
	s["frizz_carry"] = FLYAWAY_CARRY
	s["quiff"] = 0.0
	s["curtain"] = 0.0
	s["top_volume"] = 0.0
	s["cling"] = FLYAWAY_CLING
	s["laid"] = 0.0
	return s


## Pushes [param p] out of the head to [param clear] (m) off its surface.
func _clear_of_head(p: Vector3, clear: float) -> Vector3:
	var s: Array = _head.surface(p)
	var d: float = s[0]
	if d >= clear:
		return p
	var n: Vector3 = s[1]
	if p.y < _head.centre.y - SHOULDER_BELOW:
		# Under the neck the body pushes a hair up, forward or back, and less sideways (SHOULDER_BELOW).
		return p + Vector3(n.x * SHOULDER_SIDEWAYS, n.y, n.z) * (clear - d)
	return p + n * (clear - d)


func _strands(cut: HairCut, style: Dictionary, density: PackedFloat32Array) -> HumanAssetData:
	var twin: Object = _configured_native(_head) if _use_native else null
	if twin != null:
		var knobs := PackedFloat64Array()
		for key in NATIVE_STYLE:
			knobs.append(float(style.get(key, 0.0)))
		var got: Array = twin.call("Strands", _state, density, knobs, FLOWS.find(style["flow"]), cut.part, cut.tie)
		_state = got[5]
		if (got[1] as PackedColorArray).is_empty():
			return null
		return _wrap(cut, got[0], int(style["draw_seg"]) + 1, got[1], got[2], got[3], got[4], style)
	var tris: PackedInt32Array = _head.scalp_triangles
	var tri_count: int = tris.size() / 3
	# Roots: drawn on the scalp's triangles by area x density (groom.Head.roots).
	var cumulative := PackedFloat64Array()
	cumulative.resize(tri_count)
	var fringe: float = style["fringe"]
	var gain: float = _fringe_gain(density) if fringe > 0.0 else 1.0
	var total: float = 0.0
	for t in tri_count:
		var w: float = _root_weight(t, density)
		if gain > 1.0 and _in_fringe(t):
			w *= gain
		total += w
		cumulative[t] = total
	if total <= 0.0:
		return null
	var count: int = style["guides"]
	var n: int = int(style["draw_seg"]) + 1
	var top: float = style["top"]
	var side_len: float = style["side"]
	var points := PackedVector3Array()
	var colours := PackedColorArray()
	var refs := PackedInt32Array()
	var weights := PackedFloat32Array()
	var face_top: float = _head.centre.y + (FRINGE_TOP_FROM_CENTRE if fringe > 0.0 else FACE_TOP_FROM_CENTRE)
	for _s in count:
		var t: int = cumulative.bsearch(_uniform() * total)
		t = mini(t, tri_count - 1)
		var r1: float = sqrt(_uniform())
		var r2: float = _uniform()
		var bary := Vector3(1.0 - r1, r1 * (1.0 - r2), r1 * r2)
		var i0: int = tris[t * 3]
		var i1: int = tris[t * 3 + 1]
		var i2: int = tris[t * 3 + 2]
		var root: Vector3 = _head.scalp_position[i0] * bary.x + _head.scalp_position[i1] * bary.y + _head.scalp_position[i2] * bary.z
		var normal: Vector3 = (_head.scalp_normal[i0] * bary.x + _head.scalp_normal[i1] * bary.y + _head.scalp_normal[i2] * bary.z).normalized()
		var root_density: float = density[i0] * bary.x + density[i1] * bary.y + density[i2] * bary.z
		var rel: Vector3 = root - _head.centre
		var own: float = _range(0.8, 1.1)
		var length: float = _length_at(rel, cut.part, style)
		length *= 1.0 + (float(style["front"]) - 1.0) * smoothstep(0.035, 0.07, rel.z) * (1.0 if absf(rel.x) < 0.07 else 0.0)
		# How many of the hairs are strands there, by the cut's length at this place, not by this hair's own: a top of 13 mm
		# lost every hair drawn shorter than 12 -- four in ten, a sparse tuft over the skull.
		var stranded: float = smoothstep(float(style["shaved"]), STRANDS_ALL_FROM, length)
		length *= own
		if cut.tie != HairCut.Tie.LOOSE:
			length = maxf(length, root.distance_to(_head.centre + _tie_point(cut.tie)) * TIED_REACH)
		if fringe > 0.0 and rel.z > FRINGE_FROM and absf(rel.x) < 0.06:
			# (Thrown aside, it has farther to go to end as low.)
			var thrown: float = _fringe_aside(style["flow"], rel.x) / FRINGE_WAY.length()
			length = (fringe + FRINGE_REACH * maxf(FRINGE_FRONT - rel.z, 0.0)) * sqrt(1.0 + thrown * thrown)
			length = lerpf(length, minf(top, FRINGE_SWEPT_LENGTH), float(style["sweep"])) * _range(0.85, 1.1)
			stranded = 1.0
		var layer: float = _uniform()
		if root_density < BABY_EDGE and layer > root_density / BABY_EDGE:
			length = minf(length, lerpf(BABY_LENGTH.x, BABY_LENGTH.y, root_density / BABY_EDGE))
		if layer >= stranded:  # (those that lie on the head stay)
			continue  # the shell is the hair
		# Without a fringe the front is combed back all along, or it falls over the forehead -- but for a curtain's,
		# which falls from its parting (CURTAIN_LENGTH).
		var reach: float = float(style["comb_reach"])
		if fringe <= 0.0 and float(style["curtain"]) < 0.5 and rel.z > 0.03 and absf(rel.x) < 0.07:
			reach = 2.0
		# A flyaway: a hair escaping the cut, more of them along the hairline (no draw at all without flyaways, so
		# every other cut keeps its hairs).
		var grow_style: Dictionary = style
		var loose: bool = false
		if float(style["flyaways"]) > 0.0 and _uniform() < float(style["flyaways"]) * (FLYAWAY_SHARE + FLYAWAY_EDGE * (1.0 - root_density)):
			loose = true
			length = float(style["loose_len"]) * _range(FLYAWAY_LENGTH.x, FLYAWAY_LENGTH.y)
			if rel.z > 0.03 and absf(rel.x) < 0.07:
				length = minf(length, lerpf(FLYAWAY_FRONT.x, FLYAWAY_FRONT.y, layer))
			grow_style = _loose_style(style)
		var strand: PackedVector3Array = _grow_one(root, normal, length, layer, grow_style, reach)
		if cut.tie != HairCut.Tie.LOOSE and not loose:
			strand = _to_tie(strand, _head.centre + _tie_point(cut.tie))
		strand = _smoothed(strand, n)
		if style["curl"] > 0.0:
			strand = _curl(strand, style, 0.0015 + minf(float(style["volume"]), length * VOLUME_OF_LENGTH) * layer)
		# Hair frames a face, it does not hang across it: what falls in front of it is drawn aside -- or, coming
		# from its middle (a fringe), ends there: drawn aside, it would cross the eyes. Aside on the side the hair
		# came from: by its root's side, a hair combed over the parting (a side part) was thrown from one cheek to
		# the other in one segment -- lines across the face. A curtain hangs nearer the eyes (CURTAIN_COVER).
		var cover: float = CURTAIN_COVER * float(grow_style["curtain"])
		var ended: int = -1
		for k in strand.size():
			var q: Vector3 = strand[k]
			var half: float = FACE_HALF_WIDTH - cover * smoothstep(face_top - CURTAIN_COVER_FADE, face_top, q.y)
			if q.z - _head.centre.z > 0.04 and q.y < face_top and absf(q.x - _head.centre.x) < half:
				if k > 0 and absf(strand[k - 1].x - _head.centre.x) < half * 0.8:
					ended = k - 1
					break
				var from: float = strand[k - 1].x if k > 0 else root.x
				var aside: float = half * (1.0 + 0.12 * layer)
				strand[k] = Vector3(aside if from >= 0.0 else -aside, q.y, q.z)
		if ended >= 0:
			strand = _cut_at(strand, ended)
		points.append_array(strand)
		colours.append(Color(1.0 if loose or cut.tie == HairCut.Tie.LOOSE else 0.0, _uniform(), layer, root_density))
		refs.append_array([_head.scalp_vertex[i0], _head.scalp_vertex[i1], _head.scalp_vertex[i2]])
		weights.append_array([bary.x, bary.y, bary.z])
	var longest: float = maxf(top, side_len) * 1.1
	if float(style["flyaways"]) > 0.0:
		longest = maxf(longest, float(style["loose_len"]) * 1.05)
	if cut.tie != HairCut.Tie.LOOSE:
		var extra: Array = _gathered(style, int(style["strand_seg"]) + 1)
		var tie_point: Vector3 = _head.centre + _tie_point(cut.tie)
		var near: Array = _nearest_scalp(tie_point)
		var past: Dictionary = style.duplicate()
		past["curl"] = style["tail_curl"]
		for s in (extra[0] as Array).size():
			var hangs: bool = cut.tie == HairCut.Tie.PONYTAIL and s >= TAIL_WRAP
			var strand: PackedVector3Array = _smoothed(extra[0][s], n)
			if hangs and float(past["curl"]) > 0.0:
				strand = _curl(strand, past, 0.006)
			points.append_array(strand)
			colours.append(Color(1.0 if hangs else 0.0, _uniform(), _uniform(), 1.0))
			refs.append_array(near)
			weights.append_array([1.0 / 3.0, 1.0 / 3.0, 1.0 / 3.0])
		if cut.tie == HairCut.Tie.PONYTAIL:
			longest = maxf(longest, float(style["tail"]) * 1.05)
	return _strand_asset(cut, points, n, colours, refs, weights, style, longest)


## Where the hair of [param cut] is rooted (HairPortrait): [how many of its roots each scalp triangle takes, against the
## others; the density at each scalp vertex], of hair drawn hair by hair.
func root_weights(cut: HairCut) -> Array:
	var density: PackedFloat32Array = _scalp_density(cut, true)
	var gain: float = _fringe_gain(density) if float(style_of(cut)["fringe"]) > 0.0 else 1.0
	var out := PackedFloat32Array()
	out.resize(_head.scalp_triangles.size() / 3)
	for t in out.size():
		out[t] = _root_weight(t, density) * (gain if gain > 1.0 and _in_fringe(t) else 1.0)
	return [out, density]


## The guides of the hair of [param cut] that is too short for strands (HairCut.SHAVED_BELOW: its shell's), for a
## head seen from close by, where it is hairs a few millimetres long (HairPortrait): [their points, their colours], as
## _strands' (as many points each). Drawn from numbers of their own: the cut's strands are the same with or without.
## In C# only: empty without it. [param density]: root_weights'. [param count]: guides over the whole scalp.
func short_guides(cut: HairCut, density: PackedFloat32Array, count: int) -> Array:
	var twin: Object = _configured_native(_head)
	var style: Dictionary = style_of(cut).duplicate()
	if twin == null or minf(cut.side_length(), float(style["side"])) >= float(style["shaved"]) * 1.1:
		return []
	_seed(cut.to_bytes())
	style["guides"] = count
	style["flyaways"] = 0.0
	var knobs := PackedFloat64Array()
	for key in NATIVE_STYLE:
		knobs.append(float(style.get(key, 0.0)))
	var got: Array = twin.call("ShortStrands", _state, density, knobs, FLOWS.find(style["flow"]), cut.part)
	return [got[0], got[1]]


## Where the hair of [param cut] goes, without its meshes (PhotoHairFit tries many): [its guide strands' points, how many each
## has, the hair's density at each scalp vertex] -- [param share] of the guides it is worn with, from the same numbers each time (the
## same cut gives the same guides, and two of about one length the same roots: a longer one has more joints, which take more of them);
## no points for a cut too short for strands. [param density]: _scalp_density's, when the caller has it already. In C# only: empty
## without it.
func guides(cut: HairCut, share: float = 1.0, density: PackedFloat32Array = PackedFloat32Array()) -> Array:
	var twin: Object = _configured_native(_head)
	if twin == null:
		return []
	if density.is_empty():
		density = _scalp_density(cut)
	if cut.shell_only():
		return [PackedVector3Array(), 2, density]
	_state = GUIDES_STATE
	var style: Dictionary = style_of(cut)
	style["guides"] = maxi(roundi(float(style["guides"]) * share), 1)
	var knobs := PackedFloat64Array()
	for key in NATIVE_STYLE:
		knobs.append(float(style.get(key, 0.0)))
	var got: Array = twin.call("Strands", _state, density, knobs, FLOWS.find(style["flow"]), cut.part, cut.tie)
	return [got[0], int(style["draw_seg"]) + 1, density]


## The hair's density at each scalp vertex for [param cut] (guides(): the same for every cut of the same hairline and crown).
func density_of(cut: HairCut) -> PackedFloat32Array:
	return _scalp_density(cut)


## How many roots scalp triangle [param t] takes: its area by its density.
func _root_weight(t: int, density: PackedFloat32Array) -> float:
	var tris: PackedInt32Array = _head.scalp_triangles
	var a: Vector3 = _head.scalp_position[tris[t * 3]]
	var b: Vector3 = _head.scalp_position[tris[t * 3 + 1]]
	var c: Vector3 = _head.scalp_position[tris[t * 3 + 2]]
	var dens: float = (density[tris[t * 3]] + density[tris[t * 3 + 1]] + density[tris[t * 3 + 2]]) / 3.0
	return (b - a).cross(c - a).length() * dens


## Whether scalp triangle [param t] (its middle) is in a fringe's section (FRINGE_FROM).
func _in_fringe(t: int) -> bool:
	var tris: PackedInt32Array = _head.scalp_triangles
	var a: Vector3 = _head.scalp_position[tris[t * 3]]
	var b: Vector3 = _head.scalp_position[tris[t * 3 + 1]]
	var c: Vector3 = _head.scalp_position[tris[t * 3 + 2]]
	return (a.z + b.z + c.z) / 3.0 - _head.centre.z > FRINGE_FROM and absf((a.x + b.x + c.x) / 3.0 - _head.centre.x) < 0.06


## How many times more roots a fringe's section takes for its area (FRINGE_SHARE); 1 when nothing grows there.
func _fringe_gain(density: PackedFloat32Array) -> float:
	var all: float = 0.0
	var section: float = 0.0
	for t in _head.scalp_triangles.size() / 3:
		var w: float = _root_weight(t, density)
		all += w
		if _in_fringe(t):
			section += w
	if section <= 0.0 or all <= section:
		return 1.0
	return clampf(FRINGE_SHARE * (all - section) / (section * (1.0 - FRINGE_SHARE)), 1.0, FRINGE_GAIN_MAX)


## One guide strand of [param n] points from its root (groom.grow, for one strand).
func _grow_one(root: Vector3, normal: Vector3, length: float, layer: float, style: Dictionary, reach: float) -> PackedVector3Array:
	var n: int = int(style["strand_seg"]) + 1
	var seg: int = n - 1
	var step: float = length / seg
	var volume: float = minf(float(style["volume"]), length * VOLUME_OF_LENGTH)
	var clear: float = 0.0015 + volume * layer
	var comb: Vector3 = _flow(style["flow"], root, style)
	comb -= normal * comb.dot(normal)
	# A quiff: the front's hairs stand off the forehead and hold up against their weight.
	var rel: Vector3 = root - _head.centre
	var quiff: float = float(style["quiff"]) * smoothstep(QUIFF_Z.x, QUIFF_Z.y, rel.z) * (1.0 if absf(rel.x) < 0.07 else 0.0)
	var lift: float = float(style["lift"]) + (QUIFF_LIFT - float(style["lift"])) * quiff
	var stiff: float = float(style["stiff"]) + (QUIFF_STIFF - float(style["stiff"])) * quiff
	var gravity: float = float(style["gravity"]) * (1.0 - QUIFF_HOLD * quiff)
	var direction: Vector3 = (normal * lift + comb.normalized() * (1.0 - lift)).normalized()
	var point: Vector3 = root
	var out := PackedVector3Array([root])
	var own_reach: float = float(style["comb_reach"])
	# A curtain: the front falls from the parting, to the edge of the face on its root's side of it (CURTAIN_LENGTH).
	var curtain: float = float(style["curtain"])
	var bare_front: bool = float(style["fringe"]) <= 0.0 and curtain < 0.5
	var edge: float = FACE_HALF_WIDTH - CURTAIN_COVER * curtain
	var edge_y: float = _head.centre.y + FACE_TOP_FROM_CENTRE + CURTAIN_ABOVE * layer
	var part_x: float = PARTINGS.get(style["flow"], 0.0)
	var part_side: float = 1.0 if rel.x >= part_x else -1.0
	var drop: float = 0.0
	if part_side * part_x <= 0.0:  # a fringe swept over the wide side of the parting (FRINGE_SWEPT)
		edge_y += (float(style["swept_to"]) - FACE_TOP_FROM_CENTRE) * float(style["sweep"])
		drop = float(style["swept_drop"]) * float(style["sweep"])
	var top_volume: float = float(style["top_volume"])
	var parted: bool = String(style["flow"]).begins_with("part")
	var cling: float = float(style["cling"]) * (1.0 - quiff)
	var laid: float = float(style["laid"])
	var outer: float = layer - laid * (1.0 - LAID_OUTER.y) * maxf(layer - LAID_OUTER.x, 0.0)
	var whorl: float = laid * LAID_WHORL if style["flow"] == "crown" else 0.0
	var domed: float = float(style["domed"])
	var dome: float = float(style["dome"]) * lerpf(COIL_DOME_DEEP, 1.0, layer)
	var over: float = 0.0
	var carry: float = float(style.get("frizz_carry", 0.0))
	var push := Vector3.ZERO
	for k in seg:
		var t: float = float(k + 1) / seg
		# A front hair combed aside all along (_strands: so it does not fall over the face) is, once beside the face,
		# combed no further than the cut's: it falls with the others. Combed on, a long hair went on sideways to its
		# tip and stood out diagonally from the side of the head.
		# Over a forehead worn bare, a hair is combed off it wherever it is rooted: one from further back, its comb
		# spent (COMB_OVER), went on forward and hung over the forehead.
		if bare_front and point.z - _head.centre.z > 0.03 and absf(point.x - _head.centre.x) < 0.07:
			reach = maxf(reach, COMB_REACH_MAX)
		if reach > own_reach and absf(point.x - _head.centre.x) > FACE_HALF_WIDTH:
			reach = own_reach
		var drawn: Vector3 = _normal3()
		push = drawn if k == 0 or carry <= 0.0 else push * carry + drawn * sqrt(1.0 - carry * carry)
		var want: Vector3 = direction * stiff + Vector3.DOWN * gravity * (0.4 + 0.6 * t) \
				+ _flow(style["flow"], point, style) * float(style["comb"]) * maxf(0.0, 1.0 - t / reach) \
				* (1.0 - QUIFF_COMB_DELAY * quiff * (1.0 - t)) \
				+ push * float(style["frizz"])
		if curtain > 0.0 and point.z - _head.centre.z > 0.03 and absf(point.x - _head.centre.x) < edge:
			# Over the forehead a curtain's hair falls no steeper than straight to the face's edge: along the skin,
			# and level once it is as low as it may come.
			var to_edge: float = edge - part_side * (point.x - _head.centre.x)
			var room: float = maxf(point.y - edge_y, 0.0) * (1.0 + drop * to_edge / (edge + absf(part_x)))
			var falling: Vector3 = want.normalized()
			var held: float = curtain if -falling.y * to_edge > room * part_side * falling.x else drop
			if held > 0.0:
				var skin: Vector3 = _head.surface(point)[1]
				var along := Vector3(part_side * to_edge, -room, 0.0)
				along -= skin * along.dot(skin)
				want = falling.lerp(along.normalized(), held)
		var previous: Vector3 = point
		point += want.normalized() * step
		var off: float = volume
		if top_volume > 0.0:
			off += top_volume * smoothstep(TOP_VOLUME_FROM, TOP_VOLUME_FULLY, (point - _head.centre).normalized().y)
		if parted:
			var closed: float = _past_parting(point)
			var beside: float = smoothstep(0.0, PART_RISE, absf(point.x - _head.centre.x - part_x))
			var behind: float = PART_BEHIND * smoothstep(-PART_BEHIND_FROM, PART_BEHIND_TO, _head.crown.z - point.z)
			off *= lerpf(PART_FLAT, 1.0, maxf(behind, beside)) * lerpf(layer, 1.0, PART_PILED * closed * (1.0 - beside))
		else:
			off *= outer * (1.0 - whorl * (1.0 - smoothstep(0.0, LAID_RISE, point.distance_to(_head.crown))))
		off = minf(off, ROOT_RISE * step * (k + 1)) + 0.0015
		for _pass in 2:
			point = _clear_of_head(point, off)
		if cling > 0.0:
			var near: Array = _head.surface(point)
			if float(near[0]) > off and float(near[0]) < CLING_REACH:
				point -= (near[1] as Vector3) * ((float(near[0]) - off) * cling)
		if domed > 0.0:
			var near: Array = _head.surface(point)
			var past: float = float(near[0]) - maxf(dome, off)
			if past > 0.0:
				point -= (near[1] as Vector3) \
						* (past * domed * smoothstep(COIL_DOME_UNDER, COIL_DOME_WHOLE, point.y - _head.centre.y))
		if point.y < _head.centre.y - SHOULDER_BELOW and point.distance_to(previous) < step * SHOULDER_STOPS:
			var up: Vector3 = _head.surface(point)[1]
			if over == 0.0:
				over = 1.0 if point.z - _head.centre.z > SHOULDER_Z else -1.0
			var slide := Vector3(0.0, up.y * up.y - 1.0 - SHOULDER_OVER.y, up.y * up.z + over * SHOULDER_OVER.x)
			point = previous + slide.normalized() * step
			for _pass in 2:
				point = _clear_of_head(point, off)
		direction = (point - previous).normalized()
		out.append(point)
	var under: float = _head.centre.y - LANDING_BELOW
	for _round in LANDING_ROUNDS:
		for i in range(1, seg):
			if out[i].y < under:
				out[i] = _clear_of_head(out[i] * 0.5 + (out[i - 1] + out[i + 1]) * 0.25, clear)
	return out


## [param strand] as [param count] points: on the smooth curve through its own (Catmull-Rom, its ends carried on
## straight), evenly along them; itself when it has that many.
static func _smoothed(strand: PackedVector3Array, count: int) -> PackedVector3Array:
	var n: int = strand.size()
	if count == n or n < 2:
		return strand
	var out := PackedVector3Array()
	out.resize(count)
	for j in count:
		var at: float = float(j) * float(n - 1) / float(count - 1)
		var i: int = mini(int(at), n - 2)
		var t: float = at - float(i)
		var p1: Vector3 = strand[i]
		var p2: Vector3 = strand[i + 1]
		var p0: Vector3 = strand[i - 1] if i > 0 else p1 * 2.0 - p2
		var p3: Vector3 = strand[i + 2] if i + 2 < n else p2 * 2.0 - p1
		out[j] = (p1 * 2.0 + (p2 - p0) * t + (p0 * 2.0 - p1 * 5.0 + p2 * 4.0 - p3) * (t * t)
				+ (p1 * 3.0 - p0 - p2 * 3.0 + p3) * (t * t * t)) * 0.5
	out[0] = strand[0]
	out[count - 1] = strand[n - 1]
	return out


## [param strand] cut at its point [param last]: as many points, evenly along what is left of it. Left where they
## were with the rest heaped on the cut, a fringe's hairs kept most of their points at their tip: what goes by a
## hair's points (how it moves, how much shorter the hairs around it are) took all the hair for its root -- a fringe
## stiff as a comb in the wind with a tick at its very tip, every lock cut square.
static func _cut_at(strand: PackedVector3Array, last: int) -> PackedVector3Array:
	var n: int = strand.size()
	var out := PackedVector3Array()
	out.resize(n)
	var arcs := PackedFloat64Array()
	arcs.resize(last + 1)
	var total: float = 0.0
	for i in range(1, last + 1):
		total += strand[i].distance_to(strand[i - 1])
		arcs[i] = total
	if total <= 0.0:
		out.fill(strand[0])
		return out
	var seg: int = 1
	for j in n:
		var at: float = total * j / (n - 1)
		while seg < last and arcs[seg] < at:
			seg += 1
		var span: float = arcs[seg] - arcs[seg - 1]
		out[j] = strand[seg - 1].lerp(strand[seg], (at - arcs[seg - 1]) / span if span > 0.0 else 0.0)
	out[0] = strand[0]
	out[n - 1] = strand[last]
	return out


## A strand wound around its own path: a helix opening from the root (groom.curl). What it winds around is
## carried from one point to the next (the last one's, set square to the path again): taken at each point from the
## path and the vertical, it spun round wherever a hair hangs or stands straight -- corners in every curl.
func _curl(strand: PackedVector3Array, style: Dictionary, clear: float) -> PackedVector3Array:
	var n: int = strand.size()
	var together: float = float(style.get("curl_together", 0.0))
	var phase: float = _range(0.0, TAU) * (1.0 - together)
	var turns: float = TAU / float(style["pitch"]) * lerpf(_range(0.8, 1.25), 1.0, together)
	var radius_scale: float = float(style["curl"]) * _range(0.6, 1.3)
	var out := PackedVector3Array(strand)
	var arc: float = 0.0
	var side := Vector3.ZERO
	for k in range(1, n):
		arc += strand[k].distance_to(strand[k - 1])
		var tangent: Vector3 = (strand[mini(k + 1, n - 1)] - strand[k - 1]).normalized()
		var across: Vector3 = side - tangent * side.dot(tangent)
		side = across.normalized() if across.length_squared() > 1e-12 else tangent.cross(Vector3(0.001, 1.001, 0.001)).normalized()
		var e2: Vector3 = tangent.cross(side)
		# Where the wave is at this point: by the hair's own length to it, or by the place (CURL_TOGETHER).
		var at: Vector3 = strand[k] - _head.centre
		var lock: float = (_lock_wave(at.x * CURL_LOCKS.x) + _lock_wave(at.z * CURL_LOCKS.y + 0.3)) * 0.5
		var placed: float = strand[k].distance_to(_head.crown) + lock * CURL_LOCKS.z * float(style["pitch"])
		var along: float = lerpf(arc, placed, together)
		var angle: float = along * turns + phase
		var radius: float = radius_scale * smoothstep(0.0, 0.03, arc)
		out[k] = _clear_of_head(strand[k] + side * cos(angle) * radius + e2 * sin(angle) * radius, clear * 0.5)
	return out


## A smooth wave of period 1 between 0 and 1 (no sine: the twins must agree to the last bit).
static func _lock_wave(u: float) -> float:
	var s: float = absf(fposmod(u, 1.0) * 2.0 - 1.0)
	return s * s * (3.0 - 2.0 * s)


## The hair past its tie: a tail hanging from it or a bun wound around it (groom.gathered): [strands].
func _gathered(style: Dictionary, n: int) -> Array:
	var tie: Vector3 = _head.centre + _tie_point(style["tie"])
	var outward: Vector3 = (tie - _head.centre).normalized()
	var strands: Array = []
	if style["tie"] == HairCut.Tie.PONYTAIL:
		return [_ponytail(style, n, tie, outward)]
	if style["tie"] == HairCut.Tie.TOP_BUN:
		return [_top_bun(style, n, tie, outward)]
	var radius: float = style["bun"]
	var centre: Vector3 = tie + outward * radius * 0.6
	for _s in 400:
		var axis: Vector3 = (outward + _normal3() * 0.35).normalized()
		var e1: Vector3 = axis.cross(_normal3()).normalized()
		var e2: Vector3 = axis.cross(e1)
		var shift: float = _range(-0.75, 0.75) * radius
		var ring: float = sqrt(maxf(radius * radius - shift * shift, 1e-8)) * _range(0.95, 1.08)
		var start: float = _range(0.0, TAU)
		var sweep: float = _range(1.6, 3.2)
		var strand := PackedVector3Array()
		for k in n:
			var angle: float = start + sweep * float(k) / (n - 1)
			strand.append(_clear_of_head(centre + axis * shift + e1 * cos(angle) * ring + e2 * sin(angle) * ring, 0.003))
		strands.append(strand)
	return [strands]


## [param strand], combed towards a tie, as far as where it comes nearest to it: grown on, it went round and round it, and
## the hair of the whole head stood there in a knot.
static func _to_tie(strand: PackedVector3Array, tie: Vector3) -> PackedVector3Array:
	var least: float = strand[strand.size() - 1].distance_squared_to(tie)
	var at: int = -1
	var end := Vector3.ZERO
	for k in strand.size() - 1:
		var along: Vector3 = strand[k + 1] - strand[k]
		var q: Vector3 = strand[k] + along * clampf((tie - strand[k]).dot(along) / maxf(along.length_squared(), 1e-12), 0.0, 1.0)
		var d: float = q.distance_squared_to(tie)
		if d < least:
			least = d
			at = k
			end = q
	if at < 0:  # (evenly along it as well: whether its end is the nearest point or a hair before it is a matter of rounding)
		return _cut_at(strand, strand.size() - 1)
	var out := PackedVector3Array(strand)
	out[at + 1] = end
	return _cut_at(out, at + 1)


## A ponytail's hairs: a sheaf round a line that leaves the tie and falls, gathered at the tie, fullest past it and thinning
## out to its tip. The first TAIL_WRAP go round its base, over the band. Coils stand round the tie in a ball (PUFF).
func _ponytail(style: Dictionary, n: int, tie: Vector3, outward: Vector3) -> Array:
	var tail: float = style["tail"]
	var wide: float = style["tail_wide"]
	var puff: float = style["puff"]
	var ball: float = style["puff_wide"]
	var step: float = tail * TAIL_ENDS_TO / TAIL_LINE
	var keep: float = TAIL_BENDS / (TAIL_BENDS + step)
	var direction: Vector3 = (outward * 0.9 + Vector3(0.0, 0.25, 0.0)).normalized()
	var line := PackedVector3Array([_clear_of_head(tie, TAIL_TIED)])
	for k in TAIL_LINE:
		direction = (direction * keep + Vector3.DOWN * (1.0 - keep)).normalized()
		var next: Vector3 = _clear_of_head(line[k] + direction * step, _tail_wide(TAIL_ENDS_TO * (k + 1) / TAIL_LINE, wide) * 0.8)
		direction = (next - line[k]).normalized()
		line.append(next)
	var strands: Array = []
	for s in TAIL_HAIRS:
		var wrap: bool = s < TAIL_WRAP
		var angle: float = _range(0.0, TAU)
		var out_by: float = sqrt(_uniform())
		var ends: float = TAIL_ENDS_FROM + (TAIL_ENDS_TO - TAIL_ENDS_FROM) * sqrt(_uniform())
		var turn: float = _range(-0.7, 0.7)
		var stray: Vector3 = _normal3()
		# Its way out of the tie in a puff, as far as the ball's surface.
		var way: Vector3 = (outward * 0.5 + stray * 0.6).normalized()
		var towards: float = way.dot(outward) * ball * PUFF_OUT
		var reach: float = (towards + sqrt(maxf(towards * towards + ball * ball * (1.0 - PUFF_OUT * PUFF_OUT), 0.0))) * (0.8 + 0.2 * out_by)
		var strand := PackedVector3Array()
		for k in n:
			var u: float = float(k) / (n - 1)
			var t: float = out_by * TAIL_BAND / tail if wrap else ends * u
			var at: float = t / TAIL_ENDS_TO * TAIL_LINE
			var i: int = mini(int(at), TAIL_LINE - 1)
			var across: Vector3 = (line[i + 1] - line[i]).normalized().cross(Vector3.RIGHT).normalized()
			var a: float = angle + (TAIL_BAND_ROUND * u if wrap else turn * t)
			var r: float = TAIL_BAND_OUT if wrap else out_by * _tail_wide(t, wide)
			var p: Vector3 = line[i] + (line[i + 1] - line[i]) * (at - i) + (Vector3.RIGHT * cos(a) + across * sin(a)) * r
			if not wrap:
				p += stray * (TAIL_STRAY * t)
				p += (line[0] + way * (reach * u) - p) * puff
			strand.append(_clear_of_head(p, 0.003))
		strands.append(strand)
	return strands


## Half as wide as a ponytail is (m), [param t] of its length from the tie, [param wide] where it is fullest.
static func _tail_wide(t: float, wide: float) -> float:
	return (TAIL_TIED + (wide - TAIL_TIED) * smoothstep(0.0, TAIL_FULL, t)) * (1.0 - TAIL_THIN * smoothstep(TAIL_FULL, TAIL_ENDS_TO, t))


## A top bun's hairs: each spirals round a flattened ring on the tie (a twisted coil). Messy with the flyaways: a
## coil of uneven thickness, loops standing out of it, ends escaping.
func _top_bun(style: Dictionary, n: int, tie: Vector3, outward: Vector3) -> Array:
	var radius: float = style["bun"]
	var mess: float = float(style["flyaways"])
	var e1: Vector3 = outward.cross(Vector3(0.0, 0.0, 1.0)).normalized()
	var e2: Vector3 = outward.cross(e1)
	var ring: float = radius * TOP_BUN_RING
	var coil: float = radius * TOP_BUN_COIL
	var centre: Vector3 = tie + outward * coil * 0.9
	var strands: Array = []
	for _s in TOP_BUN_HAIRS:
		var u0: float = _range(0.0, TAU)
		var sweep: float = _range(1.5, 3.5)
		var v0: float = _range(0.0, TAU)
		var twist: float = _range(1.5, 3.0)
		var thick: float = _range(1.0 - 0.15 * mess, 1.0 + 0.2 * mess)
		var loop: float = _range(1.3, 1.6) if _uniform() < 0.04 + 0.08 * mess else 1.0
		var end: float = _range(0.3, 0.8) * radius if _uniform() < 0.03 + 0.1 * mess else 0.0
		var strand := PackedVector3Array()
		for k in n:
			var t: float = float(k) / (n - 1)
			var u: float = u0 + sweep * t
			var v: float = v0 + twist * sweep * t
			var r: float = coil * thick * (1.0 + (loop - 1.0) * sin(PI * t))
			var around: Vector3 = e1 * cos(u) + e2 * sin(u)
			var p: Vector3 = centre + around * (ring + r * cos(v)) + outward * (r * sin(v) * TOP_BUN_FLAT)
			if end > 0.0 and t > 0.7:
				p += (around * 0.7 + outward * 0.3).normalized() * end * ((t - 0.7) / 0.3)
			p += _normal3() * (0.0015 * mess)
			strand.append(_clear_of_head(p, 0.003))
		strands.append(strand)
	return strands


## The 3 scalp vertices (compact ids) nearest [param p].
func _nearest_scalp(p: Vector3) -> Array:
	var best: Array = [[INF, 0], [INF, 0], [INF, 0]]
	for v in _head.scalp_vertex.size():
		var d: float = p.distance_squared_to(_head.scalp_position[v])
		if d < best[2][0]:
			best[2] = [d, v]
			best.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	return [_head.scalp_vertex[best[0][1]], _head.scalp_vertex[best[1][1]], _head.scalp_vertex[best[2][1]]]


func _strand_asset(cut: HairCut, points: PackedVector3Array, n: int, colours: PackedColorArray, refs: PackedInt32Array,
		weights: PackedFloat32Array, style: Dictionary, longest: float) -> HumanAssetData:
	var count: int = colours.size()
	# Any first share of the guides is a fair sample (the hairs' levels of detail are prefixes).
	var order: Array[int] = []
	order.resize(count)
	for k in count:
		order[k] = k
	for k in range(count - 1, 0, -1):
		var j: int = int(_uniform() * (k + 1))
		var tmp: int = order[k]
		order[k] = order[j]
		order[j] = tmp
	var out_points := PackedVector3Array()
	var out_colours := PackedColorArray()
	var out_refs := PackedInt32Array()
	var out_weights := PackedFloat32Array()
	var out_offsets := PackedVector3Array()
	for k in order:
		out_points.append_array(points.slice(k * n, (k + 1) * n))
		out_colours.append(colours[k])
		out_refs.append_array(refs.slice(k * 3, k * 3 + 3))
		out_weights.append_array(weights.slice(k * 3, k * 3 + 3))
		var root: Vector3 = points[k * n]
		var bound: Vector3 = Vector3.ZERO
		for j in 3:
			bound += _bank_point(refs[k * 3 + j]) * weights[k * 3 + j]
		out_offsets.append(root - bound)
	return _wrap(cut, out_points, n, out_colours, out_refs, out_weights, out_offsets, style, longest)


## The strands' asset (guides already shuffled).
func _wrap(cut: HairCut, points: PackedVector3Array, n: int, colours: PackedColorArray, refs: PackedInt32Array,
		weights: PackedFloat32Array, offsets: PackedVector3Array, style: Dictionary, longest: float = -1.0) -> HumanAssetData:
	if longest < 0.0:
		longest = maxf(float(style["top"]), float(style["side"])) * 1.1
		if cut.tie == HairCut.Tie.PONYTAIL:
			longest = maxf(longest, float(style["tail"]) * 1.05)
		if float(style["flyaways"]) > 0.0:
			longest = maxf(longest, float(style["loose_len"]) * 1.05)
	var asset := HumanAssetData.new()
	asset.kind = &"hair"
	asset.part = 1
	asset.id = StringName("cut_" + cut.key())
	asset.gender = &"any"
	asset.style = &"strands"
	asset.strand_size = n
	asset.scale_pairs = PackedInt32Array([-1, -1, -1, -1, -1, -1])
	asset.scale_ref = PackedFloat32Array([1.0, 1.0, 1.0])
	asset.strand_points = points
	asset.color = colours
	asset.refs = refs
	asset.weights = weights
	asset.offsets = offsets
	asset.strand_params = {"children": 5, "clump": style["clump"], "clump_tip": style["clump_tip"],
			"frizz": style["kind_frizz"], "longest": longest, "centre": [_head.centre.x, _head.centre.y, _head.centre.z]}
	asset.strand_free = _free_from(cut, points, n, colours, weights)
	return asset


## Per guide, from how far along it the hair may move (HumanAssetData.strand_free): a loose cut's hairs past the
## shaders' fixed length; a fringe's near its root (it is short, unless swept); of a tied cut, the tail and the bun just past
## the tie (their guides are rooted on it, weighted a third to each of the 3 scalp vertices nearest it), the hairs round a
## tail's base (R = 0) not at all, its flyaways (R = 1, rooted on the scalp) like a loose cut's, the scalp's hairs never
## (gathered to the tie).
func _free_from(cut: HairCut, points: PackedVector3Array, n: int, colours: PackedColorArray,
		weights: PackedFloat32Array) -> PackedFloat32Array:
	var free := PackedFloat32Array()
	free.resize(colours.size())
	var hung: bool = cut.fringe >= 0.02 and float(style_of(cut)["sweep"]) < 0.5
	for k in free.size():
		var on_tie: bool = absf(weights[k * 3] - 1.0 / 3.0) < 1e-5 and absf(weights[k * 3 + 1] - 1.0 / 3.0) < 1e-5
		var rel: Vector3 = points[k * n] - _head.centre
		if cut.tie != HairCut.Tie.LOOSE and on_tie:
			free[k] = HairMotionBinding.BUN_FIXED
			if cut.tie == HairCut.Tie.PONYTAIL:
				free[k] = HairMotionBinding.TAIL_FIXED if colours[k].r > 0.5 else HairMotionBinding.WRAP_FIXED
		elif cut.tie == HairCut.Tie.LOOSE or colours[k].r > 0.5:
			var fringe: bool = hung and rel.z > FRINGE_FROM and absf(rel.x) < 0.06
			free[k] = HairMotionBinding.FRINGE_FIXED if fringe else HairMotionBinding.GLOBAL_FIXED
		else:
			free[k] = HairMotionBinding.RIGID
	return free


## A scalp vertex's neutral position by its compact id.
func _bank_point(compact: int) -> Vector3:
	var at: int = _head.scalp_vertex.bsearch(compact)
	return _head.scalp_position[at] if at < _head.scalp_vertex.size() and _head.scalp_vertex[at] == compact else Vector3.ZERO


## How long the hair of [param style] is (m) where the scalp is [param rel] from the skull's centre, before what the front, a
## fringe and chance make of it: the top's over the head, the sides' below, one becoming the other in between.
static func _length_at(rel: Vector3, part: int, style: Dictionary) -> float:
	var height: float = clampf(rel.normalized().y, 0.0, 1.0)
	var on_top: float = smoothstep(0.25, 0.85, height)
	if part == HairCut.Part.CREST:  # only the middle strip is long
		on_top = smoothstep(0.66, 0.74, height) * smoothstep(0.04, 0.03, absf(rel.x))
	else:
		var fade: float = pow(clampf((asin(height) - FADE_FROM) / (FADE_TO - FADE_FROM), 0.0, 1.0), FADE_CURVE)
		var side: float = style["side"]
		on_top = lerpf(fade, on_top, smoothstep(FADED_SIDES_FROM, FADED_SIDES_TO, side))
		on_top = lerpf(on_top, fade, smoothstep(FADED_BEHIND.x, FADED_BEHIND.y, -rel.z) * (1.0 - smoothstep(FADED_BACK.x, FADED_BACK.y, side)))
	return float(style["side"]) + (float(style["top"]) - float(style["side"])) * on_top


## The shell: the scalp's triangles where hair grows, half a millimetre over the skin, drawn as the scalp seen through the
## hairs (human_hair_scalp.gdshader): a shade fading out over the whole hairline, and the lighter the shorter the hair is
## there. A buzz cut and shaved sides are that shade alone but from close by (HairPortrait). They were layers of dots, one
## a hair: smaller than a pixel from three metres, a few black specks on a bare skin.
func _shell(cut: HairCut, style: Dictionary, density: PackedFloat32Array) -> HumanAssetData:
	# (Coily hair closes over its parting, and a fringe cut straight covers the parting's end.)
	var parting: Vector2 = parting_of(style, _head) if float(style["coily"]) < 0.5 and not cut.shell_only() else Vector2.INF
	var parted_to: float = FRINGE_FALLS.x if float(style["fringe"]) > 0.0 and float(style["sweep"]) < 0.5 else INF
	var asset := HumanAssetData.new()
	asset.kind = &"hair"
	asset.part = 0
	asset.id = StringName("cut_" + cut.key())
	asset.gender = &"any"
	asset.style = &"scalp"
	asset.albedo = load("res://assets/_universe/characters/human/hair/hair_shell.png")
	asset.scale_pairs = PackedInt32Array([-1, -1, -1, -1, -1, -1])
	asset.scale_ref = PackedFloat32Array([1.0, 1.0, 1.0])
	for r in _head.shell_vertex.size():
		var v: int = _head.shell_vertex[r]
		var compact: int = _head.scalp_vertex[v]
		var at: Vector3 = _head.scalp_position[v] - _head.centre
		var along: float = minf(at.z - parting.y, parted_to - at.z)
		asset.refs.append_array([compact, compact, compact])
		asset.weights.append_array([1.0, 0.0, 0.0])
		asset.offsets.append(_head.scalp_normal[v] * 0.0005)
		asset.vertex.append(r)
		# In metres over the scalp, round from its top: the skin's own square is four times narrower behind the head.
		var round_it := Vector2(at.x, at.z)
		asset.uv.append(round_it.normalized() * atan2(round_it.length(), at.y) * SCALP_RADIUS)
		asset.tangent.append_array(_head.shell_tangent.slice(r * 4, r * 4 + 4))
		asset.bones.append_array([_head.head_bone, 0, 0, 0])
		asset.bone_weights.append_array([1.0, 0.0, 0.0, 0.0])
		asset.color.append(Color(clampf(0.5 + 0.5 * (at.x - parting.x) / PART_TOLD.x, 0.0, 1.0),
				clampf((along / PART_TOLD.y + 0.125) / 1.125, 0.0, 1.0),
				1.0 - exp(-_length_at(at, cut.part, style) / HIDES_OVER), density[v]))
	# Only the triangles where some hair grows.
	for t in _head.shell_index.size() / 3:
		var any: bool = false
		for j in 3:
			any = any or density[_head.shell_vertex[_head.shell_index[t * 3 + j]]] > 0.004
		if any:
			asset.index.append_array(_head.shell_index.slice(t * 3, t * 3 + 3))
	return asset
