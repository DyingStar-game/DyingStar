class_name PhotoMirror
extends RefCounted

## A character made from a photo, looked at as the photo looks at its person, and put right by what differs (the
## photo-to-character). The game's readers were set on photos and on tables of our heads: on one head drawn they do not land
## where the tables say -- a brow is where its hairs are, not where its skin is, a lid where the lashes' shade ends -- and what
## a photo asked for was not what the character showed (2026-12-25, 24 photos never seen: the brows' height followed the
## photos' with r = 0.51, the eyes' opening with 0.63, where the nose and the jaw are at 0.8). So the character is drawn
## (CreatorPreview.seen) from the photo's own angle and read by the same reader: how far it shows from what it was asked is its
## lean(), and it is built again with that taken off (FaceFromPhoto.build).
##
## Needs pictures, so a screen: without one, the character stays as FaceFromPhoto.make() made it.

## The square looked at: half its side in half face heights (forehead's top to chin), its middle that much under the brows'.
const HALF_SIDE: float = 2.6
const LOWER: float = 0.45
## The furthest the camera is taken for a photo that shows no perspective (m).
const MOST_DISTANCE: float = 6.0
## Its side in pixels, when it is drawn to be read.
const SIZE: int = 512
## How many times a character is drawn and built again; then the last one is drawn to be judged (settle()).
const ROUNDS: int = 3
## The furthest a landmark is believed to be read off its place (distances between the eyes): further, something else was read. (Not to be
## loosened for a chin that shows a little long to fall in its place: on the 20 people of NoW, whose heads were scanned, the character put
## right is 1.70 mm from the scan on average, 1.68 before; with 0.4 here and a shape three times as free to follow, 1.89. 2026-12-26.)
const MAX_LEAN: float = 0.15
## What a face is known by, each part's landmarks, and how far apart they are on the photos of two strangers of one sex, laid one on the
## other (distances between the irises; 1 589 of FFHQ's neutral faces seen from the front, 2026-12-25): a part counts by the share of that
## it is off. All 478 counted alike, a face with its eyes wide open was as near its photo as the same with the photo's narrowed ones.
const FEATURES: Dictionary = {
	"eyes": [[33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7, 468,
			263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249, 473], 0.044],
	"brows": [[70, 63, 105, 66, 107, 55, 65, 52, 53, 46, 300, 293, 334, 296, 336, 285, 295, 282, 283, 276], 0.058],
	"nose": [[1, 2, 4, 5, 6, 19, 94, 168, 195, 197, 98, 97, 326, 327, 48, 115, 220, 45, 275, 440, 344, 278, 64, 294, 129, 358], 0.061],
	"mouth": [[61, 146, 91, 181, 84, 17, 314, 405, 321, 375, 291, 409, 270, 269, 267, 0, 37, 39, 40, 185,
			78, 95, 88, 178, 87, 14, 317, 402, 318, 324, 308, 415, 310, 311, 312, 13, 82, 81, 80, 191], 0.048],
	"chin": [FaceFit.CHIN, 0.051],
}
## The same of the outline (the median ray), and of the lids' shape: each eye's between its corners, in its own widths.
const STRANGERS_OUTLINE: float = 0.115
const STRANGERS_LIDS: float = 0.034
const LIDS: Array = [[33, 133, [246, 161, 160, 159, 158, 157, 173, 7, 163, 144, 145, 153, 154, 155]],
	[263, 362, [466, 388, 387, 386, 385, 384, 398, 249, 390, 373, 374, 380, 381, 382]]]

## The hair's shade is brought this share of the way from what the first picture shows over the skin to what the photo does, and no further
## than this (as logarithms): the rest is the photo's light, which leaves a head's hair darker, or lighter, by half as a rule.
const SHADE_SHARE: float = 0.5
const SHADE_MOST: float = 0.7
## How much nearer its photo's a haircut may still come the first time it is moved by what it showed (a quarter of 147 did as much or more,
## 2026-12-26): one that was drawn but once is moved before one a little nearer that was moved already.
const FIRST_MOVE: float = 0.045

## How many times this one is drawn and built again: ROUNDS, and once more when two haircuts are nearly as near the photo's, for the second
## one to be drawn without the first being moved less.
var rounds: int = ROUNDS
## How far from its photo each character drawn showed, in their order: its face (gap_of()), its hair (PhotoHairFit.gap_shown()) and its
## brows (PhotoBrows.gap_of()).
var gaps := PackedFloat32Array()
var hair_gaps := PackedFloat32Array()
var brow_gaps := PackedFloat32Array()
var _photo: Dictionary  # FaceFromPhoto.see()'s
var _made: Dictionary  # FaceFromPhoto.build()'s, the last time
## What the character shows over what it was asked, so far (FaceFromPhoto.build()'s argument).
var _lean: Dictionary = {}
## The character whose face showed the nearest its photo's of those drawn: { "made", "gap": gap_of(), "lean": what it was built with,
## "next": the lean its picture asks for }; and how much of the way to that the next one is taken.
var _nearest: Dictionary = {}
var _stride: float = 1.0
## The hair, apart: the one does not wait for the other. Of each way of combing it that was drawn (HairCut.Part), the haircut that showed
## the nearest the photo's: { "hair_gap", "cut", "hair": PhotoHairFit.over()'s, "drawn": how many were combed so }. Which of two ways is
## the photo's is told by what they show, each moved by it.
var _hair: Dictionary = {}
## The haircut combed another way that is nearly as near as the one first made (FaceFromPhoto.build()'s), until it is worn.
var _rival: HairCut = null
## And the brows: { "gap": PhotoBrows.gap_of()'s, "asked": the measures they were chosen by, "shown": theirs, "worn": { field: value } }.
var _nearest_brows: Dictionary = {}
var _brows_stride: float = 1.0
## How light its hair must show over its skin (PhotoAppearance.hair_over_skin(); NAN before the first picture), and how much lighter than
## read it is made for that.
var _shade_wanted: float = NAN
var _shade: float = 0.0


## For the character [param made] by FaceFromPhoto.make().
func _init(made: Dictionary) -> void:
	_photo = made["seen"]
	_made = {"look": made["look"], "weights": made["weights"]}
	_rival = made.get("rival", null)
	if _rival != null:
		rounds += 1


func look() -> CharacterAppearance:
	return _made["look"]


## How the photo looks at its person, for the head of look(): stand()'s.
func view() -> Dictionary:
	return stand(CreatorLimits.limit(look()), _photo["front"], _made["weights"], float(_photo.get("near", -1.0)))


## How a photo whose landmarks are [param points] looks at a head: that of [param worn], wearing the photo's [param expression] to be laid
## on it. The square of the photo to show: "middle" (px), "unit" (half the face's height, px); the camera on the head at rest: "aim" (the
## point in the square's middle, m), "towards" (from there to the camera), "distance" (to it, m: a face taken from an arm's length has a
## larger nose, and must be looked at from there), "up", "half" (what half the square's side covers at the aim, m); and
## FaceFit.pose_on()'s. [param near]: from how near the photo was taken (FaceFit.fit()'s). {} without the solver.
static func stand(worn: CharacterAppearance, points: PackedVector3Array, expression: Dictionary, near: float = -1.0) -> Dictionary:
	var out: Dictionary = FaceFit.pose_on(worn, points, expression, near)
	if out.is_empty():
		return {}
	var at := func(i: int) -> Vector2: return Vector2(points[i].x, points[i].y)
	var unit: float = 0.5 * (at.call(PhotoHair.TOP) as Vector2).distance_to(at.call(PhotoHair.CHIN))
	var middle: Vector2 = 0.5 * ((at.call(PhotoHair.BROW_L) as Vector2) + (at.call(PhotoHair.BROW_R) as Vector2)) + Vector2(0.0, LOWER * unit)
	var basis: Basis = out["basis"]
	var scale: float = float(out["scale"])
	var origin: Vector3 = out["origin"]
	# The point of the head that shows there, as deep as the brows.
	var marks: PackedVector3Array = out["marks"]
	var depth: float = (scale * (basis * (0.5 * (marks[PhotoHair.BROW_L] + marks[PhotoHair.BROW_R]))) + origin).z
	var to_head: Basis = basis.transposed()
	var pivot: Vector3 = out["pivot"]
	var smaller: float = 1.0 - float(out["near"]) * (depth - pivot.z)  # what a pixel covers there, over what it does at the pivot
	var aim := Vector3(pivot.x + (middle.x - pivot.x) * smaller, pivot.y + (-middle.y - pivot.y) * smaller, depth)
	# The camera is before the pivot, as far as the photo was taken from.
	var eye := Vector3(pivot.x, pivot.y, pivot.z + 1.0 / maxf(float(out["near"]), 1.0 / (MOST_DISTANCE * scale)))
	out["middle"] = middle
	out["unit"] = unit
	out["aim"] = to_head * (aim - origin) / scale
	out["up"] = to_head.y
	out["towards"] = to_head * (eye - aim).normalized()
	out["distance"] = (eye - aim).length() / scale
	out["half"] = HALF_SIDE * unit * smaller / scale
	return out


## The character built again from what [param picture] of it shows (CreatorPreview.seen(view(), SIZE)); as it was when the reader
## finds no face there. From the nearest face of those drawn so far: where the last one went further from the photo's, half as far that
## way. (All the way each time, one photo in two came nearest at the second or the third round, then went off.) Any thread.
func put_right(picture: Image, from: Dictionary) -> CharacterAppearance:
	if _judge(picture, from):
		_lean = _between(_nearest["lean"], _nearest["next"], _stride)
		_lean.merge(_hair_to_move())
		if not _nearest_brows.is_empty():
			_lean["brows"] = PhotoBrows.corrected(_nearest_brows["asked"], _photo["brows"], _nearest_brows["shown"], _brows_stride)
		_lean["shade"] = _shade
		var again: Dictionary = FaceFromPhoto.build(_photo, _lean)
		if not again.is_empty():
			_made = again
	return look()


## The character whose face showed the nearest its photo's, with the haircut that did, [param picture] being the last one's. Any thread.
func settle(picture: Image, from: Dictionary) -> CharacterAppearance:
	_judge(picture, from)
	if not _nearest.is_empty():
		_made = _nearest["made"]
		_made["look"] = look().duplicate_appearance()
		if not _hair.is_empty():
			look().cut = _hair[_combed_nearest(0.0)]["cut"]
		for field: StringName in _nearest_brows.get("worn", {}):
			look().set(field, _nearest_brows["worn"][field])
		FaceFromPhoto.wear_colours(look(), _photo, _shade)
		look().canonicalise()
	return look()


## Sets what [param picture] of look() shows against the nearest so far; false when the reader finds no face there.
func _judge(picture: Image, from: Dictionary) -> bool:
	var seen: Dictionary = FaceFromPhoto.detector().call("Detect", picture, true)
	if not seen.get("found", false):
		return false
	_judge_hair(seen, picture, from)
	_judge_brows(seen, picture)
	_judge_shade(seen, picture)
	var gap: float = gap_of(seen, picture, from)
	gaps.append(gap)
	if _nearest.is_empty() or gap < float(_nearest["gap"]):
		_nearest = {"made": _made, "gap": gap, "lean": _lean, "next": lean(seen, picture, from)}
	else:
		_stride *= 0.5
	return true


## _judge()'s, of the hair. A cut that showed no nearer than another combed the same way still tells how far a cut is laid from what
## it shows: the next one is looked for over the mean of both.
func _judge_hair(seen: Dictionary, picture: Image, from: Dictionary) -> void:
	var laid := PhotoHairFit.new()
	var worn: CharacterAppearance = CreatorLimits.limit(look())
	if worn.hair == 0 or not PhotoHairFit.available() \
			or not laid.add(worn, _photo["photos"][0], _photo["reads"][0]["detection"], _made["weights"], PackedFloat32Array(),
					float(_photo.get("near", -1.0))):
		return
	var shown: Dictionary = laid.shown(picture, seen["mask"], from)
	var cut: HairCut = worn.hair_cut()
	var gap: float = laid.gap_shown(shown) + PhotoHairFit.against(cut, _photo["traits"]["look"])
	hair_gaps.append(gap)
	var over: PackedFloat32Array = laid.over(cut, shown["hair"])
	var way: Dictionary = _hair.get_or_add(cut.part, {"hair_gap": INF, "drawn": 0})
	way["drawn"] += 1
	if gap < float(way["hair_gap"]):
		way.merge({"hair_gap": gap, "cut": cut, "hair": over}, true)
	else:
		var before: PackedFloat32Array = way["hair"]
		for i in over.size():
			over[i] = 0.5 * (over[i] + before[i])
		way["hair"] = over


## Of the ways of combing the hair that were drawn, the one that showed the nearest the photo's, one drawn but once taken as [param first]
## nearer.
func _combed_nearest(first: float) -> int:
	var out: int = -1
	var least: float = INF
	for part: int in _hair:
		var gap: float = float(_hair[part]["hair_gap"]) - (first if _hair[part]["drawn"] == 1 else 0.0)
		if gap < least:
			least = gap
			out = part
	return out


## What FaceFromPhoto.build() is told of the hair: the rival is to be worn, or the haircut that promises most is to be moved, combed as
## it is or as none was yet.
func _hair_to_move() -> Dictionary:
	if _rival != null:
		var rival: HairCut = _rival
		_rival = null
		return {"rival": rival}
	if _hair.is_empty():
		return {}
	var way: int = _combed_nearest(FIRST_MOVE)
	var others: Array = _hair.keys()
	others.erase(way)
	return {"cut": _hair[way]["cut"], "hair": _hair[way]["hair"], "beaten": others}


## _judge()'s, of the brows.
func _judge_brows(seen: Dictionary, picture: Image) -> void:
	var shown: Dictionary = PhotoBrows.measure(picture, seen)
	if shown.is_empty() or (_photo["brows"] as Dictionary).is_empty():
		return
	var gap: float = PhotoBrows.gap_of(_photo["brows"], shown)
	brow_gaps.append(gap)
	if _nearest_brows.is_empty() or gap < float(_nearest_brows["gap"]):
		var worn: Dictionary = {}
		for field: StringName in [&"eyebrows", &"brow_shade", &"brow_density"]:
			worn[field] = look().get(field)
		_nearest_brows = {"gap": gap, "asked": _lean.get("brows", _photo["brows"]), "shown": shown, "worn": worn}
	else:
		_brows_stride *= 0.5


## _judge()'s, of the hair's shade.
func _judge_shade(seen: Dictionary, picture: Image) -> void:
	var theirs: float = PhotoAppearance.hair_over_skin(_photo["colours"])
	var ours: float = PhotoAppearance.hair_over_skin(PhotoAppearance.measure(picture, seen))
	if is_nan(theirs) or is_nan(ours):
		return
	if is_nan(_shade_wanted):
		_shade_wanted = ours + clampf(SHADE_SHARE * (theirs - ours), -SHADE_MOST, SHADE_MOST)
	_shade += _shade_wanted - ours


## [param share] of the way from the lean [param a] to [param b].
static func _between(a: Dictionary, b: Dictionary, share: float) -> Dictionary:
	var from: PackedVector2Array = a.get("points", PackedVector2Array())
	var out: Dictionary = b.duplicate()
	var points: PackedVector2Array = b["points"].duplicate()
	for i in points.size():
		points[i] = (from[i] if not from.is_empty() else Vector2.ZERO).lerp(points[i], share)
	out["points"] = points
	return out


## How far the character shows from its photo: 0 the same face, 1 as far as a stranger's. The mean over what a face is known by (FEATURES,
## its lids' shape, its outline), the photo's expression taken off, less what a shift, a tilt or another size of the whole head
## explains: that is where the photo stands, not who it shows.
func gap_of(seen: Dictionary, picture: Image, from: Dictionary) -> float:
	var px: float = pixel(picture, from)
	var off: PackedVector2Array = _off(seen, picture, from)
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	for i in FaceFit.FACE_OVAL:
		weights[i] = 0.0
	var shown := PackedVector2Array()
	var wanted := PackedVector2Array()
	for i in off.size():
		shown.append(Vector2(seen["points"][i].x, seen["points"][i].y) * px)
		wanted.append(shown[i] - off[i])
	var way: Transform2D = _nearest_way(shown, wanted, weights)
	var parts := PackedFloat32Array()
	for feature: String in FEATURES:
		var sum: float = 0.0
		for i: int in FEATURES[feature][0]:
			sum += (way * shown[i]).distance_to(wanted[i])
		parts.append(sum / FEATURES[feature][0].size() / _pupils() / float(FEATURES[feature][1]))
	parts.append(_lids_off(shown, wanted) / STRANGERS_LIDS)
	var theirs: Dictionary = _photo["outline"]
	var ours: Dictionary = PhotoOutline.measure(seen)
	if not theirs.is_empty() and not ours.is_empty():
		px *= way.get_scale().x
		var edges := PackedFloat32Array()
		# (The mask does not read an edge where it does on a photo, on a drawing.)
		var short: float = (PhotoOutline.MASK_OVER_FACE - PhotoOutline.MASK_OVER_RENDER) * float(from["scale"])
		for w in ours["edges"].size():
			if theirs["edges"][w] > 0.0 and ours["edges"][w] > 0.0 and not theirs["covered"][w]:
				var over: float = short if PhotoOutline.ray_of(w).x < PhotoOutline.UNDER_JAW else 0.0
				edges.append(absf(ours["edges"][w] * px + over - theirs["edges"][w]))
		edges.sort()
		if not edges.is_empty():
			parts.append(minf(edges[edges.size() / 2] / _pupils() / STRANGERS_OUTLINE, 1.0))
	var out: float = 0.0
	for part in parts:
		out += part / parts.size()
	return out


## How far the lids are from [param wanted]'s, each eye laid by its corners (its widths).
static func _lids_off(shown: PackedVector2Array, wanted: PackedVector2Array) -> float:
	var sum: float = 0.0
	var count: int = 0
	for eye: Array in LIDS:
		var ours: Vector2 = shown[eye[1]] - shown[eye[0]]
		var theirs: Vector2 = wanted[eye[1]] - wanted[eye[0]]
		for i: int in eye[2]:
			var a: Vector2 = shown[i] - shown[eye[0]]
			var b: Vector2 = wanted[i] - wanted[eye[0]]
			var at := Vector2(a.dot(ours), ours.cross(a)) / ours.length_squared()
			var to := Vector2(b.dot(theirs), theirs.cross(b)) / theirs.length_squared()
			sum += at.distance_to(to)
			count += 1
	return sum / count


## The shift, tilt and size that lay the points [param from] nearest [param to], each counting [param weights].
static func _nearest_way(from: PackedVector2Array, to: PackedVector2Array, weights: PackedFloat32Array) -> Transform2D:
	var mean_from := Vector2.ZERO
	var mean_to := Vector2.ZERO
	var count: float = 0.0
	for i in from.size():
		mean_from += from[i] * weights[i]
		mean_to += to[i] * weights[i]
		count += weights[i]
	if count <= 0.0:
		return Transform2D.IDENTITY
	mean_from /= count
	mean_to /= count
	var turn := Vector2.ZERO  # the turn and the size, as one complex number
	var spread: float = 0.0
	for i in from.size():
		var a: Vector2 = from[i] - mean_from
		var b: Vector2 = to[i] - mean_to
		turn += Vector2(a.dot(b), a.cross(b)) * weights[i]
		spread += a.length_squared() * weights[i]
	turn /= maxf(spread, 1e-6)
	var way := Transform2D(Vector2(turn.x, turn.y), Vector2(-turn.y, turn.x), Vector2.ZERO)
	way.origin = mean_to - way.basis_xform(mean_from)
	return way


func _pupils() -> float:
	var front: PackedVector3Array = _photo["front"]
	return Vector2(front[468].x, front[468].y).distance_to(Vector2(front[473].x, front[473].y))


## What a pixel of the character's [param picture], drawn as [param from] (stand()'s) says, covers of the photo (its pixels), and where on
## it its top left corner is.
static func pixel(picture: Image, from: Dictionary) -> float:
	return 2.0 * HALF_SIDE * float(from["unit"]) / picture.get_width()


static func corner(from: Dictionary) -> Vector2:
	return (from["middle"] as Vector2) - Vector2.ONE * HALF_SIDE * float(from["unit"])


## How far each landmark of the character drawn ([param seen], [param picture], [param from]: lean()'s) is from the photo's (its pixels).
##
## The photo wears its expression and the character none: what the fit found of it is taken off the photo's landmarks first.
func _off(seen: Dictionary, picture: Image, from: Dictionary) -> PackedVector2Array:
	var points: PackedVector3Array = seen["points"]
	var px: float = pixel(picture, from)
	var at: Vector2 = corner(from)
	var data: FaceFitData = FaceFitData.load_shared()
	var worn_marks: PackedVector2Array = FaceFit.laid(from["marks"], from)  # with the photo's expression, as tall as it stands
	var marks: PackedVector2Array = FaceFit.laid(data.landmarks(_rest()), from)
	var front: PackedVector3Array = _photo["front"]
	var out := PackedVector2Array()
	for i in points.size():
		var wanted: Vector2 = Vector2(front[i].x, front[i].y) - (worn_marks[i] - marks[i])
		out.append(at + Vector2(points[i].x, points[i].y) * px - wanted)
	return out


## The body of look() at rest, as it is drawn (within the creator's limits), as tall as it stands (m).
func _rest() -> PackedVector3Array:
	var order: HumanBuilder.Order = HumanBuilder.order_for(CreatorLimits.limit(look()), false)
	var rest: PackedVector3Array = HumanBuilder.prepare().morph(order.targets, order.weights)
	var stature: float = HumanBuilder.stature_of(order, rest)
	for i in rest.size():
		rest[i] *= stature
	return rest


## What the character shows ([param seen]: FaceDetectNative.Detect's on its [param picture], drawn as [param from] says) over what the photo
## does, on top of the lean found so far: "points", per landmark (px of the photo). (Not its outline: the mask does not read it on a drawing
## where it does on a photo, and PhotoOutline takes our head's from its shape.)
func lean(seen: Dictionary, picture: Image, from: Dictionary) -> Dictionary:
	var over: PackedVector2Array = _off(seen, picture, from)
	var most: float = MAX_LEAN * _pupils()
	var before: PackedVector2Array = _lean.get("points", PackedVector2Array())
	var points := PackedVector2Array()
	for i in over.size():
		points.append(((before[i] if not before.is_empty() else Vector2.ZERO) + over[i]).limit_length(most))
	return {"points": points}
