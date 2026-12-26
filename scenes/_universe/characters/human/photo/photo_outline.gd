class_name PhotoOutline
extends RefCounted

## How full a face is, from a photo (the photo-to-character, no Python). MediaPipe's landmarks run a smooth oval
## inside the face's true outline and hardly follow it: a face fitted to them keeps about the width of an average
## one, round faces came out slim and thin ones filled out (40 FFHQ photos: the outline's width at the mouth varies
## by 0.17 of the distance between the eyes' outer corners from a person to the next, our fitted heads followed it
## with r = 0.63 only). Here the outline is read where it shows, on the segmenter's face-skin class, along RAYS from the
## mouth's middle (measure): the cheekbone, the cheek, the jaw, the chin. Our own head is stood before the photo as the
## photo's is, its outline taken along the same rays, and the face moved the least that brings one to the other, along the
## directions real heads differ in (fit).
##
## At the photo's own angle: until 2026-12-25 only two widths were read, on heads turned less than 15 degrees, and a man seen
## at 25 got a jaw 17 % wider than his photo's, that nothing held. A turned head tells the more: its far side is its cheek's true
## profile. Its near side tells nothing: beside the cheek there, the skin goes on to the ear.
##
## A collar, a hand or a strand over a cheek hides the true edge: such a ray only tells that the face goes at least that
## far. Hair hanging beside the cheeks does not: on 1 200 FFHQ photos (2026-12-13), sex and age being equal, a side read
## against hair is as wide as one read against the background (0.007 of the unit narrower, give or take 0.011, the
## spread between people the same 0.15), once the edges well inside the landmarks' oval are left out. Taken as covered,
## most women's faces kept an average jaw: a slim face framed by its hair came out a tenth wider at the mouth than its photo.

const CLASS_BACKGROUND: int = 0
const CLASS_HAIR: int = 1
const CLASS_FACE_SKIN: int = 3
const EYE_L: int = 33  # the eyes' outer corners: the rays' level, and the unit of what is looked at about them
const EYE_R: int = 263
## Where the rays start from: the lips' meeting line.
const MOUTH: int = 13
## The rays, each side: degrees below the level of the eyes (above it, negative). One more goes straight down.
const RAYS: Array[float] = [-40.0, -20.0, 0.0, 15.0, 30.0, 45.0, 60.0, 75.0]
## The first of them that comes to the jaw's underside (degrees): the skin goes on to the neck there, and our head's outline is the
## neck's. Read for PhotoMirror, which sets the character drawn against the photo.
const UNDER_JAW: float = 40.0
## A head turned more than this (degrees) has a near side, whose rays above UNDER_JAW tell nothing, and a far one, whose
## rays above the mouth pass before the ear.
const TURNED: float = 12.0
## A run of other classes this long (units) ends the face: shorter ones (the lips' corners, a strand) are crossed.
const GAP: float = 0.1
## How far past the edge (units) the class that bounds the face is looked at.
const BEYOND: float = 0.06
## The mask's edge against the landmarks' oval (184 FFHQ photos: 1.03 as a rule, 0.98 to 1.17 for nine in ten):
## further out than the first, something else than the face was read (a beard's edge, an ear, another face); further in
## than the second, the cheek is covered.
const OVAL_MAX: float = 1.2
const OVAL_COVERED: float = 0.9
## Under this many pixels between the eyes' corners the mask is too coarse to tell an outline.
const MIN_UNIT: float = 24.0
## What the mask reads over a face's own outline (m): on the photos of 20 people whose faces were scanned (NoW, 2026-12-26), the
## scan stood before the photo as our head is, the rays above UNDER_JAW 0.5 mm further, 2.7 give or take from one to the next. On
## renders of ours it reads 2.1 mm short of it (our cheeks darken more at their edge): the photos' taken for the same, every face
## was widened by 2.6 mm a side, and was further from its scan than before (1.71 mm for 1.63).
const MASK_OVER_FACE: float = 0.0005
const MASK_OVER_RENDER: float = -0.0021
## How much further a smile brings the cheeks' edge (m, per ray of RAYS, for the smile of most people who do: FaceFit's "Smile_Shut" at
## 1), which the landmarks do not show: on 33 people photographed at rest and smiling (NoW), the face made of the first photo stood before
## the second. Taken for the face's, it filled out whoever smiled.
const CHEEKS_SMILING: Array[float] = [0.0024, 0.0024, 0.0021, 0.0012, 0.0006, 0.0, 0.0, 0.0]
## The widest gap a ray asks for (m), however much further it reads: past it something else was read (another face, a hand).
const MAX_GAP: float = 0.014
## How far off its place a ray is read (m): what it counts for against the landmarks and against how much real faces differ.
const RAY_NOISE: float = 0.00245
## What an edge that something else hides counts for, where our head is not even that wide.
const HIDDEN: float = 0.4
## The face's triangles the outline can run through: no further behind the ears' landmarks than this (m; the nape is as wide
## as the jaw at the mouth's height).
const BEHIND_EARS: float = 0.03
const EAR_L: int = 234
const EAR_R: int = 454


## The rays' ways on a photo whose eyes are level with [param along] (a unit vector, px: x right, y down): RAYS on the
## photo's left, RAYS on its right, straight down.
static func ways(along: Vector2) -> PackedVector2Array:
	var down := Vector2(-along.y, along.x)
	var out := PackedVector2Array()
	for side: float in [-1.0, 1.0]:
		for ray in RAYS:
			out.append(along * (side * cos(deg_to_rad(ray))) + down * sin(deg_to_rad(ray)))
	out.append(down)
	return out


## How far below the eyes' level the way [param w] of ways() goes (degrees), and its side: -1 the photo's left, 1 its right, 0 down.
static func ray_of(w: int) -> Vector2:
	if w >= 2 * RAYS.size():
		return Vector2(90.0, 0.0)
	return Vector2(RAYS[w % RAYS.size()], -1.0 if w < RAYS.size() else 1.0)


## The face's outline on a photo (FaceDetectNative.Detect's [param detection], with its mask): { "edges": PackedFloat32Array (px from
## the mouth's middle, per ways(); -1 where none could be read: no face skin there, or an edge far outside the landmarks'
## oval), "beside": PackedInt32Array (the class that bounds the face there), "covered": Array[bool] (its edge is well inside the oval),
## "along": the eyes' line }; {} without a mask.
static func measure(detection: Dictionary) -> Dictionary:
	var mask: Image = detection.get("mask", null)
	if not detection.get("found", false) or mask == null:
		return {}
	var points: PackedVector3Array = detection["points"]
	var a := Vector2(points[EYE_L].x, points[EYE_L].y)
	var b := Vector2(points[EYE_R].x, points[EYE_R].y)
	var unit: float = a.distance_to(b)
	if unit < MIN_UNIT:
		return {}
	var along: Vector2 = (b - a) / unit
	var data: PackedByteArray = mask.get_data()
	var size := Vector2i(mask.get_width(), mask.get_height())
	var centre := Vector2(points[MOUTH].x, points[MOUTH].y)
	var edges := PackedFloat32Array()
	var beside := PackedInt32Array()
	var covered: Array[bool] = []
	for way in ways(along):
		var found: Vector2 = _edge(data, size, centre, way, unit)
		var oval: float = _oval(points, centre, way)
		edges.append(found.x if found.x > 0.0 and found.x <= OVAL_MAX * oval else -1.0)
		beside.append(int(found.y))
		covered.append(found.x < OVAL_COVERED * oval)
	return {"edges": edges, "beside": beside, "covered": covered, "along": along}


## From [param centre] along [param step] (a pixel long): how far the face's skin goes (pixels; 0 when there is none)
## and the class found past its edge; none (0) either where the skin goes on to the photo's own edge.
static func _edge(data: PackedByteArray, size: Vector2i, centre: Vector2, step: Vector2, unit: float) -> Vector2:
	var last: float = 0.0
	var gap: float = 0.0
	var t: float = 0.0
	while gap <= GAP * unit:
		var p: Vector2 = centre + step * t
		var x: int = floori(p.x)
		var y: int = floori(p.y)
		if x < 0 or y < 0 or x >= size.x or y >= size.y:
			if gap < 1.0:
				return Vector2.ZERO
			break
		if data[y * size.x + x] == CLASS_FACE_SKIN:
			last = t
			gap = 0.0
		else:
			gap += 1.0
		t += 1.0
	if last <= 0.0:
		return Vector2.ZERO
	var past: Vector2 = centre + step * (last + BEYOND * unit)
	var px: int = clampi(int(past.x), 0, size.x - 1)
	var py: int = clampi(int(past.y), 0, size.y - 1)
	return Vector2(last, float(data[py * size.x + px]))


## How far the landmarks' oval reaches from [param centre] along [param way] (px).
static func _oval(points: PackedVector3Array, centre: Vector2, way: Vector2) -> float:
	var out: float = 0.0
	var count: int = FaceFit.FACE_OVAL.size()
	for i in count:
		var p: Vector2 = Vector2(points[FaceFit.FACE_OVAL[i]].x, points[FaceFit.FACE_OVAL[i]].y) - centre
		var q: Vector2 = Vector2(points[FaceFit.FACE_OVAL[(i + 1) % count]].x, points[FaceFit.FACE_OVAL[(i + 1) % count]].y) - centre
		var above: float = way.cross(p)
		var below: float = way.cross(q)
		if above * below > 0.0 or above == below:
			continue
		out = maxf(out, p.lerp(q, above / (above - below)).dot(way))
	return out


## [param look] with its face's outline brought to the one [param seen] (measure's) of the photo whose landmarks are [param points]: the
## smallest change of it that does, each ray counting by RAY_NOISE, along the directions real heads differ in (FacePopulation), counted in
## what it displaces of the landmarks the face was fitted to. [param expression]: the photo's (FaceFit.fit()'s weights). The same look
## where the photo tells nothing. [param near]: from how near the photo was taken (FaceFit.fit()'s).
static func fit(look: CharacterAppearance, seen: Dictionary, points: PackedVector3Array, expression: Dictionary = {},
		near: float = -1.0) -> CharacterAppearance:
	var data: FaceFitData = FaceFitData.load_shared()
	if seen.is_empty() or data == null:
		return look
	var stood: Dictionary = FaceFit.pose_on(look, points, expression, near)
	if stood.is_empty():
		return look
	var morph: HumanMorph = HumanBuilder.prepare()
	var body: PackedVector3Array = stood["body"]
	var marks: PackedVector3Array = data.landmarks(body)
	var smile: Vector3 = stood["marks"][MOUTH] - marks[MOUTH]  # (a smile raises the lips' meeting line, where the rays start)
	var tris: PackedInt32Array = triangles(morph.bank, body, marks)
	var along: Vector2 = seen["along"]
	var ours: PackedFloat32Array = reach(body, marks[MOUTH] + smile, tris, stood, along)
	var asked: Array[PackedFloat32Array] = gaps(seen, ours, stood, float(expression.get(FaceFit.SMILE, 0.0)))
	var told: bool = false
	for weight in asked[1]:
		told = told or weight > 0.0
	var law: PackedStringArray = FacePopulation.keys().slice(1)
	if not told or law.is_empty():
		return look
	# Per direction, how far it moves the landmarks and the outline along each ray (m, at weight 1): worked out on the engine's workers.
	var told_of: Array = []
	told_of.resize(law.size())
	var task: int = PerfTasks.add_group_task("creator:photo_outline", func(j: int) -> void:
		var moved: PackedVector3Array = morph.with_target(body, morph.bank.target_index(law[j]), 1.0)
		var moved_marks: PackedVector3Array = data.landmarks(moved)
		var theirs: PackedFloat32Array = reach(moved, moved_marks[MOUTH] + smile, tris, stood, along)
		for w in theirs.size():
			theirs[w] -= ours[w]
		var shifts := PackedFloat32Array()
		for i in marks.size():
			var d: Vector3 = moved_marks[i] - marks[i]
			shifts.append_array([d.x, d.y, d.z])
		told_of[j] = [theirs, shifts], law.size(), -1, true, "photo outline")
	PerfTasks.wait_group(task, "photo_outline")
	var moves := PackedFloat32Array()
	var shifts := PackedFloat32Array()
	for one: Array in told_of:
		moves.append_array(one[0])
		shifts.append_array(one[1])
	# The directions as they go together in people, one deviation each (FaceFit.model()).
	var root: PackedFloat32Array = FacePopulation.root()
	var solver: Object = FaceFit.native()
	var ridge := PackedFloat32Array()
	ridge.resize(law.size())
	ridge.fill(FaceFit.LAW_PRIOR * FaceFromPhoto.SHAPE_PRIOR)
	var counts := PackedFloat32Array()
	for weight in asked[1]:
		counts.append(weight * ridge[0] / (RAY_NOISE * RAY_NOISE))
	# (The oval's landmarks are the ones that do not tell the outline.)
	var weights: PackedFloat32Array = FaceFit.landmark_weights()
	for i in FaceFit.FACE_OVAL:
		weights[i] = 0.0
	var steps: PackedFloat32Array = solver.call("Outlined", solver.call("Mixed", shifts, law.size(), 0, root), weights, ridge,
			solver.call("Mixed", moves, law.size(), 0, root), asked[0], counts)
	var fitted: CharacterAppearance = look.duplicate_appearance()
	for k in law.size():
		var step: float = 0.0
		for j in law.size():
			step += root[k * law.size() + j] * steps[j]
		var id: int = CharacterAppearance.modifier_id(law[k])
		fitted.modifiers[id] = clampf(float(look.modifiers.get(id, 0.0)) + step / CharacterAppearance.slider_range(law[k]), -1.0, 1.0)
	fitted.canonicalise()
	return fitted


## How far the face [param body] (its [param tris]) reaches from its mouth's middle [param middle] along ways() (m), stood before a photo as
## [param stood] says (FaceFit.pose_on's), whose eyes are level with [param along].
static func reach(body: PackedVector3Array, middle: Vector3, tris: PackedInt32Array, stood: Dictionary,
		along: Vector2) -> PackedFloat32Array:
	var scale: float = float(stood["scale"])
	var to_photo := Transform3D((stood["basis"] as Basis).scaled(Vector3.ONE * scale), stood["origin"])
	var mouth: Vector2 = FaceFit.laid(PackedVector3Array([middle]), stood)[0]
	var out: PackedFloat32Array = FaceFit.native().call("Reach", body, tris, to_photo, stood["pivot"], stood["near"], mouth, ways(along))
	for w in out.size():
		out[w] /= scale
	return out


## Per way, how much further (> 0) our head's outline must go than [param ours] (reach()'s) to be the photo's (m), and how much that
## counts, 0 where the photo does not tell: no edge read; under the jaw; the near side of a turned head, or an ear's place; an edge
## something else hides, no further than ours; the cheeks of a beard ("bearded" in [param seen]). [param stood]: FaceFit.pose_on's;
## [param smile]: how much the photo smiles (CHEEKS_SMILING).
static func gaps(seen: Dictionary, ours: PackedFloat32Array, stood: Dictionary, smile: float = 0.0) -> Array[PackedFloat32Array]:
	var facing: Vector3 = (stood["basis"] as Basis).z  # (towards the camera, x the photo's right)
	var turn: float = rad_to_deg(atan2(facing.x, facing.z))
	var edges: PackedFloat32Array = seen["edges"]
	var bearded: bool = seen.get("bearded", false)  # a beard is skin to the segmenter where it is short: the edge is its hairs'
	var out := PackedFloat32Array()
	var weights := PackedFloat32Array()
	for w in edges.size():
		var ray: Vector2 = ray_of(w)
		var beside: int = seen["beside"][w]
		var far: bool = absf(turn) > TURNED and signf(turn) == ray.y
		var near: bool = absf(turn) > TURNED and signf(turn) == -ray.y
		var over: float = MASK_OVER_FACE + (CHEEKS_SMILING[w % RAYS.size()] * smile if w < 2 * RAYS.size() else 0.0)
		var gap: float = clampf(edges[w] / float(stood["scale"]) - over - ours[w], -MAX_GAP, MAX_GAP)
		var told: bool = edges[w] >= 0.0 and ours[w] > 0.0 and ray.x < UNDER_JAW and not near and (far or ray.x >= 0.0)
		var hidden: bool = beside != CLASS_BACKGROUND and beside != CLASS_HAIR
		if bearded and ray.x >= 0.0 or gap < 0.0 and (bool(seen["covered"][w]) or hidden):
			told = false
		out.append(gap)
		weights.append((HIDDEN if hidden else 1.0) if told else 0.0)
	return [out, weights]


## The face's triangles (bank vertices, three per triangle) an outline can run through on a head whose vertices are [param body] and
## landmarks [param marks], and on the same head with a key moved: all those before the nape.
static func triangles(bank: HumanBank, body: PackedVector3Array, marks: PackedVector3Array) -> PackedInt32Array:
	var back: float = minf(marks[EAR_L].z, marks[EAR_R].z) - BEHIND_EARS
	var out := PackedInt32Array()
	var z: int = bank.zone_names.find("Face")
	if z == -1:
		return out
	for t in range(bank.zone_index_ptr[z], bank.zone_index_ptr[z + 1], 3):
		var corners: Array[int] = []
		for c in 3:
			corners.append(bank.body_vertex[bank.zone_vertex_ptr[z] + bank.body_index[t + c]])
		if minf(body[corners[0]].z, minf(body[corners[1]].z, body[corners[2]].z)) >= back:
			out.append_array(corners)
	return out
