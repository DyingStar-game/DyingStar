class_name FaceFromPhoto
extends RefCounted

## A character from photos, in the game (the creator's "From photos"): the front photo first, then the side ones.
## Each photo is checked (FacePhotoCheck), its face found (FaceDetectNative: ONNX Runtime), then the face's shape is
## read from them all by the reader learnt on real faces and fitted about that to the front one's landmarks (shape_of;
## the body's sliders are the base's), then made as full as the front one's outline (PhotoOutline), less what our
## renders show against photos (RENDER_LEAN), its colours read from the front one (PhotoAppearance; the skin's tone
## with the origins chosen where the photo leaves a doubt; a lipstick where it shows one for sure), its eyebrows and
## their shade (PhotoBrows) and its beard too (PhotoBeard), and its hair matched to our library of cuts (PhotoHair).
## The skin's lines are the chosen age's. The photos are only read: nothing of them is kept or sent, only the look
## made.

const DETECTOR_PATH: String = "res://scenes/_universe/characters/human/native/FaceDetectNative.cs"
const MODELS: String = "res://assets/_universe/characters/human/face_models"
## Whether the face's shape starts from FaceFit's learned shape: no. Learned on our own renders, it made real faces
## worse than the base face on the NoW benchmark's scans (2.13 mm against 1.96; shape_of() has what is done instead).
const LEARN_SHAPE: bool = false
## The strength of the ridge that holds the fitted face to the reader's (FaceFit.fit's prior_scale): lower follows the
## photo's landmarks closer, and their noise with them (shape_of() has the figures).
const SHAPE_PRIOR: float = 0.3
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
## Measured again with the fit about the reader (2026-12-14, shape_of): the eyes read 0.406 wide and 0.126 open with
## Eye_Size at 0.2 (0.79 and 0.40 of the spread under the photos'), 0.415 and 0.133 at 0.4 (0.39 and 0.15 under); the
## mouth 0.804 (0.20 over), the lower lip 0.146 (0.05 over). To measure after any change of the shape's chain.
## Again with real eyes round the lids and faces that age as filmed heads do (2026-12-25, distances over that between the
## eyes' outer corners, both seen from the same height): the eyes, the mouth and the lips within 0.15 of the photos' spread, the
## nose's width 0.53 under (1.4 mm); 0.36 with Nose_Width at 0.5, half its way (a photo's nearer lens widens a nose too).
const RENDER_LEAN: Dictionary = {"Eye_Size": 0.4, "Mouth_Lips_Length": -0.2, "Mouth_Lips_LowerAngle": 0.2, "Nose_Width": 0.5}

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


## [param look] with RENDER_LEAN taken off: its eyes, its mouth's length, its lower lip and its nose moved by what our
## renders show of them against the photos'.
static func without_render_lean(look: CharacterAppearance) -> CharacterAppearance:
	var out: CharacterAppearance = look.duplicate_appearance()
	for key: String in RENDER_LEAN:
		var id: int = CharacterAppearance.modifier_id(key)
		if id != -1:
			out.modifiers[id] = clampf(float(out.modifiers.get(id, 0.0)) + float(RENDER_LEAN[key]), -1.0, 1.0)
	out.canonicalise()
	return out


## The face's shape from the [param front] photo's landmarks (FaceDetectNative "points") over [param base], and the
## [param sides]' when the reader takes them: { "look": base with the face's sliders, "weights": FaceFit.fit's (the
## photo's expression among them), "rms": its residual, "read": the reader's sliders }, {} without the solver. Before
## what make() does to it (the outline, the render's lean). [param prior]: SHAPE_PRIOR, or another to compare.
##
## The sliders the reader learnt on real faces gives (Ava-256: FaceFit.read, the sides with the front), then the
## front photo's landmarks fitted about them: the reader's sliders are what the fit's ridge pulls towards, SHAPE_PRIOR
## of its strength, and the sliders the landmarks do not move stay the reader's. Until 2026-12-14 the face was half
## the reader's sliders and half a fit about the base face, less what that fit gave our own renders (its "bias"); but
## halved, the fit no longer landed on its photo. On 184 FFHQ photos, our head's landmarks set on the photo
## (FaceFit.placed) were 3.2 hundredths of the distance between the eyes from the photo's, where a stranger's head is
## at 4.3, and the face's proportions kept 0.70 of the spread between people as error: every face came out near the
## same one. Measured the same way, and on the NoW benchmark's scans (20 people, the chain's end, mm):
##   the chain until then                 3.2 hundredths, 0.70 of the spread left, 1.81 mm
##   about the reader, the whole ridge    2.6, 0.58, 1.63
##   0.3 of it (SHAPE_PRIOR)              2.3, 0.52, 1.69
##   0.1 of it                            2.1, 0.50, 1.77
## A looser ridge follows the photo closer and the scans less: at 0.1 the keys a front photo hardly shows run to their
## ends (the nose's bridge on half our own renders fitted). The bias is no longer taken off: about the reader, what
## the fit gives our renders is what the reader knows of real faces, and without it the scans were nearer at every
## strength (1.73 mm with the old table at 0.3, 1.96 with one measured again for this chain).
static func shape_of(base: CharacterAppearance, front: PackedVector3Array, sides: Array[PackedVector3Array] = [],
		prior: float = SHAPE_PRIOR) -> Dictionary:
	var read: Dictionary = FaceFit.read(front, sides, base.is_female())
	var fit: Dictionary = FaceFit.fit(base, [front] as Array[PackedVector3Array], PackedFloat32Array(), prior, LEARN_SHAPE, true, read)
	if fit.is_empty():
		return {}
	var look: CharacterAppearance = fit["look"]
	var kept: Dictionary = {}
	for key: String in read:
		if not (fit["weights"] as Dictionary).has(key):
			kept[key] = read[key]
	if not kept.is_empty():
		look = FaceFit.with_weights(look, kept)
	return {"look": look, "weights": fit["weights"], "read": read, "rms": fit["rms"]}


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
## profile's, "weights": FaceFit's, "beard": PhotoBeard.scores', "profile": FaceFit.fit_profile's, "landmarks": the
## front photo's 478 (FaceDetectNative "points": what FaceFit.placed sets the look's own against) }.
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
	var sides: Array[PackedVector3Array] = []
	for i in used:
		if i != 0:
			sides.append(reads[i]["detection"]["points"])
	var face: Dictionary = shape_of(base, views[0], sides)
	if face.is_empty():
		return out
	out["weights"] = face["weights"]
	out["landmarks"] = views[0]
	out["read"] = face["read"]
	var front_problems: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems(reads[0]["check"], FacePhotoCheck.Role.FRONT,
			face["weights"])
	problems[0] = front_problems
	var look: CharacterAppearance = face["look"]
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
	# A mark, a make-up or an eyebrow lighter than the hair that the photo does not tell of is not the base's either, whose
	# are drawn: a scar in the middle of a cheek that has none.
	for detail: StringName in CharacterAppearance.SKIN_FLAWS:
		look.set(detail, 0.0)
	look.lip_colour = 0
	look.brow_shade = 0
	var seen: Dictionary = PhotoAppearance.measure(photos[0], reads[0]["detection"])
	var colours: Dictionary = PhotoAppearance.estimate(seen, base.years(), base.origin_tone())
	for key: String in colours:
		look.set(key, colours[key])
	# Lipstick, where the photo shows one for sure: a fair-skinned woman's (what the reader's tables were measured on).
	if base.is_female() and look.skin_tone < PhotoAppearance.DARK_SKIN_TONE:
		look.lip_colour = PhotoAppearance.lip_colour_for(seen)
	# What no photo tells reliably, the skin's lines and the shadows under the eyes, is the chosen age's: left at the
	# base's (a new character's: those of 25 years), a face of 60 read from a photo looked 30.
	look.wrinkles = CharacterAppearance.wrinkles_at(base.years())
	look.eye_bags = CharacterAppearance.eye_bags_at(base.years())
	# The eyebrows: the catalogue's style and the shade that measure the nearest the photo's (none read: the base's
	# stay). On a dark skin the style alone, by the band's mass: the shades' tables are a fair face's, on which a brow as
	# shallow as a black one on a dark skin is a light one.
	var brow_measures: Dictionary = PhotoBrows.measure(photos[0], reads[0]["detection"])
	if look.skin_tone >= PhotoAppearance.DARK_SKIN_TONE:
		var style: int = PhotoBrows.style_for(brow_measures, base.is_female())
		if style >= 0:
			look.eyebrows = style
			look.brow_density = 1.0
	else:
		var brows: Dictionary = PhotoBrows.look_for(brow_measures, base.is_female(), look.hair_eumelanin)
		if int(brows["style"]) >= 0:
			look.eyebrows = brows["style"]
			look.brow_shade = brows["shade"]
			look.brow_density = brows["density"]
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
