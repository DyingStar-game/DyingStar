class_name PhotoOutline
extends RefCounted

## How full a face is, from a photo (the photo-to-character, no Python). MediaPipe's landmarks run a smooth oval
## inside the face's true outline and hardly follow it: a face fitted to them keeps about the width of an average
## one, round faces came out slim and thin ones filled out (40 FFHQ photos: the outline's width at the mouth varies
## by 0.17 of the distance between the eyes' outer corners from a person to the next, our fitted heads followed it
## with r = 0.63 only). Here the width is read where it shows, on the segmenter's face-skin class at the mouth's and
## the lower lip's heights (measure), and the face's shape keys are moved the least that brings our own head's
## outline, seen from the front, to it (fit). A collar, a hand or a strand over a cheek hides the true edge: such a
## width only tells that the face is at least that wide. Hair hanging beside the cheeks does not: on 1 200 FFHQ photos
## (2026-12-13), sex and age being equal, a side read against hair is as wide as one read against the background
## (0.007 of the unit narrower, give or take 0.011, the spread between people the same 0.15), once the edges well
## inside the landmarks' oval are left out. Taken as covered, most women's faces kept an average jaw: a slim face
## framed by its hair came out a tenth wider at the mouth than its photo. A beard is hair to the segmenter too: the
## caller leaves bearded faces out.

const CLASS_BACKGROUND: int = 0
const CLASS_HAIR: int = 1
const CLASS_FACE_SKIN: int = 3
const EYE_L: int = 33  # the eyes' outer corners: the widths' unit
const EYE_R: int = 263
## The heights the width is read at: the lips' meeting line and the lower lip's bottom (lower, the chin's shadow
## eats the mask on our renders and on photos alike).
const HEIGHTS: Array[int] = [13, 17]
## Per height, the lines read (in units above and below it): a side's edge is the nearest they find. On a head
## tipped back the ear lobes come down to the mouth's height; one that ends between the lines is not read as cheek.
const LINES: Array[float] = [-0.03, 0.0, 0.03]
## A run of other classes this long (units) ends the face: shorter ones (the lips' corners, a strand) are crossed.
const GAP: float = 0.1
## How far past the edge (units) the class that bounds the face is looked at.
const BEYOND: float = 0.06
## A face whose two halves, either side of the mouth's middle, differ by more than this share of the width is turned
## too far (0.35: about 15 degrees), or something else is read with it.
const MAX_LEAN: float = 0.35
## A turned face reads wider, the eyes' corners nearing each other while the outline stays: by this times the
## halves' difference squared (our head turned 5 to 20 degrees: 0.6 % wider at 5, 4.5 % at 15).
const TURN_WIDENS: float = 0.38
## The mask's edge against the landmarks' oval, a side (184 FFHQ photos: 1.03 as a rule, 0.98 to 1.17 for nine in
## ten): further out than the first, something else than the face was read (a beard's edge, an ear, another face);
## further in than the second, the cheek is covered.
const OVAL_MAX: float = 1.2
const OVAL_COVERED: float = 0.9
## Under this many pixels between the eyes' corners the mask is too coarse to tell a width.
const MIN_UNIT: float = 24.0
## What the mask reads over our head's own outline (units, per height), measured on 40 renders of fitted faces (it
## follows our head's with r = 0.91 and 0.94, 0.04 either way): the photo's width less this is what our head's must be.
const MASK_OVER_MESH: Array[float] = [-0.04, -0.05]
## The widest gap a photo is trusted for (units): past it something else was read (another face, a hand).
const MAX_GAP: float = 0.3
## How much of a gap is left open, as a share of the keys' own reach on the width: at 0.25 a gap both heights share is
## closed by four fifths, one they disagree on by a third (the two heights' widths move together under every key: a
## face told wider at the mouth and narrower just under it has no shape, only keys at their ends).
const RIDGE: float = 0.25
## What a key's move costs besides the landmarks it displaces (mm2, for its whole reach, squared): spreads a gap
## over the keys instead of sending to their ends the few that slide along the cheek and move no landmark (the
## jaw's definition went to -1 on a third of the faces).
const KEY_COST: float = 1.8
## Triangles kept for the outline: within this of the heights read (m), and no further behind the ears' landmarks
## (the nape is as wide as the jaw at the mouth's height).
const BAND_MARGIN: float = 0.02
const BEHIND_EARS: float = 0.03
const EAR_L: int = 234
const EAR_R: int = 454


## The face's widths on a photo (FaceDetectNative.Detect's [param detection], with its mask): { "widths":
## PackedFloat32Array (per HEIGHTS, in distances between the eyes' outer corners; -1 where none could be read: no
## face skin there, its two halves too unlike, or an edge far outside the landmarks' oval), "floor": Array[bool]
## (per height, true where something else than the background or hair bounds the face -- cloth, a neck or a hand --
## or its edge is well inside the oval: the face is at least that wide) }; {} without a mask.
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
	var down := Vector2(-along.y, along.x)
	var data: PackedByteArray = mask.get_data()
	var size := Vector2i(mask.get_width(), mask.get_height())
	var widths := PackedFloat32Array()
	var floors: Array[bool] = []
	for mark in HEIGHTS:
		var left: float = INF
		var right: float = INF
		var reach := Vector2.ZERO  # the landmarks' oval where each side's edge was read
		var read: bool = true
		var covered: bool = false
		for line in LINES:
			var centre: Vector2 = Vector2(points[mark].x, points[mark].y) + down * (line * unit)
			var l: Vector2 = _edge(data, size, centre, -along, unit)
			var r: Vector2 = _edge(data, size, centre, along, unit)
			var oval: Vector2 = _oval(points, centre, along)
			if l.x <= 0.0 or r.x <= 0.0:
				read = false
				break
			covered = covered or not _shows_edge(int(l.y)) or not _shows_edge(int(r.y))
			covered = covered or l.x < OVAL_COVERED * oval.x or r.x < OVAL_COVERED * oval.y
			if l.x < left:
				left = l.x
				reach.x = oval.x
			if r.x < right:
				right = r.x
				reach.y = oval.y
		read = read and left <= OVAL_MAX * reach.x and right <= OVAL_MAX * reach.y
		var lean: float = absf(left - right) / (left + right) if read else 0.0
		if lean > MAX_LEAN:
			read = false
		widths.append((left + right) / unit / (1.0 + TURN_WIDENS * lean * lean) if read else -1.0)
		floors.append(covered)
	return {"widths": widths, "floor": floors}


## Whether the face's skin ending against [param beside] (a segmenter's class) ends at the face's own edge.
static func _shows_edge(beside: int) -> bool:
	return beside == CLASS_BACKGROUND or beside == CLASS_HAIR


## From [param centre] along [param step] (a pixel long): how far the face's skin goes (pixels; 0 when there is none)
## and the class found past its edge.
static func _edge(data: PackedByteArray, size: Vector2i, centre: Vector2, step: Vector2, unit: float) -> Vector2:
	var last: float = 0.0
	var gap: float = 0.0
	var t: float = 0.0
	while gap <= GAP * unit:
		var p: Vector2 = centre + step * t
		var x: int = int(p.x)
		var y: int = int(p.y)
		if x < 0 or y < 0 or x >= size.x or y >= size.y:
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


## How far the landmarks' oval reaches from [param centre] against [param along] (x) and along it (y), in pixels.
static func _oval(points: PackedVector3Array, centre: Vector2, along: Vector2) -> Vector2:
	var down := Vector2(-along.y, along.x)
	var out := Vector2.ZERO
	var count: int = FaceFit.FACE_OVAL.size()
	for i in count:
		var p := Vector2(points[FaceFit.FACE_OVAL[i]].x, points[FaceFit.FACE_OVAL[i]].y)
		var q := Vector2(points[FaceFit.FACE_OVAL[(i + 1) % count]].x, points[FaceFit.FACE_OVAL[(i + 1) % count]].y)
		var above: float = (p - centre).dot(down)
		var below: float = (q - centre).dot(down)
		if above * below > 0.0 or above == below:
			continue
		var t: float = (p.lerp(q, above / (above - below)) - centre).dot(along)
		out.x = maxf(out.x, -t)
		out.y = maxf(out.y, t)
	return out


## The shape keys the outline may move: the face's own (FLAME's and the jaw's), not the nose's nor the eyes' (the
## distance between the eyes is the widths' unit: moving it would change every width and no outline).
static func keys() -> Array[String]:
	var out: Array[String] = []
	for key in FaceFit.keys():
		if key.begins_with("FLAME_") or FaceFit.EXTRA_KEYS.has(key):
			out.append(key)
	return out


## [param look] with its face as wide as [param seen] (measure's) tells: the keys' smallest move, counted in what it
## displaces of the landmarks the face was fitted to, that takes our head's outline to the photo's widths. The same
## look where the photo tells nothing (no width read, or a covered face no wider than ours).
static func fit(look: CharacterAppearance, seen: Dictionary) -> CharacterAppearance:
	var data: FaceFitData = FaceFitData.load_shared()
	if seen.is_empty() or data == null:
		return look
	var morph: HumanMorph = HumanBuilder.prepare()
	var order: HumanBuilder.Order = HumanBuilder.order_for(look, false)
	var points: PackedVector3Array = morph.morph(order.targets, order.weights)
	var marks: PackedVector3Array = data.landmarks(points)
	var tris: PackedInt32Array = band_triangles(morph.bank, points, marks)
	var ours: PackedFloat32Array = widths_of(points, marks, tris)
	var gap: PackedFloat32Array = gaps(seen, ours)
	if gap.is_empty():
		return look
	var oval: Dictionary = {}
	for i in FaceFit.FACE_OVAL:
		oval[i] = true
	var used: Array[String] = []
	var moves: Array[PackedFloat32Array] = []  # per key, the widths' change at weight 1
	var costs := PackedFloat32Array()
	for key in keys():
		var slot: int = morph.bank.target_index(key)
		if slot == -1 or CharacterAppearance.modifier_id(key) == -1:
			continue
		var moved: PackedVector3Array = morph.with_target(points, slot, 1.0)
		var moved_marks: PackedVector3Array = data.landmarks(moved)
		var theirs: PackedFloat32Array = widths_of(moved, moved_marks, tris)
		var cost: float = 0.0
		var counted: int = 0
		for i in marks.size():
			if data.valid[i] and not oval.has(i):  # the oval's landmarks are the ones that do not tell the outline
				cost += (moved_marks[i] - marks[i]).length_squared() * 1e6
				counted += 1
		used.append(key)
		moves.append(PackedFloat32Array([theirs[0] - ours[0], theirs[1] - ours[1]]))
		var reach: float = CharacterAppearance.slider_range(key)
		costs.append(cost / maxi(counted, 1) + KEY_COST / (reach * reach))
	var steps: PackedFloat32Array = solve(moves, costs, gap)
	var fitted: CharacterAppearance = look.duplicate_appearance()
	for j in used.size():
		var id: int = CharacterAppearance.modifier_id(used[j])
		var span: float = CharacterAppearance.slider_range(used[j])
		fitted.modifiers[id] = clampf(float(look.modifiers.get(id, 0.0)) + steps[j] / span, -1.0, 1.0)
	fitted.canonicalise()
	return fitted


## Per height, how much wider (> 0) our head must be for the photo's width, NAN where the photo does not tell (no
## width, or a covered face no wider than ours: left free, to follow the other height); empty when it tells nothing
## at all.
static func gaps(seen: Dictionary, ours: PackedFloat32Array) -> PackedFloat32Array:
	var widths: PackedFloat32Array = seen.get("widths", PackedFloat32Array())
	var floors: Array = seen.get("floor", [])
	var out := PackedFloat32Array()
	var told: bool = false
	for i in HEIGHTS.size():
		if i >= widths.size() or widths[i] < 0.0 or ours[i] <= 0.0:
			out.append(NAN)
			continue
		var gap: float = clampf(widths[i] - MASK_OVER_MESH[i] - ours[i], -MAX_GAP, MAX_GAP)
		if gap < 0.0 and i < floors.size() and floors[i]:
			out.append(NAN)
			continue
		told = told or gap != 0.0
		out.append(gap)
	return out if told else PackedFloat32Array()


## The keys' steps (weights) of least cost ([param costs] per key and unit of weight squared) whose widths' changes
## ([param moves] per key at weight 1) make up [param gap] (NAN: a height left free), a RIDGE's share left open.
static func solve(moves: Array[PackedFloat32Array], costs: PackedFloat32Array, gap: PackedFloat32Array) -> PackedFloat32Array:
	var rows: Array[int] = []
	for i in gap.size():
		if not is_nan(gap[i]):
			rows.append(i)
	var out := PackedFloat32Array()
	out.resize(moves.size())
	out.fill(0.0)
	if rows.is_empty() or moves.is_empty():
		return out
	# The reach of the keys on the widths, per pair of heights: sum over keys of move x move / cost.
	var m00: float = 0.0
	var m01: float = 0.0
	var m11: float = 0.0
	var first: int = rows[0]
	var second: int = rows[1] if rows.size() > 1 else rows[0]
	for j in moves.size():
		m00 += moves[j][first] * moves[j][first] / costs[j]
		m01 += moves[j][first] * moves[j][second] / costs[j]
		m11 += moves[j][second] * moves[j][second] / costs[j]
	var pull_first: float = 0.0
	var pull_second: float = 0.0
	if rows.size() == 1:
		pull_first = gap[first] / maxf(m00 * (1.0 + RIDGE), 1e-12)
	else:
		var ridge: float = RIDGE * 0.5 * (m00 + m11)
		var det: float = (m00 + ridge) * (m11 + ridge) - m01 * m01
		if absf(det) < 1e-18:
			return out
		pull_first = ((m11 + ridge) * gap[first] - m01 * gap[second]) / det
		pull_second = ((m00 + ridge) * gap[second] - m01 * gap[first]) / det
	for j in moves.size():
		out[j] = (moves[j][first] * pull_first + moves[j][second] * pull_second) / costs[j]
	return out


## The face's triangles (bank vertices, three per triangle) the outline at HEIGHTS can run through on a head whose
## vertices are [param points] and landmarks [param marks], and on the same head with a key moved.
static func band_triangles(bank: HumanBank, points: PackedVector3Array, marks: PackedVector3Array) -> PackedInt32Array:
	var top: float = -INF
	var bottom: float = INF
	for mark in HEIGHTS:
		top = maxf(top, marks[mark].y)
		bottom = minf(bottom, marks[mark].y)
	var back: float = minf(marks[EAR_L].z, marks[EAR_R].z) - BEHIND_EARS
	var out := PackedInt32Array()
	var z: int = bank.zone_names.find("Face")
	if z == -1:
		return out
	for t in range(bank.zone_index_ptr[z], bank.zone_index_ptr[z + 1], 3):
		var a: int = bank.body_vertex[bank.zone_vertex_ptr[z] + bank.body_index[t]]
		var b: int = bank.body_vertex[bank.zone_vertex_ptr[z] + bank.body_index[t + 1]]
		var c: int = bank.body_vertex[bank.zone_vertex_ptr[z] + bank.body_index[t + 2]]
		var high: float = maxf(points[a].y, maxf(points[b].y, points[c].y))
		var low: float = minf(points[a].y, minf(points[b].y, points[c].y))
		if high < bottom - BAND_MARGIN or low > top + BAND_MARGIN:
			continue
		if minf(points[a].z, minf(points[b].z, points[c].z)) < back:
			continue
		out.append_array([a, b, c])
	return out


## Our head's widths seen from the front (per HEIGHTS, in distances between its eyes' outer corners; 0 where its
## [param tris] do not cross the height): where the triangles' edges cross each height's plane, the furthest apart.
static func widths_of(points: PackedVector3Array, marks: PackedVector3Array, tris: PackedInt32Array) -> PackedFloat32Array:
	var unit: float = Vector2(marks[EYE_L].x, marks[EYE_L].y).distance_to(Vector2(marks[EYE_R].x, marks[EYE_R].y))
	var out := PackedFloat32Array()
	for mark in HEIGHTS:
		var y: float = marks[mark].y
		var left: float = INF
		var right: float = -INF
		for t in range(0, tris.size(), 3):
			for e in 3:
				var p: Vector3 = points[tris[t + e]]
				var q: Vector3 = points[tris[t + (e + 1) % 3]]
				if (p.y - y) * (q.y - y) > 0.0 or p.y == q.y:
					continue
				var x: float = lerpf(p.x, q.x, (y - p.y) / (q.y - p.y))
				left = minf(left, x)
				right = maxf(right, x)
		out.append((right - left) / unit if right > left and unit > 0.0 else 0.0)
	return out
