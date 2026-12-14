class_name FaceFromPhoto
extends RefCounted

## A character from photos, in the game (the creator's "From photos"): the front photo first, then the side ones.
## Each photo is checked (FacePhotoCheck), its face found (FaceDetectNative: ONNX Runtime), then the face's shape is
## fitted to the front one's landmarks and read from them all by the reader learnt on real faces (FaceFit; the body's
## sliders are the base's, and what the fit adds to any face is taken off), then made as full as the front one's
## outline (PhotoOutline), less what our renders show against photos (RENDER_LEAN), its colours read from the front
## one (PhotoAppearance; the skin's tone with the origins chosen where the photo leaves a doubt), its eyebrows
## (PhotoBrows) and its beard too (PhotoBeard), and its hair matched to our library of cuts (PhotoHair). The skin's
## lines are the chosen age's. The photos are only read: nothing of them is kept or sent, only the look made.

const DETECTOR_PATH: String = "res://scenes/_universe/characters/human/native/FaceDetectNative.cs"
const MODELS: String = "res://assets/_universe/characters/human/face_models"
## Whether the face's shape starts from FaceFit's learned shape (false: see make()).
const LEARN_SHAPE: bool = false
## A head with less hair than this (PhotoHair "amount", in half face heights squared) is shaven.
const BALD_AMOUNT: float = 0.3
## What a face made from a photo still shows against its photo once drawn, taken off (stored slider values, added to
## the fit's). The fit lands our head's eye and mouth corners where the photo's are (184 FFHQ photos remade,
## 2026-12-13: the eye 0.427 of the distance between the pupils wide on our head, 0.424 on the photos; the mouth
## 0.781 and 0.788), but the same detector on the renders reads the eye that shows between its lids narrower (0.405)
## and less open (0.126 where the photos have 0.136), the mouth wider (0.835) and the lower lip thicker (0.165 for
## 0.144), whatever the sex, the age or the origin. With these, on the same photos: the eye's width from 0.89 of the
## spread between people under the photo's to 0.33, its opening from 0.34 under to level, the mouth's width from
## 0.64 over to 0.14, the lower lip from 0.44 over to 0.15. Men past 55 keep a mouth wider than their photo's.
const RENDER_LEAN: Dictionary = {"Eye_Size": 0.2, "Mouth_Lips_Length": -0.2, "Mouth_Lips_LowerAngle": 0.2}

static var _detector: Object = null


## The face detector (C#, ONNX Runtime), or null when the C# assembly or the native library is missing (the
## feature is then off).
static func detector() -> Object:
	if _detector == null:
		var script: Script = NativeScript.load_usable(DETECTOR_PATH, ["Detect"])
		if script != null:
			var made: Object = script.new()
			if made.call("Load", MODELS):
				_detector = made
	return _detector


static func available() -> bool:
	return detector() != null and FaceFit.native() != null and FaceFitData.load_shared() != null


## [param look] with RENDER_LEAN taken off: its eyes, its mouth's length and its lower lip moved by what our renders
## show of them against the photos'.
static func without_render_lean(look: CharacterAppearance) -> CharacterAppearance:
	var out: CharacterAppearance = look.duplicate_appearance()
	for key: String in RENDER_LEAN:
		var id: int = CharacterAppearance.modifier_id(key)
		if id != -1:
			out.modifiers[id] = clampf(float(out.modifiers.get(id, 0.0)) + float(RENDER_LEAN[key]), -1.0, 1.0)
	out.canonicalise()
	return out


## One photo, read: { "detection": FaceDetectNative's, "check": FacePhotoCheck.measure's, "problems":
## Array[FacePhotoCheck.Problem] for [param role] }, and for a profile (segmented) "profile": PhotoProfile.measure's
## outline ({} when none could be read: NO_PROFILE). Without [param segment] the detection has no mask (the hair's
## and colours' measures, a profile's outline need it) but costs a fifth: the webcam's live check.
static func read(image: Image, role: FacePhotoCheck.Role, segment: bool = true) -> Dictionary:
	var detection: Dictionary = detector().call("Detect", image, segment) if detector() != null else {"found": false}
	var check: Dictionary = FacePhotoCheck.measure(image, detection)
	var problems: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems(check, role)
	var out: Dictionary = {"detection": detection, "check": check, "problems": problems}
	if role == FacePhotoCheck.Role.PROFILE and segment and detection.get("found", false):
		out["profile"] = PhotoProfile.measure(image, detection)
		if (out["profile"] as Dictionary).is_empty() and not problems.has(FacePhotoCheck.Problem.NO_PROFILE):
			problems.append(FacePhotoCheck.Problem.NO_PROFILE)
	return out


## The look made from [param photos] (the front first, then any side ones) over [param base] (the body the player
## chose: gender, age, height, origins), and a true [param profile] photo if any (the nose's bridge: FaceFit.
## fit_profile). Returns { "look": CharacterAppearance (null when the front photo shows no face), "problems": per
## photo its Array[FacePhotoCheck.Problem] (the front's with its expression once fitted), "profile_problems": the
## profile's, "weights": FaceFit's, "beard": PhotoBeard.scores', "profile": FaceFit.fit_profile's }.
static func make(base: CharacterAppearance, photos: Array[Image], profile: Image = null) -> Dictionary:
	var problems: Array = []
	var reads: Array[Dictionary] = []
	for i in photos.size():
		var role: FacePhotoCheck.Role = FacePhotoCheck.Role.FRONT if i == 0 else FacePhotoCheck.Role.SIDE
		var r: Dictionary = read(photos[i], role)
		reads.append(r)
		problems.append(r["problems"])
	var profile_read: Dictionary = read(profile, FacePhotoCheck.Role.PROFILE) if profile != null else {}
	var out: Dictionary = {"look": null, "problems": problems, "weights": {}, "profile_problems": profile_read.get("problems", [])}
	if photos.is_empty() or not reads[0]["detection"].get("found", false) or not available():
		return out
	var views: Array[PackedVector3Array] = []
	var used: Array[int] = []
	for i in reads.size():
		var detection: Dictionary = reads[i]["detection"]
		var side_problems: Array = reads[i]["problems"]
		var usable: bool = i == 0 or not (side_problems.has(FacePhotoCheck.Problem.NOT_TURNED) or side_problems.has(
				FacePhotoCheck.Problem.TOO_TURNED))
		if detection.get("found", false) and usable:
			views.append(detection["points"])
			used.append(i)
	# The face's shape first from the front photo's landmarks, fitted directly (FaceFit's learned shape and the side
	# photos left out): measured on the NoW benchmark's real scans (tools/character/face_survey/eval_now.py, 20
	# people, metrical), the shape learned on our renders made real faces worse than the base face (2.13 mm against
	# 1.96), the direct fit better (1.78), and the sides, even down-weighted, did not help it (1.82).
	var fit: Dictionary = FaceFit.fit(base, [views[0]] as Array[PackedVector3Array], PackedFloat32Array(), 1.0, LEARN_SHAPE)
	if fit.is_empty():
		return out
	out["weights"] = fit["weights"]
	# Then half of it the sliders the reader learnt on real faces gives (Ava-256): on NoW, 1.61 mm from the front,
	# 1.59 with the sides (eval: tools/character/face_survey/ava/ava_learn.py).
	var sides: Array[PackedVector3Array] = []
	for i in used:
		if i != 0:
			sides.append(reads[i]["detection"]["points"])
	var read: Dictionary = FaceFit.read(views[0], sides, base.is_female())
	out["read"] = read
	var front_problems: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems(reads[0]["check"], FacePhotoCheck.Role.FRONT,
			fit["weights"])
	problems[0] = front_problems
	var look: CharacterAppearance = fit["look"]
	if not read.is_empty():
		var blend: float = FaceFitData.load_shared().reader_blend
		var mixed: Dictionary = {}
		for key: String in read:
			mixed[key] = blend * float(read[key]) + (1.0 - blend) * float(fit["weights"].get(key, 0.0))
		look = FaceFit.with_weights(look, mixed)
	# Less what the fit adds to any face, as it was taken off the faces the types are made of.
	look = FaceFit.without_bias(look)
	# How full the face is, which the landmarks hardly tell: our head's outline brought to the photo's. Not under a
	# beard, hair to the segmenter: its edge is not the jaw's.
	var smiling: bool = float(reads[0]["check"].get("smile", 0.0)) >= FacePhotoCheck.MAX_SMILE
	var beard: Dictionary = PhotoBeard.read(photos[0], reads[0]["detection"], not base.is_female(), smiling)
	var bearded: bool = not (beard["scores"] as Dictionary).is_empty() and int(beard["slot"]) != 0
	if not bearded:
		look = PhotoOutline.fit(look, PhotoOutline.measure(reads[0]["detection"]))
	# What the face drawn would still show against the photo (after the outline: its unit is the eyes' corners).
	look = without_render_lean(look)
	# The bridge, which only a profile shows (on NoW's real profiles the nose 1.45 -> 1.37 mm).
	if not profile_read.is_empty() and (profile_read["problems"] as Array).is_empty():
		var bridge: Dictionary = FaceFit.fit_profile(look, profile_read["profile"])
		if not bridge.is_empty():
			look = FaceFit.with_weights(look, bridge["weights"])
			out["profile"] = bridge
	var seen: Dictionary = PhotoAppearance.measure(photos[0], reads[0]["detection"])
	var colours: Dictionary = PhotoAppearance.estimate(seen, base.years(), base.origin_tone())
	for key: String in colours:
		look.set(key, colours[key])
	# What no photo tells reliably, the skin's lines and the shadows under the eyes, is the chosen age's: left at the
	# base's (a new character's: those of 25 years), a face of 60 read from a photo looked 30.
	look.wrinkles = CharacterAppearance.wrinkles_at(base.years())
	look.eye_bags = CharacterAppearance.eye_bags_at(base.years())
	# The eyebrows: the catalogue's style that measures the nearest the photo's (none read: the base's stay).
	var brows: int = PhotoBrows.style_for(PhotoBrows.measure(photos[0], reads[0]["detection"]), base.is_female())
	if brows >= 0:
		look.eyebrows = brows
	if not (beard["scores"] as Dictionary).is_empty():
		look.beard = beard["slot"]
		look.beard_length = 1.0
		if beard["cut"] != null:
			look.beard_cut = beard["cut"]
	out["beard"] = beard["scores"]
	var shapes: Array[Dictionary] = []
	var dark: bool = seen.has("hair") and not PhotoHair.texture_shows(seen["hair"], look.skin_tone)
	for i in used:
		var shape: Dictionary = PhotoHair.measure(photos[i], reads[i]["detection"], detector())
		var soft: bool = float(reads[i]["check"].get("sharpness", 1.0)) < PhotoHair.TEXTURE_MIN_SHARPNESS
		if not shape.is_empty() and (dark or soft):
			shape["coherence"] = -1.0  # too soft, or too dark, to read the hair's texture
		if not shape.is_empty() and soft and float(shape.get("parted", -1.0)) == 0.0:
			shape["parted"] = -1.0  # nor to tell there is no parting; one it shows is read (PARTING_MIN_UNIT)
		if not shape.is_empty():
			shapes.append(shape)
	if not shapes.is_empty() and float(shapes[0].get("amount", 1.0)) < BALD_AMOUNT:
		look.hair = 0
	else:
		var cut: HairCut = PhotoHair.match_cut(shapes, not base.is_female())
		if cut != null:
			cut.curl = PhotoHair.curl_for(cut.curl, shapes, look.skin_tone < PhotoAppearance.DARK_SKIN_TONE)
			look.hair = maxi(look.hair, 1)
			look.cut = cut
	look.canonicalise()
	out["look"] = look
	return out
