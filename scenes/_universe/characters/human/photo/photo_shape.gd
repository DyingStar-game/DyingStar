class_name PhotoShape
extends RefCounted

## The shape of a face as its photo shows it, beside what its landmarks tell (FaceFit): how light falls on a cheekbone, the edges of a
## nose, a fold.
##
## Faces that are not alike have the same landmarks. Of what sets a face apart from the mean one of people like it, those of a photo from
## the front tell an eighth (Ava-256's 256 people, whose heads are known): the rest was the mean face's, and a mean face is smooth. The
## faces made so had a quarter of the relief people have on their cheeks.
##
## Read by a network (face_shape.onnx, run by FaceDetectNative.Shape), taught on pictures of our own characters, whose shape is known
## (tools/character/face_survey/shape_train.py, which has its figures). It tells how much the face has of each of FacePopulation's keys
## but the first, how much it smiles (FaceFitData.SMILES), and how surely: FaceFit weighs its word against the landmarks'.
##
## A smile is told with the shape for it to be taken off it (tools/character/face_survey/smile_seen.py). Taken for a shape, it widened the
## mouth and the nose of whoever smiled by as much as sets two people apart, and thinned their lips (2026-12-27).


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
