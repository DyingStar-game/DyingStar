class_name FaceFit
extends RefCounted

## A face's shape from photos, in the game (no Python): MediaPipe's 478 landmarks on one or more photos of the same face
## (FaceDetectNative) -> the likeliest head, over the player's own base body (gender, age, height, origins) wearing the mean face of
## people like it: the ways real heads differ from it (FacePopulation: how much each does between people, and how they go together,
## measured on 256 heads filmed in 3D) that put our head's landmarks where a reader has them on the photos (FaceFitNative.cs solves).
##
## Where a reader has them is not where they are: a whole brow, a jaw, a cheek's edge are read some 2 mm off together, more so on
## an unusual face, which it draws back to a usual one. How it errs is learnt on people whose heads are known (FaceFitData.usual,
## ways, unsure) and looked for with the head's shape. What the picture itself shows of that shape (PhotoShape) counts beside
## them, each as it is sure. And a photo tells nothing of what is towards it, so it is seen from as near as it was taken -- a face
## at arm's length shows a larger nose and hides its ears. MediaPipe's own depth is not used: guessed from the photo, not seen
## there, it drew every nose out.
##
## Then what a head at rest may do and one photo cannot tell from an expression, its brows and its lids: REST_KEYS. These alone are then
## put right by what the character shows once it is drawn (at_rest(), PhotoMirror).

const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/FaceFitNative.cs"
## The bridge's two shapes measured on real faces (tools/character/face_survey/ava/ava_dorsum.py): only a profile shows
## them, so neither the front nor the 45-degree sides read them (learnt from those on Ava-256: no better from the front,
## worse with the sides, NoW 1.59 -> 1.64 mm); a true profile does (NoW, fitted to the scan's own outline: the nose
## 1.45 -> 1.30 mm).
const PROFILE_KEYS: Array[String] = ["Nose_Dorsum_Hump", "Nose_Dorsum_Curve"]
## The profile's fit: the share of the face read for its outline (mm either side of its middle; how far behind the
## nose's tip), each of its triangles cut in PROFILE_SUBDIVISIONS a side for points; the keys' ridge per outline
## point (towards where they were: on NoW 0.01 to 1 fitted alike) and the rounds (laying, then the keys).
const PROFILE_HALF_WIDTH: float = 35.0
const PROFILE_DEPTH: float = 80.0
const PROFILE_SUBDIVISIONS: int = 4
const PROFILE_RIDGE: float = 0.1
const PROFILE_ROUNDS: int = 5
## Expressions fitted alongside and left out of the look: a photo's slight smile or raised brows must not be taken
## for the face's shape (tools/character/face_survey/fit.py EXPRESSION_KEYS). Their weights tell how neutral it was. The bank's own,
## but for the smiles: those are FaceFitData's.
const EXPRESSION_KEYS: Array[String] = ["FACS_Mouth_Large_Opened", "FACS_Jaw_Lower",
	"FACS_aa_02", "FACS_Eyes_Squint", "FACS_Lower_Eyelid_Squint", "FACS_Eyebrows_Raised_Left", "FACS_Eyebrows_Raised_Right",
	"FACS_Eyebrows_Frown_Left", "FACS_Eyebrows_Frown_Right", "FACS_Cheeks_Raised_Left", "FACS_Cheeks_Raised_Right",
	"FACS_Lips_Up_Raised_M", "FACS_Lips_Dn_Lower_M",
	"FACS_Kiss", "FACS_Eyes_Closed_Left", "FACS_Eyes_Closed_Right", "FACS_Sad", "FACS_Angry"]
## The smiles a photo's is told by (FaceFitData.SMILES, learnt over real faces) and how far they go (1: an ordinary smile). A
## smile widens the nose and leaves the jaw as wide as it was; the bank's (FACS_Happy, FACS_Smile_Lips_Closed) leave the nose and
## draw the jaw in by a tenth: told by those, a smiling photo gave a face whose mouth, nose and jaw were all too wide. What a
## smile still left in the landmarks' face, and in the one PhotoShape reads, is learnt over people at rest and smiling
## (tools/character/face_survey/smile_seen.py). On 33 people of NoW's photographed both ways, who taught none of it, the faces
## made of one's two photos lie 1.30 mm apart (1.62 before that, 2026-12-27), for 2.62 between two people: a smile is hardly ever
## somebody's shape.
const SMILE: String = "Smile_Shut"
const SMILE_MOST: float = 2.5
## What is usual of an expression on a photo, of the most it may be.
const EXPRESSION_SPREAD: float = 0.33
## What a face's look at rest is made of, and a photo's expression looks like as much: brows low or raised, lids heavy or wide.
## One photo cannot tell which it is. The fit called it an expression, and the look, made without it, lost it: two men with low
## straight brows and narrowed eyes came out with raised brows and round eyes (2026-12-25: FACS_Sad at 0.64 and 0.50, the brows
## 0.08 of the eyes' distance too high). at_rest() gives it to the face instead, whose photo it is judged by.
const REST_EXPRESSIONS: Array[String] = ["FACS_Eyes_Squint", "FACS_Lower_Eyelid_Squint", "FACS_Eyebrows_Raised_Left",
	"FACS_Eyebrows_Raised_Right", "FACS_Eyebrows_Frown_Left", "FACS_Eyebrows_Frown_Right", "FACS_Eyes_Closed_Left",
	"FACS_Eyes_Closed_Right", "FACS_Sad", "FACS_Angry"]
## Those of them a smile makes: a smiling photo keeps them.
const SMILE_EXPRESSIONS: Array[String] = ["FACS_Eyes_Squint", "FACS_Lower_Eyelid_Squint", "FACS_Eyes_Closed_Left", "FACS_Eyes_Closed_Right"]
## The creator's sliders that set it, and how far each goes for one deviation of real faces (the first two are not in the survey; the
## brows' tail: 2.4 mm, 3 119 people of FFHQ).
const REST_KEYS: Dictionary = {"Eyes_EyebrowsHeight": 0.45, "Eyes_EyelidsOpening": 0.8, "Eyes_EyebrowsAngle": 0.8,
	"Eyes_EyebrowsDroop": 0.8, "Eyes_EyebrowsTail": 0.45, "Eye_Size": 0.47}
## A smile this strong keeps the lids it narrows; none, and they are the face's. It is one, too: of 150 people whom the reader finds at
## rest, one has as much.
const REST_SMILE: float = 0.4
## The smile that bares the teeth, beside SMILE, and from how much of it on they show: all of 45 smiles that did had more, none of 45 that
## did not.
const SMILE_ON_TEETH: String = "Smile_Teeth"
const TEETH_SHOW: float = 0.3
## How far a smile of SMILE's weight 1 takes the corners of the mouth up (m, on our head).
const SMILE_LIFTS: float = 0.0132
## The landmarks those sliders are told by: the brows', the lids', the irises'. What is read of them there and not explained by the head's
## shape is no error of the reader's: 2 mm of the brows' height is one person's from another.
const REST_MARKS: Array[int] = [70, 63, 105, 66, 107, 55, 65, 52, 53, 46, 300, 293, 334, 296, 336, 285, 295, 282, 283, 276,
	33, 246, 161, 160, 159, 158, 157, 173, 133, 155, 154, 153, 145, 144, 163, 7,
	263, 466, 388, 387, 386, 385, 384, 398, 362, 382, 381, 380, 374, 373, 390, 249, 468, 469, 470, 471, 472, 473, 474, 475, 476, 477]
## The expressions that lower the chin, and by how much at weight 1 (m, on our head). A mouth shut on the photo shuts
## them, one ajar bounds them by its gap: free, they took a long lower face for a lowered jaw -- on 184 neutral photos
## (2026-12-25) FACS_Jaw_Lower came out at 0.14 with the lips shut as with them parted, 0.25 past 60 years -- and the
## look, made without the photo's expression, lost it: its face too short, an old one's by 4 %.
const JAW_DROPS: Dictionary = {"FACS_Jaw_Lower": 0.006, "FACS_aa_02": 0.021, "FACS_Mouth_Large_Opened": 0.039}
## Lips no further apart than this, over the face's width, are shut (the detector reads 0.001 to 0.005 between shut ones).
const LIPS_SHUT: float = 0.006
const LIPS_INSIDE: Array[int] = [13, 14]
const CHEEKS: Array[int] = [234, 454]
## The landmarks of the face's outline in MediaPipe's mesh.
const FACE_OVAL: Array[int] = [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148,
	176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109]
## The chin's landmarks. (They count as they are sure, like the others: at four times that, 47 photos' chins and NoW's scans came out no
## nearer.)
const CHIN: Array[int] = [152, 148, 176, 377, 400, 175, 171, 396, 199, 208, 428, 200, 201, 421, 18, 83, 313]
## A landmark's neighbours err with it even once the usual ways are told: this many count as one. (On the 256 people, each told by what the
## others taught, their head is found the nearest from 4 to 40: 2.26 mm.)
const ALIKE: float = 16.0
## A photo is read as one of a face at rest up to this much of an ordinary smile (x), as one of a face that smiles from y on, as both in
## between.
const SMILING := Vector2(0.2, 0.6)
## How far the heads were turned (turn()) on the photos that taught what a reader gets wrong: of faces from the front, turned a little,
## turned aside. A photo in between is read as both of those it lies between: the more a head is turned, the more a cheek, a jaw or a nose
## is misread, and otherwise. (Read as one from the front, a photo at 45 degrees gave a head further from its own than the mean face,
## 2026-12-29.)
const TURNS := Vector3(0.03, 0.295, 0.76)
## How many times more is misread of a face that smiles than of one at rest (its square): what the photos from the front say, for those of
## a head turned.
const SMILE_COSTS: float = 2.2
const ROUNDS: int = 6
## How much of the creator's budget the fit may use: a character past its budget is shown with all its sliders shrunk, and in the creator
## none of them could be raised.
const BUDGET_USED: float = 0.9
static var _native: Object = null
static var _model: Dictionary = {}  # model()'s last, and the look it is of
static var _model_of: String = ""
static var _mutex := Mutex.new()


## The solver (C#), or null when the C# assembly is not there (the feature is then off).
static func native() -> Object:
	if _native == null:
		var script: Script = NativeScript.load_usable(NATIVE_PATH, ["Fit", "FitProfile", "Pose", "Lay", "Mixed", "Retold", "Kin"])
		if script != null:
			_native = script.new()
	return _native


## What a face is fitted with: the ways real heads differ (all of FacePopulation's but the first, which is what every face takes), then
## the smiles (FaceFitData's), as PhotoShape tells of both, the sliders of a face at rest, the expressions of the bank.
static func keys() -> Array[String]:
	var out: Array[String] = []
	out.append_array(FacePopulation.keys().slice(1))
	out.append_array(FaceFitData.SMILES)
	out.append_array(REST_KEYS.keys())
	out.append_array(EXPRESSION_KEYS)
	return out


static func is_expression(key: String) -> bool:
	return key.begins_with("FACS_") or FaceFitData.SMILES.has(key)


## The furthest [param key] goes, as a weight.
static func _most(key: String) -> float:
	if is_expression(key):
		return SMILE_MOST if FaceFitData.SMILES.has(key) else 1.0
	return CharacterAppearance.slider_range(key)


## What is usual of [param key]'s weight, one deviation. (The ways real heads differ are each one: _model_over.)
static func _usual(key: String) -> float:
	if is_expression(key):
		return EXPRESSION_SPREAD * _most(key)
	return float(REST_KEYS[key]) * CharacterAppearance.slider_range(key) if REST_KEYS.has(key) else 1.0


## [param look] with no face of its own: its body's sliders, and the mean face of people of its origins, its sex and its age
## (FacePopulation). What a photo's face is fitted over.
static func faceless(look: CharacterAppearance) -> CharacterAppearance:
	var out: CharacterAppearance = look.duplicate_appearance()
	out.modifiers = look.body_modifiers()
	var mean: Dictionary = FacePopulation.mean_face(look.origins, float(look.macros["gender"]), look.years())
	for key: String in mean:
		out.modifiers[CharacterAppearance.modifier_id(key)] = mean[key]
	return out


## The landmarks' model over [param look]'s body with no face of its own (faceless()): { "base": PackedVector3Array (478, m),
## "normals": their skin's normals, "deltas": PackedFloat32Array (K x 478 x 3, each key at weight 1), "keys": Array[String] (keys(), but
## those the bank lacks), "law": how many of them, the first ones, are the ways of FacePopulation: not the bank's own there, but
## as they go together in people, each one deviation of them and telling nothing of the others (its "spread") }.
##
## The last one is kept: a character is fitted, then its bridge and its brows are set, over the same body.
static func model(look: CharacterAppearance) -> Dictionary:
	var key: String = look.encode()
	_mutex.lock()
	var kept: Dictionary = _model if _model_of == key else {}
	_mutex.unlock()
	if kept.is_empty():
		kept = _model_over(look)
		_mutex.lock()
		_model = kept
		_model_of = key
		_mutex.unlock()
	return kept


static func _model_over(look: CharacterAppearance) -> Dictionary:
	var data: FaceFitData = FaceFitData.load_shared()
	var morph: HumanMorph = HumanBuilder.prepare()
	var bank: HumanBank = morph.bank
	var order: HumanBuilder.Order = HumanBuilder.order_for(faceless(look), false)
	var points: PackedVector3Array = morph.morph(order.targets, order.weights)
	# The scale of the body the look is worn with, its sliders counted: they change its height.
	var stature: float = HumanBuilder.stature_of(HumanBuilder.order_for(look, false))
	var base: PackedVector3Array = data.landmarks(points)
	for i in base.size():
		base[i] *= stature
	var normals: PackedVector3Array = data.normals(points)
	var deltas := PackedFloat32Array()
	var used: Array[String] = []
	for key in keys():
		if FaceFitData.SMILES.has(key):
			for d in data.smile_moves(base, {key: 1.0}):
				deltas.append_array([d.x, d.y, d.z])
			used.append(key)
			continue
		var slot: int = bank.target_index(key)
		if slot == -1:
			continue
		var body: PackedVector3Array = morph.with_target(points, slot, 1.0)
		var moved: PackedVector3Array = data.landmarks(body)
		for i in moved.size():
			var d: Vector3 = (moved[i] * stature) - base[i]
			deltas.append_array([d.x, d.y, d.z])
		used.append(key)
	# The ways real heads differ as they go together: one standard deviation of people each, none telling of another.
	deltas = native().call("Mixed", deltas, used.size(), 0, FacePopulation.root())
	return {"base": base, "normals": normals, "deltas": deltas, "keys": used, "law": FacePopulation.keys().size() - 1}


## As which of the photos that taught a reader's errors (TURNS) one that has its landmarks at [param points] (none: one from the front) is
## read: { FaceFitData.Reading: its share }.
static func turned_as(points: PackedVector3Array) -> Dictionary:
	var turned: float = absf(turn(points)) if points.size() == FaceFitData.LANDMARKS else 0.0
	if turned >= TURNS.z:
		return {FaceFitData.Reading.ASIDE: 1.0}
	if turned <= TURNS.x:
		return {FaceFitData.Reading.PHOTO: 1.0}
	var before: FaceFitData.Reading = FaceFitData.Reading.PHOTO if turned < TURNS.y else FaceFitData.Reading.TURNED
	var after: FaceFitData.Reading = FaceFitData.Reading.TURNED if turned < TURNS.y else FaceFitData.Reading.ASIDE
	var share: float = inverse_lerp(TURNS.x, TURNS.y, turned) if turned < TURNS.y else inverse_lerp(TURNS.y, TURNS.z, turned)
	return {before: 1.0 - share, after: share}


## How far off its place each landmark is read, as a rule, on a photo that has them at [param points] (m on the head): as those kinds of
## photos that tell it say.
static func usually_off(points: PackedVector3Array) -> PackedVector3Array:
	var data: FaceFitData = FaceFitData.load_shared()
	var shares: Dictionary = turned_as(points)
	var out := PackedVector3Array()
	var told := PackedFloat32Array()
	out.resize(FaceFitData.LANDMARKS)
	told.resize(FaceFitData.LANDMARKS)
	for reading: FaceFitData.Reading in shares:
		var mirrored: bool = reading != FaceFitData.Reading.PHOTO and turn(points) < 0.0
		var off: PackedVector3Array = data.usual_of(reading, mirrored)
		var sure: PackedFloat32Array = data.sureness(reading, mirrored)
		for i in out.size():
			if sure[i] > 0.0:
				out[i] += off[i] * shares[reading]
				told[i] += shares[reading]
	for i in out.size():
		out[i] /= maxf(told[i], 1e-6)
	return out


## Per landmark, how surely it is read on a photo of a face at rest that has them at [param points] (none: one from the front): 1 over the
## square of how far off it is (m); 0 where our head has no match.
static func landmark_weights(points := PackedVector3Array()) -> PackedFloat32Array:
	return _counts(turned_as(points), points, 0.0)


## landmark_weights(), of a photo read as its [param shares] say (_view()'s) whose face smiles by [param smiling] (0..1: SMILING).
static func _counts(shares: Dictionary, points: PackedVector3Array, smiling: float) -> PackedFloat32Array:
	var off := PackedFloat32Array()  # (its square; how much of it is told)
	var told := PackedFloat32Array()
	off.resize(FaceFitData.LANDMARKS)
	told.resize(FaceFitData.LANDMARKS)
	for reading: FaceFitData.Reading in shares:
		var sure: PackedFloat32Array = FaceFitData.load_shared().sureness(reading, _turned(reading) and turn(points) < 0.0)
		for i in sure.size():
			if sure[i] > 0.0:
				off[i] += shares[reading] * _wrong(reading, smiling) / sure[i]
				told[i] += shares[reading]
	var out := PackedFloat32Array()
	for i in off.size():
		out.append(told[i] * told[i] / (off[i] * ALIKE) if off[i] > 0.0 else 0.0)
	return out


static func _turned(reading: FaceFitData.Reading) -> bool:
	return reading == FaceFitData.Reading.ASIDE or reading == FaceFitData.Reading.TURNED


## How many times more than [param reading]'s own errors a face that smiles by [param smiling] is read with (their squares).
static func _wrong(reading: FaceFitData.Reading, smiling: float) -> float:
	return lerpf(1.0, SMILE_COSTS, smiling) if _turned(reading) else 1.0


## A photo whose landmarks are [param points] as FaceFitNative.Fit takes it: how it errs as the photos it is like do, each kind for its
## share (turned_as(), SMILING). [param smile]: how much its face smiles (1: an ordinary smile): the more it does, the less sure its shape.
static func _view(points: PackedVector3Array, near: float, smile: float = 0.0) -> Dictionary:
	var data: FaceFitData = FaceFitData.load_shared()
	var smiling: float = clampf(inverse_lerp(SMILING.x, SMILING.y, smile), 0.0, 1.0)
	var shares: Dictionary = turned_as(points)
	if shares.has(FaceFitData.Reading.PHOTO) and smiling > 0.0:
		var front: float = shares[FaceFitData.Reading.PHOTO]
		shares.erase(FaceFitData.Reading.PHOTO)
		if smiling < 1.0:
			shares[FaceFitData.Reading.PHOTO] = front * (1.0 - smiling)
		shares[FaceFitData.Reading.SMILING] = front * smiling
	var ways := PackedFloat32Array()
	for reading: FaceFitData.Reading in shares:
		var these: PackedFloat32Array = data.ways_of(reading, _turned(reading) and turn(points) < 0.0)
		var wrong: float = sqrt(shares[reading] * _wrong(reading, smiling))
		if wrong != 1.0:
			for i in these.size():
				these[i] *= wrong
		ways.append_array(these)
	return {"points": points, "counts": _counts(shares, points, smiling), "off": usually_off(points), "ways": ways, "near": near}


## Adds to [param word] (FaceFitNative.Retold's) what [param other], of another photo, says of the [param law] first ways, the face's: each
## photo has its own smile.
static func _say_too(word: Dictionary, other: Dictionary, law: int) -> void:
	var says: PackedFloat32Array = word["says"]
	var sure: PackedFloat32Array = word["sure"]
	var more: PackedFloat32Array = other["says"]
	var surer: PackedFloat32Array = other["sure"]
	var each: int = says.size()
	for j in law:
		says[j] += more[j]
		for at in range(j * each, j * each + law):
			sure[at] += surer[at]
	word["says"] = says
	word["sure"] = sure


## Fits the face of [param look] (its body as the player chose it) to [param views]: per photo, its 478 landmarks
## (FaceDetectNative "points"), the front photo first, the others turned aside. [param nears]: per photo, 1 over the metres it was taken
## from, looked for where it is under 0 or missing. [param shown]: the face as the front one's picture shows it (PhotoShape.read()'s); {}:
## their landmarks alone tell; [param besides]: as the others' do. Returns {} without the solver, else:
##   "look": the fitted CharacterAppearance, "weights": { key: weight }, its expression as it is worn once the brows and lids are the face's
##   "expression": the whole of it as the photo first looked ({ key: weight }; FacePhotoCheck)
##   "stood": how the head stands on the front photo (pose_on()'s, without its body), "nears": per photo, as [param nears]
##   "read": per landmark, how far off the front photo has it (m, on the head)
##   "rms": what is left between the front photo's landmarks and the head's (m)
##   "front", "model": the front photo and the body (model()), for at_rest()
static func fit(look: CharacterAppearance, views: Array[PackedVector3Array], nears := PackedFloat32Array(),
		shown: Dictionary = {}, besides: Array[Dictionary] = []) -> Dictionary:
	var solver: Object = native()
	if solver == null or FaceFitData.load_shared() == null or views.is_empty():
		return {}
	var m: Dictionary = model(look)
	var used: Array[String] = m["keys"]
	var law: int = m["law"]
	var usual: PackedFloat32Array = FacePopulation.mean(look.origins, float(look.macros["gender"]), look.years())
	var word: Dictionary = {}
	if not shown.is_empty():
		word = solver.call("Retold", shown["ways"], shown["sure"], usual.slice(1), FacePopulation.root())
		for other in besides:
			_say_too(word, solver.call("Retold", other["ways"], other["sure"], usual.slice(1), FacePopulation.root()), law)
	var solved: Dictionary = solve(m, views, nears, word, PhotoShape.smile(shown))
	var found: PackedFloat32Array = solved["weights"]
	var expression: Dictionary = {}
	for j in range(law, used.size()):
		if is_expression(used[j]):
			expression[used[j]] = found[j]
	var worn: PackedFloat32Array = FacePopulation.away(usual, found.slice(0, law))
	var weights: Dictionary = {}
	for k in law:
		weights[used[k]] = worn[k + 1]
	# The model was the body without its face sliders: the fitted face replaces them, the body's stay (emptied with
	# them, a heavy or a muscular character came out of its photo with the default body).
	return at_rest({"look": with_weights(faceless(look), weights), "weights": weights, "expression": expression, "nears": solved["nears"],
			"read": solved["read"][0], "front": views[0], "model": m})


## FaceFitNative.Fit's answer for fit()'s [param views] and [param nears] over [param m] (model()'s), and its [param word] on what the
## pictures show of the face and of its smile ("sure" and "says", FaceFitNative.Retold's; {}: nothing). [param smile]: how much the
## front one smiles. With [param how_sure], how surely the ways of the law of faces are then told too ("sure").
static func solve(m: Dictionary, views: Array[PackedVector3Array], nears := PackedFloat32Array(), word: Dictionary = {},
		smile: float = 0.0, how_sure: bool = false) -> Dictionary:
	var photos: Array = []
	for v in views.size():
		photos.append(_view(views[v], nears[v] if v < nears.size() else -1.0, smile))
	var used: Array[String] = m["keys"]
	var bounds: Array[PackedFloat32Array] = _bounds(m, views[0])
	for j in used.size():
		if REST_KEYS.has(used[j]):  # (at_rest()'s: until then what looks like them is an expression)
			bounds[0][j] = 0.0
			bounds[1][j] = 0.0
	var none := PackedFloat32Array()
	return native().call("Fit", m["base"], m["normals"], m["deltas"], bounds[0], bounds[1], bounds[2], photos, ROUNDS,
			m["law"] if how_sure else 0, none, none, 0.0, word.get("sure", none), word.get("says", none))


## The face [param face] (fit()'s, whose "look" a profile may have moved since) with the brows, the lids and the expression its front
## photo then shows: the expressions that look like the first two gone (REST_EXPRESSIONS), within the creator's budget.
## [param drawn]: how far off its landmarks the character is read where the game draws it (PhotoMirror: m, on the head), which
## tells where its REST_MARKS must be for it to show them where the photo does; without it, they are off as a photo's are as a
## rule. [param brows]: the brows' sliders ({ key: weight }), where their hairs told them (PhotoBrows.laid()): the landmarks, which follow
## a brow's curve by half, then say nothing of them.
static func at_rest(face: Dictionary, drawn := PackedVector3Array(), brows: Dictionary = {}) -> Dictionary:
	var m: Dictionary = face["model"]
	var law: int = m["law"]
	var others: Array[String] = (m["keys"] as Array[String]).slice(law)
	var bounds: Array[PackedFloat32Array] = _bounds(m, face["front"])
	for i in bounds.size():
		bounds[i] = bounds[i].slice(law)
	var expression: Dictionary = face["expression"]
	var smiles: float = clampf(float(expression[SMILE]) / REST_SMILE, 0.0, 1.0)
	for j in others.size():
		if REST_EXPRESSIONS.has(others[j]):
			bounds[1][j] = float(expression[others[j]]) * smiles if SMILE_EXPRESSIONS.has(others[j]) else 0.0
		elif brows.has(others[j]):
			bounds[0][j] = brows[others[j]]
			bounds[1][j] = brows[others[j]]
	var look: CharacterAppearance = (face["look"] as CharacterAppearance).duplicate_appearance()
	for key: String in REST_KEYS:
		look.modifiers.erase(CharacterAppearance.modifier_id(key))
	var off: PackedVector3Array = drawn if not drawn.is_empty() else usually_off(face["front"])
	var read: PackedVector3Array = (face["read"] as PackedVector3Array).duplicate()
	for i in REST_MARKS:
		read[i] = off[i]
	var counts: PackedFloat32Array = landmark_weights(face["front"])
	if not brows.is_empty():
		for brow: Array in PhotoBrows.BROWS:
			for edge: Array in brow:
				for i: int in edge:
					counts[i] = 0.0
	var loads: Array[PackedFloat32Array] = _loads(others)
	var budget: float = CreatorLimits.budget() * BUDGET_USED
	var solved: Dictionary = native().call("Fit", marks_of(look), m["normals"],
			(m["deltas"] as PackedFloat32Array).slice(law * FaceFitData.LANDMARKS * 3), bounds[0], bounds[1], bounds[2],
			[{"points": face["front"], "counts": counts, "off": read, "near": face["nears"][0]}], ROUNDS, 0,
			loads[0], loads[1], 0.0 if is_inf(budget) else budget, PackedFloat32Array(), PackedFloat32Array())
	var found: Dictionary = {}
	for j in others.size():
		found[others[j]] = solved["weights"][j]
	var out: Dictionary = face.duplicate()
	out["look"] = with_weights(look, found)
	out["weights"] = (face["weights"] as Dictionary).merged(found, true)
	out["stood"] = solved["poses"][0]
	out["read"] = read
	out["rms"] = solved["rms"]
	return out


## How far each of the keys of [param m] (model()'s) may go, below and above, and how sure it is, before any photo, that it does not: as
## weights. [param front]: the front photo's landmarks, whose lips tell how far the jaw may have dropped.
static func _bounds(m: Dictionary, front: PackedVector3Array) -> Array[PackedFloat32Array]:
	var head: PackedVector3Array = m["base"]
	var parted: float = lips_parted(front) * head[CHEEKS[0]].distance_to(head[CHEEKS[1]])
	var lower := PackedFloat32Array()
	var upper := PackedFloat32Array()
	var prior := PackedFloat32Array()
	for key: String in m["keys"]:
		var most: float = _most(key)
		lower.append(0.0 if is_expression(key) else -most)
		upper.append(clampf(parted / float(JAW_DROPS[key]), 0.0, 1.0) if JAW_DROPS.has(key) else most)
		prior.append(1.0 / _usual(key) ** 2)
	return [lower, upper, prior]


## The landmarks of [param look]'s head at rest, as tall as it stands (m).
static func marks_of(look: CharacterAppearance) -> PackedVector3Array:
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var body: PackedVector3Array = HumanBuilder.prepare().morph(order.targets, order.weights)
	var out: PackedVector3Array = FaceFitData.load_shared().landmarks(body)
	var stature: float = HumanBuilder.stature_of(order, body)
	for i in out.size():
		out[i] *= stature
	return out


## What each of the keys [param used] loads a face by for the creator's limits (CreatorLimits), per unit of its weight squared: below 0,
## above it. A face is shown within a budget of that load, every slider shrunk alike when it is past it: fitted without a word of it, the
## faces of 24 photos (2026-12-25) lost half of all their sliders gave them, and the brows' height followed the photos' with
## r = 0.75 for 0.91.
static func _loads(used: Array[String]) -> Array[PackedFloat32Array]:
	var down := PackedFloat32Array()
	var up := PackedFloat32Array()
	for key in used:
		var id: int = CharacterAppearance.modifier_id(key)
		var reach: float = CharacterAppearance.slider_range(key)
		down.append(CreatorLimits.weight(id, -1.0) / (reach * reach) if id != -1 else 0.0)
		up.append(CreatorLimits.weight(id, 1.0) / (reach * reach) if id != -1 else 0.0)
	return [down, up]


## How far apart the lips of a photo are (its landmarks [param points]), over the face's width: 0 for shut ones.
static func lips_parted(points: PackedVector3Array) -> float:
	var gap: Vector3 = points[LIPS_INSIDE[0]] - points[LIPS_INSIDE[1]]
	var width: Vector3 = points[CHEEKS[0]] - points[CHEEKS[1]]
	return maxf(Vector2(gap.x, gap.y).length() / maxf(Vector2(width.x, width.y).length(), 1e-6) - LIPS_SHUT, 0.0)


## [param look] with its face's shape sliders set from [param weights] ({ key: weight }, at fit()'s scale).
static func with_weights(look: CharacterAppearance, weights: Dictionary) -> CharacterAppearance:
	var out: CharacterAppearance = look.duplicate_appearance()
	for key: String in weights:
		if is_expression(key):
			continue
		var id: int = CharacterAppearance.modifier_id(key)
		if id != -1:
			out.modifiers[id] = clampf(float(weights[key]) / CharacterAppearance.slider_range(key), -1.0, 1.0)
	out.canonicalise()
	return out


## How the head of [param look] stands on the photo whose landmarks are [param points] (FaceDetectNative "points"), as fit() poses
## one: { "scale", "basis", "origin" } (seen from afar, photo = scale * basis * head + origin, in (x, -y, -z) pixels), "pivot" and "near":
## how much more the photo, taken from near, enlarges what is nearer than the pivot (laid() has both), "body": its vertices at rest (m,
## as tall as it stands), wearing [param expression] (fit()'s "weights": only its expression keys), but for its smile, which only
## "marks" has: its landmarks }. {} without the solver.
## [param near]: 1 over the metres the photo was taken from (fit()'s "nears"); under 0, as its landmarks tell for this head. [param read]:
## how far off the photo has each landmark (fit()'s); as is usual of photos where there is none.
static func pose_on(look: CharacterAppearance, points: PackedVector3Array, expression: Dictionary = {}, near: float = -1.0,
		read := PackedVector3Array()) -> Dictionary:
	var solver: Object = native()
	var data: FaceFitData = FaceFitData.load_shared()
	if solver == null or data == null or not solver.has_method("Pose"):
		return {}
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var body: PackedVector3Array = _with_expression(order, expression)
	var stature: float = HumanBuilder.stature_of(order)
	var normals: PackedVector3Array = data.normals(body)
	for i in body.size():
		body[i] *= stature
	var marks: PackedVector3Array = data.landmarks(body)
	var smiled: PackedVector3Array = data.smile_moves(marks, expression)
	for i in marks.size():
		marks[i] += smiled[i]
	var seen: PackedVector3Array = read.duplicate() if not read.is_empty() else usually_off(points)
	for i in marks.size():
		seen[i] += marks[i]
	var out: Dictionary = solver.call("Pose", seen, normals, landmark_weights(points), points, near)
	out["body"] = body
	out["marks"] = marks
	return out


## Where [param points] of a head (m) fall on the photo it stands on as [param stood] says (pose_on()'s, fit()'s "poses"): its pixels.
static func laid(points: PackedVector3Array, stood: Dictionary) -> PackedVector2Array:
	return native().call("Lay", points, stood)


## The body of [param order], wearing the expressions of [param weights] (fit()'s), before its height is set.
static func _with_expression(order: HumanBuilder.Order, weights: Dictionary) -> PackedVector3Array:
	var morph: HumanMorph = HumanBuilder.prepare()
	var body: PackedVector3Array = morph.morph(order.targets, order.weights)
	for key: String in weights:
		var slot: int = morph.bank.target_index(key) if is_expression(key) else -1
		if slot != -1 and absf(float(weights[key])) > 0.001:
			body = morph.with_target(body, slot, float(weights[key]))
	return body


## Where a reader would have [param look]'s own landmarks on the photo whose landmarks are [param points] (FaceDetectNative
## "points"), the head posed on it as fit() poses one: 478 points in the photo's pixels; empty without the solver.
## [param expression]: the photo's (fit()'s "weights": only its expression keys are worn), without which a smile reads
## as a gap of the mouth's shape. What a look made from a photo still misses of it: both sets drawn over the photo
## (photo_pairs --overlay) tell a head that could not follow its photo (they part) from one that follows it and still
## looks like anyone (they meet: the keys lack reach, or what tells a face apart is not in the landmarks).
static func placed(look: CharacterAppearance, points: PackedVector3Array, expression: Dictionary = {}) -> PackedVector2Array:
	var stood: Dictionary = pose_on(look, points, expression)
	if stood.is_empty():
		return PackedVector2Array()
	var marks: PackedVector3Array = usually_off(points)
	for i in marks.size():
		marks[i] += stood["marks"][i]
	return laid(marks, stood)


## The bridge's sliders (PROFILE_KEYS) read on a profile photo: our head as [param look] has it (the other photos'
## fit), its outline seen from the side laid on the photo's ([param profile]: PhotoProfile.measure's) by its
## forehead, lips and chin, then the keys moved so that its nose's outline follows the photo's (FaceFitNative.
## FitProfile; on NoW's real profiles the nose 1.45 -> 1.38 mm, tools/character/face_survey/profile_fit.py).
## Returns { "weights": { key: weight }, "score": the laying's residual (mm), "view": degrees off a pure profile },
## {} without the solver or the profile.
static func fit_profile(look: CharacterAppearance, profile: Dictionary) -> Dictionary:
	var solver: Object = native()
	var data: FaceFitData = FaceFitData.load_shared()
	if solver == null or not solver.has_method("FitProfile") or data == null or profile.is_empty():
		return {}
	var morph: HumanMorph = HumanBuilder.prepare()
	var bank: HumanBank = morph.bank
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var points: PackedVector3Array = morph.morph(order.targets, order.weights)
	var mm: float = HumanBuilder.stature_of(order, points) * 1000.0
	var marks: PackedVector3Array = data.landmarks(points)
	for i in marks.size():
		marks[i] *= mm
	var height: float = marks[10].distance_to(marks[152])
	# The front of the face (its middle, a hand either side): points over its triangles.
	var tris := PackedInt32Array()
	var z: int = bank.zone_names.find("Face")
	for t in range(bank.zone_index_ptr[z], bank.zone_index_ptr[z + 1], 3):
		var corners: Array[int] = []
		var centre := Vector3.ZERO
		for c in 3:
			var v: int = bank.body_vertex[bank.zone_vertex_ptr[z] + bank.body_index[t + c]]
			corners.append(v)
			centre += points[v] * (mm / 3.0)
		if absf(centre.x) < PROFILE_HALF_WIDTH and centre.z > marks[1].z - PROFILE_DEPTH:
			tris.append_array(corners)
	var samples := PackedVector3Array()
	for t in range(0, tris.size(), 3):
		for bary: Vector3 in _profile_bary():
			samples.append((points[tris[t]] * bary.x + points[tris[t + 1]] * bary.y + points[tris[t + 2]] * bary.z) * mm)
	var deltas := PackedFloat32Array()
	var start := PackedFloat32Array()
	var lower := PackedFloat32Array()
	var upper := PackedFloat32Array()
	var used: Array[String] = []
	for key in PROFILE_KEYS:
		var slot: int = bank.target_index(key)
		if slot == -1:
			continue
		var moved: PackedVector3Array = morph.with_target(points, slot, 1.0)
		for t in range(0, tris.size(), 3):
			for bary: Vector3 in _profile_bary():
				var d: Vector3 = (moved[tris[t]] - points[tris[t]]) * bary.x + (moved[tris[t + 1]] - points[tris[t + 1]]) * bary.y \
						+ (moved[tris[t + 2]] - points[tris[t + 2]]) * bary.z
				deltas.append_array([d.x * mm, d.y * mm, d.z * mm])
		var reach: float = CharacterAppearance.slider_range(key)
		var id: int = CharacterAppearance.modifier_id(key)
		start.append(float(look.modifiers.get(id, 0.0)) * reach)
		lower.append(-reach)
		upper.append(reach)
		used.append(key)
	if used.is_empty() or samples.is_empty():
		return {}
	# The photo's outline in its face detector box's heights from the nose's tip: forward, up.
	var outline := PackedVector2Array()
	var tip: Vector2 = profile["nose_tip"]
	var box_height: float = float(profile["height"])
	var facing: float = float(profile["facing"])
	for p: Vector2 in profile["points"]:
		outline.append(Vector2((p.x - tip.x) * facing / box_height, -(p.y - tip.y) / box_height))
	var r: Dictionary = solver.call("FitProfile", samples, deltas, start, lower, upper, PROFILE_RIDGE, outline,
			marks[2].y + 2.0, marks[168].y - 3.0, marks[152].y - 0.15 * height, marks[10].y + 0.02 * height, height,
			PROFILE_ROUNDS)
	var weights: Dictionary = {}
	var solved: PackedFloat32Array = r["weights"]
	for j in used.size():
		weights[used[j]] = solved[j]
	return {"weights": weights, "score": float(r["score"]), "view": float(r["view"]), "laid": r.get("laid", PackedVector2Array()),
			"ours": r.get("ours", PackedVector2Array())}


static func _profile_bary() -> Array[Vector3]:
	var out: Array[Vector3] = []
	for a in PROFILE_SUBDIVISIONS + 1:
		for b in PROFILE_SUBDIVISIONS + 1 - a:
			var u: float = float(a) / PROFILE_SUBDIVISIONS
			var v: float = float(b) / PROFILE_SUBDIVISIONS
			out.append(Vector3(u, v, 1.0 - u - v))
	return out


## How a photo's face is turned: its nose's tip (landmark 1) off the middle of its cheeks' edges (234, 454), over
## their span; > 0 towards the image's right. Within 0.3 of 0 on a front photo, about 0.55 at 40 degrees.
static func turn(points: PackedVector3Array) -> float:
	var span: float = absf(points[454].x - points[234].x)
	return (points[1].x - 0.5 * (points[234].x + points[454].x)) / maxf(span, 1e-6)
