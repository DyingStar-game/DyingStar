class_name LdGesture
extends RefCounted
## CLIENT: the "click, stretch" placement of a volume, in three clicks, on the CELLS of the grid — pure,
## for the tests.
##
##   1. aim at a cell of a face (it lights up) and click: the volume starts on that cell;
##   2. move the aim: the base covers every cell of that face from the first to the aimed one, both
##      included; click;
##   3. move the aim again: the volume grows out of the face by whole cells; click: it is asked of the
##      server.
##
## The cells are those of the face aimed at, in its own frame (the ANCHOR): the floor's, turned by the
## tool's yaw (K); a volume's, from its corner and along its own axes — so a block built on a turned wall
## sits square on it, where the cell lit up. On the floor or a top face the base lies flat and the volume
## rises; on a wall the base is drawn ON the wall and the volume comes out of it, towards the eye.
##
## The anchor is block-local; so is what comes out. A ramp or a flight of stairs on a flat face rises
## AWAY from the first cell, along the longer side of the base; a cylinder on a wall lies along its axis.

enum Stage { IDLE, BASE, HEIGHT }

var stage: Stage = Stage.IDLE
var shape: String = LdShapes.BOX
var grid: float = 1.0
## The face's frame (block-local): its origin on a corner of the cells.
var anchor: Transform3D = Transform3D.IDENTITY
## Which of the anchor's axes leaves the face (0..2), and the face's place along it (anchor-local).
var axis: int = 1
var level: float = 0.0
## Which way out of the face is (+1 / -1 along the axis).
var out_sign: float = 1.0
## The volume starts INTO what the face belongs to instead of out of it: a percement begun on a volume's
## face (the hollow of a cup, a pit in a slab). Standing on the face, it would cut nothing.
var inward: bool = false
## A point of the first cell, and of the cell the base reaches to (anchor-local).
var start: Vector3 = Vector3.ZERO
var far: Vector3 = Vector3.ZERO
## How far (m) the volume comes out of the face: along the axis, signed (out_sign is outwards).
var height: float = 1.0


## Start on the cell of the face of block-local [param normal] the beam hit at block-local [param point],
## the face's cells laid out by [param frame] (see anchor).
func begin(point: Vector3, normal: Vector3, frame: Transform3D) -> void:
	anchor = frame
	var face: Dictionary = face_in(frame, point, normal)
	axis = face["axis"]
	out_sign = face["sign"]
	start = face["point"]
	level = start[axis]
	far = start
	height = default_height()
	stage = Stage.BASE


func cancel() -> void:
	stage = Stage.IDLE


## How far the volume comes out of the face before the aim says: one cell, outwards — or into the face
## when inward.
func default_height() -> float:
	return (-out_sign if inward else out_sign) * grid


## The volume this gesture describes now: {centre, size, basis, yaw_deg} (block-local).
func volume() -> Dictionary:
	return describe_on(shape, anchor, axis, level, start, far, height, grid)


## BASE: the base reaches to where the ray (block-local) meets the face's plane.
func stretch_base(origin: Vector3, dir: Vector3) -> void:
	var inv: Transform3D = anchor.affine_inverse()
	var o: Vector3 = inv * origin
	var d: Vector3 = inv.basis * dir
	if absf(d[axis]) < 1e-6:
		return
	var t: float = (level - o[axis]) / d[axis]
	if t > 0.0 and t <= LdAim.REACH_M * 4.0:
		far = o + d * t


## HEIGHT: the volume comes out of the face as far as the ray (block-local) points, along the line out of
## the base's middle — at least one cell, outwards when the ray says nothing. An inward one only ever goes
## in, as deep as the ray points below the face: looking down at a top face from above, the ray passes over
## the line, and the percement came back out on the face, where it cut nothing (seen in game, 2026-12-03).
func stretch_height(origin: Vector3, dir: Vector3) -> void:
	var inv: Transform3D = anchor.affine_inverse()
	var base: Dictionary = describe_on(shape, anchor, axis, level, start, far, out_sign * grid, grid)
	var middle: Vector3 = inv * (base["centre"] as Vector3)
	middle[axis] = level
	var along := Vector3.ZERO
	along[axis] = 1.0
	var p: Variant = LdGizmo.line_param(inv * origin, inv.basis * dir, middle, along)
	if p == null:
		return
	if inward:
		height = -out_sign * maxf(-float(p) * out_sign, grid)
		return
	height = float(p) if absf(float(p)) >= grid else default_height()


## The face of block-local [param normal] at block-local [param point], in [param frame]: {axis, sign,
## point (anchor-local)}.
static func face_in(frame: Transform3D, point: Vector3, normal: Vector3) -> Dictionary:
	var p: Vector3 = frame.affine_inverse() * point
	var n: Vector3 = frame.basis.inverse() * normal
	var a: int = n.abs().max_axis_index()
	return {"axis": a, "sign": 1.0 if n[a] >= 0.0 else -1.0, "point": p}


## The two axes lying in a face across [param a]: the first one level where it can be, so the base's
## width on a wall runs along the wall.
static func in_plane(a: int) -> Array[int]:
	match a:
		0:
			return [2, 1]
		1:
			return [0, 2]
	return [0, 1]


## The floor's anchor: the block's frame turned by [param yaw_deg] about the vertical.
static func floor_anchor(yaw_deg: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(yaw_deg)), Vector3.ZERO)


## A volume part's anchor: its frame [param part_frame] (centred, block-local) moved to its lowest
## corner, so its cells start on its edges.
static func part_anchor(part_frame: Transform3D, part_size: Vector3) -> Transform3D:
	return part_frame * Transform3D(Basis(), -part_size * 0.5)


## Where a volume begins from a beam's hit: {start (a point inside the first cell), level (the height it
## stands on)}. Pushed a hair off the face, so the cell is the one OUTSIDE it; on a top face the level
## is the face's own height (a volume need not be a whole number of cells high), elsewhere the bottom of
## the cell. (What a prefab or a built shape put down in one click stands on.)
static func first_cell(point: Vector3, normal: Vector3, step: float) -> Dictionary:
	var inside: Vector3 = point + normal.normalized() * step * 0.01
	var n: Vector3 = normal.abs()
	var on_top: bool = n.y >= n.x and n.y >= n.z and normal.y > 0.0
	var lvl: float = point.y if on_top else floorf(inside.y / step) * step
	return {"start": inside, "level": lvl}


## How far (m) the lit cell floats off the face it lies on: a flat square IN the face would flicker
## against it (z-fighting).
const CELL_LIFT_M := 0.015


## The cell the beam is on, as a flat square to light up, lying on the aimed face a hair above it:
## {centre, normal (its face's), across (a side of the square)} — block-local, the cells laid out by
## [param frame].
static func cell_preview(point: Vector3, normal: Vector3, frame: Transform3D, step: float) -> Dictionary:
	var face: Dictionary = face_in(frame, point, normal)
	var a: int = face["axis"]
	var local: Vector3 = face["point"]
	var centre := Vector3.ZERO
	for i in 3:
		centre[i] = local[i] if i == a else (floorf(local[i] / step) + 0.5) * step
	var out := Vector3.ZERO
	out[a] = float(face["sign"])
	var uv: Array[int] = in_plane(a)
	return {"centre": frame * (centre + out * CELL_LIFT_M), "normal": (frame.basis * out).normalized(),
			"across": frame.basis[uv[0]].normalized()}


## The volume of [param kind] covering the cells, on the floor turned by [param yaw_deg], from the one
## holding [param from] to the one holding [param to] (both block-local, included), standing on
## [param lvl], [param h] high in whole cells (one at least, downwards when negative). See describe_on.
static func describe(kind: String, from: Vector3, lvl: float, to: Vector3, h: float, yaw_deg: float, step: float) -> Dictionary:
	var frame: Transform3D = floor_anchor(yaw_deg)
	var inv: Transform3D = frame.affine_inverse()
	return describe_on(kind, frame, 1, lvl, inv * from, inv * to, h, step)


## The volume of [param kind] built on a face of [param frame] (block-local): across its axis
## [param a], at [param lvl] along it, covering the face's cells from the one holding [param from] to
## the one holding [param to] (anchor-local, both included), and [param h] out of it along the axis
## (signed; whole cells, one at least). {centre, size, basis, yaw_deg} — block-local, its basis the
## face's (a ramp turned to climb the way it was dragged, a cylinder on a wall laid along the axis).
static func describe_on(kind: String, frame: Transform3D, a: int, lvl: float, from: Vector3, to: Vector3, h: float,
		step: float) -> Dictionary:
	var uv: Array[int] = in_plane(a)
	var u: int = uv[0]
	var v: int = uv[1]
	var i0: int = floori(from[u] / step)
	var i1: int = floori(to[u] / step)
	var k0: int = floori(from[v] / step)
	var k1: int = floori(to[v] / step)
	var up: float = _steps(h, step)
	var lo := Vector3.ZERO
	var hi := Vector3.ZERO
	if kind == LdShapes.CYLINDER:
		var r: float = (maxi(absi(i1 - i0), absi(k1 - k0)) + 0.5) * step
		var cu: float = (i0 + 0.5) * step
		var cv: float = (k0 + 0.5) * step
		lo[u] = cu - r
		hi[u] = cu + r
		lo[v] = cv - r
		hi[v] = cv + r
	else:
		lo[u] = mini(i0, i1) * step
		hi[u] = (maxi(i0, i1) + 1) * step
		lo[v] = mini(k0, k1) * step
		hi[v] = (maxi(k0, k1) + 1) * step
	lo[a] = minf(lvl, lvl + up)
	hi[a] = maxf(lvl, lvl + up)
	var size: Vector3 = hi - lo
	var basis: Basis = frame.basis
	if kind == LdShapes.CYLINDER and a != 1:
		# A column on a wall lies along the way out of it: its own Y is the face's axis.
		var x: Vector3 = basis[u]
		var y: Vector3 = basis[a]
		basis = Basis(x, y, x.cross(y))
		size = Vector3(size[u], size[a], size[v])
	elif (kind == LdShapes.RAMP or kind == LdShapes.STAIRS) and a == 1:
		# Its +Z rises: turn it to climb the way the base was dragged, along its longer side.
		var di: int = i1 - i0
		var dk: int = k1 - k0
		var extra: float = 0.0
		if absi(dk) >= absi(di):
			extra = 0.0 if dk >= 0 else 180.0
		else:
			extra = 90.0 if di > 0 else -90.0
			size = Vector3(size.z, size.y, size.x)
		basis = basis * Basis(Vector3.UP, deg_to_rad(extra))
	return {"centre": frame * ((lo + hi) * 0.5), "size": size, "basis": basis,
			"yaw_deg": fposmod(rad_to_deg(basis.get_euler().y), 360.0)}


## [param v] in whole [param step]s, one step at least, keeping its sign.
static func _steps(v: float, step: float) -> float:
	var s: float = snappedf(v, step)
	if absf(s) < step:
		s = step if v >= 0.0 else -step
	return s
