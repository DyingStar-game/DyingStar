class_name PhotoBrows
extends RefCounted

## The eyebrows of a front photo (the photo-to-character, no Python): how heavy the band of hairs is at its head (by
## the nose), its body and its tail, measured as the face survey measured FFHQ's (tools/character/face_survey/
## brow_measure.py), and how dark it is against the skin, then matched to the catalogue's eyebrow style and to the
## shade whose own renders measure the nearest (STYLE_MASS, STYLE_DEPTH, SHADE_*: look_for). Left at the base's,
## every face read from a photo wore the first style, the heaviest at the head: heavier there than nine women in ten
## (FFHQ, 84 women: 0.109 at their 90th percentile, the style as much).
##
## MediaPipe's brow landmarks only say where a brow is: the band is found again on the pixels. At each station the
## light is read down a line across the brow, from the forehead to the lid; the skin's light under the hairs is
## taken as the line between the forehead's and the lid's, and the brow is how far the light falls under it, summed
## down the line, over the distance between the pupils: what the eye reads as how heavy a brow is, whether a dark
## line or a pale band.

## Upper and lower edge of each brow, from its tail to its head (MediaPipe face mesh).
const BROWS: Array = [
	[[70, 63, 105, 66, 107], [46, 53, 52, 65, 55]],
	[[300, 293, 334, 296, 336], [276, 283, 282, 295, 285]],
]
## Where a brow is read, along it from its head (0) to its tail (1), and where how thick it is.
const STATIONS: Array[float] = [0.2, 0.5, 0.8]
const THICK_AT: Array[float] = [0.25, 0.35, 0.45, 0.55, 0.65, 0.75, 0.85]
## Half the length of the line read across the brow, and half the width of the strip averaged along it, in
## distances between the pupils.
const REACH: float = 0.15
const HALF_WIDTH: float = 0.02
## The share of a line's rows, the darkest, whose mean is the band's depth: one row alone is a single hair's shadow.
const DEPTH_ROWS: float = 0.12
## A band no darker than this against the skin, 0..1, has no edges to measure, nor a middle.
const THICK_DEPTH: float = 0.25
## The band's section, the mean of those at THICK_AT each laid on its own middle: from this far over it to this far under it, by such
## steps (distances between the pupils), as the logarithm of the light that is left, no lower than this one. One line of pixels alone
## stops at the first gap between two hairs: a photo's brow, softer, then measured a quarter thicker than the same one drawn.
const SECTION: float = 0.12
const SECTION_STEP: float = 0.005
const DARKEST_LOG: float = 2.5
## No brow's hairs are further than this from where the landmarks have them (distances between the pupils): something else was read.
const MOST_OFF: float = 0.075
## What is read this near under the head's hair, or in it, is that hair's edge and no brow (distances between the pupils: 2.5 mm).
const UNDER_HAIR: float = 0.04
## Where a brow's line is read (line()), from its tail to its head: so far out from the middle of its eye, towards the temple
## (distances between the pupils: 22, 16, 8, 0 and -9 mm), and the corners of the eyes it is measured from. The same places on a
## photo and on a drawing: the landmarks' own are 2 mm further out (up to 4) on a head of ours, at rest, than on the photo of
## somebody who smiles, and there a brow is lower: our tails, read so, seemed to fall when they did not (2026-12-27). The hairs of
## the head are at least this share as dark as at the fourth, no more than so many times as thick, and no further than this from
## where they are there (distances between the pupils).
const LINE_AT: Array[float] = [0.355, 0.258, 0.129, 0.0, -0.145]
const HEAD_DEPTH: float = 0.3
const HEAD_THICK: float = 1.2
const EDGE_REACH: float = 0.06
const EYES: Array = [[33, 133], [263, 362]]
## The creator's sliders that move a brow's line, and what a weight of one of each adds to it; the line of each style of the catalogue
## over their mean (0 at a tail most faces do not show); both as line() reads them on our own renders (2026-12-27: 16 faces, 8 women and
## 8 men; once its style's is off, a face's line comes out within 0.2 to 0.4 mm of the same).
## To make them again after a change of the brows' assets: tools/character/face_survey/brow_lines.py.
const SLIDERS: Array[String] = ["Eyes_EyebrowsHeight", "Eyes_EyebrowsAngle", "Eyes_EyebrowsDroop", "Eyes_EyebrowsTail"]
const SLIDER_MOVES: Array = [
	[0.0599, 0.0777, 0.0893, 0.0776, 0.0613],
	[0.0013, 0.0004, -0.0001, -0.0095, -0.0494],
	[0.0050, -0.0060, -0.0238, -0.0252, -0.0141],
	[0.0981, 0.0519, 0.0061, -0.0075, -0.0058],
]
const STYLE_LINES: Array = [
	[-0.0097, 0.0012, 0.0085, 0.0124, 0.0043],
	[-0.0236, -0.0132, -0.0135, -0.0081, 0.0044],
	[-0.0151, 0.0020, 0.0084, -0.0118, -0.0043],
	[0.0012, -0.0081, -0.0062, 0.0072, 0.0158],
	[-0.0035, -0.0057, -0.0057, 0.0038, 0.0174],
	[-0.0019, 0.0114, 0.0199, 0.0144, -0.0003],
	[0.0220, -0.0070, -0.0218, -0.0111, 0.0033],
	[-0.0133, -0.0065, 0.0061, 0.0031, 0.0087],
	[0.0038, -0.0027, -0.0039, -0.0059, 0.0075],
	[0.0366, 0.0208, 0.0099, 0.0009, -0.0278],
	[-0.0039, 0.0044, -0.0040, -0.0043, -0.0087],
	[0.0075, 0.0033, 0.0023, -0.0006, -0.0202],
]
## How far off a photo's line is read at each place (3 119 people of FFHQ: half of what the two brows of one differ by), and how far
## each slider is then from what the landmarks made of it, as a rule. The sliders are found one after the other, that many times
## over.
const LINE_SPREADS: Array[float] = [0.018, 0.016, 0.015, 0.012, 0.014]
const SLIDER_SPREADS: Array[float] = [0.25, 0.5, 0.7, 0.45]
const SLIDER_TURNS: int = 24
## How much lower than at rest a smile of 1 has the brows, alike all along them (distances between the pupils): 0.5 mm, 245 people of
## Ava-256 filmed both ways. The keys that explain a smiling photo's landmarks lower them twice as much, and the squint among them tilts
## them, tail up and head down: no smile of theirs does.
const SMILE_LOWERS: float = 0.008
## A brow is followed from its arch to its tail by such steps, the next hairs being looked for no further than this from where the last
## ones lead (distances between the pupils), as long as they are this share as dark as at the arch: they get thin there.
const FOLLOW_STEP: float = 0.016
const FOLLOW_REACH: float = 0.026
const FOLLOW_DEPTH: float = 0.22
## A face smaller than this between the pupils (px) has no brow to read. It was 40: a portrait whose face is 90 px
## high (30 px between the pupils) kept the base's style, the heaviest. On 183 FFHQ photos shrunk to 29 and to 21 px
## between the pupils, the masses still follow the full-size photo's (r = 0.97 and 0.96 at the head, 0.95 at the
## body) and 119 and 120 take the same style, where 144 do at 43 px.
const MIN_PUPILS_PX: float = 18.0
## A photo's light (lit()): how dark the hollows of a face usually are in it over its skin, its darker pupil and its nostrils, x and y
## (hollows(), the median of 6 439 people of FFHQ), and the power of each the light a brow takes goes by, the hair, the sex, the age and
## the origins alike (tools/character/face_survey/brow_light.py): 0.81 deep on the fifth of photos with the darkest hollows, 0.63 on that
## with the lightest, and in a studio lit from all sides, where black brows were read as brown, 0.55 for 0.72. One person photographed
## several times follows the same powers (81 people of NoW, a judge only: 0.15 and 0.09 taken one by one), and is then read an eighth
## nearer to themselves. No further than LIGHT_MOST. The hollows are looked at with so many pixels between the pupils, at the most.
const LIGHT_USUAL := Vector2(0.0188, 0.0643)
const LIGHT_TELLS := Vector2(0.097, 0.066)
const LIGHT_MOST: float = 1.5
const HOLLOWS_PUPILS: float = 80.0
## The skin looked at there, on the cheeks and the forehead, and the nostrils' (MediaPipe's landmarks about them); the pupil within this
## share of the iris; the shares of a hollow's pixels, the darkest, that tell how dark it is.
const LIT_SKIN: Array = [[50, 101, 118, 117, 123], [280, 330, 347, 346, 352], [9, 107, 66, 69, 108, 151, 337, 299, 296, 336]]
const NOSTRILS: Array[int] = [98, 97, 2, 326, 327, 294, 278, 344, 440, 275, 4, 45, 220, 115, 48, 64]
const PUPIL_REACH: float = 0.55
const PUPIL_DARKEST: float = 0.1
const NOSTRILS_DARKEST: float = 0.02
## The catalogue's eyebrow styles as this measure reads them on our own renders (x the head's mass, y the body's,
## z the tail's), on a woman's face and on a man's (a woman's brows are drawn thinner and her brow bone shades them
## less), and how deep each reads (STYLE_DEPTH: a sparse style shows the skin between its hairs): each style drawn on
## plain faces of 22, 28, 34 and 40 years, fair skin, dark hair (eumelanin 0.9), under the creator's light, measure()'s
## means. On our faces of 62 the shade by the nose hides half of a brow's head, which it does on no photo, whatever the
## age (1 178 FFHQ photos: the head weighs the body's at 25 as past 60): they were in the means until 2026-12-24.
## To make them again after a change of the brows' assets or shading, or of the heads (2026-12-29: those sculpted again):
##   godot --path . res://tools/character/face_survey/photo_pairs.tscn -- "--plain=f22:1:22:2;f28:1:28:2;...;m40:0:40:2"
##       --set=<dark hair per name> --sweep=eyebrows:0,1,...,11 --bare --size=1024 --view=0.40 --lift=-0.03 --out=<dir>
##   godot --headless --path . res://tools/character/face_survey/measure_photos.tscn -- --only=brows --list=<fronts.txt> --out=<m.json>
## test_face_photo.gd checks there is one per style.
const STYLE_MASS_FEMALE: Array[Vector3] = [
	Vector3(0.069, 0.085, 0.074), Vector3(0.070, 0.065, 0.046), Vector3(0.082, 0.082, 0.069),
	Vector3(0.082, 0.082, 0.060), Vector3(0.062, 0.090, 0.070), Vector3(0.057, 0.059, 0.039),
	Vector3(0.063, 0.053, 0.035), Vector3(0.085, 0.081, 0.046), Vector3(0.067, 0.057, 0.032),
	Vector3(0.086, 0.061, 0.023), Vector3(0.053, 0.057, 0.045), Vector3(0.094, 0.072, 0.029),
]
const STYLE_MASS_MALE: Array[Vector3] = [
	Vector3(0.081, 0.100, 0.101), Vector3(0.090, 0.080, 0.065), Vector3(0.098, 0.102, 0.091),
	Vector3(0.094, 0.100, 0.084), Vector3(0.075, 0.106, 0.095), Vector3(0.074, 0.077, 0.055),
	Vector3(0.074, 0.069, 0.053), Vector3(0.106, 0.109, 0.068), Vector3(0.089, 0.075, 0.050),
	Vector3(0.099, 0.082, 0.035), Vector3(0.071, 0.071, 0.064), Vector3(0.108, 0.094, 0.043),
]
const STYLE_DEPTH_FEMALE: Array[float] = [0.80, 0.70, 0.79, 0.82, 0.78, 0.65, 0.58, 0.84, 0.66, 0.73, 0.56, 0.79]
const STYLE_DEPTH_MALE: Array[float] = [0.80, 0.71, 0.81, 0.82, 0.77, 0.66, 0.63, 0.85, 0.68, 0.76, 0.64, 0.82]
## What a brow of each shade keeps of a dark one's depth and of its mass (CharacterAppearance.brow_shade 1 ..
## BROW_SHADES; 1 = the tables' dark hair): the styles 0 and 3 drawn in every shade on the faces of 28 and 40 years, over
## the same at the tables' hair (the same commands, --sweep=brow_shade:1,...,15,0). Under FIRST_SHADE a brow is as
## light as the skin and reads as nothing, or as its own shadow: those shades are not read.
const SHADE_DEPTH: Array[float] = [0.49, 0.37, 0.37, 0.43, 0.51, 0.60, 0.69, 0.76, 0.83, 0.88, 0.93, 0.96, 0.99, 1.01, 1.02]
const SHADE_MASS: Array[float] = [0.35, 0.22, 0.24, 0.34, 0.46, 0.57, 0.67, 0.75, 0.82, 0.88, 0.92, 0.96, 0.99, 1.01, 1.02]
const FIRST_SHADE: int = 3
## What a brow keeps of its mass (x its head, y its body, z its tail) and of its depth (w) with these of its hairs
## (CharacterAppearance.brow_density): the styles 0, 3, 6 and 9 drawn so on the same eight faces, over the same whole.
const DENSITIES: Array[float] = [0.25, 0.5, 0.75, 1.0]
const DENSITY_SHARE: Array[Vector4] = [Vector4(0.54, 0.2, 0.28, 0.49), Vector4(0.56, 0.53, 0.57, 0.64), Vector4(0.75, 0.79, 0.81, 0.82),
		Vector4(1.0, 1.0, 1.0, 1.0)]
## How thick our brows read (measure()'s "thick") at these of CharacterAppearance.brow_thickness, a woman's and a man's, and what they
## then weigh over those as thick as usual (x the head, y the body, z the tail), drawn so in the same styles on the same faces.
const THICKNESSES: Array[float] = [0.0, 0.25, 0.5, 0.75, 1.0]
const THICK_FEMALE: Array[float] = [0.037, 0.053, 0.075, 0.100, 0.118]
const THICK_MALE: Array[float] = [0.049, 0.070, 0.095, 0.115, 0.127]
const THICK_MASS: Array[Vector3] = [Vector3(0.74, 0.54, 0.62), Vector3(0.84, 0.74, 0.79), Vector3.ONE, Vector3(1.17, 1.28, 1.21),
	Vector3(1.31, 1.50, 1.32)]
## A brow is read whole unless one that lacks hairs reads this much nearer the photo, times the square of what it lacks: a few missing are
## usual, three in four hardly ever. Read by how dark they are alone, the pale and full brows of fair and grey men came out bare.
const WHOLE_GAIN: float = 2.4
## What a mass (the head's, the body's, the tail's) and a depth are read to (their weight, one over each squared): the
## spread of the same style from one face to the next.
const MASS_SPREAD := Vector3(0.015, 0.015, 0.02)
const DEPTH_SPREAD: float = 0.08
const THICK_SPREAD: float = 0.008
const SPREADS: Dictionary = {"head": MASS_SPREAD.x, "body": MASS_SPREAD.y, "tail": MASS_SPREAD.z, "depth": DEPTH_SPREAD,
	"thick": THICK_SPREAD}
## The brows keep the hair's colour unless a shade of their own reads this much nearer the photo (in those spreads,
## squared, a measure): of 166 FFHQ faces of light skin, 2 in 5 then take their own, nearly all darker than the hair,
## by 4 shades at the median -- a blonde's brown brows, which drawn in her hair's colour were white.
const OWN_SHADE_GAIN: float = 1.5
## The same once brows were drawn on its face, which tell how any reads there three times nearer: a blonde's brown brows stayed as pale as
## her hair on two of five photos of her, 0.34 deep for 0.50 (2026-12-29).
const OWN_SHADE_SEEN: float = 0.5
## A brow's own pigment is no lighter than the hair's by more than PALER_MOST (eumelanin), and under dark hair no lighter than a dark
## blond's (PALEST_UNDER_DARK). It is told by how dark it lies on the skin, not by its colour: with no such limit, 7 people in 136 had a
## blonde's brows, cream, under brown, black or grey hair (2026-12-27).
const PALER_MOST: float = 0.4
const PALEST_UNDER_DARK: float = 0.42
## What a measure the photo has and a character drawn does not -- a fringe over its brows -- counts for in gap_of(), in spreads: taken
## for no gap at all, the picture that hid its brows was the nearest for good, and they were never put right.
const HIDDEN: float = 2.0
## The median brow of FFHQ's 2 744 women and 3 388 men (measure()'s).
const MEDIAN_FEMALE: Dictionary = {"head": 0.079, "body": 0.066, "tail": 0.036, "depth": 0.69}
const MEDIAN_MALE: Dictionary = {"head": 0.090, "body": 0.086, "tail": 0.057, "depth": 0.74}
## The least pigment (eumelanin) of the coloured hairs left among the white ones of greying brows (greyed): on a head gone white the hair's
## own is no longer told.
const UNDER_WHITE: float = 0.6
## The brows of a photo that shows none (a fringe or a hat over them, no light), of the hair's colour: those that read the nearest both
## medians (the first of the catalogue, which a new character has, has a tail heavier than nine women's in ten).
const USUAL: Dictionary = {"style": 1, "shade": 0, "density": 1.0, "thickness": 0.55}


## What the light does down one line across a brow: from the forehead's skin to the lid's, how far it falls under theirs at each row.
class Band:
	extends RefCounted

	var _falls := PackedFloat32Array()  # 0 (the skin's light) .. 1 (none)
	var _step: float = 0.0  # from one row to the next (distances between the pupils)

	## The one at [param centre] (px) of [param img], [param pupils] being the distance between them (px); null when the line leaves the
	## photo, a fringe hangs over the brow or there is no light.
	static func across(img: Image, centre: Vector2, pupils: float) -> Band:
		var n: int = maxi(int(REACH * pupils * 2.0), 8)
		var half: int = maxi(int(HALF_WIDTH * pupils), 1)
		var x0: int = roundi(centre.x) - half
		var x1: int = roundi(centre.x) + half
		var first: int = roundi(centre.y - REACH * pupils)
		var last: int = roundi(centre.y + REACH * pupils)
		if first < 0 or last >= img.get_height() or x0 < 0 or x1 >= img.get_width():
			return null
		var raw := PackedFloat32Array()
		raw.resize(n)
		for i in n:
			var y: int = roundi(centre.y + lerpf(-REACH, REACH, i / float(n - 1)) * pupils)
			var sum := 0.0
			for x in range(x0, x1 + 1):
				var c: Color = img.get_pixel(x, y).srgb_to_linear()
				sum += 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			raw[i] = sum / float(x1 - x0 + 1)
		var profile := PackedFloat32Array()
		profile.resize(n)
		for i in n:
			profile[i] = (raw[maxi(i - 1, 0)] + raw[i] + raw[mini(i + 1, n - 1)]) / 3.0
		var skin: int = maxi(int(n / 7.0), 1)
		var top: float = PhotoBrows._median(profile.slice(0, skin))
		var bottom: float = PhotoBrows._median(profile.slice(n - skin))
		if top < 0.5 * bottom or minf(top, bottom) < 1e-3:
			return null
		var out := Band.new()
		out._step = 2.0 * REACH / float(n - 1)
		for i in range(skin, n - skin):
			out._falls.append(clampf(1.0 - profile[i] / lerpf(top, bottom, i / float(n - 1)), 0.0, 1.0))
		return out

	## The same as an ordinary light would show it: the light it takes, as a logarithm, times [param lit] (PhotoBrows.lit()).
	func under(lit: float) -> Band:
		for i in _falls.size():
			_falls[i] = 1.0 - pow(1.0 - _falls[i], lit)
		return self

	## How heavy it is: how far the light falls, summed down the line.
	func mass() -> float:
		var total := 0.0
		for fall in _falls:
			total += fall
		return total * _step

	## How far the middle of its hairs is under (+) or over the line's, no further than [param reach], and how dark they are there: x, y.
	func near(reach: float) -> Vector2:
		var centre: float = 0.5 * (_falls.size() - 1)
		var most: int = -1
		for i in range(maxi(ceili(centre - reach / _step), 0), mini(floori(centre + reach / _step), _falls.size() - 1) + 1):
			if most < 0 or _falls[i] > _falls[most]:
				most = i
		return Vector2((_middle_row(most) - centre) * _step, _falls[most]) if most >= 0 else Vector2.ZERO

	## How far the light falls at its darkest: DEPTH_ROWS of the rows, their mean.
	func depth() -> float:
		var sorted: PackedFloat32Array = _falls.duplicate()
		sorted.sort()
		var deepest: int = clampi(roundi(sorted.size() * DEPTH_ROWS), 1, sorted.size())
		var deep := 0.0
		for i in deepest:
			deep += sorted[sorted.size() - 1 - i]
		return deep / deepest

	## How far the middle of its hairs is under (+) or over the line's: the mean of the rows about the darkest that are at least half as
	## dark, each counting as it is.
	func off() -> float:
		return (_middle_row() - 0.5 * (_falls.size() - 1)) * _step

	## Where the band of hairs about [param at] is that is the darkest: its upper edge, where the light has fallen by half as far (how far
	## under the line's middle, + lower), and how thick it is from there to where the light is back (INF when it is not): x, y. NAN when
	## there is none there, [param least] dark.
	func edges(at: float, least: float) -> Vector2:
		var centre: float = 0.5 * (_falls.size() - 1)
		var most: int = -1
		var last: int = mini(floori(centre + (at + EDGE_REACH) / _step), _falls.size() - 1)
		for i in range(maxi(ceili(centre + (at - EDGE_REACH) / _step), 0), last + 1):
			if most < 0 or _falls[i] > _falls[most]:
				most = i
		if most < 0 or _falls[most] < least:
			return Vector2(NAN, NAN)
		var half: float = 0.5 * _falls[most]
		var ends: Array[float] = [-INF, INF]
		for way: int in [-1, 1]:
			var i: int = most
			while i + way >= 0 and i + way < _falls.size():
				if _falls[i + way] < half:
					ends[(way + 1) >> 1] = i + way * (_falls[i] - half) / (_falls[i] - _falls[i + way])
					break
				i += way
		return Vector2((ends[0] - centre) * _step, (ends[1] - ends[0]) * _step) if is_finite(ends[0]) else Vector2(NAN, NAN)

	## Adds it, as the logarithm of the light that is left, to a brow's [param section] (SECTION), its middle on the section's.
	func add_to(section: PackedFloat32Array) -> void:
		var middle: float = _middle_row()
		for i in section.size():
			var at: float = middle + (i * SECTION_STEP - SECTION) / _step
			if at >= 0.0 and at <= _falls.size() - 1:
				var row: int = mini(int(at), _falls.size() - 2)
				section[i] += minf(-log(1.0 - minf(lerpf(_falls[row], _falls[row + 1], at - row), 0.999)), DARKEST_LOG)

	func _middle_row(most: int = PhotoBrows._most(_falls)) -> float:
		var sum: float = _falls[most] * most
		var count: float = _falls[most]
		for way: int in [-1, 1]:
			var i: int = most + way
			while i >= 0 and i < _falls.size() and _falls[i] >= 0.5 * _falls[most]:
				sum += _falls[i] * i
				count += _falls[i]
				i += way
		return sum / count if count > 0.0 else 0.5 * (_falls.size() - 1)


## The brows of a photo ([param image], FaceDetectNative.Detect's [param detection]): { "head", "body", "tail": the
## band's mass at each station, the two brows' mean (-1 where neither could be read: a fringe over it, no light),
## "depth": how far the light falls at the band's darkest, 0 (the skin's) .. 1 (black), the mean of the head's and the
## body's (-1 when neither was read): the brows' colour against the skin's, where the mass is their colour times their
## height, "thick": that height, where they are at least half as dark as at their darkest (distances between the pupils; -1 when it was
## not read) }, {} without a face large enough. [param lit]: the photo's (lit()), for the brows it would show under an ordinary light; a
## drawing of ours is taken as it is, as the tables below were.
static func measure(image: Image, detection: Dictionary, lit: float = 1.0) -> Dictionary:
	if not detection.get("found", false):
		return {}
	var points: PackedVector3Array = detection["points"]
	var pupils: float = Vector2(points[468].x, points[468].y).distance_to(Vector2(points[473].x, points[473].y))
	if pupils < MIN_PUPILS_PX:
		return {}
	var img: Image = _rgb(image)
	var sums: Array[float] = [0.0, 0.0, 0.0]
	var counts: Array[int] = [0, 0, 0]
	var depth := Vector2.ZERO  # the sum, how many
	var section := PackedFloat32Array()
	section.resize(int(2.0 * SECTION / SECTION_STEP) + 1)
	for brow: Array in BROWS:
		var middle: Array[Vector2] = _middle(points, brow)
		for k in STATIONS.size():
			var band: Band = Band.across(img, _along(middle, STATIONS[k]), pupils)
			if band != null:
				sums[k] += band.under(lit).mass()
				counts[k] += 1
				if k < 2:
					depth += Vector2(band.depth(), 1.0)
		for at: float in THICK_AT:
			var band: Band = Band.across(img, _along(middle, at), pupils)
			if band != null and band.under(lit).depth() >= THICK_DEPTH:
				band.add_to(section)
	var out: Dictionary = {}
	var names: Array[String] = ["head", "body", "tail"]
	for s in names.size():
		out[names[s]] = sums[s] / counts[s] if counts[s] > 0 else -1.0
	out["depth"] = depth.x / depth.y if depth.y > 0.0 else -1.0
	var thick: float = _half_width(section) * SECTION_STEP
	out["thick"] = thick if thick > 0.0 else -1.0
	return out


## How much more of the light the brows of a photo ([param image], FaceDetectNative.Detect's [param detection]) would take under an
## ordinary light, as a logarithm: over 1 where the light comes from all sides or the photo is pale, its hollows no darker than so
## (LIGHT_USUAL); under 1 where it is a hard one; 1 where they are not read.
static func lit(image: Image, detection: Dictionary) -> float:
	var dark: Vector2 = hollows(image, detection)
	if not dark.is_finite():
		return 1.0
	return clampf(pow(maxf(dark.x, 2e-3) / LIGHT_USUAL.x, LIGHT_TELLS.x) * pow(maxf(dark.y, 2e-3) / LIGHT_USUAL.y, LIGHT_TELLS.y),
			1.0 / LIGHT_MOST, LIGHT_MOST)


## How light the darker pupil of a face and its nostrils are over its skin, x and y; not finite where they are not read.
static func hollows(image: Image, detection: Dictionary) -> Vector2:
	var none := Vector2(NAN, NAN)
	if not detection.get("found", false):
		return none
	var points: PackedVector3Array = detection["points"]
	var pupils: float = Vector2(points[468].x, points[468].y).distance_to(Vector2(points[473].x, points[473].y))
	if pupils < MIN_PUPILS_PX:
		return none
	var box := Rect2(points[468].x, points[468].y, 0.0, 0.0)
	for ring: Array in LIT_SKIN + [NOSTRILS]:
		for i: int in ring:
			box = box.expand(Vector2(points[i].x, points[i].y))
	var part := Rect2i(box.grow(0.1 * pupils)).intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	if not part.has_area():
		return none
	var img: Image = _rgb(image).get_region(part)
	var shrunk: float = minf(HOLLOWS_PUPILS / pupils, 1.0)
	if shrunk < 1.0:
		img.resize(maxi(roundi(part.size.x * shrunk), 1), maxi(roundi(part.size.y * shrunk), 1), Image.INTERPOLATE_TRILINEAR)
	var at := func(i: int) -> Vector2: return (Vector2(points[i].x, points[i].y) - Vector2(part.position)) * shrunk
	var skins := PackedFloat32Array()
	for ring: Array in LIT_SKIN:
		skins.append(_darkest_of(_lights_in(img, PackedVector2Array(ring.map(at))), 0.5))
	var pupil: float = INF
	for iris: int in [468, 473]:
		var radius: float = 0.0
		for k in range(1, 5):
			radius += 0.25 * (at.call(iris) as Vector2).distance_to(at.call(iris + k))
		var disc := PackedVector2Array()
		for k in 12:
			disc.append((at.call(iris) as Vector2) + Vector2.from_angle(TAU * k / 12.0) * PUPIL_REACH * radius)
		pupil = minf(pupil, _darkest_of(_lights_in(img, disc), PUPIL_DARKEST))
	skins.sort()
	return Vector2(pupil, _darkest_of(_lights_in(img, PackedVector2Array(NOSTRILS.map(at))), NOSTRILS_DARKEST)) / maxf(skins[1], 1e-3)


## The light (linear) of the pixels of [param img] inside [param outline], sorted.
static func _lights_in(img: Image, outline: PackedVector2Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var box := Rect2(outline[0], Vector2.ZERO)
	for corner in outline:
		box = box.expand(corner)
	for y in range(maxi(ceili(box.position.y), 0), mini(floori(box.end.y), img.get_height() - 1) + 1):
		for x in range(maxi(ceili(box.position.x), 0), mini(floori(box.end.x), img.get_width() - 1) + 1):
			if Geometry2D.is_point_in_polygon(Vector2(x, y), outline):
				out.append(img.get_pixel(x, y).srgb_to_linear().get_luminance())
	out.sort()
	return out


## The light [param share] of the pixels of [param sorted] (_lights_in()'s) are under; INF without enough of them.
static func _darkest_of(sorted: PackedFloat32Array, share: float) -> float:
	return sorted[int(share * (sorted.size() - 1))] if sorted.size() >= 6 else INF


## The catalogue's eyebrow style nearest [param measures] (measure()'s) on a [param female] or male face, by its head,
## its body and its tail, those that could be read; -1 when neither of the first two could: the brows are then left as
## they were. (The tail was left out until 2026-12-24: our styles stayed heavy there, where real brows thin out. Now
## they do too, and without it one style of the twelve took a third of the men.)
## [param off]: how far each style is from its line, once laid (misfits()), counted with them; empty: not told.
static func style_for(measures: Dictionary, female: bool, off := PackedFloat32Array()) -> int:
	if _wanted(measures).x < 0.0 and _wanted(measures).y < 0.0:
		return -1
	var styles: Array[Vector3] = STYLE_MASS_FEMALE if female else STYLE_MASS_MALE
	var best := -1
	var best_d: float = INF
	for k in mini(styles.size(), CharacterAppearance.choice_count("eyebrows")):
		var asked: Dictionary = _asked_of(k, measures)
		if asked.is_empty():
			continue
		var gap: Vector2 = _mass_gap(_wanted(asked), styles[k] * _mass_at(thickness_for(asked, female)))
		var d: float = gap.x / gap.y + (off[k] if k < off.size() else 0.0)
		if d < best_d:
			best_d = d
			best = k
	return best


## What the brows of [param style] are to read by the tables to show what a photo's do: [param measures] (measure()'s), or what "drawn" has
## of it there, { style: the same, less how that one read over the tables on this very face } (PhotoMirror). {}: not to be worn, those
## drawn being alone to choose from ("settled").
static func _asked_of(style: int, measures: Dictionary) -> Dictionary:
	return (measures.get("drawn", {}) as Dictionary).get(style, {} if measures.get("settled", false) else measures)


## How thick (CharacterAppearance.brow_thickness) the brows that measure [param measures] are on a [param female] or male face: as usual
## where it could not be read.
static func thickness_for(measures: Dictionary, female: bool) -> float:
	var read: float = float(measures.get("thick", -1.0))
	if read < 0.0:
		return THICKNESSES[2]
	var table: Array[float] = THICK_FEMALE if female else THICK_MALE
	for i in range(1, table.size()):
		if read < table[i] or i == table.size() - 1:
			return clampf(remap(read, table[i - 1], table[i], THICKNESSES[i - 1], THICKNESSES[i]), 0.0, 1.0)
	return THICKNESSES[2]


## What brows [param thickness] thick weigh over those as thick as usual (THICK_MASS).
static func _mass_at(thickness: float) -> Vector3:
	var at: float = clampf(thickness, 0.0, 1.0) * (THICKNESSES.size() - 1)
	var i: int = mini(int(at), THICKNESSES.size() - 2)
	return THICK_MASS[i].lerp(THICK_MASS[i + 1], at - i)


static func _wanted(measures: Dictionary) -> Vector3:
	return Vector3(float(measures.get("head", -1.0)), float(measures.get("body", -1.0)), float(measures.get("tail", -1.0)))


## How far [param masses] are from those of a photo ([param want], -1 where not read): x the squares' sum, in
## MASS_SPREAD, y how many were read.
static func _mass_gap(want: Vector3, masses: Vector3) -> Vector2:
	var gap := Vector2.ZERO
	for axis in 3:
		if want[axis] >= 0.0:
			gap += Vector2(pow((want[axis] - masses[axis]) / MASS_SPREAD[axis], 2.0), 1.0)
	return gap


## How far the brows that measure [param shown] are from a photo's, that measure [param want] (measure()'s both), in the spreads a style
## reads with from one face to the next (HIDDEN where only the photo's are read); 0 where the photo's are not.
static func gap_of(want: Dictionary, shown: Dictionary) -> float:
	var sum: float = 0.0
	var count: int = 0
	for key: String in SPREADS:
		if float(want.get(key, -1.0)) < 0.0:
			continue
		var read: float = float(shown.get(key, -1.0))
		sum += pow((float(want[key]) - read) / float(SPREADS[key]) if read >= 0.0 else HIDDEN, 2.0)
		count += 1
	return sqrt(sum / maxi(count, 1))


## What the brows [param worn] (look_for()'s) of a [param female] or male face read (measure()'s, but "thick" too), by the tables: whose
## hair is of [param hair_eumelanin].
static func expected(worn: Dictionary, female: bool, hair_eumelanin: float) -> Dictionary:
	var thickness: float = float(worn["thickness"])
	var reads: Vector4 = _reads(worn["style"], worn["shade"], float(worn["density"]), female, hair_eumelanin)
	var mass: Vector3 = Vector3(reads.x, reads.y, reads.z) * _mass_at(thickness)
	return {"head": mass.x, "body": mass.y, "tail": mass.z, "depth": reads.w,
			"thick": _between(THICK_FEMALE if female else THICK_MALE, clampf(thickness, 0.0, 1.0) * (THICKNESSES.size() - 1))}


## The masses (x, y, z) and the depth (w) of a brow as thick as usual, by the tables.
static func _reads(style: int, shade: int, density: float, female: bool, hair_eumelanin: float) -> Vector4:
	var at: float = 1.0 + (CharacterAppearance.BROW_SHADES - 1) * hair_eumelanin if shade == 0 else float(shade)
	var mass: Vector3 = (STYLE_MASS_FEMALE if female else STYLE_MASS_MALE)[style] * _share(SHADE_MASS, at)
	var depth: float = (STYLE_DEPTH_FEMALE if female else STYLE_DEPTH_MALE)[style] * _share(SHADE_DEPTH, at)
	var n: float = clampf(density / DENSITIES[0], 1.0, float(DENSITIES.size())) - 1.0
	var left: Vector4 = DENSITY_SHARE[int(n)].lerp(DENSITY_SHARE[mini(int(n) + 1, DENSITIES.size() - 1)], n - int(n))
	return Vector4(mass.x, mass.y, mass.z, depth) * left


## [param table] at [param at] places from its first.
static func _between(table: Array[float], at: float) -> float:
	var i: int = clampi(int(at), 0, table.size() - 2)
	return lerpf(table[i], table[i + 1], at - i)


## The eyebrows nearest [param measures] (measure()'s) on a [param female] or male face whose hair is of
## [param hair_eumelanin]: { "style": the catalogue's (-1 when the brows were not read), "shade":
## CharacterAppearance.brow_shade (0: the hair's colour), "density": CharacterAppearance.brow_density, "thickness":
## CharacterAppearance.brow_thickness }. How thick is read by itself; the others are told together, a pale band being a heavy brow of a
## light shade or a thin dark one: each style's mass and depth at each shade (none paler than PALER_MOST lets it) and density (the
## tables above) against the photo's, each as it is asked (_asked_of()).
## Without a depth, style_for()'s style whole, of the hair's colour. [param off]: style_for()'s.
static func look_for(measures: Dictionary, female: bool, hair_eumelanin: float, off := PackedFloat32Array()) -> Dictionary:
	if float(measures.get("depth", -1.0)) < 0.0 or (_wanted(measures).x < 0.0 and _wanted(measures).y < 0.0):
		var style: int = style_for(measures, female, off)
		return {"style": style, "shade": 0, "density": 1.0, "thickness": thickness_for(_asked_of(style, measures), female)}
	var best := Vector4(INF, -1.0, 0.0, 1.0)  # the gap, the style, the shade, the density
	var own := best
	var palest: int = maxi(FIRST_SHADE,
			1 + ceili((CharacterAppearance.BROW_SHADES - 1) * minf(hair_eumelanin - PALER_MOST, PALEST_UNDER_DARK) - 1e-3))
	for k in mini(STYLE_MASS_FEMALE.size(), CharacterAppearance.choice_count("eyebrows")):
		var asked: Dictionary = _asked_of(k, measures)
		if asked.is_empty():
			continue
		var want: Vector3 = _wanted(asked)
		var depth: float = float(asked["depth"])
		var of_thick: Vector3 = _mass_at(thickness_for(asked, female))
		for shade: int in [0] + range(palest, CharacterAppearance.BROW_SHADES + 1):
			for density in DENSITIES:
				var reads: Vector4 = _reads(k, shade, density, female, hair_eumelanin)
				var gap: Vector2 = _mass_gap(want, Vector3(reads.x, reads.y, reads.z) * of_thick)
				var d: float = (gap.x + pow((depth - reads.w) / DEPTH_SPREAD, 2.0)) / (gap.y + 1.0) \
						+ WHOLE_GAIN * (1.0 - density) * (1.0 - density) + (off[k] if k < off.size() else 0.0)
				if d < best.x:
					best = Vector4(d, k, shade, density)
				if shade == 0 and d < own.x:
					own = Vector4(d, k, 0.0, density)
	var pick: Vector4 = own if own.x <= best.x + (OWN_SHADE_SEEN if measures.has("drawn") else OWN_SHADE_GAIN) else best
	return {"style": int(pick.y), "shade": int(pick.z), "density": pick.w,
			"thickness": thickness_for(_asked_of(int(pick.y), measures), female)}


## [param brows] (look_for()'s) as [param look], whose hair has turned, wears them: lighter than its pigment, they are white hairs among
## coloured ones ("grey": CharacterAppearance.brow_grey), and not a blond's; as light as they were asked. Most people's brows stay dark.
static func greyed(brows: Dictionary, look: CharacterAppearance) -> Dictionary:
	var own: int = _shade_at(maxf(look.hair_eumelanin, UNDER_WHITE))
	var wanted: int = int(brows["shade"])
	if wanted == 0 or wanted >= own or look.hair_grey < PhotoLook.GREY_ENOUGH:
		return brows
	var light: float = _light_of(look, wanted, 0.0)
	var whites: int = 0
	while whites < CharacterAppearance.BROW_GREYS and _light_of(look, own, (whites + 1.0) / CharacterAppearance.BROW_GREYS) <= light:
		whites += 1
	var grey: float = float(whites) / CharacterAppearance.BROW_GREYS
	while own > 1 and _light_of(look, own - 1, grey) <= light:
		own -= 1
	return brows.merged({"shade": own, "grey": grey}, true)


## The shade [param look]'s eyebrows are told by, as light as they are: that of brows without white hairs, which the tables are of.
static func shade_shown(look: CharacterAppearance) -> int:
	if look.brow_grey <= 0.0:
		return look.brow_shade
	var own: int = look.brow_shade if look.brow_shade > 0 else _shade_at(look.hair_eumelanin)
	var light: float = _light_of(look, own, look.brow_grey)
	while own > 1 and _light_of(look, own, 0.0) < light:
		own -= 1
	return own


static func _shade_at(eumelanin: float) -> int:
	return roundi(1.0 + (CharacterAppearance.BROW_SHADES - 1) * eumelanin)


## How light brows of [param shade], [param grey] of them white, are on [param look].
static func _light_of(look: CharacterAppearance, shade: int, grey: float) -> float:
	var eumelanin: float = float(shade - 1) / (CharacterAppearance.BROW_SHADES - 1)
	return CharacterAppearance.pigment_colour(eumelanin, look.hair_pheomelanin, grey).srgb_to_linear().get_luminance()


## A shade table's value at [param shade] (1 .. BROW_SHADES, between two shades too), none under FIRST_SHADE.
static func _share(table: Array[float], shade: float) -> float:
	var at: float = clampf(shade, float(FIRST_SHADE), float(table.size()))
	var i: int = int(at)
	return lerpf(table[i - 1], table[mini(i, table.size() - 1)], at - i)


## How high the hairs of a photo's brows are over the line through the middles of its eyes (distances between the pupils), at the places
## of LINE_AT, the two brows' mean; NAN where they could not be read. The landmarks only say how high to look: they follow a brow's curve
## by half (FFHQ, 800 people: the middle of the hairs spreads 2.8 mm at the tail, the landmarks 1.5), and its head by a third. The first
## four are the middle of the hairs, the tail's followed from the third outwards (_followed()); the head's: _by_edge(). Not where the
## head's hair hangs over them (_under_hair()).
static func line(image: Image, detection: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(LINE_AT.size())
	out.fill(NAN)
	if not detection.get("found", false):
		return out
	var points: PackedVector3Array = detection["points"]
	var at := func(i: int) -> Vector2: return Vector2(points[i].x, points[i].y)
	var pupils: float = (at.call(468) as Vector2).distance_to(at.call(473))
	if pupils < MIN_PUPILS_PX:
		return out
	var img: Image = _rgb(image)
	var mask: Image = detection.get("mask", null)
	var eyes: Array[Vector2] = []
	for corners: Array in EYES:
		eyes.append(0.5 * ((at.call(corners[0]) as Vector2) + (at.call(corners[1]) as Vector2)))
	var along: Vector2 = (eyes[1] - eyes[0]).normalized()
	var sums := PackedVector2Array()  # the sum, how many
	sums.resize(LINE_AT.size())
	for side in BROWS.size():
		var middle: Array[Vector2] = _middle(points, BROWS[side])
		var places: Array[Vector2] = []
		for far in LINE_AT:
			places.append(_out_at(middle, eyes[side], along * (2.0 * side - 1.0), far * pupils))
		var off: PackedFloat32Array = _followed(img, [places[2], places[1], places[0]], pupils)
		off.reverse()
		off.append_array(_by_edge(Band.across(img, places[3], pupils), Band.across(img, places[4], pupils)))
		for k in off.size():
			if not is_nan(off[k]) and not _under_hair(mask, places[k], pupils):
				var hairs: Vector2 = places[k] + Vector2(0.0, clampf(off[k], -MOST_OFF, MOST_OFF) * pupils)
				sums[k] += Vector2((hairs - eyes[0]).dot(Vector2(along.y, -along.x)) / pupils, 1.0)
	for k in sums.size():
		if sums[k].y > 0.0:
			out[k] = sums[k].x / sums[k].y
	return out


## Whether what was read as a brow at [param at] (px) is the head's own hair: where the segmenter ([param mask]; null: it was not asked)
## sees some there, or no further than UNDER_HAIR over it. (A woman whose fringe hid her brows was given some 7 mm higher than her
## face's own, and her lids went up with them, 2026-12-29.) A brow that shows under a fringe is read.
static func _under_hair(mask: Image, at: Vector2, pupils: float) -> bool:
	if mask == null:
		return false
	var x: int = clampi(roundi(at.x), 0, mask.get_width() - 1)
	for y in range(maxi(roundi(at.y - UNDER_HAIR * pupils), 0), clampi(roundi(at.y), 0, mask.get_height() - 1) + 1):
		if mask.get_pixel(x, y).r8 == PhotoHair.CLASS_HAIR:
			return true
	return false


## How far the hairs are under (+) or over the middle of the lines [param next] and, further to the head, [param head]: the middle of
## theirs, then half as thick as they are there under their upper edge, no thicker than HEAD_THICK times what they are on the first: the
## socket's shade begins right under a brow's head. NAN where there are none.
static func _by_edge(next: Band, head: Band) -> PackedFloat32Array:
	var out := PackedFloat32Array([NAN, NAN])
	if next == null or next.depth() < THICK_DEPTH:
		return out
	out[0] = next.off()
	var here: Vector2 = next.edges(out[0], THICK_DEPTH)
	if head != null and is_finite(here.y):
		var there: Vector2 = head.edges(out[0], HEAD_DEPTH * next.near(REACH).y)
		out[1] = there.x + 0.5 * minf(there.y, HEAD_THICK * here.y)
	return out


## [param of], a line of a photo whose smile is [param smile] strong (FaceFit.SMILE's weight), as it would be with the face at rest.
static func at_rest(of: PackedFloat32Array, smile: float) -> PackedFloat32Array:
	var out: PackedFloat32Array = of.duplicate()
	for k in out.size():
		out[k] += SMILE_LOWERS * smile
	return out


## What the brows of [param look] add to their face's own line, as line() has it: their style's and their sliders'.
static func added(look: CharacterAppearance) -> PackedFloat32Array:
	var out := PackedFloat32Array(STYLE_LINES[look.eyebrows] if look.eyebrows < STYLE_LINES.size() else [0.0, 0.0, 0.0, 0.0, 0.0])
	for j in SLIDERS.size():
		var at: float = float(look.modifiers.get(CharacterAppearance.modifier_id(SLIDERS[j]), 0.0))
		var weight: float = at * CharacterAppearance.slider_range(SLIDERS[j])
		for k in LINE_AT.size():
			out[k] += weight * float(SLIDER_MOVES[j][k])
	return out


## The likeliest sliders for a brow of [param style] to add [param lacks] to its face's own line (line()'s places, NAN where that
## is not known), where the landmarks alone told [param told] ({ slider: weight }): { "sliders": { slider: weight }, "off": what
## they leave of it, the mean of the squares, in LINE_SPREADS, and of how unlikely they are }.
static func laid(lacks: PackedFloat32Array, style: int, told: Dictionary) -> Dictionary:
	var places: Array[int] = []
	for k in lacks.size():
		if not is_nan(lacks[k]):
			places.append(k)
	var start: Array[float] = []
	for key in SLIDERS:
		start.append(float(told.get(key, 0.0)))
	var worn: Array[float] = start.duplicate()
	for turn in SLIDER_TURNS if not places.is_empty() else 0:
		for j in SLIDERS.size():
			var sure: float = 1.0 / SLIDER_SPREADS[j] ** 2
			var pull: float = start[j] * sure
			for k in places:
				var left: float = lacks[k] - float(STYLE_LINES[style][k])
				for l in SLIDERS.size():
					left -= worn[l] * float(SLIDER_MOVES[l][k]) if l != j else 0.0
				pull += left * float(SLIDER_MOVES[j][k]) / LINE_SPREADS[k] ** 2
				sure += (float(SLIDER_MOVES[j][k]) / LINE_SPREADS[k]) ** 2
			var most: float = CharacterAppearance.slider_range(SLIDERS[j])
			worn[j] = clampf(pull / sure, -most, most)
	var sliders: Dictionary = {}
	var off: float = 0.0
	for j in SLIDERS.size():
		sliders[SLIDERS[j]] = worn[j]
		off += ((worn[j] - start[j]) / SLIDER_SPREADS[j]) ** 2
	for k in places:
		var left: float = lacks[k] - float(STYLE_LINES[style][k])
		for j in SLIDERS.size():
			left -= worn[j] * float(SLIDER_MOVES[j][k])
		off += (left / LINE_SPREADS[k]) ** 2
	return {"sliders": sliders, "off": off / maxi(places.size(), 1)}


## laid()'s "off" of each style; none is off where nothing is known of what the line lacks.
static func misfits(lacks: PackedFloat32Array, told: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for style in STYLE_LINES.size():
		out.append(float(laid(lacks, style, told)["off"]))
	return out


## The point of [param middle] (_middle()'s) that is [param far] px from [param eye] towards [param way] (its brow's tail); past its ends,
## as high as they are.
static func _out_at(middle: Array[Vector2], eye: Vector2, way: Vector2, far: float) -> Vector2:
	var before: Vector2 = middle[0]
	for point in middle:
		var out: float = (point - eye).dot(way)
		if out >= far:
			var last: float = (before - eye).dot(way)
			return before.lerp(point, (far - last) / (out - last)) if out > last else point + way * (far - out)
		before = point
	return before + way * (far - (before - eye).dot(way))


## How far the hairs are under (+) or over each point of [param middle] (from a brow's arch to its tail), followed along it; NAN past
## where they end, or at each when none are read at the arch.
static func _followed(img: Image, middle: Array[Vector2], pupils: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(middle.size())
	out.fill(NAN)
	var band: Band = Band.across(img, middle[0], pupils)
	if band == null or band.depth() < THICK_DEPTH:
		return out
	out[0] = band.off()
	var dark: float = band.near(REACH).y
	var at := Vector2(middle[0].x, middle[0].y + out[0] * pupils)
	var length: float = absf(middle[-1].x - middle[0].x)
	var steps: int = maxi(ceili(length / (FOLLOW_STEP * pupils)), 1)
	var step: float = (middle[-1].x - middle[0].x) / steps
	var slope: float = 0.0  # px down a step
	var next: int = 1
	for i in steps:
		band = Band.across(img, at + Vector2(step, slope), pupils)
		var found: Vector2 = band.near(FOLLOW_REACH) if band != null else Vector2.ZERO
		if found.y < FOLLOW_DEPTH * dark:
			break
		var there := Vector2(at.x + step, at.y + slope + found.x * pupils)
		while next < middle.size() and (middle[next].x - there.x) * signf(step) <= 0.01:
			var share: float = clampf((middle[next].x - at.x) / step, 0.0, 1.0)
			out[next] = (lerpf(at.y, there.y, share) - middle[next].y) / pupils
			next += 1
		slope = lerpf(slope, there.y - at.y, 0.4)
		at = there
	return out


static func _rgb(image: Image) -> Image:
	if not image.is_compressed() and image.get_format() == Image.FORMAT_RGB8:
		return image
	var out: Image = image.duplicate()
	if out.is_compressed():
		out.decompress()
	out.convert(Image.FORMAT_RGB8)
	return out


## The line down the middle of one of BROWS ([param points]: the landmarks), from its head to its tail.
static func _middle(points: PackedVector3Array, brow: Array) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for k in range((brow[0] as Array).size() - 1, -1, -1):
		var up: Vector3 = points[int(brow[0][k])]
		var low: Vector3 = points[int(brow[1][k])]
		out.append(Vector2(0.5 * (up.x + low.x), 0.5 * (up.y + low.y)))
	return out


static func _most(values: PackedFloat32Array) -> int:
	var most: int = 0
	for i in values.size():
		if values[i] > values[most]:
			most = i
	return most


## How many of [param falls] lie about the greatest of them at half of it or more, parts of one at both ends too.
static func _half_width(falls: PackedFloat32Array) -> float:
	var most: int = _most(falls)
	var half: float = 0.5 * falls[most]
	if half <= 0.0:
		return 0.0
	var out: float = 1.0
	for way: int in [-1, 1]:
		var i: int = most
		while i + way >= 0 and i + way < falls.size() and falls[i + way] >= half:
			i += way
		out += absi(i - most)
		if i + way >= 0 and i + way < falls.size():
			out += (falls[i] - half) / (falls[i] - falls[i + way]) - 0.5
	return out


## The point at [param share] of a polyline's length.
static func _along(line: Array[Vector2], share: float) -> Vector2:
	var length := 0.0
	for i in line.size() - 1:
		length += line[i].distance_to(line[i + 1])
	var at: float = share * length
	for i in line.size() - 1:
		var segment: float = line[i].distance_to(line[i + 1])
		if at <= segment or i == line.size() - 2:
			return line[i].lerp(line[i + 1], minf(at / maxf(segment, 1e-9), 1.0))
		at -= segment
	return line[line.size() - 1]


static func _median(values: PackedFloat32Array) -> float:
	var sorted: PackedFloat32Array = values.duplicate()
	sorted.sort()
	var n: int = sorted.size()
	var mid: int = n >> 1
	return sorted[mid] if n % 2 == 1 else 0.5 * (sorted[mid - 1] + sorted[mid])
