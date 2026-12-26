class_name PhotoHairFit
extends RefCounted

## The haircut that shows a photo's hair once laid over it (the photo-to-character). The photo's hair is read cell by cell on a
## grid about the face (FaceDetectNative.Cells: where it is, which way it runs), the character's own head is stood before it as
## the photo's does (FaceFit.pose_on), and cuts are grown (HairGroom.guides) and drawn over it (PhotoHairNative) until one
## covers what the photo shows: from the cuts the photo's network reads (PhotoLook.cuts_of), then by moving their settings one at a
## time. The network tells what an outline does not, a short cut from a long one combed back; the outline tells better where the hair
## ends: a cut that covers the photo's hair better pays for how far it goes against what was read (against()).

## Cells to half a face's height (forehead's top to chin, ~95 mm): 3.4 mm each.
const CELLS_PER_UNIT: float = 28.0
## The grid about the middle of the brows, in half face heights: how far to each side, above and below.
const GRID_SIDE: float = 2.4
const GRID_ABOVE: float = 2.6
const GRID_BELOW: float = 3.8
## Which way strands run is read over this much hair (half face heights).
const FLOW_SPREAD: float = 0.04
## A lock's half width (m): the hairs a guide stands for are this far round it.
const LOCK: float = 0.0045
## Scalp under more hair than this (HairGroom's density) is hair to the segmenter: its shade is drawn there.
const BARE: float = 0.35
## A cut is laid this much further (cells) than it shows drawn, before that is seen (over()): a lock's half width, and an edge too thin to
## be told from what is behind it. And the furthest that is believed.
const USUAL_OVER: float = 1.5
const MOST_OVER: float = 5.0
## How many times the cells are halved, to make its means.
const OVER_SHRUNK: int = 3
## The share of a cut's guides it is tried with.
const GUIDES: float = 0.2
## How much more a cell counts where hair frames the face: from this far each side of the brows' middle and above them (half face
## heights) down to the chin.
const FRAME_WEIGHT: float = 2.0
const FRAME_SIDE: float = 1.0
const FRAME_ABOVE: float = 1.1
## How much strands that run across the photo's cost against hair in the wrong place. (With this and AGAINST_PART, on 50 photos whose
## partings were told by eye, 2026-12-26: a way of combing that would do on 78 %; 68 % at 0.35 and 0.02, where a full head of hair swept
## to the side was made a crest for its height alone. 76 % by the network alone, 60 % by the photo's outline and strands.)
const TURNED: float = 1.2
## The least hair a cut's gap is counted in (cells): a shaven head's few cells would make any gap huge.
const LEAST: float = 400.0
## What going against what the photo's network reads of the cut costs (PhotoLook), as the outlines' gap: per setting over its whole range,
## squared -- the more the surer it is told --; for the length, squared too, over its usual error, a share of the length itself; and
## for the way it is combed, per unit of the logarithm of the odds given up. (The volume at 0.2: where the photo's edge cuts the hair,
## nothing on it tells how high it goes, and a man's came out standing on end. At 0.5 it does not; on 23 photos whose top was cut off on
## purpose, 0.2 to 2 came as near what the whole ones show.)
const AGAINST: Dictionary = {&"sides": 0.5, &"volume": 0.5, &"fringe": 1.0, &"low_line": 0.4, &"recession": 1.0}
const AGAINST_LENGTH: float = 0.02
const LENGTH_ERROR: float = 0.17
const AGAINST_PART: float = 0.06
const LEAST_ODDS: float = 0.05
## By what steps the best cuts are moved, and how many still are at each of these.
const STEPS: Array[float] = [0.12, 0.06, 0.03]
const MOVED: Array[int] = [4, 2, 1]
## Rounds of moves at each step, at most (they stop once none helps).
const ROUNDS: int = 4
## The settings moved, and each one's own step over STEPS'.
const SETTINGS: Dictionary = {
	&"length": 1.0, &"sides": 1.5, &"volume": 2.0, &"fringe": 1.5, &"low_line": 2.0, &"recession": 1.0,
}
## The ways a cut may be combed (a crest is a style of its own: only a cut that is one stays one).
const PARTS: Array[int] = [HairCut.Part.CROWN, HairCut.Part.CENTRE, HairCut.Part.LEFT, HairCut.Part.RIGHT, HairCut.Part.BACK,
	HairCut.Part.UP]
## A cut combed another way that is laid no further than this past the nearest one is worth being drawn (rival_of()): where hair goes is
## told laid, how full it looks only drawn. (On 49 photos, 2026-12-26: 13 have such a second cut, which showed the nearer on 5; of the 15
## whose second one was laid 0.03 to 0.12 further, on 2.)
const RIVAL: float = 0.03
const CLASS_HAIR: int = 1
const CLASS_OTHERS: int = 5
const NATIVE_PATH: String = "res://scenes/_universe/characters/human/native/PhotoHairNative.cs"
## The C# objects made at once, one a photo laid: those of a character, and of another one given up meanwhile.
const NATIVES: int = 8

static var _asked: bool = false  # available() was, and what it found
static var _usable: bool = false
static var _script: Script = null
static var _at_rest: Array[Object] = []  # PhotoHairNative's that no photo is laid on
static var _rest_mutex := Mutex.new()
static var _skin := PackedInt32Array()  # the triangles that hide hair, as bank vertices (of every body: the topology's)

## Per photo laid: the native grid, the transform from the neutral head's space to it, a lock's half width in its cells.
var _views: Array[Dictionary] = []
var _head: HairHead = HairHead.shared()
var _densities: Dictionary = {}
var _mutex := Mutex.new()


## Whether cuts can be laid on photos here (their C# is there). To be asked on the main thread first, as the photo window does: C# objects
## are made there (HumanMorph.native_instance()), where a character is made on a thread.
static func available() -> bool:
	if not _asked:
		_asked = true
		_script = NativeScript.load_usable(NATIVE_PATH, ["Compare", "SetPhoto", "SetHead", "Drawn", "Edge"])
		HumanBuilder.prepare()  # (adopts the groom's own C#)
		_usable = _script != null and HairGroom.new(HairHead.shared()).guides(HairCut.new(), 0.01).size() == 3
		if _usable:
			skin_triangles()
			for i in NATIVES:
				_at_rest.append(_script.new())
	return _usable


## A C# object for a photo, given back when this is freed.
static func _native() -> Object:
	_rest_mutex.lock()
	var out: Object = _at_rest.pop_back() if not _at_rest.is_empty() else null
	_rest_mutex.unlock()
	return out if out != null else _script.new()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_rest_mutex.lock()
		for view: Dictionary in _views:
			_at_rest.append(view["native"])
		_rest_mutex.unlock()


## Lays the head of [param look] on a photo ([param image], FaceDetectNative.Detect's [param detection] with its mask) for the cuts
## to be tried on; false when it cannot be. [param face]: how it stands there (FaceFromPhoto.shape_of()'s "weights", "near" and
## "read"; as the photo's landmarks tell where there is none). [param over]: how far past its hair they are laid, over()'s for a
## character made of this photo already (USUAL_OVER where there is none).
func add(look: CharacterAppearance, image: Image, detection: Dictionary, face: Dictionary = {}, over := PackedFloat32Array()) -> bool:
	var mask: Image = detection.get("mask", null)
	if mask == null or not detection.get("found", false) or not available():
		return false
	var points: PackedVector3Array = detection["points"]
	var at := func(i: int) -> Vector2: return Vector2(points[i].x, points[i].y)
	var unit: float = 0.5 * (at.call(PhotoHair.TOP) as Vector2).distance_to(at.call(PhotoHair.CHIN))
	var middle: Vector2 = 0.5 * ((at.call(PhotoHair.BROW_L) as Vector2) + (at.call(PhotoHair.BROW_R) as Vector2))
	if unit < 20.0:
		return false
	var cell: float = unit / CELLS_PER_UNIT
	var corner: Vector2 = middle - Vector2(GRID_SIDE, GRID_ABOVE) * unit
	var w: int = roundi(2.0 * GRID_SIDE * CELLS_PER_UNIT)
	var h: int = roundi((GRID_ABOVE + GRID_BELOW) * CELLS_PER_UNIT)
	var seen: Dictionary = FaceFromPhoto.detector().call("Cells", image, mask, corner, cell, w, h, CLASS_HAIR, maxf(1.0, FLOW_SPREAD * unit))
	var stood: Dictionary = FaceFit.pose_on(look, points, face.get("weights", {}), float(face.get("near", -1.0)),
			face.get("read", PackedVector3Array()))
	if seen.is_empty() or stood.is_empty():
		return false
	var hair := PackedFloat32Array()
	var weight := PackedFloat32Array()
	hair.resize(w * h)
	weight.resize(w * h)
	var classes: PackedFloat32Array = seen["classes"]
	var known: PackedFloat32Array = seen["known"]
	var chin: float = ((at.call(PhotoHair.CHIN) as Vector2).y - corner.y) / cell
	var frame := Rect2(GRID_SIDE - FRAME_SIDE, GRID_ABOVE - FRAME_ABOVE, 2.0 * FRAME_SIDE, FRAME_ABOVE)
	frame = Rect2(frame.position * CELLS_PER_UNIT, frame.size * CELLS_PER_UNIT)
	frame.end.y = chin
	for y in h:
		for x in w:
			var i: int = y * w + x
			hair[i] = classes[i * 6 + CLASS_HAIR]
			# A hat, a hand: what is under it is not known.
			weight[i] = known[i] * (1.0 - classes[i * 6 + CLASS_OTHERS]) * (FRAME_WEIGHT if frame.has_point(Vector2(x, y)) else 1.0)
	var native: Object = _native()
	var wanted: PackedFloat32Array = native.call("Edge", w, h, hair, MOST_OVER + 1.0)
	for i in wanted.size():
		wanted[i] = clampf(0.5 + wanted[i] + (over[i] if not over.is_empty() else USUAL_OVER), 0.0, 1.0)
	native.call("SetPhoto", w, h, wanted, weight, seen["across"], seen["lean"])
	var body: PackedVector3Array = stood["body"]
	var scale: float = float(stood["scale"])
	var pose := Transform3D((stood["basis"] as Basis).scaled(Vector3.ONE * scale), stood["origin"])
	var to_grid := Transform3D(Basis.from_scale(Vector3(1.0, -1.0, 1.0) / cell), Vector3(-corner.x, -corner.y, 0.0) / cell) * pose
	var skin := PackedVector3Array()
	skin.resize(body.size())
	for i in _shown_vertices(skin_triangles()):
		skin[i] = to_grid * body[i]
	var pivot: Vector3 = stood["pivot"]
	native.call("SetHead", skin, skin_triangles(), Vector3(pivot.x - corner.x, -pivot.y - corner.y, pivot.z) / cell,
			float(stood["near"]) * cell)
	var scalp := PackedVector3Array()
	for v in _head.scalp_vertex:
		scalp.append(body[v])
	var on_head: Transform3D = HairStrands.fit(_head.scalp_position, scalp)
	_views.append({"native": native, "to_grid": to_grid * on_head, "wide": LOCK * scale / cell, "size": Vector2i(w, h), "cell": cell,
			"corner": corner, "hair": hair, "weight": weight, "across": seen["across"], "lean": seen["lean"]})
	return true


## The triangles of the head, the neck and the shoulders' top, as bank vertices, three a triangle.
static func skin_triangles() -> PackedInt32Array:
	if _skin.is_empty():
		var bank: HumanBank = HumanBuilder.prepare().bank
		var least: float = HairHead.shared().centre.y - 0.45
		for z in bank.zone_names.size():
			for t in range(bank.zone_index_ptr[z], bank.zone_index_ptr[z + 1], 3):
				var corners: Array[int] = []
				for c in 3:
					corners.append(bank.body_vertex[bank.zone_vertex_ptr[z] + bank.body_index[t + c]])
				if bank.base[corners[0]].y > least:
					_skin.append_array(corners)
	return _skin


static func _shown_vertices(triangles: PackedInt32Array) -> Array:
	var out: Dictionary = {}
	for i in triangles:
		out[i] = true
	return out.keys()


## The cut nearest the photos added, of [param starts] and what moving their settings gives, none of them going against what the photo's
## network reads for nothing ([param told]: PhotoLook.of_outputs'; {}: the outlines alone), nor combed a way of [param beaten]
## (HairCut.Part): { "cut", "gap": gap_of() it and against() it, "start": the least of the starts' }; {} without a photo or a start.
func best(starts: Array[HairCut], told: Dictionary = {}, beaten: Array[int] = []) -> Dictionary:
	if _views.is_empty() or starts.is_empty():
		return {}
	var gaps: PackedFloat32Array = _gaps(starts, told)
	var order: Array = range(starts.size())
	order.sort_custom(func(a: int, b: int) -> bool: return gaps[a] < gaps[b] or (gaps[a] == gaps[b] and a < b))
	var runs: Array = []
	for k in mini(MOVED[0], order.size()):
		runs.append({"cut": starts[order[k]], "gap": gaps[order[k]]})
	var found: Dictionary = _moved(runs, told, 0, beaten)
	return {"cut": found["cut"], "gap": found["gap"], "start": gaps[order[0]]}


## The nearest cut combed any other way than [param nearest] (best()'s, of [param told]), moved as best() moves them, when it is laid no
## more than RIVAL further from the photos; null when none is, or when that one is tied.
func rival_of(nearest: Dictionary, told: Dictionary = {}) -> HairCut:
	var cut: HairCut = nearest["cut"]
	if _views.is_empty() or cut.tie != HairCut.Tie.LOOSE:
		return null
	var others: Array[HairCut] = []
	for part: int in PARTS:
		if part != cut.part:
			others.append(_combed(cut, part))
	var gaps: PackedFloat32Array = _gaps(others, told)
	var runs: Array = []
	for i in others.size():
		runs.append({"cut": others[i], "gap": gaps[i]})
	var found: Dictionary = _moved(runs, told, 1)
	return found["cut"] if float(found["gap"]) < float(nearest["gap"]) + RIVAL else null


## The nearest cut the [param runs] ({ "cut", "gap" } each) come to, moved from the [param first] of STEPS on.
func _moved(runs: Array, told: Dictionary, first: int, beaten: Array[int] = []) -> Dictionary:
	for s in range(first, STEPS.size()):
		var step: float = STEPS[s]
		runs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["gap"] < b["gap"])
		runs = runs.slice(0, MOVED[s])
		for _round in ROUNDS:
			var tried: Array[HairCut] = []
			var owner: Array[int] = []
			for r in runs.size():
				if runs[r].get("still", -1.0) == step:
					continue
				for cut: HairCut in _moves(runs[r]["cut"], step, beaten):
					tried.append(cut)
					owner.append(r)
			if tried.is_empty():
				break
			var got: PackedFloat32Array = _gaps(tried, told)
			var next: Dictionary = {}
			for i in tried.size():
				if got[i] < float(next.get(owner[i], [runs[owner[i]]["gap"], null])[0]) - 1e-4:
					next[owner[i]] = [got[i], tried[i]]
			for r in runs.size():
				if next.has(r):
					runs[r]["gap"] = next[r][0]
					runs[r]["cut"] = next[r][1]
				else:
					runs[r]["still"] = step
	runs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["gap"] < b["gap"])
	return runs[0]


## [param cut] combed as [param part] says.
static func _combed(cut: HairCut, part: int) -> HairCut:
	var out: HairCut = HairCut.from_bytes(cut.to_bytes())
	out.round_line = cut.round_line
	out.part = part
	return out


## [param cut] with each of its settings a step up and down, and combed each other way but those [param beaten].
static func _moves(cut: HairCut, step: float, beaten: Array[int] = []) -> Array[HairCut]:
	var out: Array[HairCut] = []
	if step == STEPS[0] and cut.tie == HairCut.Tie.LOOSE:
		for part: int in PARTS:
			if part != cut.part and not beaten.has(part):
				out.append(_combed(cut, part))
	for setting: StringName in SETTINGS:
		if cut.tie != HairCut.Tie.LOOSE and PhotoLook.TIED_CUT.has(setting):
			continue  # (it does not show)
		for way: float in [-1.0, 1.0]:
			var value: float = clampf(float(cut.get(setting)) + way * step * float(SETTINGS[setting]), 0.0, 1.0)
			if absf(value - float(cut.get(setting))) < 0.004:
				continue
			var moved: HairCut = HairCut.from_bytes(cut.to_bytes())
			moved.round_line = cut.round_line
			moved.set(setting, value)
			out.append(moved)
	return out


## What [param cut] costs for going against what the photo's network reads ([param told]: PhotoLook.of_outputs'), 0 for its own cut.
static func against(cut: HairCut, told: Dictionary) -> float:
	if told.is_empty():
		return 0.0
	var read: Dictionary = told["cut"]
	var tied: bool = cut.tie != HairCut.Tie.LOOSE
	var sum: float = 0.0
	for setting: StringName in AGAINST:
		if not tied or not PhotoLook.TIED_CUT.has(setting):
			sum += float(AGAINST[setting]) * pow(float(cut.get(setting)) - float(read[setting]), 2.0)
	if tied:
		return sum  # (nor does its length show, nor how it is combed)
	var odds: PackedFloat32Array = told["parts"]
	return sum + AGAINST_LENGTH * pow((cut.length - read[&"length"]) / maxf(LENGTH_ERROR * read[&"length"], 0.02), 2.0) \
			+ AGAINST_PART * log(maxf(odds[PhotoLook.likeliest(odds)], LEAST_ODDS) / maxf(odds[cut.part], LEAST_ODDS))


## gap_of() and against() every cut of [param cuts], on the engine's workers.
func _gaps(cuts: Array[HairCut], told: Dictionary) -> PackedFloat32Array:
	var out: Array = []
	out.resize(cuts.size())
	var task: int = PerfTasks.add_group_task("creator:photo_haircut", func(i: int) -> void:
		out[i] = gap_of(cuts[i]) + against(cuts[i], told), cuts.size(), -1, true, "photo haircut")
	PerfTasks.wait_group(task, "photo_hair_fit")
	return PackedFloat32Array(out)


## How far [param cut] is from what the photos show (0: the same): the photo's hair it leaves bare and the hair it shows where there is
## none, in shares of the photo's hair, and how far its strands run from the photo's (TURNED). A mean over the photos.
func gap_of(cut: HairCut) -> float:
	var grown: Array = _guides_of(cut)
	var sum: float = 0.0
	for view: Dictionary in _views:
		var got: PackedFloat32Array = view["native"].call("Compare", grown[0], grown[1], _head.scalp_position, _head.scalp_triangles, grown[2],
				view["to_grid"], view["wide"], BARE, LEAST)
		sum += got[0] + got[1] + TURNED * got[2] * got[3]
	return sum / _views.size()


func _guides_of(cut: HairCut) -> Array:
	var groom := HairGroom.new(_head)
	var key: String = "%d %.3f %.3f %.3f" % [int(cut.round_line), cut.low_line, cut.recession, cut.crown_bald]
	_mutex.lock()
	var density: PackedFloat32Array = _densities.get(key, PackedFloat32Array())
	_mutex.unlock()
	if density.is_empty():
		density = groom.density_of(cut)
		_mutex.lock()
		_densities[key] = density
		_mutex.unlock()
	return groom.guides(cut, GUIDES, density)


## What [param cut] looks like laid on the photo [param view] (the order they were added in): PhotoHairNative.Drawn's.
func drawn(cut: HairCut, view: int = 0) -> Image:
	var grown: Array = _guides_of(cut)
	return _views[view]["native"].call("Drawn", grown[0], grown[1], _head.scalp_position, _head.scalp_triangles, grown[2],
			_views[view]["to_grid"], _views[view]["wide"], BARE)


## The first photo's own hair on the grid ("hair": 0..1 a cell), and how much each cell counts ("weight").
func seen() -> Dictionary:
	return _views[0]


## The hair [param picture] shows ([param mask]: FaceDetectNative.Detect's on it), a character drawn as the first photo looks at it ([param
## from]: PhotoMirror.stand's), on that photo's grid: { "hair": 0..1 a cell, -1 where the picture ends before it, "across" and "lean": which
## way its strands run, as the photo's (FaceDetectNative.Cells) }.
func shown(picture: Image, mask: Image, from: Dictionary) -> Dictionary:
	var view: Dictionary = _views[0]
	var px: float = PhotoMirror.pixel(picture, from)
	var size: Vector2i = view["size"]
	var corner: Vector2 = ((view["corner"] as Vector2) - PhotoMirror.corner(from)) / px
	var cell: float = float(view["cell"])
	var cells: Dictionary = FaceFromPhoto.detector().call("Cells", picture, mask, corner, cell / px, size.x, size.y, CLASS_HAIR,
			maxf(1.0, FLOW_SPREAD * CELLS_PER_UNIT * cell / px))
	var hair := PackedFloat32Array()
	hair.resize(size.x * size.y)
	for i in hair.size():
		hair[i] = cells["classes"][i * 6 + CLASS_HAIR] if cells["known"][i] > 0.5 else -1.0
	return {"hair": hair, "across": cells["across"], "lean": cells["lean"]}


## How much further [param cut] goes laid here than it shows once drawn ([param shown]: shown()'s), about each cell: its edge's distance in
## the one less that in the other (cells, MOST_OVER at most). A mean over the cells around (OVER_SHRUNK): told lock by lock it was this very
## cut's outline, and no other could be nearer the photo's hair moved by it -- a fringe the photo's network read was lost at the first
## round.
func over(cut: HairCut, shown: PackedFloat32Array) -> PackedFloat32Array:
	var native: Object = _views[0]["native"]
	var size: Vector2i = _views[0]["size"]
	var out := PackedFloat32Array()
	out.resize(shown.size())
	var laid: PackedByteArray = drawn(cut).get_data()
	for i in shown.size():
		out[i] = 1.0 if laid[i] == 2 and shown[i] >= 0.0 else 0.0  # (long hair goes on past the picture: cut where it is)
	var laid_edge: PackedFloat32Array = native.call("Edge", size.x, size.y, out, 3.0 * MOST_OVER)
	var shown_edge: PackedFloat32Array = native.call("Edge", size.x, size.y, shown, 3.0 * MOST_OVER)
	for i in out.size():
		out[i] = clampf(laid_edge[i] - shown_edge[i], -MOST_OVER, MOST_OVER) if shown[i] >= 0.0 else USUAL_OVER
	return _around(out, size, USUAL_OVER)


## The means of a grid of [param size] cells, each over those around it: the grid halved OVER_SHRUNK times and enlarged again. Over a whole
## number of blocks, [param past] what is past its edges: with a remainder, each mean landed up to six cells beside its place.
static func _around(cells: PackedFloat32Array, size: Vector2i, past: float) -> PackedFloat32Array:
	var block: float = 1 << OVER_SHRUNK
	var whole := Vector2i(ceili(size.x / block), ceili(size.y / block)) * int(block)
	var mean: Image = Image.create_empty(whole.x, whole.y, false, Image.FORMAT_RF)
	mean.fill(Color(past, 0.0, 0.0))
	var grid: Image = Image.create_from_data(size.x, size.y, false, Image.FORMAT_RF, cells.to_byte_array())
	mean.blit_rect(grid, Rect2i(Vector2i.ZERO, size), Vector2i.ZERO)
	for i in OVER_SHRUNK:
		mean.shrink_x2()
	mean.resize(whole.x, whole.y, Image.INTERPOLATE_BILINEAR)
	mean.crop(size.x, size.y)
	return mean.get_data().to_float32_array()


## How far the hair [param drawn_hair] (shown()'s) is from the first photo's, as gap_of() counts it: what is bare or haired on one of them
## alone, and how far its strands run from the photo's, where both show which way.
func gap_shown(drawn_hair: Dictionary) -> float:
	var theirs: Dictionary = _views[0]
	var hair: PackedFloat32Array = theirs["hair"]
	var weight: PackedFloat32Array = theirs["weight"]
	var shown_hair: PackedFloat32Array = drawn_hair["hair"]
	var off: float = 0.0
	var all: float = 0.0
	var turned: float = 0.0
	var common: float = 0.0
	for i in shown_hair.size():
		if shown_hair[i] < 0.0:
			continue
		off += weight[i] * absf(shown_hair[i] - hair[i])
		all += weight[i] * hair[i]
		var both: float = weight[i] * hair[i] * shown_hair[i]
		var way := Vector2(drawn_hair["across"][i], drawn_hair["lean"][i])
		if both <= 0.0 or way.length() < 1e-3:
			continue
		var photo_way := Vector2(theirs["across"][i], theirs["lean"][i])
		common += both
		turned += both * 0.5 * (photo_way.length() - photo_way.dot(way.normalized()))
	return off / maxf(all, LEAST) + TURNED * turned / maxf(common, 1.0)
