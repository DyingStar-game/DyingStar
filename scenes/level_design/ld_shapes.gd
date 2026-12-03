class_name LdShapes
extends RefCounted
## The shapes of the level designers' volumes, as PARTS: what a volume is made of, in its own frame.
## Pure, so the server, the clients, the ghost, the aim and the export all build the same thing.
##
## A volume's origin is the centre of its bounding box; its size is that box. Ramps and stairs rise
## along their +Z: low at -Z, high at +Z.
##
## A part is {kind: "box" | "cylinder" | "wedge", size: Vector3, origin: Vector3, yaw: float (rad, around
## Y, 0 when absent)} — local to the volume. A cylinder's diameter is size.x (size.z follows it); a wedge is
## a right prism, flat on its bottom, its vertical face at +Z.
##
## Three shapes are BUILT from dimensions set before placing (PRESET_SHAPES), and carry extra fields:
##   ROOM      a hollow box: size = outer L x h x l, "wall" thick, a floor, a ceiling when "ceiling";
##   ARC       a curved wall: size.x = outer diameter, size.y = height, "wall" thick, over "angle" degrees,
##             centred on its circle's centre, opening towards +Z;
##   CORRIDOR  a curved corridor: two curved walls "span" m apart (clear width) on a floor, size.x = outer
##             diameter, over "angle" degrees.

const BOX := "box"
const CYLINDER := "cylinder"
const RAMP := "ramp"
const STAIRS := "stairs"
const ROOM := "room"
const ARC := "arc"
const CORRIDOR := "corridor"
## Every shape, in the order the wheel and the panel show them.
const ALL: Array[String] = [BOX, CYLINDER, RAMP, STAIRS, ROOM, ARC, CORRIDOR]
## The shapes placed in one click from dimensions set beforehand (LdTool.preset), not stretched.
const PRESET_SHAPES: Array[String] = [ROOM, ARC, CORRIDOR]
## Localisation keys of the shapes, in the order of ALL; the percement (a cutting volume) has its own.
const NAME_KEYS: Dictionary = {
	BOX: "%%LD_SHAPE_BOX", CYLINDER: "%%LD_SHAPE_CYLINDER", RAMP: "%%LD_SHAPE_RAMP", STAIRS: "%%LD_SHAPE_STAIRS",
	ROOM: "%%LD_SHAPE_ROOM", ARC: "%%LD_SHAPE_ARC", CORRIDOR: "%%LD_SHAPE_CORRIDOR",
}
const CUT_NAME_KEY := "%%LD_SHAPE_CUT"
const ROUND_CUT_NAME_KEY := "%%LD_SHAPE_CUT_ROUND"


## The name (its key) of a percement of [param shape]: a round one for a cylinder.
static func cut_name_key(shape: String) -> String:
	return ROUND_CUT_NAME_KEY if shape == CYLINDER else CUT_NAME_KEY

## Smallest and largest side of a volume (m): a sheet, a hall.
const MIN_SIDE_M := 0.01
const MAX_SIDE_M := 200.0
## A stair's default riser (m) — what an architect would draw — and the most steps a flight may have.
const STEP_RISE_M := 0.18
const MAX_STEPS := 64
## A curved wall is drawn in straight segments of at most this many degrees.
const ARC_STEP_DEG := 7.5
## Bounds of the built shapes' extra fields.
const MIN_WALL_M := 0.01
const MAX_WALL_M := 10.0
const MIN_ANGLE_DEG := 5.0
const MAX_ANGLE_DEG := 360.0
const MIN_SPAN_M := 0.5
const MAX_SPAN_M := 50.0
## What a built shape gets when nothing says otherwise.
const DEFAULT_EXTRA: Dictionary = {"wall": 0.3, "ceiling": false, "angle": 90.0, "span": 3.0}


## A shape name a client sent, or BOX when it is none of ALL.
static func valid_shape(value: Variant) -> String:
	var name := str(value)
	return name if ALL.has(name) else BOX


## [param size] within MIN_SIDE_M..MAX_SIDE_M on every axis; a cylinder is round (z follows x).
static func clamp_size(shape: String, size: Vector3) -> Vector3:
	var out := Vector3(
			clampf(absf(size.x), MIN_SIDE_M, MAX_SIDE_M),
			clampf(absf(size.y), MIN_SIDE_M, MAX_SIDE_M),
			clampf(absf(size.z), MIN_SIDE_M, MAX_SIDE_M))
	if shape == CYLINDER:
		out.z = out.x
	return out


## How many steps a flight of [param height] m has at the default riser, within 1..MAX_STEPS.
static func steps_for(height: float) -> int:
	return clampi(roundi(absf(height) / STEP_RISE_M), 1, MAX_STEPS)


## [param extra] (wall, ceiling, angle, span) made safe for a [param shape] of [param size]: within
## bounds, a wall never thicker than what leaves room inside, a corridor's span fitting in its radius.
static func clamp_extra(shape: String, size: Vector3, extra: Dictionary) -> Dictionary:
	var out: Dictionary = DEFAULT_EXTRA.duplicate()
	for key in out:
		if extra.has(key):
			out[key] = extra[key]
	var wall: float = clampf(float(out["wall"]), MIN_WALL_M, MAX_WALL_M)
	match shape:
		ROOM:
			wall = minf(wall, minf(minf(size.x, size.z) * 0.5 - 0.05, size.y * 0.5 - 0.05))
		ARC, CORRIDOR:
			wall = minf(wall, size.x * 0.25)
	out["wall"] = maxf(wall, MIN_WALL_M)
	out["ceiling"] = out["ceiling"] is bool and out["ceiling"]
	out["angle"] = clampf(float(out["angle"]), MIN_ANGLE_DEG, MAX_ANGLE_DEG)
	var span_max: float = maxf(size.x * 0.5 - 2.0 * float(out["wall"]) - 0.1, MIN_SPAN_M)
	out["span"] = clampf(float(out["span"]), MIN_SPAN_M, minf(MAX_SPAN_M, span_max))
	return out


## The parts of a volume of [param shape] and [param size]; [param steps] for a flight of stairs
## (0 = from its height, steps_for); [param extra] for the built shapes (clamp_extra).
static func parts(shape: String, size: Vector3, steps: int = 0, extra: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if PRESET_SHAPES.has(shape):
		return _built_parts(shape, size, clamp_extra(shape, size, extra))
	match shape:
		CYLINDER:
			out.append({"kind": CYLINDER, "size": Vector3(size.x, size.y, size.x), "origin": Vector3.ZERO})
		RAMP:
			out.append({"kind": "wedge", "size": size, "origin": Vector3.ZERO})
		STAIRS:
			var n: int = clampi(steps if steps > 0 else steps_for(size.y), 1, MAX_STEPS)
			var depth: float = size.z / n
			for i in n:
				var h: float = size.y * float(i + 1) / n
				out.append({
					"kind": BOX,
					"size": Vector3(size.x, h, depth),
					"origin": Vector3(0.0, -size.y * 0.5 + h * 0.5, -size.z * 0.5 + depth * (i + 0.5)),
				})
		_:
			out.append({"kind": BOX, "size": size, "origin": Vector3.ZERO})
	return out


static func _built_parts(shape: String, size: Vector3, extra: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var w: float = extra["wall"]
	var bottom: float = -size.y * 0.5
	match shape:
		ROOM:
			out.append({"kind": BOX, "size": Vector3(size.x, w, size.z), "origin": Vector3(0, bottom + w * 0.5, 0)})
			var top: float = size.y * 0.5 - (w if extra["ceiling"] else 0.0)
			var h: float = top - (bottom + w)
			var y: float = bottom + w + h * 0.5
			out.append({"kind": BOX, "size": Vector3(size.x, h, w), "origin": Vector3(0, y, -size.z * 0.5 + w * 0.5)})
			out.append({"kind": BOX, "size": Vector3(size.x, h, w), "origin": Vector3(0, y, size.z * 0.5 - w * 0.5)})
			out.append({"kind": BOX, "size": Vector3(w, h, size.z - 2.0 * w), "origin": Vector3(-size.x * 0.5 + w * 0.5, y, 0)})
			out.append({"kind": BOX, "size": Vector3(w, h, size.z - 2.0 * w), "origin": Vector3(size.x * 0.5 - w * 0.5, y, 0)})
			if extra["ceiling"]:
				out.append({"kind": BOX, "size": Vector3(size.x, w, size.z), "origin": Vector3(0, size.y * 0.5 - w * 0.5, 0)})
		ARC:
			out.append_array(arc_parts(size.x * 0.5, w, size.y, 0.0, extra["angle"]))
		CORRIDOR:
			var outer: float = size.x * 0.5
			var depth: float = float(extra["span"]) + 2.0 * w
			out.append_array(arc_parts(outer, depth, w, bottom + w * 0.5, extra["angle"]))  # the floor
			var wall_h: float = size.y - w
			var wall_y: float = bottom + w + wall_h * 0.5
			out.append_array(arc_parts(outer, w, wall_h, wall_y, extra["angle"]))
			out.append_array(arc_parts(outer - w - float(extra["span"]), w, wall_h, wall_y, extra["angle"]))
	return out


## A curved band in straight segments: outer radius [param outer], [param depth] deep towards the centre,
## [param height] high, centred at height [param y], over [param angle_deg] degrees around +Z. Each
## segment is a box turned to face out; its length is the OUTER chord, so neighbours overlap a little and
## no gap opens between them.
static func arc_parts(outer: float, depth: float, height: float, y: float, angle_deg: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var n: int = maxi(1, ceili(angle_deg / ARC_STEP_DEG))
	var step: float = deg_to_rad(angle_deg) / n
	var middle: float = outer - depth * 0.5
	var length: float = 2.0 * outer * sin(step * 0.5) + 0.01
	for i in n:
		var a: float = -deg_to_rad(angle_deg) * 0.5 + step * (i + 0.5)
		out.append({
			"kind": BOX, "size": Vector3(length, height, depth),
			"origin": Vector3(middle * sin(a), y, middle * cos(a)), "yaw": a,
		})
	return out


## The box a volume's parts fill, in its own frame (turned parts included).
static func bounds(shape: String, size: Vector3, steps: int = 0, extra: Dictionary = {}) -> AABB:
	if not PRESET_SHAPES.has(shape):
		return local_aabb(size)
	var box := AABB()
	var first := true
	for part in parts(shape, size, steps, extra):
		var b: AABB = part_frame(part) * AABB(-(part["size"] as Vector3) * 0.5, part["size"])
		box = b if first else box.merge(b)
		first = false
	return box


## A part's frame in its volume.
static func part_frame(part: Dictionary) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, float(part.get("yaw", 0.0))), part["origin"])


## True when [param point] (in the volume's frame) is inside [param part] (a parts() entry) or on its
## surface. Pure, for the tests.
static func part_contains(part: Dictionary, point: Vector3) -> bool:
	return part_holds(part, part_frame(part).affine_inverse() * point)


## The same for a point already in [param part]'s own frame (asked many times of one part: its frame is
## undone once).
static func part_holds(part: Dictionary, p: Vector3) -> bool:
	var h: Vector3 = (part["size"] as Vector3) * 0.5
	if absf(p.y) > h.y:
		return false
	match str(part["kind"]):
		CYLINDER:
			return Vector2(p.x, p.z).length() <= h.x
		"wedge":
			# Low at -Z, high at +Z: under the slope.
			if absf(p.x) > h.x or absf(p.z) > h.z:
				return false
			return h.z <= 0.0 or p.y <= -h.y + (p.z + h.z) / h.z * h.y
	return absf(p.x) <= h.x and absf(p.z) <= h.z


## The corners of a wedge of [param size] centred on its bounding box: the four of the bottom, then the
## two of the top edge (at +Z).
static func wedge_points(size: Vector3) -> PackedVector3Array:
	var h := size * 0.5
	return PackedVector3Array([
		Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z),
		Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z),
	])


## The bounding box of a volume of [param size], in its own frame.
static func local_aabb(size: Vector3) -> AABB:
	return AABB(-size * 0.5, size)


## The outline on the floor (XZ metres, in [param frame]'s parent) of part [param part] (a parts() entry)
## placed by [param frame]: a cylinder's circle, a box's hull — true for a tilted one too.
static func footprint(part: Dictionary, frame: Transform3D) -> PackedVector2Array:
	var size: Vector3 = part["size"]
	if str(part["kind"]) != CYLINDER:
		return hull_xz(frame, Vector3.ZERO, size)
	var h: Vector3 = size * 0.5
	var ring := PackedVector2Array()
	for i in 24:
		var a: float = TAU * i / 24.0
		for y in [-h.y, h.y]:
			var p: Vector3 = frame * Vector3(cos(a) * h.x, y, sin(a) * h.x)
			ring.append(Vector2(p.x, p.z))
	var hull: PackedVector2Array = Geometry2D.convex_hull(ring)
	if hull.size() > 1 and hull[0] == hull[hull.size() - 1]:
		hull.remove_at(hull.size() - 1)
	return hull


## The outline on the floor (XZ, in [param frame]'s parent's metres) of a box of [param size] centred on
## [param centre] in [param frame]: the convex hull of its eight corners, so a tilted box draws true.
static func hull_xz(frame: Transform3D, centre: Vector3, size: Vector3) -> PackedVector2Array:
	var h: Vector3 = size * 0.5
	var corners := PackedVector2Array()
	for i in 8:
		var c: Vector3 = frame * (centre + Vector3(h.x if i & 1 else -h.x, h.y if i & 2 else -h.y, h.z if i & 4 else -h.z))
		corners.append(Vector2(c.x, c.z))
	var hull: PackedVector2Array = Geometry2D.convex_hull(corners)
	if hull.size() > 1 and hull[0] == hull[hull.size() - 1]:
		hull.remove_at(hull.size() - 1)
	return hull
