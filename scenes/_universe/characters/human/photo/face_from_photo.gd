class_name FaceFromPhoto
extends RefCounted

## A character from photos, in the game (the creator's "From photos"): the front photo first, then the side ones.
## It is made from nothing but them: no other character's body, colours or marks are under it. Each photo is checked
## (FacePhotoCheck), its face found (FaceDetectNative: ONNX Runtime), and who it shows read from the front one by the photo's
## network: a woman or a man, how old, of which origins (PhotoTraits; the player's word over it), the haircut, the beard and the
## colours (PhotoLook). The face's shape is that of the likeliest person of theirs whose landmarks fall on the photos' (FaceFit), then
## as full as the front one's outline (PhotoOutline), less what our renders show against photos (RENDER_LEAN). The skin's
## warmth, the eyes and a lipstick are read from the front one's colours (PhotoAppearance), its eyebrows measured (PhotoBrows), and
## the haircut read is laid over the photo and moved until it covers its hair (PhotoHairFit). The skin's lines are the age's.
##
## What the character then shows is not yet what the photo does: PhotoMirror looks at it as the photo looks at its person, and has it
## built again by what differs. The photos are only read: nothing of them is kept or sent, only the look made.

const DETECTOR_PATH: String = "res://scenes/_universe/characters/human/native/FaceDetectNative.cs"
const MODELS: String = "res://assets/_universe/characters/human/face_models"
## The strength of the ridge that holds the fitted face to people's mean (FaceFit.fit's prior_scale): each landmark then counts as read
## some 0.35 mm off its place. Lower follows the photo's landmarks closer, and their noise with them (at 0.6 the landmarks' gap
## on 184 photos went from 1.13 hundredths of the eyes' distance to 1.26, and the error on NoW's scans from 1.63 mm to 1.65).
const SHAPE_PRIOR: float = 0.3
## How much a side photo's landmarks count beside the front's (NoW's 20 scans, mm: without one 1.631, at 0.25 or 0.5 1.60, at 1 1.606).
const SIDE_WEIGHT: float = 0.5
## What a face made from a photo still shows against its photo once drawn, taken off (stored slider values, added to
## the fit's). The fit lands our head's eye and mouth corners where the photo's are (184 FFHQ photos remade,
## 2026-12-13: the eye 0.427 of the distance between the pupils wide on our head, 0.424 on the photos; the mouth
## 0.781 and 0.788), but the same detector on the renders reads the eye that shows between its lids narrower (0.405)
## and less open (0.126 where the photos have 0.136), the mouth wider (0.835) and the lower lip thicker (0.165 for
## 0.144), whatever the sex, the age or the origin. With these, on the same photos: the eye's width from 0.89 of the
## spread between people under the photo's to 0.33, its opening from 0.34 under to level, the mouth's width from
## 0.64 over to 0.14, the lower lip from 0.44 over to 0.15. Men past 55 keep a mouth wider than their photo's.
## To measure after any change of the shape's chain. Last with the landmarks' table and the reader made on today's heads
## (2026-12-25, distances over that between the eyes' outer corners, both seen from the same height, in spreads between
## people): without it the eyes 0.39 narrow and 0.20 shut, the mouth 0.31 wide, the nose 0.42 narrow, the lower lip within
## 0.1 (it was moved too until then); with it the eyes, the mouth, the lips and the face's width within 0.08, the nose 0.49
## narrow (1.3 mm: a photo's nearer lens widens a nose too) and the face 0.34 short (1.7 %).
const RENDER_LEAN: Dictionary = {"Eye_Size": 0.2, "Mouth_Lips_Length": -0.2, "Nose_Width": 0.5}

## Facial hair less plain than this on a photo (the most of PhotoTraits' moustache, beard and sideburns) is a shaven man's: on 29 photos
## told by eye (2026-12-26) the 12 shaven men read 0.07 to 0.24, the two stubbles 0.20 and 0.30, the beards 0.23 and more but one.
const STUBBLE_SHOWS: float = 0.25

static var _detector: Object = null


## The face detector (C#, ONNX Runtime), or null when the C# assembly or the native library is missing (the
## feature is then off).
static func detector() -> Object:
	if _detector == null:
		var script: Script = NativeScript.load_usable(DETECTOR_PATH, ["Load", "Detect", "Traits", "Cells"])
		if script != null:
			var made: Object = script.new()
			if made.call("Load", MODELS):
				_detector = made
	return _detector


static func available() -> bool:
	return detector() != null and FaceFit.native() != null and FaceFitData.load_shared() != null


## [param look] with RENDER_LEAN taken off: its eyes, its mouth's length and its nose moved by what our renders show of
## them against the photos'.
static func without_render_lean(look: CharacterAppearance) -> CharacterAppearance:
	var out: CharacterAppearance = look.duplicate_appearance()
	for key: String in RENDER_LEAN:
		var id: int = CharacterAppearance.modifier_id(key)
		if id != -1:
			out.modifiers[id] = clampf(float(out.modifiers.get(id, 0.0)) + float(RENDER_LEAN[key]), -1.0, 1.0)
	out.canonicalise()
	return out


## The face's shape from the [param front] photo's landmarks and the [param sides]' over [param base]: { "look": base with the face's
## sliders, "weights": FaceFit.fit's (what is left of the photo's expression among them), "expression": the whole of it, "rms": its
## residual, "near": 1 over the metres the front one was taken from (looked for with [param near] under 0) }, {} without the solver.
## Before what build() does to it (the outline, the render's lean, whose room in the creator's budget is kept). [param prior]:
## SHAPE_PRIOR, or another to compare.
static func shape_of(base: CharacterAppearance, front: PackedVector3Array, sides: Array[PackedVector3Array] = [], near: float = -1.0,
		prior: float = SHAPE_PRIOR) -> Dictionary:
	var views: Array[PackedVector3Array] = [front]
	var counts := PackedFloat32Array([1.0])
	for points in sides:
		views.append(points)
		counts.append(SIDE_WEIGHT)
	var fit: Dictionary = FaceFit.fit(base, views, counts, prior, true, PackedFloat32Array([near]), RENDER_LEAN)
	if fit.is_empty():
		return {}
	return {"look": fit["look"], "weights": fit["weights"], "expression": fit["expression"], "rms": fit["rms"], "near": fit["nears"][0]}


## One photo, read: { "detection": FaceDetectNative's, "check": FacePhotoCheck.measure's, "problems":
## Array[FacePhotoCheck.Problem] for [param role] }, for a front one (segmented) "traits": who it shows (PhotoTraits.read's),
## and for a profile (segmented) "profile": PhotoProfile.measure's
## outline ({} when none could be read: NO_PROFILE). Without [param segment] the detection has no mask (the hair's
## and colours' measures, a profile's outline need it) but costs a fifth: the webcam's live check.
static func read(image: Image, role: FacePhotoCheck.Role, segment: bool = true) -> Dictionary:
	var detection: Dictionary = detector().call("Detect", image, segment) if detector() != null else {"found": false}
	var check: Dictionary = FacePhotoCheck.measure(image, detection)
	var problems: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems(check, role)
	var out: Dictionary = {"detection": detection, "check": check, "problems": problems}
	if role == FacePhotoCheck.Role.FRONT and segment:
		out["traits"] = PhotoTraits.read(image, detection, detector())
	if role == FacePhotoCheck.Role.PROFILE and segment and detection.get("found", false):
		out["profile"] = PhotoProfile.measure(image, detection)
		if (out["profile"] as Dictionary).is_empty() and not problems.has(FacePhotoCheck.Problem.NO_PROFILE):
			problems.append(FacePhotoCheck.Problem.NO_PROFILE)
	return out


## The look made from [param photos] (the front first, then any side ones), and a true [param profile] photo if any (the
## nose's bridge: FaceFit.fit_profile), over a new character of the sex, the age and the origins the front one shows --
## or those the player says ([param said]: PhotoTraits.told's): see() them, then build() of what they show. Returns { "look":
## CharacterAppearance (null when the front photo shows no face), "problems": per photo its Array[FacePhotoCheck.Problem] (the
## front's with its expression once fitted), "profile_problems": the profile's, "traits": PhotoTraits.read's as told, "weights":
## FaceFit's, "profile": FaceFit.fit_profile's, "landmarks": the front photo's 478 (FaceDetectNative "points": what FaceFit.placed sets
## the look's own against), "seen": see()'s, for PhotoMirror }.
static func make(photos: Array[Image], profile: Image = null, said: Dictionary = {}) -> Dictionary:
	var seen: Dictionary = see(photos, profile, said)
	var out: Dictionary = {"look": null, "problems": seen["problems"], "weights": {}, "profile_problems": seen["profile_problems"]}
	if not seen.has("front"):
		return out
	out["traits"] = seen["traits"]
	var built: Dictionary = build(seen)
	if built.is_empty():
		return out
	seen["near"] = built["near"]
	(out["problems"] as Array)[0] = FacePhotoCheck.problems(seen["reads"][0]["check"], FacePhotoCheck.Role.FRONT, built["expression"])
	out["landmarks"] = seen["front"]
	out["seen"] = seen
	for key: String in ["look", "weights", "profile", "rival"]:
		if built.has(key):
			out[key] = built[key]
	return out


## Everything the photos show (make()'s arguments): { "problems", "profile_problems" } and, when the front one shows a face,
## "reads": read()'s of each, "used": the places in [param photos] of those that serve, "photos", "front": its landmarks,
## "sides": theirs, "traits", "base": the new character they are the character of (PhotoTraits.blank), "beard": _beard_of()'s, "outline":
## PhotoOutline.measure's ("bearded" where a beard longer than a stubble hides the jaw's), "colours": PhotoAppearance.measure's, "brows":
## PhotoBrows.measure's, "bridge": the profile's outline }.
static func see(photos: Array[Image], profile: Image = null, said: Dictionary = {}) -> Dictionary:
	var problems: Array = []
	var reads: Array[Dictionary] = []
	for i in photos.size():
		var role: FacePhotoCheck.Role = FacePhotoCheck.Role.FRONT if i == 0 else FacePhotoCheck.Role.SIDE
		var r: Dictionary = read(photos[i], role)
		reads.append(r)
		problems.append(r["problems"])
	var profile_read: Dictionary = read(profile, FacePhotoCheck.Role.PROFILE) if profile != null else {}
	var out: Dictionary = {"problems": problems, "profile_problems": profile_read.get("problems", [])}
	if photos.is_empty() or not reads[0]["detection"].get("found", false) or not available():
		return out
	var used: Array[int] = []
	var sides: Array[PackedVector3Array] = []
	for i in reads.size():
		var side_problems: Array = reads[i]["problems"]
		var usable: bool = i == 0 or not (side_problems.has(FacePhotoCheck.Problem.NOT_TURNED) or side_problems.has(
				FacePhotoCheck.Problem.TOO_TURNED))
		if reads[i]["detection"].get("found", false) and usable:
			used.append(i)
			if i != 0:
				sides.append(reads[i]["detection"]["points"])
	var front: Dictionary = reads[0]["detection"]
	out["photos"] = photos
	out["reads"] = reads
	out["used"] = used
	out["front"] = front["points"]
	out["sides"] = sides
	out["traits"] = PhotoTraits.told(reads[0]["traits"], said)
	var base: CharacterAppearance = PhotoTraits.blank(out["traits"])
	out["base"] = base
	out["traits"]["look"] = (out["traits"]["look"] as Dictionary).duplicate()
	out["traits"]["look"]["tied"] = PhotoLook.tied(out["traits"]["look"], base.is_female(), float(out["traits"]["hat"]))
	# How full the face is, which the landmarks hardly tell, by its outline. Under a beard its edge is not the jaw's.
	var beard: Dictionary = {"slot": 0, "cut": null} if base.is_female() else _beard_of(out["traits"])
	out["beard"] = beard
	out["outline"] = PhotoOutline.measure(front)
	if beard["cut"] != null and not (beard["cut"] as BeardCut).is_stubble() and not (out["outline"] as Dictionary).is_empty():
		out["outline"]["bearded"] = true
	if not profile_read.is_empty() and (profile_read["problems"] as Array).is_empty():
		out["bridge"] = profile_read["profile"]
	out["colours"] = PhotoAppearance.measure(photos[0], front)
	out["brows"] = PhotoBrows.measure(photos[0], front)
	return out


## The character of what photos show ([param seen]: see()'s): { "look", "weights": FaceFit.fit's, "expression", "profile", "near", "rival":
## a haircut nearly as near the photo's (PhotoHairFit.rival_of()), the first time, where there is one }; {} without the solver. What our
## renders show as a rule is taken off (RENDER_LEAN), and what a character made so was then seen to show over what it was asked, or to
## lack ([param lean], PhotoMirror's: "points" of its face, "hair" and "cut" of its hair, "beaten": the ways of combing it that showed
## further, "rival": the cut to wear this time, "shade" of it, "brows"; {} the first time).
static func build(seen: Dictionary, lean: Dictionary = {}) -> Dictionary:
	var base: CharacterAppearance = seen["base"]
	var front: PackedVector3Array = seen["front"]
	if lean.has("points"):
		front = front.duplicate()
		for i in front.size():
			front[i] -= Vector3(lean["points"][i].x, lean["points"][i].y, 0.0)
	var face: Dictionary = shape_of(base, front, seen["sides"], float(seen.get("near", -1.0)))
	if face.is_empty():
		return {}
	var out: Dictionary = {"weights": face["weights"], "expression": face["expression"], "near": face["near"]}
	var look: CharacterAppearance = PhotoOutline.fit(face["look"], seen["outline"], front, face["weights"], face["near"])
	# What the face drawn would still show against the photo (after the outline: its unit is the eyes' corners).
	look = without_render_lean(look)
	# The bridge, which only a profile shows (on NoW's real profiles the nose 1.45 -> 1.37 mm).
	if seen.has("bridge"):
		var bridge: Dictionary = FaceFit.fit_profile(look, seen["bridge"])
		if not bridge.is_empty():
			look = FaceFit.with_weights(look, bridge["weights"])
			out["profile"] = bridge
	# A mole where the photo has none is somebody else's: ours are laid out by the skin's seed, not read.
	look.moles = 0.0
	var colours: Dictionary = seen["colours"]
	wear_colours(look, seen, float(lean.get("shade", 0.0)))
	look.vessels = PhotoTraits.vessels_of(look)  # (they show on the skin's own tone, not on its origins')
	var estimate: Dictionary = PhotoAppearance.estimate(colours, look.skin_tone, seen["traits"]["groups"])
	for key: String in estimate:
		look.set(key, estimate[key])
	if base.is_female():
		look.lip_colour = PhotoAppearance.lip_colour_for(colours, float(seen["traits"]["lips"]), look.skin_tone)
	# The skin's lines and the shadows under the eyes, which no photo tells reliably, are the age's (PhotoTraits.blank).
	_wear_brows(look, lean.get("brows", seen["brows"]))
	look.beard = seen["beard"]["slot"]
	if seen["beard"]["cut"] != null:
		look.beard_cut = seen["beard"]["cut"]
	look.hair = 0 if float(seen["traits"]["look"]["hair"]) < 0.5 else 1
	if look.hair != 0:
		var cuts: Dictionary = _cuts_of(look, seen, face["weights"], lean, face["near"])
		look.cut = cuts["cut"]
		if cuts["rival"] != null:
			out["rival"] = cuts["rival"]
	look.canonicalise()
	look.skin_seed = look.seed_of_shape()
	out["look"] = look
	return out


## Gives [param look] the skin's tone and the hair's colours the photo's network reads ([param seen]: see()'s), the hair [param lighter]
## than that over the skin (as a logarithm: what PhotoMirror finds it lacks).
static func wear_colours(look: CharacterAppearance, seen: Dictionary, lighter: float = 0.0) -> void:
	var told: Dictionary = PhotoLook.colours_of(seen["traits"]["look"], float(seen["traits"]["hair"][&"grey"]))
	for key: StringName in told:
		look.set(key, told[key])
	PhotoLook.lighten_hair(look, lighter)


## The beard of a man's photo as its network reads it ([param traits]: PhotoTraits.read's), but a stubble only where it sees facial hair
## at all: what it learnt of beards on our own characters takes a shaven man's shadow for a stubble, what it learnt on photos does not
## (STUBBLE_SHOWS).
static func _beard_of(traits: Dictionary) -> Dictionary:
	var out: Dictionary = PhotoLook.beard_of(traits["look"])
	var shows: float = maxf(float(traits["moustache"]), maxf(float(traits["beard"]), float(traits["sideburns"])))
	if out["cut"] != null and (out["cut"] as BeardCut).is_stubble() and shows < STUBBLE_SHOWS:
		return {"slot": 0, "cut": null}
	return out


## The eyebrows of [param look]: the catalogue's style and the shade that measure the nearest the photo's
## ([param measures]: PhotoBrows.measure's), or PhotoBrows.USUAL where it shows none. On a dark skin the style alone, by the band's mass:
## the shades' tables are a fair face's, on which a brow as shallow as a black one on a dark skin is a light one.
static func _wear_brows(look: CharacterAppearance, measures: Dictionary) -> void:
	var brows: Dictionary
	if look.skin_tone >= PhotoAppearance.DARK_SKIN_TONE:
		brows = {"style": PhotoBrows.style_for(measures, look.is_female()), "shade": 0, "density": 1.0}
	else:
		brows = PhotoBrows.look_for(measures, look.is_female(), look.hair_eumelanin)
	if int(brows["style"]) < 0:
		brows = PhotoBrows.USUAL
	look.eyebrows = brows["style"]
	look.brow_shade = brows["shade"]
	look.brow_density = brows["density"]


## The haircut the photos show ([param seen]: see()'s): the one the photo's network reads (PhotoLook), combed each way it finds likely,
## laid on the photos with the head of [param look] and moved until one covers their hair (PhotoHairFit) -- without its C#, as it is
## read: { "cut", "rival": the first time, another nearly as near, or null }. [param expression]: the front photo's (FaceFit.fit()'s
## "weights"). [param lean]: build()'s, whose cut is tried too, and whose "rival" is worn as it is.
static func _cuts_of(look: CharacterAppearance, seen: Dictionary, expression: Dictionary, lean: Dictionary, near: float) -> Dictionary:
	if lean.has("rival"):
		return {"cut": lean["rival"], "rival": null}
	var told: Dictionary = seen["traits"]["look"]
	var laid := PhotoHairFit.new()
	var any: bool = false
	if PhotoHairFit.available():
		for i: int in seen["used"]:
			any = laid.add(look, seen["photos"][i], seen["reads"][i]["detection"], expression if i == 0 else {},
					lean.get("hair", PackedFloat32Array()) if i == 0 else PackedFloat32Array(), near if i == 0 else -1.0) or any
	var beaten: Array[int] = []
	beaten.assign(lean.get("beaten", []))
	var starts: Array[HairCut] = []
	for cut in PhotoLook.cuts_of(told):
		if not beaten.has(cut.part):
			starts.append(cut)
	if lean.has("cut"):
		starts.append(lean["cut"])
	for cut in starts:
		cut.round_line = look.is_female()
	if not any:
		return {"cut": starts[0], "rival": null}
	var found: Dictionary = laid.best(starts, told, beaten)
	return {"cut": found["cut"], "rival": laid.rival_of(found, told) if not lean.has("points") else null}
