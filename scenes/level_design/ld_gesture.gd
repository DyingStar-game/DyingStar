class_name LdGesture
extends RefCounted
## CLIENT: the "click, stretch" placement of a volume, in three clicks, on the CELLS of the grid — pure,
## for the tests.
##
##   1. aim at a cell (it lights up) and click: the volume starts on that cell;
##   2. move the aim: the base covers every cell from the first to the aimed one, both included; click;
##   3. raise or lower the aim: the height grows by whole cells; click: the volume is asked of the server.
##
## On the floor or on a volume's top the cells are those of that level; on a wall, the first cell is the
## one against the face, outside it — the new volume is built ONTO the wall, never into it.
##
## Everything is block-local. The grid follows the placement's yaw (K turns it). A ramp or a flight of
## stairs rises AWAY from the first cell, along the longer side of the base.

enum Stage { IDLE, BASE, HEIGHT }

var stage: Stage = Stage.IDLE
var shape: String = LdShapes.BOX
var grid: float = 1.0
var yaw_deg: float = 0.0
## A point inside the first cell, and the level (block-local y) the volume stands on.
var start: Vector3 = Vector3.ZERO
var level: float = 0.0
## A point inside the cell the base reaches to.
var far: Vector3 = Vector3.ZERO
var height: float = 1.0


## Start on the cell at [param point] (what the beam hit) on the face of [param normal].
func begin(point: Vector3, normal: Vector3) -> void:
	var first: Dictionary = first_cell(point, normal, grid)
	start = first["start"]
	level = first["level"]
	far = start
	height = grid
	stage = Stage.BASE


func cancel() -> void:
	stage = Stage.IDLE


## The volume this gesture describes now: {centre, size, yaw_deg} (block-local).
func volume() -> Dictionary:
	return describe(shape, start, level, far, height, yaw_deg, grid)


## Where a volume begins from a beam's hit: {start (a point inside the first cell), level (the height it
## stands on)}. Pushed a hair off the face, so the cell is the one OUTSIDE it; on a top face the level
## is the face's own height (a volume need not be a whole number of cells high), elsewhere the bottom of
## the cell.
static func first_cell(point: Vector3, normal: Vector3, grid: float) -> Dictionary:
	var inside: Vector3 = point + normal.normalized() * grid * 0.01
	var n: Vector3 = normal.abs()
	var on_top: bool = n.y >= n.x and n.y >= n.z and normal.y > 0.0
	var lvl: float = point.y if on_top else floorf(inside.y / grid) * grid
	return {"start": inside, "level": lvl}


## How far (m) the lit cell floats off the face it lies on: a flat square IN the face would flicker
## against it (z-fighting).
const CELL_LIFT_M := 0.015


## The cell the beam is on, as a flat square to light up, lying on the aimed face a hair above it:
## {centre, normal (its face's), yaw_deg}. On a top face the cell of the grid around the hit; on a wall,
## the square of the grid across the wall.
static func cell_preview(point: Vector3, normal: Vector3, yaw_deg: float, grid: float) -> Dictionary:
	var turn := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	var local: Vector3 = turn.inverse() * point
	var n: Vector3 = (turn.inverse() * normal).normalized()
	var axis: int = n.abs().max_axis_index()
	var centre := Vector3.ZERO
	for i in 3:
		centre[i] = local[i] if i == axis else (floorf(local[i] / grid) + 0.5) * grid
	var face := Vector3.ZERO
	face[axis] = signf(n[axis]) if n[axis] != 0.0 else 1.0
	return {"centre": turn * (centre + face * CELL_LIFT_M), "normal": (turn * face).normalized(), "yaw_deg": yaw_deg}


## The volume of [param shape] covering the cells from the one holding [param from] to the one holding
## [param to] (both included), standing on [param lvl], [param h] high in whole cells (one at least,
## downwards when negative), the grid turned by [param yaw_deg]: {centre, size, yaw_deg}.
static func describe(shape: String, from: Vector3, lvl: float, to: Vector3, h: float, yaw_deg: float,
		grid: float) -> Dictionary:
	var turn := Basis(Vector3.UP, deg_to_rad(yaw_deg))
	var a: Vector3 = turn.inverse() * from
	var b: Vector3 = turn.inverse() * to
	var i0: int = floori(a.x / grid)
	var i1: int = floori(b.x / grid)
	var k0: int = floori(a.z / grid)
	var k1: int = floori(b.z / grid)
	var up: float = _steps(h, grid)
	if shape == LdShapes.CYLINDER:
		var centre_cell := Vector3((i0 + 0.5) * grid, 0.0, (k0 + 0.5) * grid)
		var radius: float = (maxi(absi(i1 - i0), absi(k1 - k0)) + 0.5) * grid
		var c: Vector3 = turn * centre_cell
		return {
			"centre": Vector3(c.x, lvl + up * 0.5, c.z),
			"size": Vector3(radius * 2.0, absf(up), radius * 2.0),
			"yaw_deg": fposmod(yaw_deg, 360.0),
		}
	var x0: float = mini(i0, i1) * grid
	var x1: float = (maxi(i0, i1) + 1) * grid
	var z0: float = mini(k0, k1) * grid
	var z1: float = (maxi(k0, k1) + 1) * grid
	var flat: Vector3 = turn * Vector3((x0 + x1) * 0.5, 0.0, (z0 + z1) * 0.5)
	var centre := Vector3(flat.x, lvl + up * 0.5, flat.z)
	var size := Vector3(x1 - x0, absf(up), z1 - z0)
	var yaw: float = yaw_deg
	if shape == LdShapes.RAMP or shape == LdShapes.STAIRS:
		# Its +Z rises: turn it to climb the way the base was dragged, along its longer side.
		var di: int = i1 - i0
		var dk: int = k1 - k0
		if absi(dk) >= absi(di):
			yaw += 0.0 if dk >= 0 else 180.0
		else:
			yaw += 90.0 if di > 0 else -90.0
			size = Vector3(size.z, size.y, size.x)
	return {"centre": centre, "size": size, "yaw_deg": fposmod(yaw, 360.0)}


## [param v] in whole [param grid] steps, one step at least, keeping its sign.
static func _steps(v: float, grid: float) -> float:
	var s: float = snappedf(v, grid)
	if absf(s) < grid:
		s = grid if v >= 0.0 else -grid
	return s
