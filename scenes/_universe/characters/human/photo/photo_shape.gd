class_name PhotoShape
extends RefCounted

## The shape of a face as its photo shows it, beside what its landmarks tell (FaceFit): how light falls on a cheekbone, the edges of a
## nose, a fold.
##
## Faces that are not alike have the same landmarks. Of what sets the relief of a face apart from that of people like it, those of a photo
## from the front tell a third (Ava-256's 256 people, whose heads are known): the rest was the mean face's, and a mean face is smooth.
##
## Read by a network (face_shape.onnx, run by FaceDetectNative.Shape), taught on pictures of our own characters, whose shape is known, and
## on photos, by which way a much larger network says their skin faces (tools/character/face_survey/shape_train.py). It looks at the picture
## where the landmarks lie, and tells how much the face has of each of FacePopulation's keys but the first, how much it smiles
## (FaceFitData.SMILES), and how surely: FaceFit weighs its word against the landmarks'. Both together tell 0.38 of that relief
## (2026-12-28); the larger network's own word, 0.44: the rest does not show from the front.
##
## A smile is told with the shape for it to be taken off it (tools/character/face_survey/smile_seen.py). Taken for a shape, it widened the
## mouth and the nose of whoever smiled by as much as sets two people apart, and thinned their lips (2026-12-27).

## What its word on whose usual face it began from counts, beside the origins read on the photo (kin()): its errors go together more than it
## says. (On Ava-256's 256 people, the likeliest is theirs for 0.944 at a tenth, 0.939 at the whole; as read, for 0.914.)
const KIN_SHARE: float = 0.1
## The odds an origin has where the photo's network sees none of it, all of them together.
const KIN_DOUBT: float = 0.1


## The face of [param detection] (FaceDetectNative.Detect's) on [param image]: { "ways": how much it has of each of those keys, then of each
## smile (weights), "sure": how surely that is told, all together (the inverse of the errors' covariance) }; {} without a face or
## the network.
static func read(image: Image, detection: Dictionary, detector: Object) -> Dictionary:
	if detector == null or image == null or not detection.get("found", false) or not detector.has_method("Shape"):
		return {}
	return of_outputs(detector.call("Shape", image, detection["points"]))


## read()'s, of the network's [param outputs]: its "ways" for a photo and for its mirror image, end to end, on which what makes a face
## uneven is the other way round; {} for none.
static func of_outputs(outputs: Dictionary) -> Dictionary:
	var both: PackedFloat32Array = outputs.get("ways", PackedFloat32Array())
	var law: PackedStringArray = FacePopulation.keys().slice(1)
	var each: int = law.size() + FaceFitData.SMILES.size()
	if law.is_empty() or both.size() != each * 2:
		return {}
	var ways := PackedFloat32Array()
	for k in each:
		var uneven: bool = k < law.size() and law[k].begins_with(FacePopulation.UNEVEN)
		ways.append(0.5 * (both[k] + (-both[each + k] if uneven else both[each + k])))
	return {"ways": ways, "sure": outputs["sure"]}


## How much the face of [param shown] (read()'s) smiles: 1 as an ordinary smile does, 0 at rest or for {}.
static func smile(shown: Dictionary) -> float:
	var ways: PackedFloat32Array = shown.get("ways", PackedFloat32Array())
	var out: float = 0.0
	for k in range(maxi(0, ways.size() - FaceFitData.SMILES.size()), ways.size()):
		out += maxf(0.0, ways[k])
	return out


## What several photos of one face say ([param reads]: read()'s of each, the {} ones left out): their mean, no surer than one of them is,
## since what misleads the network about somebody does so on all their photos.
static func together(reads: Array[Dictionary]) -> Dictionary:
	var told: Array[Dictionary] = reads.filter(func(one: Dictionary) -> bool: return not one.is_empty())
	if told.is_empty():
		return {}
	var ways: PackedFloat32Array = (told[0]["ways"] as PackedFloat32Array).duplicate()
	for one in told.slice(1):
		for k in ways.size():
			ways[k] += one["ways"][k]
	for k in ways.size():
		ways[k] /= told.size()
	return {"ways": ways, "sure": told[0]["sure"]}


## The odds of the seven origins of whom [param traits] tell (PhotoTraits.read()'s, its "groups"), once the shape of their face is weighed
## too ([param shown]: read()'s). The network tells a face from the usual one of people like it, and knows by itself who those are; fitted
## over the usual face of others, what it tells puts their nose on it. (Ava-256's people at rest: the likeliest is theirs for 97 in 100 in
## place of 93, and 0.34 of what sets their head apart is told in place of 0.31.)
static func kin(shown: Dictionary, traits: Dictionary) -> PackedFloat32Array:
	var told: PackedFloat32Array = traits.get("groups", PackedFloat32Array())
	var solver: Object = FaceFit.native()
	if shown.is_empty() or told.is_empty() or solver == null:
		return told
	var gender: float = PhotoTraits.WOMAN if PhotoTraits.is_female(traits) else PhotoTraits.MAN
	var usuals := PackedFloat32Array()
	for g in told.size():
		var alone := PackedFloat32Array()
		alone.resize(told.size())
		alone[g] = 1.0
		usuals.append_array(FacePopulation.mean(PhotoTraits.origins(alone), gender, PhotoTraits.years(traits)).slice(1))
	var likely: PackedFloat32Array = solver.call("Kin", shown["ways"], shown["sure"], usuals, FacePopulation.root())
	var out := PackedFloat32Array()
	var total: float = 0.0
	for g in told.size():
		out.append(lerpf(told[g], 1.0 / told.size(), KIN_DOUBT) * exp(likely[g] * KIN_SHARE))
		total += out[g]
	for g in out.size():
		out[g] /= total
	return out
