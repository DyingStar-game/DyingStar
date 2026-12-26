class_name FaceFit
extends RefCounted

## A face's shape from photos, in the game (no Python): MediaPipe's 478 landmarks on one or more photos of the same
## face (FaceDetectNative) -> the weights of the directions real heads differ along, of a few of FLAME's and of the creator's
## sliders, that make our head's landmarks land on them (FaceFitNative.cs solves), over the player's own base body (gender,
## age, height, origins) wearing the mean face of people like it.
##
## MediaPipe's landmarks are loose (0.35 mm once 478 are put together, but each some 2 mm), and a photo tells nothing of what is
## towards it. So the face is the likeliest: that of a real person (FacePopulation: how much each direction differs between
## people, and how they go together, measured on faces fitted to photos and scans) whose landmarks fall on the photo's, seen from
## as near as it was taken -- a face at arm's length shows a larger nose and hides its ears. MediaPipe's own depth is not used:
## guessed from the photo, not seen there, it drew every nose out. On NoW's 20 scanned people (mm from the scan, 2026-12-26:
## tools/character/face_survey/eval_now.gd):
##   the mean face of their sex, age and origins            1.77
##   fitted to the front photo alone                        1.67 (0.03 less than about a reader learnt on Ava-256, until then)
##   and to its outline (PhotoOutline)                      1.66
##   the character made of it (FaceFromPhoto.RENDER_LEAN)   1.69, of side photos too 1.64

const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/FaceFitNative.cs"
## FLAME's directions the face is fitted with, the first ones: a look holds CharacterAppearance.MAX_MODIFIERS sliders, and real
## heads' own directions (FacePopulation's, all but the first, which is what every face takes) tell the rest better.
const FLAME_KEYS: int = 20
## Creator sliders fitted beside them: what they miss, the jaw (photo_fit --extra).
const EXTRA_KEYS: Array[String] = ["Jaw_Mandible", "Jaw_Mandible_GonialAngle", "Jaw_Definition", "Chin_Width"]
## The creator's nose sliders, fitted too: FLAME's directions alone left the nose the worst-made part of real faces
## (NoW's scans, the sliders fitted straight to them: the nose 0.89 mm, 0.73 with these, the face 0.80 -> 0.75).
const NOSE_KEYS: Array[String] = ["Nose_NasalBone", "Nose_NasalBone_AnteriorNasalAperature", "Nose_NasalBone_AnteriorNasalSpine",
	"Nose_Potrusion", "Nose_NasalAngle", "Nose_NostrilSize", "Nose_Tip_Potrusion", "Nose_BottomFlatness", "Nose_BridgeProminence"]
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
## The smiles a photo's is told by (FaceFitData.SMILES, learnt over real faces), how far they go (1: an ordinary smile) and their ridge.
## A smile widens the nose and leaves the jaw as wide as it was; the bank's (FACS_Happy, FACS_Smile_Lips_Closed) leave the nose and draw
## the jaw in by a tenth: told by those, a smiling photo gave a face whose mouth, nose and jaw were all too wide. On 33 people of NoW's
## photographed at rest and smiling (2026-12-26), the faces made of one's two photos lay 1.73 mm apart, for 2.26 between two people;
## with these, 1.40 at the other expressions' ridge, 1.20 at this one: a smile is hardly ever somebody's shape.
const SMILE: String = "Smile_Shut"
const SMILE_MOST: float = 2.5
const SMILE_PRIOR: float = 1e-9
## What a face's look at rest is made of, and a photo's expression looks like as much: brows low or raised, lids heavy or wide.
## One photo cannot tell which it is. The fit called it an expression, and the look, made without it, lost it: two men with low
## straight brows and narrowed eyes came out with raised brows and round eyes (2026-12-25: FACS_Sad at 0.64 and 0.50, the brows
## 0.08 of the eyes' distance too high). fit()'s "resting" gives it to the face instead, whose photo it is judged by.
const REST_EXPRESSIONS: Array[String] = ["FACS_Eyes_Squint", "FACS_Lower_Eyelid_Squint", "FACS_Eyebrows_Raised_Left",
	"FACS_Eyebrows_Raised_Right", "FACS_Eyebrows_Frown_Left", "FACS_Eyebrows_Frown_Right", "FACS_Eyes_Closed_Left",
	"FACS_Eyes_Closed_Right", "FACS_Sad", "FACS_Angry"]
## Those of them a smile makes: a smiling photo keeps them.
const SMILE_EXPRESSIONS: Array[String] = ["FACS_Eyes_Squint", "FACS_Lower_Eyelid_Squint", "FACS_Eyes_Closed_Left", "FACS_Eyes_Closed_Right"]
## The creator's sliders that set it, and how far each goes for one deviation of real faces (the first two are not in the survey).
const REST_KEYS: Dictionary = {"Eyes_EyebrowsHeight": 0.45, "Eyes_EyelidsOpening": 0.8, "Eyes_EyebrowsAngle": 0.8,
	"Eyes_EyebrowsDroop": 0.8, "Eye_Size": 0.47}
## A smile this strong keeps the lids it narrows; none, and they are the face's.
const REST_SMILE: float = 0.4
## The ridge of these sliders the second time, over their own (_prior), and of the others' about the face fitted. The solver counts a
## ridge once per landmark: held any firmer it took back half to two thirds of what the lids and the brows were asked, and a character put
## right again and again (PhotoMirror) kept its eyes wider open than its photo's.
const REST_LOOSE: float = 0.0006
const REST_HOLD: float = 20.0
## The expressions that lower the chin, and by how much at weight 1 (m, on our head). A mouth shut on the photo shuts
## them, one ajar bounds them by its gap: free, they took a long lower face for a lowered jaw -- on 184 neutral photos
## (2026-12-25) FACS_Jaw_Lower came out at 0.14 with the lips shut as with them parted, 0.25 past 60 years -- and the
## look, made without the photo's expression, lost it: its face too short, an old one's by 4 %.
const JAW_DROPS: Dictionary = {"FACS_Jaw_Lower": 0.006, "FACS_aa_02": 0.021, "FACS_Mouth_Large_Opened": 0.039}
## Lips no further apart than this, over the face's width, are shut (the detector reads 0.001 to 0.005 between shut ones).
const LIPS_SHUT: float = 0.006
const LIPS_INSIDE: Array[int] = [13, 14]
const CHEEKS: Array[int] = [234, 454]
## The lips' inner lines, the lower one's landmarks and the upper one's over them. On a shut mouth they are one line, the
## upper lip's edge, which counts for both; past this gap (as LIPS_SHUT) each counts for its own lip. (The lower one's lay on
## the upper lip until 2026-12-25: a mouth ajar on the photo gave an upper lip thicker by a quarter.)
const LIPS_APART: float = 0.012
const LOWER_LIP_INSIDE: Array[int] = [95, 88, 178, 87, 14, 317, 402, 318, 324]
const UPPER_LIP_INSIDE: Array[int] = [191, 80, 81, 82, 13, 312, 311, 310, 415]
## Ridge of a key, per unit of landmark weight (m^2 a unit of weight squared): how far a key moves for the landmarks' sake. The
## directions real heads differ along are each one deviation of them (FacePopulation's, as they go together: _model_over); FLAME's
## are too, of people of its own, and the creator's sliders (over their spread between people, _survey_sliders) no person's: both
## only tell what is left, FLAME_HOLD and SLIDER_HOLD times as dear. (FLAME_HOLD at 3 / 10 / 30: 1.643, 1.631 and 1.626 mm from
## NoW's 20 scans, and the landmarks 1.08, 1.13 and 1.17 hundredths of the eyes' distance off the photo's on 184 of FFHQ.)
const LAW_PRIOR: float = 2e-7
const EXTRA_PRIOR: float = 1e-7
const EXPRESSION_PRIOR: float = 1e-7
const FLAME_HOLD: float = 10.0
const SLIDER_HOLD: float = 40.0
## The landmarks of the face's outline in MediaPipe's mesh.
const FACE_OVAL: Array[int] = [10, 338, 297, 332, 284, 251, 389, 356, 454, 323, 361, 288, 397, 365, 379, 378, 400, 377, 152, 148,
	176, 149, 150, 136, 172, 58, 132, 93, 234, 127, 162, 21, 54, 103, 67, 109]
## The chin's landmarks. (They count as they are sure, like the others: at four times that, 47 photos' chins and NoW's scans came out no
## nearer.)
const CHIN: Array[int] = [152, 148, 176, 377, 400, 175, 171, 396, 199, 208, 428, 200, 201, 421, 18, 83, 313]
const ROUNDS: int = 8
## How much of the creator's budget the fit may use, with what it is told will be added to it: a character past its budget is shown with
## all its sliders shrunk, and in the creator none of them could be raised.
const BUDGET_USED: float = 0.9
static var _native: Object = null
static var _model: Dictionary = {}  # model()'s last, and the look it is of
static var _model_of: String = ""
static var _mutex := Mutex.new()


## The solver (C#), or null when the C# assembly is not there (the feature is then off).
static func native() -> Object:
	if _native == null:
		var script: Script = NativeScript.load_usable(NATIVE_PATH, ["Fit", "FitProfile", "Pose", "Lay", "Reach", "Mixed", "Outlined"])
		if script != null:
			_native = script.new()
	return _native


static func keys() -> Array[String]:
	var out: Array[String] = []
	for i in FLAME_KEYS:
		out.append("%s%02d" % [CharacterAppearance.FLAME_PREFIX, i])
	out.append_array(FacePopulation.keys().slice(1))
	out.append_array(EXTRA_KEYS)
	out.append_array(NOSE_KEYS)
	for key: String in _survey_sliders():
		if not out.has(key):
			out.append(key)
	for key: String in REST_KEYS:
		if not out.has(key):
			out.append(key)
	out.append_array(EXPRESSION_KEYS)
	return out


## The creator's sliders that landmarks tell on photos (the face survey's, face_stats.json: eyes, nose's height,
## lips, mouth's width, brows, chin...), with their spread over real faces: FLAME's few directions, held by
## their prior, made the lips too thin, the mouth too narrow.
static func _survey_sliders() -> Dictionary:
	var out: Dictionary = {}
	var stats: Dictionary = CharacterAppearance.face_stats()  # already its "sliders": { key: {range, sd, ...} }
	for key: String in stats:
		if not key.is_empty() and (stats[key] as Dictionary).has("sd"):
			out[key] = stats[key]
	return out


## Whether [param key] is a direction real heads differ along (FLAME's, FacePopulation's): it loads no face (CreatorLimits).
static func is_free(key: String) -> bool:
	return key.begins_with(CharacterAppearance.FLAME_PREFIX) or key.begins_with(FacePopulation.PREFIX) and FacePopulation.keys().has(key)


## A key's ridge: the directions of real heads each one deviation of them; a surveyed slider by its own spread (LAW_PRIOR's comment).
static func _prior(key: String) -> float:
	if is_expression(key):
		return SMILE_PRIOR if FaceFitData.SMILES.has(key) else EXPRESSION_PRIOR
	if key.begins_with(CharacterAppearance.FLAME_PREFIX):
		return FLAME_HOLD * LAW_PRIOR
	if is_free(key):
		return LAW_PRIOR
	var survey: Dictionary = _survey_sliders()
	if survey.has(key) or REST_KEYS.has(key):
		var spread: float = float(survey[key]["sd"] if survey.has(key) else REST_KEYS[key]) * CharacterAppearance.slider_range(key)
		return SLIDER_HOLD * LAW_PRIOR / maxf(spread * spread, 1e-4)
	return SLIDER_HOLD * EXTRA_PRIOR


static func is_expression(key: String) -> bool:
	return key.begins_with("FACS_") or FaceFitData.SMILES.has(key)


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
## "normals": their skin's normals, "deltas": PackedFloat32Array (K x 478 x 3, each key at weight 1), "keys": Array[String] (the bank's
## ones, then FaceFitData's smiles), "law": where the directions of FacePopulation start among them (-1 for none): not the bank's own
## there, but as they go together in people, each one deviation of them and telling nothing of the others (its "spread") }.
##
## The last one is kept: a character put right (PhotoMirror) is fitted again and again over the same body.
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
		var slot: int = bank.target_index(key)
		if slot == -1:
			continue
		var body: PackedVector3Array = morph.with_target(points, slot, 1.0)
		var moved: PackedVector3Array = data.landmarks(body)
		for i in moved.size():
			var d: Vector3 = (moved[i] * stature) - base[i]
			deltas.append_array([d.x, d.y, d.z])
		used.append(key)
	for smile in FaceFitData.SMILES:
		for d in data.smile_moves(base, {smile: 1.0}):
			deltas.append_array([d.x, d.y, d.z])
		used.append(smile)
	# The directions of real heads as they go together: one standard deviation of people each, none telling of another.
	var law: PackedStringArray = FacePopulation.keys().slice(1)
	var first: int = used.find(law[0]) if not law.is_empty() else -1
	if first != -1 and used.slice(first, first + law.size()) == Array(Array(law), TYPE_STRING, &"", null):
		deltas = native().call("Mixed", deltas, used.size(), first, FacePopulation.root())
	else:
		first = -1
	return {"base": base, "normals": normals, "deltas": deltas, "keys": used, "law": first}


## Per landmark, how much it counts: 0 where our head has no match, else how surely it is read (FaceFitData.sureness).
static func landmark_weights() -> PackedFloat32Array:
	var data: FaceFitData = FaceFitData.load_shared()
	var out := PackedFloat32Array()
	out.resize(FaceFitData.LANDMARKS)
	for i in FaceFitData.LANDMARKS:
		out[i] = data.sureness[i] if data.valid[i] else 0.0
	return out


## Fits the face of [param look] (its body as the player chose it) to [param views]: per photo, its 478 landmarks
## (FaceDetectNative "points"), the front photo first, each counting [param view_weights] (1 where there is none). Returns { "look": the
## fitted CharacterAppearance, "weights": { key: weight }, "expression": the photo's ({ key: weight }), "rms": the landmarks' residual
## (m), "poses": per photo (pose_on()'s), "nears": per photo, 1 over the metres it was taken from, as its landmarks tell -- or [param
## nears] does, where it is not under 0 }; {} without the solver. [param prior_scale]: the ridge's strength over its own (under 1 follows
## the landmarks closer). [param resting]: what the photo's brows and lids are goes to the face, not to an expression (REST_EXPRESSIONS);
## "expression" then holds what they were taken for. [param later]: what the caller will add to the look's sliders ({ key: stored value }):
## the fit leaves it its room in the creator's budget.
static func fit(look: CharacterAppearance, views: Array[PackedVector3Array], view_weights := PackedFloat32Array(),
		prior_scale: float = 1.0, resting: bool = false, nears := PackedFloat32Array(), later: Dictionary = {}) -> Dictionary:
	var solver: Object = native()
	if solver == null or FaceFitData.load_shared() == null or views.is_empty():
		return {}
	var m: Dictionary = model(look)
	var used: Array[String] = m["keys"]
	var lower := PackedFloat32Array()
	var upper := PackedFloat32Array()
	var prior := PackedFloat32Array()
	var head: PackedVector3Array = m["base"]
	var apart: float = lips_parted(views[0])
	var parted: float = apart * head[CHEEKS[0]].distance_to(head[CHEEKS[1]])
	var counts: PackedFloat32Array = landmark_weights()
	for i in LOWER_LIP_INSIDE.size():
		var own: float = counts[LOWER_LIP_INSIDE[i]] * minf(apart / LIPS_APART, 1.0)
		counts[UPPER_LIP_INSIDE[i]] += counts[LOWER_LIP_INSIDE[i]] - own
		counts[LOWER_LIP_INSIDE[i]] = own
	for key in used:
		if is_expression(key):
			var most: float = SMILE_MOST if FaceFitData.SMILES.has(key) else 1.0
			lower.append(0.0)
			upper.append(clampf(parted / float(JAW_DROPS[key]), 0.0, 1.0) if JAW_DROPS.has(key) else most)
			prior.append(_prior(key))
			continue
		var reach: float = CharacterAppearance.slider_range(key)
		lower.append(-reach)
		upper.append(reach)
		prior.append(_prior(key) * prior_scale)
	var view_list: Array = []
	for v in views.size():
		view_list.append({"points": views[v], "weight": view_weights[v] if v < view_weights.size() else 1.0,
				"near": nears[v] if v < nears.size() else -1.0})
	var loads: Array[PackedFloat32Array] = _loads(used, later)
	var budget: float = CreatorLimits.budget() * BUDGET_USED
	for key: String in later:
		if not used.has(key):  # (what the fit does not move takes its room all the same)
			budget -= CreatorLimits.weight(CharacterAppearance.modifier_id(key), later[key]) * float(later[key]) ** 2
	budget = 0.0 if is_inf(budget) else maxf(budget, 1e-6)  # (0: no limit)
	var result: Dictionary = solver.call("Fit", m["base"], m["normals"], m["deltas"], lower, upper, prior, counts, view_list, ROUNDS,
			PackedFloat32Array(), loads[0], loads[1], budget, loads[2])
	var weights: PackedFloat32Array = result["weights"]
	var expression: Dictionary = {}
	for j in used.size():
		if is_expression(used[j]):
			expression[used[j]] = weights[j]
	if resting:
		# Again, about the face found: its brows and its lids free, the expressions that look like them gone.
		var smile: float = float(expression.get(SMILE, 0.0))
		for j in used.size():
			if REST_EXPRESSIONS.has(used[j]):
				upper[j] = weights[j] * clampf(smile / REST_SMILE, 0.0, 1.0) if SMILE_EXPRESSIONS.has(used[j]) else 0.0
				weights[j] = minf(weights[j], upper[j])
			elif REST_KEYS.has(used[j]):
				prior[j] = _prior(used[j]) * REST_LOOSE
			elif not is_expression(used[j]):
				prior[j] *= REST_HOLD
		for v in views.size():
			view_list[v]["near"] = result["nears"][v]
		var start: PackedFloat32Array = weights.duplicate()
		for j in used.size():
			if is_expression(used[j]):
				start[j] = 0.0  # (an expression's ridge pulls to none)
		result = solver.call("Fit", m["base"], m["normals"], m["deltas"], lower, upper, prior, counts, view_list, ROUNDS, start,
				loads[0], loads[1], budget, loads[2])
		weights = result["weights"]
	var fitted: CharacterAppearance = look.duplicate_appearance()
	# The model was the body without its face sliders: the fitted face replaces them, the body's stay (emptied with
	# them, a heavy or a muscular character came out of its photo with the default body).
	fitted.modifiers = faceless(look).modifiers
	if int(m["law"]) != -1:
		var first: int = m["law"]
		var law: int = FacePopulation.keys().size() - 1
		var worn: PackedFloat32Array = FacePopulation.away(FacePopulation.mean(look.origins, float(look.macros["gender"]), look.years()),
				weights.slice(first, first + law))
		for k in law:
			weights[first + k] = worn[k + 1]
	var by_key: Dictionary = {}
	for j in used.size():
		by_key[used[j]] = weights[j]
		if is_expression(used[j]):
			continue  # the photo's expression, not the face's shape
		var id: int = CharacterAppearance.modifier_id(used[j])
		if id != -1:
			fitted.modifiers[id] = clampf(weights[j] / CharacterAppearance.slider_range(used[j]), -1.0, 1.0)
	fitted.canonicalise()
	return {"look": fitted, "weights": by_key, "expression": expression, "rms": result["rms"], "poses": result["poses"],
			"nears": result["nears"]}


## What each of the keys [param used] loads a face by for the creator's limits (CreatorLimits), per unit of its weight squared: below 0,
## above it. A face is shown within a budget of that load, every slider shrunk alike when it is past it: fitted without a word of it, the
## faces of 24 photos (2026-12-25) lost half of all their sliders gave them, and the brows' height followed the photos' with
## r = 0.75 for 0.91. Then, as a weight, what each will be moved by after the fit ([param later]: fit()'s).
static func _loads(used: Array[String], later: Dictionary) -> Array[PackedFloat32Array]:
	var down := PackedFloat32Array()
	var up := PackedFloat32Array()
	var after := PackedFloat32Array()
	for key in used:
		var id: int = CharacterAppearance.modifier_id(key)
		var reach: float = CharacterAppearance.slider_range(key)
		down.append(CreatorLimits.weight(id, -1.0) / (reach * reach) if id != -1 else 0.0)
		up.append(CreatorLimits.weight(id, 1.0) / (reach * reach) if id != -1 else 0.0)
		after.append(float(later.get(key, 0.0)) * reach)
	return [down, up, after]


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
## [param near]: 1 over the metres the photo was taken from (fit()'s "nears"); under 0, as its landmarks tell for this head.
static func pose_on(look: CharacterAppearance, points: PackedVector3Array, expression: Dictionary = {}, near: float = -1.0) -> Dictionary:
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
	var out: Dictionary = solver.call("Pose", marks, normals, landmark_weights(), points, near)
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


## Where [param look]'s own landmarks fall on the photo whose landmarks are [param points] (FaceDetectNative
## "points"), the head posed on it as fit() poses one: 478 points in the photo's pixels; empty without the solver.
## [param expression]: the photo's (fit()'s "weights": only its expression keys are worn), without which a smile reads
## as a gap of the mouth's shape. What a look made from a photo still misses of it: both sets drawn over the photo
## (photo_pairs --overlay) tell a head that could not follow its photo (they part) from one that follows it and still
## looks like anyone (they meet: the keys lack reach, or what tells a face apart is not in the landmarks).
static func placed(look: CharacterAppearance, points: PackedVector3Array, expression: Dictionary = {}) -> PackedVector2Array:
	var stood: Dictionary = pose_on(look, points, expression)
	return laid(stood["marks"], stood) if not stood.is_empty() else PackedVector2Array()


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
