class_name PhotoMirror
extends RefCounted

## A character made from a photo, looked at as the photo looks at its person, and put right by what differs (the
## photo-to-character). What a photo asks for is not all of what the character shows: a brow is where its hairs are, not where its skin
## is, a lid where the lashes' shade ends, and hair lies as it is combed. So the character is drawn (CreatorPreview.seen) from the photo's
## own angle and read by the same reader, and how far its brows, its lids and its hair show from what they were asked is taken off when
## it is built again (FaceFromPhoto.build).
##
## The rest of its face is left as the photo told it: it was put right so too, and got no nearer but further from the true one
## (FaceFromPhoto).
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
## The furthest a landmark is believed to be read off its place (distances between the eyes): further, something else was read.
const MAX_LEAN: float = 0.15
## The eyes' landmarks, and how far apart they are on the photos of two strangers of one sex, laid one on the other (distances between the
## irises; 1 589 of FFHQ's neutral faces seen from the front, 2026-12-25): they count by the share of that they are off.
const EYES: Array[int] = [33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7, 468,
	263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249, 473]
const STRANGERS_EYES: float = 0.044
## The same of the lids' shape: each eye's between its corners, in its own widths.
const STRANGERS_LIDS: float = 0.034
const LIDS: Array = [[33, 133, [246, 161, 160, 159, 158, 157, 173, 7, 163, 144, 145, 153, 154, 155]],
	[263, 362, [466, 388, 387, 386, 385, 384, 398, 249, 390, 373, 374, 380, 381, 382]]]

## The hair's shade is brought this share of the way from what the first picture shows over the skin to what the photo does, and no further
## than this (as logarithms): the rest is the photo's light, which leaves a head's hair darker, or lighter, by half as a rule. Less, or not
## at all, for dark hair, which shines (PhotoLook.light_told()).
const SHADE_SHARE: float = 0.5
const SHADE_MOST: float = 0.7
## How much nearer its photo's a haircut may still come the first time it is moved by what it showed (a quarter of 147 did as much or more,
## 2026-12-26): one that was drawn but once is moved before one a little nearer that was moved already.
const FIRST_MOVE: float = 0.045

## How many times this one is drawn and built again: ROUNDS, and once more when two haircuts are nearly as near the photo's, for the second
## one to be drawn without the first being moved less.
var rounds: int = ROUNDS
## How far from its photo each character drawn showed, in their order: its eyes (gap_of()), its hair (PhotoHairFit.gap_shown()) and its
## brows (how heavy they are, PhotoBrows.gap_of(), and how far one of their style is then left from the photo's line).
var gaps := PackedFloat32Array()
var hair_gaps := PackedFloat32Array()
var brow_gaps := PackedFloat32Array()
var _photo: Dictionary  # FaceFromPhoto.see()'s
var _photo_line := PackedFloat32Array()  # PhotoBrows.line()'s, of the photo
## The line its face's brows would have with no slider moved and of no style (PhotoBrows.line()'s, less added()'s), as each picture of it
## showed: per place, the sum and how many. It is the face's own: each picture tells it better.
var _bare := PackedVector2Array()
var _made: Dictionary  # FaceFromPhoto.build()'s, the last time
## What the character shows over what it was asked, so far (FaceFromPhoto.build()'s argument).
var _lean: Dictionary = {}
## The character whose eyes showed the nearest their photo's of those drawn: { "made", "gap": gap_of(), "lean": what it was built with,
## "next": the lean its picture asks for }; and how much of the way to that the next one is taken.
var _nearest: Dictionary = {}
var _stride: float = 1.0
## The hair, apart: the one does not wait for the other. Of each way of combing it that was drawn (HairCut.Part), the haircut that showed
## the nearest the photo's: { "hair_gap", "cut", "hair": PhotoHairFit.over()'s, "drawn": how many were combed so }. Which of two ways is
## the photo's is told by what they show, each moved by it.
var _hair: Dictionary = {}
## The haircut combed another way that is nearly as near as the one first made (FaceFromPhoto.build()'s), until it is worn.
var _rival: HairCut = null
## And the brows: what they read on its face over what the tables have of those it wore (PhotoBrows.expected()), as each picture showed
## them: { style: { measure: the sum and how many } }. Its face's own, too: once it is off, the tables tell how any brow reads there within
## a third of the spreads (16 faces, 2026-12-27), where one picture is off by one; and those of a style that was drawn nearer yet.
var _brows_over: Dictionary = {}
## How light its hair must show over its skin (PhotoAppearance.hair_over_skin(); NAN before the first picture), and how much lighter than
## read it is made for that.
var _shade_wanted: float = NAN
var _shade: float = 0.0


## For the character [param made] by FaceFromPhoto.make().
func _init(made: Dictionary) -> void:
	_photo = made["seen"]
	_made = {"look": made["look"], "weights": made["weights"], "read": made["read"], "near": float(made.get("near", -1.0))}
	_rival = made.get("rival", null)
	if _rival != null:
		rounds += 1
	_bare.resize(PhotoBrows.LINE_AT.size())
	if not (_photo.get("photos", []) as Array).is_empty():
		_photo_line = PhotoBrows.line(_photo["photos"][0], _photo["reads"][0]["detection"])


func look() -> CharacterAppearance:
	return _made["look"]


## How the photo looks at its person, for the head of look(): stand()'s.
func view() -> Dictionary:
	return stand(CreatorLimits.limit(look()), _photo["front"], _made)


## How a photo whose landmarks are [param points] looks at a head: that of [param worn], standing there as [param face] says (its
## expression, "weights"; "near"; "read": FaceFromPhoto.shape_of()'s). The square of the photo to show: "middle" (px), "unit"
## (half the face's height, px); the camera on the head at rest: "aim" (the point in the square's middle, m), "towards" (from
## there to the camera), "distance" (to it, m: a face taken from an arm's length has a larger nose, and must be looked at from
## there), "up", "half" (what half the square's side covers at the aim, m); and FaceFit.pose_on()'s. {} without the solver.
static func stand(worn: CharacterAppearance, points: PackedVector3Array, face: Dictionary = {}) -> Dictionary:
	var out: Dictionary = FaceFit.pose_on(worn, points, face.get("weights", {}), float(face.get("near", -1.0)),
			face.get("read", PackedVector3Array()))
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
## finds no face there. From the nearest of those drawn so far: where the last one went further from the photo, half as far that way. (All
## the way each time, one photo in two came nearest at the second or the third round, then went off.) Any thread.
func put_right(picture: Image, from: Dictionary) -> CharacterAppearance:
	if _judge(picture, from):
		_lean = _between(_nearest["lean"], _nearest["next"], _stride)
		_lean.merge(_hair_to_move())
		_lean.merge({"brows": _brows_asked(), "line": _line_lacks(), "shade": _shade}, true)
		var again: Dictionary = FaceFromPhoto.build(_photo, _lean)
		if not again.is_empty():
			_made = again
	return look()


## The character whose eyes showed the nearest their photo's, with the haircut that did and, of the brows that were drawn on its face, those
## that all that was seen there tells to be the photo's; [param picture] is the last one's. Any thread.
func settle(picture: Image, from: Dictionary) -> CharacterAppearance:
	_judge(picture, from)
	if not _nearest.is_empty():
		_made = _nearest["made"]
		_made["look"] = look().duplicate_appearance()
		if not _hair.is_empty():
			look().cut = _hair[_combed_nearest(0.0)]["cut"]
		FaceFromPhoto.wear_colours(look(), _photo, _shade)
		FaceFromPhoto.wear_brows(look(), FaceFromPhoto.brows_of(_photo,
				{"brows": _brows_asked().merged({"settled": not _brows_over.is_empty()}), "line": _line_lacks(), "shade": _shade}))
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
			or not laid.add(worn, _photo["photos"][0], _photo["reads"][0]["detection"], _made):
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
	var worn: CharacterAppearance = CreatorLimits.limit(look())
	var line: PackedFloat32Array = PhotoBrows.line(picture, seen)
	var added: PackedFloat32Array = PhotoBrows.added(worn)
	for k in line.size():
		if not is_nan(line[k]):
			_bare[k] += Vector2(line[k] - added[k], 1.0)
	var shown: Dictionary = PhotoBrows.measure(picture, seen)
	if shown.is_empty() or (_photo["brows"] as Dictionary).is_empty():
		return
	var brows: Dictionary = {"style": worn.eyebrows, "shade": PhotoBrows.shade_shown(worn), "density": worn.brow_density,
			"thickness": worn.brow_thickness}
	var told: Dictionary = PhotoBrows.expected(brows, worn.is_female(), FaceFromPhoto.brows_hair(worn))
	var over: Dictionary = _brows_over.get_or_add(worn.eyebrows, {})
	for key: String in told:
		if float(shown.get(key, -1.0)) >= 0.0:
			over[key] = over.get(key, Vector2.ZERO) + Vector2(float(shown[key]) - float(told[key]), 1.0)
	var off: float = PhotoBrows.laid(_line_lacks(), worn.eyebrows, _photo["face"]["weights"])["off"]
	brow_gaps.append(sqrt(PhotoBrows.gap_of(_photo["brows"], shown) ** 2 + off))


## What its brows are to be by the tables, to read as the photo's on its face: any, by all that were drawn there, and each of those by
## itself ("drawn": PhotoBrows.look_for()).
func _brows_asked() -> Dictionary:
	var drawn: Dictionary = {}
	var all: Dictionary = {}
	for style: int in _brows_over:
		drawn[style] = _brows_less(_brows_over[style])
		for key: String in _brows_over[style]:
			all[key] = all.get(key, Vector2.ZERO) + _brows_over[style][key]
	var out: Dictionary = _brows_less(all)
	if not drawn.is_empty():
		out["drawn"] = drawn
	return out


## What the photo's brows measure, less [param over] (one of _brows_over's).
func _brows_less(over: Dictionary) -> Dictionary:
	var out: Dictionary = (_photo["brows"] as Dictionary).duplicate()
	for key: String in over:
		if float(out.get(key, -1.0)) >= 0.0:
			out[key] = maxf(float(out[key]) - over[key].x / over[key].y, 0.0)
	return out


## What its brows must add to its face's own line to lie on the photo's, less what its smile has there (PhotoBrows.laid()); NAN where
## either was not read.
func _line_lacks() -> PackedFloat32Array:
	var out: PackedFloat32Array = PhotoBrows.at_rest(_photo_line, float((_made["weights"] as Dictionary).get(FaceFit.SMILE, 0.0)))
	for k in out.size():
		out[k] = out[k] - _bare[k].x / _bare[k].y if _bare[k].y > 0.0 else NAN
	return out


## _judge()'s, of the hair's shade.
func _judge_shade(seen: Dictionary, picture: Image) -> void:
	var theirs: float = PhotoAppearance.hair_over_skin(_photo["colours"])
	var ours: float = PhotoAppearance.hair_over_skin(PhotoAppearance.measure(picture, seen))
	if is_nan(theirs) or is_nan(ours):
		return
	var traits: Dictionary = _photo["traits"]
	var told: float = PhotoLook.light_told(PhotoLook.colours_of(traits["look"], float(traits["hair"][&"grey"]), PackedFloat32Array(),
			float(traits["years"])))
	if is_nan(_shade_wanted):
		_shade_wanted = ours + clampf(SHADE_SHARE * told * (theirs - ours), -SHADE_MOST, SHADE_MOST)
	# (Nor is dark hair kept as light as it first showed: that moved with its cut, and brown hair went black for it.)
	_shade += told * (_shade_wanted - ours)


## [param share] of the way from the lean [param a] to [param b].
static func _between(a: Dictionary, b: Dictionary, share: float) -> Dictionary:
	var from: PackedVector3Array = a["drawn"] if a.has("drawn") else FaceFitData.load_shared().usual_of(FaceFitData.Reading.PHOTO)
	var out: Dictionary = b.duplicate()
	var drawn: PackedVector3Array = b["drawn"].duplicate()
	for i in drawn.size():
		drawn[i] = from[i].lerp(drawn[i], share)
	out["drawn"] = drawn
	return out


## How far the character's eyes show from its photo's: 0 the same, 1 as far as a stranger's. The mean of where they are and of the lids'
## shape, the photo's expression taken off, less what a shift, a tilt or another size of the whole head explains: that is where the photo
## stands, not who it shows.
func gap_of(seen: Dictionary, picture: Image, from: Dictionary) -> float:
	var shown: PackedVector2Array = _on_photo(seen, picture, from)
	var wanted: PackedVector2Array = _wanted(from)
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	for i in FaceFit.FACE_OVAL:
		weights[i] = 0.0
	var way: Transform2D = _nearest_way(shown, wanted, weights)
	var pupils: float = wanted[468].distance_to(wanted[473])
	var sum: float = 0.0
	for i in EYES:
		sum += (way * shown[i]).distance_to(wanted[i])
	return 0.5 * (_lids_off(shown, wanted) / STRANGERS_LIDS + sum / EYES.size() / pupils / STRANGERS_EYES)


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


## What a pixel of the character's [param picture], drawn as [param from] (stand()'s) says, covers of the photo (its pixels), and where on
## it its top left corner is.
static func pixel(picture: Image, from: Dictionary) -> float:
	return 2.0 * HALF_SIDE * float(from["unit"]) / picture.get_width()


static func corner(from: Dictionary) -> Vector2:
	return (from["middle"] as Vector2) - Vector2.ONE * HALF_SIDE * float(from["unit"])


## Where each landmark of the character drawn is on the photo (its pixels): [param seen] is FaceDetectNative.Detect's on its
## [param picture], drawn as [param from] says.
static func _on_photo(seen: Dictionary, picture: Image, from: Dictionary) -> PackedVector2Array:
	var px: float = pixel(picture, from)
	var at: Vector2 = corner(from)
	var out := PackedVector2Array()
	for point: Vector3 in seen["points"]:
		out.append(at + Vector2(point.x, point.y) * px)
	return out


## What the photo's expression, which the character does not wear, moves each landmark by (px of the photo).
func _expression(from: Dictionary) -> PackedVector2Array:
	var out: PackedVector2Array = FaceFit.laid(from["marks"], from)
	var without: PackedVector2Array = FaceFit.laid(FaceFit.marks_of(CreatorLimits.limit(look())), from)
	for i in out.size():
		out[i] -= without[i]
	return out


## Where they are to be: the photo's own, its expression taken off.
func _wanted(from: Dictionary) -> PackedVector2Array:
	var worn: PackedVector2Array = _expression(from)
	var front: PackedVector3Array = _photo["front"]
	var out := PackedVector2Array()
	for i in front.size():
		out.append(Vector2(front[i].x, front[i].y) - worn[i])
	return out


## How far off its landmarks the character is read (as _on_photo()): "drawn", per landmark (m on its head, across the view), for
## FaceFit.at_rest(). Once the rest of its face is laid on the photo's: what a drawing shows shifted, turned or larger as a whole is
## where it is read to stand, and taken for its lids' own it closed them.
func lean(seen: Dictionary, picture: Image, from: Dictionary) -> Dictionary:
	var shown: PackedVector2Array = _on_photo(seen, picture, from)
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	for i: int in FaceFit.FACE_OVAL + FaceFit.REST_MARKS:
		weights[i] = 0.0
	shown = _nearest_way(shown, _wanted(from), weights) * shown
	var marks: PackedVector3Array = FaceFit.marks_of(CreatorLimits.limit(look()))
	var laid: PackedVector2Array = FaceFit.laid(marks, from)
	var basis: Basis = from["basis"]
	var most: float = MAX_LEAN * marks[468].distance_to(marks[473])
	var drawn := PackedVector3Array()
	for i in shown.size():
		var off: Vector2 = shown[i] - laid[i]
		var nearer: float = (float(from["scale"]) * (basis * marks[i]) + from["origin"] - from["pivot"]).z
		var metre: float = float(from["scale"]) / maxf(1.0 - float(from["near"]) * nearer, 0.1)  # (px a metre covers there)
		drawn.append((basis.transposed() * Vector3(off.x, -off.y, 0.0) / metre).limit_length(most))
	return {"drawn": drawn}
