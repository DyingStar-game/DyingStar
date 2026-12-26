class_name PhotoHair
extends RefCounted

## What people wear on their heads, read off photos by the thousand: how the face survey learnt the cuts random people are given
## (tools/character/face_survey/measure_photos.tscn, hair_stats.py: hair_stats.json). The photo-to-character read its cuts so too, until
## its network did it better (2026-12-25: PhotoLook, PhotoHairFit); it only takes this class's landmarks now.
##
## Each photo's hair, as the segmenter sees it, is measured as hair_measure.py measured FFHQ's, but in half face
## heights (forehead's top to chin: a turned head keeps it, while the distance between the eyes it was measured in
## shrinks to nothing on a profile), then matched against a library of our own renders of the cuts people wear
## (those CharacterAppearance.random() draws), measured the same way from the front and turned 45 degrees each way
## (hair_library.json, tools/character/face_survey/pack_hair_library.py): the cut is one of the nearest renders',
## whole -- its length, sides, volume and fringe go together, where their means made a cut nobody wears. The shape
## chooses the cut; the hair's texture then tells its curl (curl_for), and the way the strands run above the forehead
## its parting (parting(), part_read()), which the hair's outline does not show. The side photos tell what the front
## hides: the length and the volume at the back, a bun or a ponytail.

const LIBRARY_PATH: String = "res://assets/_universe/characters/human/hair_library.json"
const CLASS_HAIR: int = 1
const TOP: int = 10  # the forehead's top, on the face's outline
const BROW_L: int = 105  # the brows' tops
const BROW_R: int = 334
const BROW_OUT_L: int = 70  # their outer ends
const BROW_OUT_R: int = 300
const CHIN: int = 152
const EAR_L: int = 132  # the jaw's back, about the ear lobes' height
const EAR_R: int = 361
## The measures a match compares, and how much each counts (the hairline's and the length's most). The texture is
## not one of them: our renders' is not a photo's (short or straight, a render's strands read more ordered than
## hair does), and counted here it chose the cut -- a bald crown for a crew cut whose texture no short render had.
const FEATURES: Dictionary = {
	"amount": 1.0, "crown": 1.0, "forehead": 1.5, "fringe": 1.5, "temples": 1.0, "below_chin": 1.5, "width": 1.0,
}
## How many of the nearest renders the cut is chosen among: the one whose settings are the most like the others'.
const NEIGHBOURS: int = 5
## How far apart two cuts are, per setting, when the nearest renders' most typical one is looked for (the settings
## that show the most; a hairline counts double, one receding neighbour must not push a full one back).
const SETTING_SPREAD: Dictionary = {
	"length": 0.25, "sides": 0.3, "volume": 0.3, "curl": 0.3, "fringe": 0.3, "recession": 0.15, "crown_bald": 0.15,
}
## The library's views: a photo's turn() (FaceFit) past this is a side one; past the second, too far turned for
## the library's 45 degrees (about 0.6) to stand for it (a true profile measured nothing like them).
const SIDE_TURN: float = 0.2
const MAX_TURN: float = 1.0
## A cut shorter than this wears no tie (nothing to tie: the nearest renders' tie only follows from their length),
## and its part is the crown's (on short hair a part hardly shows, and a neighbour's crest or swept-up one looked
## like a costume).
const TIE_LENGTH: float = 0.35
## Where hair ends against the chin ("below_chin", in half face heights) tells nothing more once it ends higher than
## this: a photo of short hair shows the nape and the sideburns down to the ear lobes (-0.2 to -0.8), our renders'
## short cuts stop at the ears' top (-1.2), and the render nearest in that measure was long hair combed back, hanging
## unseen behind the head (-0.3 to -0.9). On FFHQ's men facing the camera (2026-12-13) 6 % were read that way, most
## of them short-haired or balding; see match_cut's hidden_short.
const BELOW_CHIN_FLOOR: float = -0.5
## A photo's hair texture (measure()'s "coherence": how parallel its strands run) from which the hair is straight,
## and under which it is curly; in between it waves. On 184 FFHQ photos (2026-12-13) East Asian and European heads'
## median is 0.6, African-origin men's 0.27; matched against our renders' texture instead, 10 % of the Europeans came
## out straight and a third of the East Asians curly.
const STRAIGHT_COHERENCE: float = 0.53
const CURLY_COHERENCE: float = 0.36
## A hairline is pushed back, a crown bared, no further than this share of the nearest renders show it (their
## weighted quantile): a high forehead measures as a receding one's, and a head of hair shown balding is the worse
## mistake of the two.
const BALDING_QUANTILE: float = 0.25
## The curl of straight hair at most, of waving hair (least, most) and of curly hair at least (HairCut.curl).
const STRAIGHT_CURL: float = 0.2
const WAVY_CURL := Vector2(0.3, 0.55)
const CURLY_CURL: float = 0.65
## Hair darker than this (linear luminance, PhotoAppearance's "hair") shows no strands to read a texture from: black
## hair in the shade read as curly (coherence 0.13 to 0.35 on straight East Asian hair). See texture_shows().
const TEXTURE_MIN_LUMINANCE: float = 0.01
## The hair's texture (coherence, which tells the curl) is only read on a face this large (half its height, px): a small
## frame's hair reads as curly. (So does a soft one's, which nothing here leaves out.)
const TEXTURE_MIN_UNIT: float = 100.0
## What part_read() tells besides a HairCut.Part: strands that show no parting, and strands that could not be read.
const NO_PARTING: int = -2
const PARTING_UNREAD: int = -1
## The parting is read from the strands (FaceDetectNative.HairFlow) this far each side of the brows' middle and
## from this far above the brows upwards (half face heights), the hair's outline eroded by PARTING_ERODE: the top
## of the head, without the hair hanging beside the face.
const PARTING_REACH: float = 1.0
const PARTING_ABOVE: float = 0.35
const PARTING_ERODE: float = 0.03
## The smallest face (half its height, px) a parting is read on. Under TEXTURE_MIN_UNIT, or on a soft photo, strands that
## show no parting tell nothing, though: on the same 152 photos shrunk to 80 px, as many partings are placed right (67 of
## 85 for 71; 64 of 81 once blurred to a sharpness of 0.1 to 0.2) but the curls and the hair combed back of 67 heads
## without one read as parted for 36, where 19 did full size.
const PARTING_MIN_UNIT: float = 40.0
## Too little hair there (half face heights squared: a frame cut at the forehead, a shaven head), or strands too
## tangled (their mean coherence: curls, coils, a blurred photo), and no parting is read.
const PARTING_MIN_HAIR: float = 0.3
const PARTING_MIN_COHERENCE: float = 0.3
## How much of the strands' lean a parting must explain -- they slant one way on its left, the other on its right:
## 1 when all do -- for the hair to be parted. Hair combed back or up stands upright there, and leans little. On
## 152 photos of women noted by eye (2026-12-14), 80 of the 85 partings pass and 21 of the 67 heads without one.
const PARTING_MIN_SPLIT: float = 0.5
## Strands all leaning one way to this far from the middle show no parting (a fringe swept across still does, from
## where it starts).
const PARTING_EDGE: float = 0.95
## A parting nearer the middle than this is one in the middle (the game's side parting lies 0.3 from it).
const PARTING_CENTRE: float = 0.15
## The scalp's line, which places a parting better than the strands' lean (near it hair rises from its roots before
## it falls, and leans the wrong way): strands standing upright over PARTING_LINE_WIDTH each side of a column,
## between two flanks (from, to) where they lie across (their "across" PARTING_FLANK_ACROSS at least), by
## PARTING_LINE_DROP at least under the lower flank; looked for this far from the middle.
const PARTING_LINE_SPAN: float = 0.6
const PARTING_LINE_WIDTH: float = 0.015
const PARTING_LINE_FLANK := Vector2(0.05, 0.2)
const PARTING_FLANK_ACROSS: float = 0.5
const PARTING_LINE_DROP: float = 0.35
## The hair each flank must hold (half face heights squared).
const PARTING_FLANK_HAIR: float = 0.01
## What a render whose parting is not the photo's is set back by in match_cut (the mean squared gap of its measures,
## about what separates the nearest renders): a cut measured with the parting read is preferred to one that is
## given it afterwards.
const PARTING_PENALTY: float = 0.1

static var _library: Dictionary = {}


## How much hair a photo shows ([param detection]: FaceDetectNative.Detect's, with its mask), in squares of half the face's height; NAN
## without a face, or on one too small.
static func amount_of(detection: Dictionary) -> float:
	var mask: Image = detection.get("mask", null)
	if mask == null or not detection.get("found", false):
		return NAN
	var points: PackedVector3Array = detection["points"]
	var unit: float = 0.5 * Vector2(points[TOP].x, points[TOP].y).distance_to(Vector2(points[CHIN].x, points[CHIN].y))
	return mask.get_data().count(CLASS_HAIR) / (unit * unit) if unit >= 20.0 else NAN


## A photo's hair measures ([param image], FaceDetectNative.Detect's [param detection] with its mask, the
## [param detector] for the hair's texture): { "turn", "amount", "crown", "forehead", "fringe", "fringe_side",
## "temples", "below_chin", "cropped", "width", "coherence" (-1 unknown), "parted" and "parting" (parting()) },
## {} without a face.
static func measure(image: Image, detection: Dictionary, detector: Object = null) -> Dictionary:
	if not detection.get("found", false) or detection.get("mask", null) == null:
		return {}
	var mask: Image = detection["mask"]
	var points: PackedVector3Array = detection["points"]
	var w: int = mask.get_width()
	var h: int = mask.get_height()
	var data: PackedByteArray = mask.get_data()
	var p := func(i: int) -> Vector2: return Vector2(points[i].x, points[i].y)
	var unit: float = 0.5 * (p.call(TOP) as Vector2).distance_to(p.call(CHIN))
	if unit < 20.0:
		return {}
	var out: Dictionary = {"turn": FaceFit.turn(points)}
	var top: int = data.find(CLASS_HAIR)
	top = h if top < 0 else top / w
	var bottom: int = data.rfind(CLASS_HAIR)
	bottom = -1 if bottom < 0 else bottom / w
	out["amount"] = amount_of(detection)
	var brow_y: float = 0.5 * ((p.call(BROW_L) as Vector2).y + (p.call(BROW_R) as Vector2).y)
	var mid_x: float = 0.5 * ((p.call(BROW_L) as Vector2).x + (p.call(BROW_R) as Vector2).x)
	out["crown"] = (brow_y - top) / unit if bottom >= 0 else 0.0
	out["below_chin"] = (bottom - (p.call(CHIN) as Vector2).y) / unit if bottom >= 0 else -9.0
	out["cropped"] = 1.0 if bottom >= h - 2 else 0.0
	var limit: float = 2.5 * unit
	var mid: float = _bare_above(data, w, mid_x, brow_y, limit)
	out["forehead"] = mid / unit
	var sides: float = 0.5 * (_bare_above(data, w, mid_x - 0.75 * unit, brow_y, limit) + _bare_above(data, w, mid_x + 0.75 * unit,
			brow_y, limit))
	out["temples"] = (sides - mid) / unit
	var x0: int = int(minf((p.call(BROW_OUT_L) as Vector2).x, (p.call(BROW_OUT_R) as Vector2).x))
	var x1: int = int(maxf((p.call(BROW_OUT_L) as Vector2).x, (p.call(BROW_OUT_R) as Vector2).x))
	var y0: int = int(maxf(0.0, brow_y - 0.9 * unit))
	var y1: int = int(brow_y - 0.08 * unit)
	var left := 0
	var right := 0
	var cells := 0
	var from_x: int = clampi(x0, 0, w)
	var to_x: int = clampi(x1, 0, w)
	var half_x: int = clampi((x0 + x1) / 2, from_x, to_x)
	for y in range(y0, maxi(y1, y0)):
		cells += to_x - from_x
		left += data.slice(y * w + from_x, y * w + half_x).count(CLASS_HAIR)
		right += data.slice(y * w + half_x, y * w + to_x).count(CLASS_HAIR)
	out["fringe"] = float(left + right) / maxi(cells, 1)
	var halves: float = float(cells) / 2.0
	var l: float = left / maxf(halves, 1.0)
	var r: float = right / maxf(halves, 1.0)
	out["fringe_side"] = (r - l) / maxf(l + r, 1e-6) if l + r > 0.05 else 0.0
	var ear_y: int = int(0.5 * ((p.call(EAR_L) as Vector2).y + (p.call(EAR_R) as Vector2).y))
	var first: int = w
	var last: int = -1
	for y in clampi(ear_y, 1, h):
		var row: PackedByteArray = data.slice(y * w, (y + 1) * w)
		var here: int = row.find(CLASS_HAIR)
		if here >= 0:
			first = mini(first, here)
			last = maxi(last, row.rfind(CLASS_HAIR))
	out["width"] = (last - first) / unit if last >= 0 else 0.0
	out["coherence"] = -1.0
	out["parted"] = -1.0
	out["parting"] = 0.0
	if detector != null and unit >= PARTING_MIN_UNIT:
		var from: int = int(mid_x - PARTING_REACH * unit)
		var flow: Dictionary = detector.call("HairFlow", image, mask, CLASS_HAIR, maxf(1.0, 0.04 * unit), maxi(1, int(0.08 * unit)),
				maxi(1, int(PARTING_ERODE * unit)), from, int(mid_x + PARTING_REACH * unit), int(maxf(0.0, brow_y - PARTING_ABOVE * unit)))
		if not flow.is_empty():
			var read: Vector2 = parting(flow, from, unit, mid_x)
			if unit >= TEXTURE_MIN_UNIT:
				out["coherence"] = float(flow["coherence"])
			elif read.x < 0.5:
				read.x = -1.0
			out["parted"] = read.x
			out["parting"] = read.y
	return out


## The parting a photo's strands show above the forehead ([param flow]: FaceDetectNative.HairFlow's columns, the
## first at the pixel [param from]; [param unit] half the face's height and [param mid_x] the brows' middle, px), as
## (parted, where): parted -1 when the strands cannot be read (PARTING_MIN_HAIR, PARTING_MIN_COHERENCE), 0 when
## they show no parting (PARTING_MIN_SPLIT, PARTING_EDGE), 1 when they show one, [code]where[/code] half face
## heights from the brows' middle, positive on the image's right. Hair falls away from its parting: left of it the
## strands slant like a slash, right of it like a backslash, so the parting is where the columns' lean, summed from
## the left, is lowest -- or, when it shows, at the scalp's line (PARTING_LINE_SPAN). On the 85 partings of 152
## photos of women noted by eye (2026-12-14) the side read (left, middle, right) is the eye's for 71; the hair's
## outline, which match_cut alone went by, gave 22.
static func parting(flow: Dictionary, from: int, unit: float, mid_x: float) -> Vector2:
	var count: PackedFloat32Array = flow["count"]
	var weight: PackedFloat32Array = flow["weight"]
	var across: PackedFloat32Array = flow["across"]
	var lean: PackedFloat32Array = flow["lean"]
	var columns: int = count.size()
	# Running sums, for any span of columns: [i] holds the columns before i.
	var hairs := PackedFloat64Array([0.0])
	var weights := PackedFloat64Array([0.0])
	var acrosses := PackedFloat64Array([0.0])
	var leans := PackedFloat64Array([0.0])
	var lowest := 0.0
	var split := 0
	for i in columns:
		hairs.append(hairs[i] + count[i])
		weights.append(weights[i] + weight[i])
		acrosses.append(acrosses[i] + across[i])
		leans.append(leans[i] + lean[i])
		if leans[i + 1] < lowest:
			lowest = leans[i + 1]
			split = i + 1
	var total: float = weights[columns]
	if total <= 0.0 or hairs[columns] / (unit * unit) < PARTING_MIN_HAIR or total / hairs[columns] < PARTING_MIN_COHERENCE:
		return Vector2(-1.0, 0.0)
	var where: float = (from + split - mid_x) / unit if split < columns else PARTING_REACH
	var explained: float = (leans[columns] - 2.0 * lowest) / total
	var span := func(sums: PackedFloat64Array, first: int, past: int) -> float:
		return sums[clampi(past, 0, columns)] - sums[clampi(first, 0, columns)] if past > first else 0.0
	var half: int = maxi(0, int(PARTING_LINE_WIDTH * unit))
	var near: int = int(PARTING_LINE_FLANK.x * unit)
	var far: int = int(PARTING_LINE_FLANK.y * unit)
	var drop: float = -INF
	var line := 0.0
	for i in columns:
		var at: float = (from + i - mid_x) / unit
		if absf(at) > PARTING_LINE_SPAN:
			continue
		var here: float = span.call(weights, i - half, i + half + 1)
		var left: float = span.call(weights, i - far, i - near + 1)
		var right: float = span.call(weights, i + near, i + far + 1)
		if here <= 0.0 or left <= 0.0 or right <= 0.0:
			continue
		if minf(span.call(hairs, i - far, i - near + 1), span.call(hairs, i + near, i + far + 1)) < PARTING_FLANK_HAIR * unit * unit:
			continue
		var flank: float = minf(span.call(acrosses, i - far, i - near + 1) / left, span.call(acrosses, i + near, i + far + 1) / right)
		if flank < PARTING_FLANK_ACROSS:
			continue
		var under: float = flank - span.call(acrosses, i - half, i + half + 1) / here
		if under > drop:
			drop = under
			line = at
	var lined: bool = drop >= PARTING_LINE_DROP
	if lined:
		where = line
	if explained < PARTING_MIN_SPLIT or (not lined and absf(where) >= PARTING_EDGE):
		return Vector2(0.0, where)
	return Vector2(1.0, where)


## The parting the front photo among [param views] (each measure()'s) shows: HairCut.Part.CENTRE, LEFT or RIGHT
## (the head's own left, on the image's right), NO_PARTING, or PARTING_UNREAD when none of them tells (a turned
## head's strands are not read: the brows' middle is no longer the head's).
static func part_read(views: Array[Dictionary]) -> int:
	for view: Dictionary in views:
		var parted: float = float(view.get("parted", -1.0))
		if absf(float(view.get("turn", 0.0))) >= SIDE_TURN or parted < 0.0:
			continue
		if parted < 0.5:
			return NO_PARTING
		var where: float = float(view.get("parting", 0.0))
		if absf(where) < PARTING_CENTRE:
			return HairCut.Part.CENTRE
		return HairCut.Part.LEFT if where > 0.0 else HairCut.Part.RIGHT
	return PARTING_UNREAD


## Bare pixels from [param y_from] upwards at column [param x] until hair (or [param limit] pixels).
static func _bare_above(data: PackedByteArray, w: int, x: float, y_from: float, limit: float) -> float:
	var xi: int = clampi(int(x), 0, w - 1)
	var y: int = int(y_from) - 1
	var n := 0
	while n < int(limit) and y >= 0:
		if data[y * w + xi] == CLASS_HAIR:
			return float(n)
		n += 1
		y -= 1
	return limit


## The library's view a photo of [param turn] matches: "0", "45" or "-45".
static func view_of(turn: float) -> String:
	if absf(turn) < SIDE_TURN:
		return "0"
	var library: Dictionary = library()
	var right: String = library.get("turn_45", "45")  # the library's view whose nose turns to the image's right
	return right if turn > 0.0 else ("-45" if right == "45" else "45")


## The library's cuts by how near their renders measure to the photos' [param views], the nearest first: [the gap, the cut]
## each. Its arguments are match_cut()'s, which says what is compared; empty without a library.
static func ranked(views: Array[Dictionary], hidden_short: bool = false) -> Array:
	var lib: Dictionary = library()
	if lib.is_empty() or views.is_empty():
		return []
	# A tie shows from the side only (from the front, hair tied back looks short): without a side photo, the renders
	# of tied hair are left out -- a man's short cut matched a bun's front, and wore long hair behind.
	var side := false
	for view: Dictionary in views:
		var turn: float = absf(float(view.get("turn", 0.0)))
		side = side or (turn >= SIDE_TURN and turn <= MAX_TURN)
	var spread: Dictionary = lib["spread"]
	var parting: int = part_read(views)
	var scored: Array = []
	for entry: Dictionary in lib["cuts"]:
		var cut: HairCut = HairCut.from_bytes(String(entry["cut"]).hex_decode())
		if not side and cut.tie != HairCut.Tie.LOOSE:
			continue
		if parting == NO_PARTING and (cut.part == HairCut.Part.CENTRE or cut.part == HairCut.Part.LEFT or cut.part == HairCut.Part.RIGHT):
			continue
		var d := 0.0
		var n := 0
		for view: Dictionary in views:
			if absf(float(view.get("turn", 0.0))) > MAX_TURN:
				continue
			var rendered: Dictionary = entry["views"].get(view_of(float(view.get("turn", 0.0))), {})
			if rendered.is_empty():
				continue
			for key: String in FEATURES:
				var a: float = float(view.get(key, -1.0))
				var b: float = float(rendered.get(key, -1.0))
				# Hair the frame cuts: how far below it goes is not known, a render's longer hair is as near as can be told.
				if key == "below_chin" and float(view.get("cropped", 0.0)) > 0.5:
					b = minf(b, a)
				if key == "below_chin" and hidden_short and not side:
					a = maxf(a, BELOW_CHIN_FLOOR)
					b = maxf(b, BELOW_CHIN_FLOOR)
				d += float(FEATURES[key]) * pow((a - b) / maxf(float(spread.get(key, 1.0)), 1e-3), 2.0)
				n += 1
		if n > 0:
			scored.append([d / n + (PARTING_PENALTY if parting >= 0 and cut.part != parting else 0.0), cut])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	return scored


## The cut whose renders measure nearest the photos' [param views] (each measure()'s), or null without a library:
## among the NEIGHBOURS nearest renders, the one whose settings are the most like the others' (their weighted
## medians), taken whole but for its hairline and crown, no barer than BALDING_QUANTILE of them. Its curl is the
## render's: curl_for() sets a photo's from its texture. Its parting is the one the front photo's strands show
## (part_read()): the renders with another are set back (PARTING_PENALTY), those with a parting left out where the
## strands show none, and the cut chosen wears the parting read. [param hidden_short]: hair a photo from the front does not
## show is taken to be short (BELOW_CHIN_FLOOR) -- a man's; left false, hair that could as well be long behind the
## head may be read long, as a woman's combed or tied back most often is. A side photo shows it, and the choice is
## not made.
static func match_cut(views: Array[Dictionary], hidden_short: bool = false) -> HairCut:
	var parting: int = part_read(views)
	var scored: Array = ranked(views, hidden_short)
	if scored.is_empty():
		return null
	var near: Array = scored.slice(0, NEIGHBOURS)
	var typical: Dictionary = {}  # setting -> the neighbours' weighted median
	for field: String in SETTING_SPREAD:
		var ranked: Array = []
		for pair: Array in near:
			ranked.append([float((pair[1] as HairCut).get(field)), 1.0 / (0.05 + float(pair[0]))])
		typical[field] = weighted_median(ranked)
	var chosen: HairCut = near[0][1]
	var least: float = INF
	for pair: Array in near:  # the nearest first: of two as typical, it stays
		var gap := 0.0
		for field: String in SETTING_SPREAD:
			gap += pow((float((pair[1] as HairCut).get(field)) - float(typical[field])) / float(SETTING_SPREAD[field]), 2.0)
		if gap < least:
			least = gap
			chosen = pair[1]
	var out: HairCut = HairCut.from_bytes(chosen.to_bytes())
	for field: String in ["recession", "crown_bald"]:
		var ranked: Array = []
		for pair: Array in near:
			ranked.append([float((pair[1] as HairCut).get(field)), 1.0 / (0.05 + float(pair[0]))])
		out.set(field, minf(float(out.get(field)), weighted_quantile(ranked, BALDING_QUANTILE)))
	if out.crown_bald < HairGroom.BALD_FORWARD.x:
		out.crown_bald = 0.0  # it would not show from the front: nothing says there is any
	if out.length < TIE_LENGTH:
		out.tie = HairCut.Tie.LOOSE
		out.part = HairCut.Part.CROWN
	elif parting >= 0:
		out.part = parting
	return out


## Whether hair of the colour [param hair] (PhotoAppearance's "hair", linear) on a skin of the tone
## [param skin_tone] shows a texture to read: not where it is too dark for its strands to show
## (TEXTURE_MIN_LUMINANCE) -- but on a dark skin all the same: black there is the hair's own colour, not a shade over
## it, and three afros of the 31 dark-skinned FFHQ photos remade (coherence 0.11 to 0.16, the curliest read) came out
## straight bobs (2026-12-14).
static func texture_shows(hair: Vector3, skin_tone: float) -> bool:
	return PhotoAppearance.luminance(hair) >= TEXTURE_MIN_LUMINANCE or skin_tone >= PhotoAppearance.DARK_SKIN_TONE


## The curl of a cut on a head whose photos' texture is [param views]' (each measure()'s "coherence", -1 unknown):
## [param curl], the matched render's, brought within what the first known texture tells -- straight, waving or
## curly (STRAIGHT_COHERENCE, CURLY_COHERENCE). With no texture known (too small, too soft or too dark a photo) the
## hair is straight at most where [param unread_straight], else the render's curl stays. The render was matched by
## the hair's shape, which does not tell its texture: on 3 045 FFHQ heads (2026-12-13) the curl of the render matched
## without the texture was the texture's own class for 23 % of the women with hair to show it and 42 % of the men --
## it waved for two in three -- while 77 % and 62 % of them have straight hair. The caller asks for it where straight
## hair is the rule; on a dark skin, where it is not, the render's curl is the better guess.
static func curl_for(curl: float, views: Array[Dictionary], unread_straight: bool = false) -> float:
	for view: Dictionary in views:
		var coherence: float = float(view.get("coherence", -1.0))
		if coherence < 0.0:
			continue
		if coherence >= STRAIGHT_COHERENCE:
			return minf(curl, STRAIGHT_CURL)
		if coherence < CURLY_COHERENCE:
			return maxf(curl, CURLY_CURL)
		return clampf(curl, WAVY_CURL.x, WAVY_CURL.y)
	return minf(curl, STRAIGHT_CURL) if unread_straight else curl


## The value of [param pairs] ([value, weight] each) that half the total weight reaches, the values sorted.
static func weighted_median(pairs: Array) -> float:
	return weighted_quantile(pairs, 0.5)


## The value of [param pairs] ([value, weight] each) that the share [param share] of the total weight reaches, the
## values sorted.
static func weighted_quantile(pairs: Array, share: float) -> float:
	if pairs.is_empty():
		return 0.0
	var sorted: Array = pairs.duplicate()
	sorted.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var total := 0.0
	for pair: Array in sorted:
		total += float(pair[1])
	var reached := 0.0
	for pair: Array in sorted:
		reached += float(pair[1])
		if reached >= share * total:
			return float(pair[0])
	return float(sorted[-1][0])


static func library() -> Dictionary:
	if _library.is_empty() and FileAccess.file_exists(LIBRARY_PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LIBRARY_PATH))
		if parsed is Dictionary:
			_library = parsed
	return _library
