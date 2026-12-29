class_name FaceFromPhoto
extends RefCounted

## A character from photos, in the game (the creator's "From photos"): the front photo first, then the side ones.
## It is made from nothing but them: no other character's body, colours or marks are under it. Each photo is checked
## (FacePhotoCheck), its face found (FaceDetectNative: ONNX Runtime), and who it shows read from the front one by the photo's
## network: a woman or a man, how old, of which origins (PhotoTraits; the player's word over it), the haircut, the beard and the
## colours (PhotoLook). The face's shape is that of the likeliest person of theirs who looks as the photos do (PhotoShape) and whose
## landmarks fall on theirs (FaceFit), their eyes on the camera (PhotoGaze). The skin's warmth, the eyes, a lipstick (PhotoAppearance)
## and the make-up of the eyes (PhotoMakeup) are read from the front one's colours, its eyebrows measured (PhotoBrows), its lines and its
## chin's dimple read (PhotoLines), and the haircut read is laid over the photo and moved until it covers its hair (PhotoHairFit).
## (Where the face ends on its photo was read too, along 14 rays, to make the head as full. Since PhotoShape reads the picture, that took
## it further from the true one: 0.34 of what sets a face apart told instead of 0.33 at rest, 0.19 instead of 0.16 in a smile, by
## 192 photos of 96 people whose heads are known, 2026-12-28.)
##
## What the character then shows is not yet what the photo does: PhotoMirror looks at it as the photo looks at its person, and has its
## brows, its lids and its hair built again by what differs. Not the rest of its face: read on a drawing, a face is drawn back to
## a usual one as on a photo, but not alike, and what that added at each time grew. (2026-12-26: on 20 people whose faces were
## scanned, 1.46 mm off as first made, then 1.51, 1.62 and 1.71; and 28 young women looked 26, then 27.)
##
## The photos are only read: nothing of them is kept or sent, only the look made.

const DETECTOR_PATH: String = "res://scenes/_universe/characters/human/native/FaceDetectNative.cs"
const MODELS: String = "res://assets/_universe/characters/human/face_models"
## Facial hair less plain than this on a photo (the most of PhotoTraits' moustache, beard and sideburns) is a shaven man's: on 29 photos
## told by eye (2026-12-26) the 12 shaven men read 0.07 to 0.24, the two stubbles 0.20 and 0.30, the beards 0.23 and more but one.
const STUBBLE_SHOWS: float = 0.25
## The outer corners of the eyes and the corners of the mouth among the landmarks: the character's right one, its left one.
const EYES_OUT: Array[int] = [33, 263]
const CORNERS: Array[int] = [61, 291]

static var _detector: Object = null
static var _holders: int = 0  # hold()'s, less let_go()'s
static var _stays: bool = false  # it was asked for with nobody holding it (a tool, a test): kept for good
static var _mutex := Mutex.new()


## The face detector (C#, ONNX Runtime), or null when the C# assembly or the native library is missing (the
## feature is then off). Its larger models open on a thread meanwhile.
static func detector() -> Object:
	if _detector == null:
		var script: Script = NativeScript.load_usable(DETECTOR_PATH, ["Load", "Detect", "Traits", "Shape", "Lines", "Cells", "HairFlow",
				"OpenOthers", "Close"])
		if script != null:
			var made: Object = script.new()
			if made.call("Load", MODELS):
				_detector = made
				_stays = _holders == 0
				hold()
				if PerfTasks.start_lasting_thread("creator:photo_models", func() -> void:
						made.call("OpenOthers")
						let_go(), [false]) == null:
					let_go()
	return _detector


## Keeps the models of detector(), some 200 MB, until let_go(): they are given back once nobody holds them any more. Any thread.
static func hold() -> void:
	_mutex.lock()
	_holders += 1
	_mutex.unlock()


static func let_go() -> void:
	_mutex.lock()
	_holders -= 1
	var left: Object = _detector if _holders == 0 and not _stays else null
	if left != null:
		_detector = null
	_mutex.unlock()
	if left != null:
		left.call("Close")


## Whether a photo can make a character here: its C# and its models are there. On the main thread: what bakes a skin is loaded there, for
## the thread a photo is read on to find it (PhotoSeed).
static func available() -> bool:
	ComplexionMaps.adopt_native()
	return detector() != null and detector().call("IsLoaded") and FaceFit.native() != null and FaceFitData.load_shared() != null


## The face's shape from the [param front] photo's landmarks, the [param sides]' and what the pictures show of it ([param shown] the front
## one's, PhotoShape's, {} for none; [param besides] the others') over [param base]: FaceFit.fit()'s, and "near": 1 over the metres the
## front one was taken from; {} without the solver. Before its bridge (_face_of()).
static func shape_of(base: CharacterAppearance, front: PackedVector3Array, sides: Array[PackedVector3Array] = [],
		shown: Dictionary = {}, besides: Array[Dictionary] = []) -> Dictionary:
	var views: Array[PackedVector3Array] = [front]
	views.append_array(sides)
	var out: Dictionary = FaceFit.fit(base, views, PackedFloat32Array(), shown, besides)
	if not out.is_empty():
		out["near"] = out["nears"][0]
	return out


## One photo, read: { "detection": FaceDetectNative's, "check": FacePhotoCheck.measure's, "problems":
## Array[FacePhotoCheck.Problem] for [param role] }, for a front one (segmented) "traits": who it shows (PhotoTraits.read's), and "lines":
## PhotoLines.read's, and for a profile (segmented) "profile": PhotoProfile.measure's
## outline ({} when none could be read: NO_PROFILE). Without [param segment] the detection has no mask (the hair's
## and colours' measures, a profile's outline need it) but costs a fifth: the webcam's live check.
static func read(image: Image, role: FacePhotoCheck.Role, segment: bool = true) -> Dictionary:
	var detection: Dictionary = detector().call("Detect", image, segment) if detector() != null else {"found": false}
	var check: Dictionary = FacePhotoCheck.measure(image, detection)
	var out: Dictionary = {"detection": detection, "check": check}
	if role == FacePhotoCheck.Role.FRONT and segment:
		out["traits"] = PhotoTraits.read(image, detection, detector())
		out["lines"] = PhotoLines.read(image, detection, detector())
		check["glasses"] = (out["lines"] as Dictionary).get("glasses", 0.0)
	var problems: Array[FacePhotoCheck.Problem] = FacePhotoCheck.problems(check, role)
	out["problems"] = problems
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
## FaceFit's, "near": 1 over the metres the front one was taken from, "profile": FaceFit.fit_profile's, "landmarks": the front photo's 478,
## its eyes on the camera (see(); what FaceFit.placed sets the look's own against), "seen": see()'s, for PhotoMirror }.
static func make(photos: Array[Image], profile: Image = null, said: Dictionary = {}) -> Dictionary:
	var seen: Dictionary = see(photos, profile, said)
	var out: Dictionary = {"look": null, "problems": seen["problems"], "weights": {}, "profile_problems": seen["profile_problems"]}
	if not seen.has("front"):
		return out
	out["traits"] = seen["traits"]
	var built: Dictionary = build(seen)
	if built.is_empty():
		return out
	(out["problems"] as Array)[0] = FacePhotoCheck.problems(seen["reads"][0]["check"], FacePhotoCheck.Role.FRONT, built["expression"])
	out["landmarks"] = seen["front"]
	out["seen"] = seen
	for key: String in ["look", "weights", "read", "profile", "near", "rival"]:
		if built.has(key):
			out[key] = built[key]
	return out


## How who the front photo shows looks at it ([param made]: make()'s), one of FaceLife.EXPRESSIONS: smiling, with the lips shut or on the
## teeth, or neutral. Their character shows a face at rest, which one's own friends would not say is the same until it smiles as well.
static func expression_of(made: Dictionary) -> StringName:
	var told: Dictionary = made["weights"]
	if float(told.get(FaceFit.SMILE, 0.0)) < FaceFit.REST_SMILE:
		return &"neutral"
	return &"smile" if float(told.get(FaceFit.SMILE_ON_TEETH, 0.0)) >= FaceFit.TEETH_SHOW else &"smile_shut"


## How much more one corner of the mouth goes up than the other in the smile of the front photo ([param front]: its landmarks;
## [param face]: FaceFit.fit's), as CharacterAppearance.lopsided's x: the character's left one, or right one (less than 0). 0 at rest.
## Told against the made face set on the photo, whose halves are alike: a turned head does not count.
static func uneven_smile(front: PackedVector3Array, face: Dictionary) -> float:
	var smile: float = float((face["expression"] as Dictionary).get(FaceFit.SMILE, 0.0))
	if smile < FaceFit.REST_SMILE:
		return 0.0
	var stood: Dictionary = FaceFit.pose_on(face["look"], front, face["expression"])
	if stood.is_empty():
		return 0.0
	var ours: PackedVector2Array = FaceFit.laid(stood["marks"], stood)
	var up: Vector2 = (ours[EYES_OUT[1]] - ours[EYES_OUT[0]]).normalized().orthogonal()
	var off := func(mark: int) -> float: return (Vector2(front[mark].x, front[mark].y) - ours[mark]).dot(up)
	var higher: float = (off.call(CORNERS[1]) - off.call(CORNERS[0])) / float(stood["scale"])
	return clampf(higher / (2.0 * FaceFit.SMILE_LIFTS * smile), -CharacterAppearance.LOPSIDED_MOST.x, CharacterAppearance.LOPSIDED_MOST.x)


## Everything the photos show (make()'s arguments): { "problems", "profile_problems" } and, when the front one shows a face,
## "reads": read()'s of each, "used": the places in [param photos] of those that serve, "photos", "front": its landmarks, their eyes on
## the camera (PhotoGaze), "sides": theirs, "shape": what the front one shows of the face's (PhotoShape.read()'s), "besides": what the
## sides do, "traits", "base": the new character they are the character of (PhotoTraits.blank), "beard": _beard_of()'s and its looks
## "over" the skin (PhotoAppearance.beard_over_skin),
## "colours": PhotoAppearance.measure's, "brows": PhotoBrows.measure's, "lines": PhotoLines.read's (its "glasses" in the traits too),
## "bridge": the profile's outline }.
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
	if photos.is_empty() or not reads[0]["detection"].get("found", false) or not detector().call("OpenOthers") or not available():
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
	out["sides"] = sides
	out["shape"] = PhotoShape.read(photos[0], front, detector())
	var besides: Array[Dictionary] = []
	for i in used.slice(1):
		var shows: Dictionary = PhotoShape.read(photos[i], reads[i]["detection"], detector())
		if not shows.is_empty():
			besides.append(shows)
	out["besides"] = besides
	out["traits"] = PhotoTraits.told(reads[0]["traits"], said)
	out["lines"] = reads[0]["lines"]
	out["traits"]["glasses"] = (out["lines"] as Dictionary).get("glasses", 0.0)
	var whose: Dictionary = (out["traits"] as Dictionary).duplicate()
	whose["groups"] = PhotoShape.kin(out["shape"], out["traits"])
	var base: CharacterAppearance = PhotoTraits.blank(whose)
	out["base"] = base
	out["front"] = PhotoGaze.ahead(front["points"], PhotoGaze.usual(base.is_female(), base.years(), whose["groups"],
			PhotoShape.smile(out["shape"])))
	out["traits"]["look"] = (out["traits"]["look"] as Dictionary).duplicate()
	out["traits"]["look"]["tied"] = PhotoLook.tied(out["traits"]["look"], base.is_female(), float(out["traits"]["hat"]),
			PhotoHair.amount_of(front))
	var beard: Dictionary = {"slot": 0, "cut": null, "days": false}
	if not base.is_female():
		beard = _beard_of(out["traits"], _darkest_beard(photos[0], front["points"]))
	beard["over"] = PhotoAppearance.beard_over_skin(photos[0], front["points"], _zones_of(beard["cut"]))
	out["beard"] = beard
	if not profile_read.is_empty() and (profile_read["problems"] as Array).is_empty():
		out["bridge"] = profile_read["profile"]
	out["colours"] = PhotoAppearance.measure(photos[0], front)
	out["brows"] = PhotoBrows.measure(photos[0], front, PhotoBrows.lit(photos[0], front))
	return out


## The face of whom the photos show ([param seen]: see()'s, which keeps it as "face"; {} without the solver): shape_of()'s, its "look" then
## with the bridge a profile shows, whose fit is its "profile"; and the brows and the lids of that.
static func _face_of(seen: Dictionary) -> Dictionary:
	if seen.has("face"):
		return seen["face"]
	var face: Dictionary = shape_of(seen["base"], seen["front"], seen["sides"], seen["shape"], seen["besides"])
	if face.is_empty():
		return {}
	# The bridge, which only a profile shows (on NoW's real profiles the nose 1.45 -> 1.37 mm).
	if seen.has("bridge"):
		var bridge: Dictionary = FaceFit.fit_profile(face["look"], seen["bridge"])
		if not bridge.is_empty():
			face["look"] = FaceFit.with_weights(face["look"], bridge["weights"])
			face["profile"] = bridge
	seen["uneven"] = uneven_smile(seen["front"], face)
	seen["face"] = FaceFit.at_rest(face)
	return seen["face"]


## The character of what photos show ([param seen]: see()'s): { "look", "weights": FaceFit.fit's, "expression", "read", "profile", "near",
## "rival": a haircut nearly as near the photo's (PhotoHairFit.rival_of()), the first time, where there is one }; {} without the solver.
## [param lean]: what a character made so was then seen to show over what it was asked, or to lack (PhotoMirror's: "drawn", how far off
## its lids are read, "hair" and "cut" of its hair, "beaten": the ways of combing it that showed further, "rival": the cut to wear this
## time, "shade" of it, "brows": the measures to choose them by, "line": what they must add to its face's own; {} the first time).
static func build(seen: Dictionary, lean: Dictionary = {}) -> Dictionary:
	var base: CharacterAppearance = seen["base"]
	var face: Dictionary = _face_of(seen)
	if face.is_empty():
		return {}
	var brows: Dictionary = brows_of(seen, lean)
	if lean.has("drawn"):
		face = FaceFit.at_rest(face, lean["drawn"], brows["sliders"])
	var out: Dictionary = {}
	for key: String in ["weights", "expression", "near", "read", "profile"]:
		if face.has(key):
			out[key] = face[key]
	var look: CharacterAppearance = (face["look"] as CharacterAppearance).duplicate_appearance()
	# A mole where the photo has none is somebody else's: ours are laid out by the skin's seed, not read.
	look.moles = 0.0
	var colours: Dictionary = seen["colours"]
	wear_colours(look, seen, float(lean.get("shade", 0.0)))
	look.vessels = PhotoTraits.vessels_of(look)  # (they show on the skin's own tone, not on its origins')
	var estimate: Dictionary = PhotoAppearance.estimate(colours, look.skin_tone, seen["traits"])
	for key: String in estimate:
		look.set(key, estimate[key])
	if base.is_female():
		look.lip_colour = PhotoAppearance.lip_colour_for(colours, float(seen["traits"]["lips"]), look.skin_tone)
		var eyes: Dictionary = PhotoMakeup.of((seen["lines"] as Dictionary).get("eyes", PackedFloat32Array()), colours.get("lids", {}),
				seen["traits"])
		for key: String in eyes:
			look.set(key, eyes[key])
		var skin: Vector2 = PhotoMakeup.skin_with(int(eyes["eyelashes"]) > 0, float(seen["traits"]["lips"]) >= PhotoMakeup.WORN_FROM,
				look.years())
		look.foundation = skin.x
		look.blush = skin.y
	# (The shadows under the eyes, which no photo tells reliably, are the age's: PhotoTraits.blank.)
	wear_brows(look, brows)
	look.beard = seen["beard"]["slot"]
	if seen["beard"]["cut"] != null:
		look.beard_cut = seen["beard"]["cut"]
	var lines: Dictionary = PhotoLines.wear(look, seen["lines"], look.beard != 0 and not (look.beard_cut as BeardCut).is_stubble())
	look.hair = 0 if float(seen["traits"]["look"]["hair"]) < 0.5 else 1
	if look.hair != 0:
		var cuts: Dictionary = _cuts_of(look, seen, face, lean)
		look.cut = cuts["cut"]
		if cuts["rival"] != null:
			out["rival"] = cuts["rival"]
	look.canonicalise()
	# (From what was read of them, not from what is made: its brows are put right by pictures of it, no two of which are quite the same.)
	look.skin_seed = PhotoSeed.of(base.seed_of_shape(), float((face.get("expression", {}) as Dictionary).get(FaceFit.SMILE, 0.0)),
			float(seen["uneven"]), lines["lines"], lines["cleft"])
	out["look"] = look
	return out


## Gives [param look] the skin's tone and the hair's colours the photo's network reads ([param seen]: see()'s), the hair [param lighter]
## than that over the skin (as a logarithm: what PhotoMirror finds it lacks).
static func wear_colours(look: CharacterAppearance, seen: Dictionary, lighter: float = 0.0) -> void:
	var traits: Dictionary = seen["traits"]
	var told: Dictionary = PhotoLook.colours_of(traits["look"], float(traits["hair"][&"grey"]), traits["groups"], float(traits["years"]),
			PhotoLines.wears_glasses(traits))
	for key: StringName in told:
		look.set(key, told[key])
	PhotoLook.lighten_hair(look, lighter)
	if not look.is_female():
		var cut: BeardCut = seen["beard"]["cut"]
		var shows: float = float(traits["beard"]) if cut != null and cut.is_stubble() else 1.0
		look.beard_grey = PhotoLook.beard_grey(float(traits["years"]), seen["beard"]["over"], 0.0 if seen["beard"]["days"] else shows)


## The beard of a man's photo as its network reads it ([param traits]: PhotoTraits.read's), but a stubble only where it sees facial hair
## at all: what it learnt of beards on our own characters takes a shaven man's shadow for a stubble, what it learnt on photos does not
## (STUBBLE_SHOWS). Hairs it tells where the photo hardly shows any ([param dark]: _darkest_beard's) are a stubble's ("days": it is such a
## day's growth).
static func _beard_of(traits: Dictionary, dark: float = -INF) -> Dictionary:
	var out: Dictionary = PhotoLook.beard_of(traits["look"], traits)
	out["days"] = false
	if out["cut"] == null:
		return out
	var cut: BeardCut = out["cut"]
	var shows: float = maxf(float(traits["moustache"]), maxf(float(traits["beard"]), float(traits["sideburns"])))
	if cut.is_stubble() and shows < STUBBLE_SHOWS:
		return {"slot": 0, "cut": null, "days": false}
	if not cut.is_stubble() and PhotoLook.is_days_growth(cut, traits, dark):
		cut.length = BeardCut.preset("stubble").length
		cut.density = BeardCut.preset("stubble").density
		out["slot"] = CharacterAppearance.slot_of("beard", "stubble")
		out["days"] = true
	return out


## How dark the darker of a man's lip and chin is over his skin (PhotoAppearance.beard_over_skin); -INF where neither was read.
static func _darkest_beard(photo: Image, points: PackedVector3Array) -> float:
	var out: float = INF
	for zone in 2:
		var over: float = PhotoAppearance.beard_over_skin(photo, points, [zone == 0, zone == 1, false] as Array[bool]).x
		out = minf(out, over if not is_nan(over) else INF)
	return out if out < INF else -INF


## Where a beard is worn (null: nowhere): on the lip, on the chin, on the cheeks.
static func _zones_of(cut: BeardCut) -> Array[bool]:
	var out: Array[bool] = [false, false, false]
	if cut != null:
		out = [cut.moustache >= PhotoLook.WORN, cut.chin >= PhotoLook.WORN, cut.cheeks >= PhotoLook.WORN]
	return out


## The eyebrows of whom the photos show ([param seen]: see()'s; [param lean]: build()'s): PhotoBrows.look_for()'s, which measure the
## nearest the photo's and lie the nearest its line, or PhotoBrows.USUAL where it shows none; and "sliders": those that lay them there
## ({ key: weight }), {} before a character was drawn, whose face's own line is not known.
static func brows_of(seen: Dictionary, lean: Dictionary = {}) -> Dictionary:
	var like: CharacterAppearance = (seen["base"] as CharacterAppearance).duplicate_appearance()
	wear_colours(like, seen, float(lean.get("shade", 0.0)))
	var measures: Dictionary = lean.get("brows", seen["brows"])
	var lacks: PackedFloat32Array = lean.get("line", PackedFloat32Array())
	var told: Dictionary = seen["face"]["weights"] if seen.has("face") else {}
	var out: Dictionary = _brows_for(like, measures, PhotoBrows.misfits(lacks, told) if not lacks.is_empty() else lacks)
	out["sliders"] = PhotoBrows.laid(lacks, out["style"], told)["sliders"] if not lacks.is_empty() else {}
	return out


## The catalogue's style, the shade and the grey that measure the nearest the photo's ([param measures]: PhotoBrows.measure's; [param off]:
## PhotoBrows.misfits()') on the skin and with the hair of [param look]. On a dark skin the style alone, by the band's mass:
## the shades' tables are a fair face's, on which a brow as shallow as a black one on a dark skin is a light one.
static func _brows_for(look: CharacterAppearance, measures: Dictionary, off := PackedFloat32Array()) -> Dictionary:
	var told: Dictionary = measures.merged({"depth": -1.0}, true) if look.skin_tone >= PhotoAppearance.DARK_SKIN_TONE else measures
	var brows: Dictionary = PhotoBrows.look_for(told, look.is_female(), look.hair_eumelanin, off)
	return PhotoBrows.greyed(brows, look) if int(brows["style"]) >= 0 else PhotoBrows.USUAL.duplicate()


## The eumelanin of the hair that [param look]'s brows are told by, as _brows_for() does: a dark skin's are taken for black.
static func brows_hair(look: CharacterAppearance) -> float:
	return 1.0 if look.skin_tone >= PhotoAppearance.DARK_SKIN_TONE else look.hair_eumelanin


## Gives [param look] the eyebrows [param brows] (brows_of()'s; without "sliders", or none: its own stay).
static func wear_brows(look: CharacterAppearance, brows: Dictionary) -> void:
	look.eyebrows = brows["style"]
	look.brow_shade = brows["shade"]
	look.brow_grey = brows.get("grey", 0.0)
	look.brow_density = brows["density"]
	look.brow_thickness = brows["thickness"]
	for key: String in brows.get("sliders", {}):
		look.modifiers[CharacterAppearance.modifier_id(key)] = float(brows["sliders"][key]) / CharacterAppearance.slider_range(key)


## The haircut the photos show ([param seen]: see()'s): the one the photo's network reads (PhotoLook), combed each way it finds likely,
## laid on the photos with the head of [param look] and moved until one covers their hair (PhotoHairFit) -- without its C#, as it is
## read: { "cut", "rival": the first time, another nearly as near, or null }. [param face]: how the head stands on the front photo
## (shape_of()'s). [param lean]: build()'s, whose cut is tried too, and whose "rival" is worn as it is.
static func _cuts_of(look: CharacterAppearance, seen: Dictionary, face: Dictionary, lean: Dictionary) -> Dictionary:
	if lean.has("rival"):
		return {"cut": lean["rival"], "rival": null}
	var told: Dictionary = seen["traits"]["look"]
	var laid := PhotoHairFit.new()
	var any: bool = false
	if PhotoHairFit.available():
		for i: int in seen["used"]:
			any = laid.add(look, seen["photos"][i], seen["reads"][i]["detection"], face if i == 0 else {},
					lean.get("hair", PackedFloat32Array()) if i == 0 else PackedFloat32Array()) or any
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
	return {"cut": found["cut"], "rival": laid.rival_of(found, told) if not lean.has("drawn") else null}
