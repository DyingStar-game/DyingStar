class_name PhotoLines
extends RefCounted

## The lines of a face and the dimple of its chin, as its photo shows them.
##
## Up to 2026-12-28 a character made from a photo had the lines of its age: a man of 47 with a smooth forehead was given five furrows
## across it, a woman of 20 folds she had not, and nobody had a dimple.
##
## Read by a network (face_lines.onnx, run by FaceDetectNative.Lines; tools/character/face_survey/lines_read.py teaches it and has its
## figures). How deep the lines of each zone are it learnt on 16,000 faces of FFHQ, whose lines another one traced after a thousand traced
## by hand, told as how deep ours would have to be drawn to show as much. It tells those of a face at rest: what a smile or a frown folds
## is taken off, since our faces fold as they smile. On a small or a blurred photo it tells what is usual at the age it sees. The dimples
## it learnt on chins told by eye.

## Which of ComplexionMaps' zones each reading is of: all but the neck, which no face tells.
const ZONES: Array[int] = [0, 1, 2, 3, 4, 5, 6, 8]
## The steps the wrinkles are looked for by, from none to all.
const STEPS: int = 100
## What the network gives of a chin, in order: whether it has a dimple (logit), which kind (three logits, the order of
## human_skin_cleft.gdshaderinc), how far under the middle of its landmarks (cm) and how deep CharacterAppearance.CHIN_CLEFT has to be.
const DIMPLE: int = 0
const KINDS: int = 1
const DOWN: int = 4
const DEEP: int = 5
const CHIN_TOLD: int = 6
## A dimple less likely than x is none, more than y is as deep as it is told.
const DIMPLE_SHOWS := Vector2(0.35, 0.65)
## One that shows is worn this deep at least (x), and so many times as deep as it is told (y): unsure of each, the network tells them all
## near the middle (off by 0.25, where they differ by 0.41), and one that hardly shows passes for one that was missed.
const DIMPLE_WORN := Vector2(0.5, 1.25)
## Where the shader draws the middle of each kind (mm under the landmarks' middle), and how far up or down of it people's are.
const KIND_DOWN: Array[float] = [2.3, 5.7, 1.7]
const KIND_SPREAD: float = 3.0


## The lines of the face of [param detection] (FaceDetectNative.Detect's) on [param image]: of_outputs()'; {} without a face or the network.
static func read(image: Image, detection: Dictionary, detector: Object) -> Dictionary:
	if detector == null or image == null or not detection.get("found", false) or not detector.has_method("Lines"):
		return {}
	return of_outputs(detector.call("Lines", image, detection["points"]))


## Of the network's [param outputs], each for a photo then for its mirror image, end to end: { "lines": how deep those of each of ZONES are
## (the logarithm, 1 = as drawn), "doubt": how far off each may be (its deviation), "dimple": how likely the chin has one, 0..1, "kind": 0 a
## groove, 1 a notch, 2 a pit, "height": where among those of its kind it is, 0 (up) .. 1, "deep": 0..1, "eyes": what it gives of their
## make-up, as it comes (PhotoMakeup.of) }; {} for none.
static func of_outputs(outputs: Dictionary) -> Dictionary:
	var lines: PackedFloat32Array = _both(outputs.get("lines", PackedFloat32Array()), ZONES.size() * 2)
	var chin: PackedFloat32Array = _both(outputs.get("chin_told", PackedFloat32Array()), CHIN_TOLD)
	if lines.is_empty() or chin.is_empty():
		return {}
	var doubt := PackedFloat32Array()
	for k in ZONES.size():
		doubt.append(exp(lines[ZONES.size() + k]))
	var kind: int = 0
	for k in KIND_DOWN.size():
		kind = k if chin[KINDS + k] > chin[KINDS + kind] else kind
	return {
		"lines": lines.slice(0, ZONES.size()), "doubt": doubt, "dimple": 1.0 / (1.0 + exp(-chin[DIMPLE])), "kind": kind,
		"height": clampf(0.5 + (chin[DOWN] * 10.0 - KIND_DOWN[kind]) / (2.0 * KIND_SPREAD), 0.0, 1.0), "deep": clampf(chin[DEEP], 0.0, 1.0),
		"eyes": _both(outputs.get("eyes_told", PackedFloat32Array()), PhotoMakeup.TOLD),
	}


## Gives [param look] the wrinkles and the dimple [param told] (read()'s; {}: those of its age, and none), without the dimple when a beard
## hides it ([param bearded]). Returns what is left for its skin's seed to give: PhotoSeed.of()'s "lines" and "cleft".
static func wear(look: CharacterAppearance, told: Dictionary, bearded: bool) -> Dictionary:
	var dimple: int = CharacterAppearance.modifier_id(CharacterAppearance.CHIN_CLEFT)
	look.modifiers.erase(dimple)
	if told.is_empty():
		return {"lines": PackedFloat32Array(), "cleft": PackedFloat32Array()}
	look.wrinkles = wrinkles_of(told["lines"], look)
	var own := PackedFloat32Array()
	own.resize(ComplexionMaps.LINES_SPREAD.size())
	for k in ZONES.size():
		own[ZONES[k]] = told["lines"][k] - log(_usual(ZONES[k], look.wrinkles, look))
	var deep: float = 0.0 if bearded else clampf(float(told["deep"]) * DIMPLE_WORN.y, DIMPLE_WORN.x, 1.0) * smoothstep(DIMPLE_SHOWS.x,
			DIMPLE_SHOWS.y, float(told["dimple"]))
	if deep < 0.05:
		return {"lines": own, "cleft": PackedFloat32Array()}
	look.modifiers[dimple] = deep
	return {"lines": own, "cleft": PackedFloat32Array([told["kind"], told["height"]])}


## The wrinkles (CharacterAppearance.wrinkles) with which most faces of [param look]'s sex and origins have lines the nearest to
## [param lines] (ZONES, the logarithm), each zone's in what sets one person's apart from another's.
static func wrinkles_of(lines: PackedFloat32Array, look: CharacterAppearance) -> float:
	var best: float = 0.0
	var least: float = INF
	for step in STEPS + 1:
		var tried: float = float(step) / STEPS
		var off: float = 0.0
		for k in ZONES.size():
			off += pow((lines[k] - log(_usual(ZONES[k], tried, look))) / ComplexionMaps.LINES_SPREAD[ZONES[k]], 2.0)
		if off < least:
			least = off
			best = tried
	return best


static func _usual(zone: int, wrinkles: float, look: CharacterAppearance) -> float:
	return ComplexionMaps.usual_lines(zone, wrinkles, 1.0 - 2.0 * float(look.macros["gender"]), look.kin())


## The mean of a photo's readings and of its mirror image's, [param each] of them; empty when [param both] has not as many.
static func _both(both: PackedFloat32Array, each: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if both.size() == each * 2:
		for k in each:
			out.append(0.5 * (both[k] + both[each + k]))
	return out
