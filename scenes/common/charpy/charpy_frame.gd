class_name CharpyFrame
extends RefCounted
## Charpy, the frame: the shape a body was crushed into. A regular lattice of points over the body, and how far each
## went; everything that belongs to the body -- its metal, its collision, its wheels -- is moved by what the points
## around it did (at), so all of it stays together. Worked out by the server at each blow (CharpyCrash), kept in the
## "damage" key (VehicleDamage) and read back by the clients: whole millimetres, the same shape for everyone.
##
## On the wire: {"o": [x, y, z] (mm, the first point, the body's frame), "c": cell (mm), "n": [points along x, y, z],
## "d": the moves}. The moves, x then y then z of each point, are written as the difference with the point before
## (neighbours go together: small numbers), seven bits a byte, deflated, in base64: about 2 KB for a wreck.

## Farthest a point can be read to have gone (mm): a value past it is not one of ours.
const MAX_MM := 8000

## The first point (m, the body's frame), the distance between two (m) and how many along x, y and z.
var origin: Vector3
var cell: float
var size: Vector3i
## How far each point went (mm), three numbers per point: x runs first, then y, then z.
var moved: PackedInt32Array

var _shift := PackedVector3Array()  # the same in metres


func _init(from: Vector3 = Vector3.ZERO, cell_m: float = 1.0, points: Vector3i = Vector3i(2, 2, 2)) -> void:
	origin = from
	cell = cell_m
	size = points
	moved.resize(points.x * points.y * points.z * 3)
	_shift.resize(points.x * points.y * points.z)


## The lattice over [param box] (m), its points about [param cell_m] apart, not bent yet.
static func over(box: AABB, cell_m: float) -> CharpyFrame:
	var points := Vector3i.ZERO
	var from := Vector3.ZERO
	for k in 3:
		var cells := maxi(ceili(box.size[k] / cell_m - 0.02), 1)
		points[k] = cells + 1
		from[k] = roundf((box.get_center()[k] - 0.5 * cells * cell_m) * 1000.0) / 1000.0
	return CharpyFrame.new(from, cell_m, points)


## The same lattice, its points gone by [param shape] (mm, as moved).
func bent(shape: PackedInt32Array) -> CharpyFrame:
	var out := CharpyFrame.new(origin, cell, size)
	if shape.size() != out.moved.size():
		return out
	out.moved = shape
	for i in out._shift.size():
		out._shift[i] = Vector3(shape[i * 3], shape[i * 3 + 1], shape[i * 3 + 2]) * 0.001
	return out


## This shape, [param share] (0..1) of the way from [param before] (null: from the body as new) to it.
func between(before: CharpyFrame, share: float) -> CharpyFrame:
	var shape := PackedInt32Array()
	shape.resize(moved.size())
	var known := before != null and before.moved.size() == moved.size()
	for i in moved.size():
		shape[i] = roundi(lerpf(float(before.moved[i]) if known else 0.0, float(moved[i]), share))
	return bent(shape)


## The box (m, the body's frame) the lattice covers.
func box() -> AABB:
	return AABB(origin, Vector3(size - Vector3i.ONE) * cell)


## How far (m) what was at [param point] (m, the body's frame, as new) went.
func at(point: Vector3) -> Vector3:
	var g := (point - origin) / cell
	var x := clampf(g.x, 0.0, size.x - 1.001)
	var y := clampf(g.y, 0.0, size.y - 1.001)
	var z := clampf(g.z, 0.0, size.z - 1.001)
	var i := int(x) + size.x * (int(y) + size.y * int(z))
	x -= int(x)
	y -= int(y)
	z -= int(z)
	var up := size.x
	var on := size.x * size.y
	var near := _shift[i].lerp(_shift[i + 1], x).lerp(_shift[i + up].lerp(_shift[i + up + 1], x), y)
	i += on
	return near.lerp(_shift[i].lerp(_shift[i + 1], x).lerp(_shift[i + up].lerp(_shift[i + up + 1], x), y), z)


## Where [param pose] (the body's frame, as new) is now: gone and turned with the metal around it, never stretched.
func carried(pose: Transform3D, reach: float = 0.15) -> Transform3D:
	var middle := pose.origin + at(pose.origin)
	var x := pose.origin + Vector3.RIGHT * reach
	var y := pose.origin + Vector3.UP * reach
	var x2 := pose.origin - Vector3.RIGHT * reach
	var y2 := pose.origin - Vector3.UP * reach
	var right := x + at(x) - x2 - at(x2)
	var up := y + at(y) - y2 - at(y2)
	if right.length_squared() < 1e-6 or right.cross(up).length_squared() < 1e-8:
		return Transform3D(pose.basis, middle)
	right = right.normalized()
	var back := right.cross(up).normalized()
	return Transform3D(Basis(right, back.cross(right), back) * pose.basis, middle)


## What was, as new, where [param point] is now: the other way round.
func rest_of(point: Vector3) -> Vector3:
	var rest := point
	for turn in 6:
		rest = point - at(rest)
	return rest


## Farthest any point went (m).
func depth() -> float:
	var far := 0.0
	for s in _shift:
		far = maxf(far, s.length_squared())
	return sqrt(far)


## The moves of the points within [param reach] (m) of [param point] (as new) taken back by [param share] (0..1): the metal
## straightened there. Returns the new shape.
func straightened(point: Vector3, reach: float, share: float) -> CharpyFrame:
	var shape := moved.duplicate()
	for i in _shift.size():
		var place := origin + Vector3(i % size.x, (i / size.x) % size.y, i / (size.x * size.y)) * cell
		var near := clampf(1.0 - place.distance_to(point) / maxf(reach, 0.01), 0.0, 1.0)
		for k in 3:
			shape[i * 3 + k] = roundi(shape[i * 3 + k] * (1.0 - share * near))
	return bent(shape)


# ------------------------------------------------------------------------------
# The wire
# ------------------------------------------------------------------------------

func to_wire() -> Dictionary:
	var bytes := PackedByteArray()
	for i in moved.size():
		var step := moved[i] - (moved[i - 3] if i >= 3 else 0)
		var code := step * 2 if step >= 0 else -step * 2 - 1
		while code >= 128:
			bytes.append(code & 127 | 128)
			code >>= 7
		bytes.append(code)
	return {"o": [roundi(origin.x * 1000.0), roundi(origin.y * 1000.0), roundi(origin.z * 1000.0)], "c": roundi(cell * 1000.0),
			"n": [size.x, size.y, size.z], "d": Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_DEFLATE))}


## The shape [param value] holds, or null when it is not one.
static func from_wire(value: Variant) -> CharpyFrame:
	if not (value is Dictionary):
		return null
	var wire := value as Dictionary
	if not (wire.get("o") is Array and wire.get("n") is Array and wire.get("d") is String) or (wire.o as Array).size() != 3 \
			or (wire.n as Array).size() != 3 or int(wire.get("c", 0)) < 50:
		return null
	var points := Vector3i(int(wire.n[0]), int(wire.n[1]), int(wire.n[2]))
	if mini(points.x, mini(points.y, points.z)) < 2 or maxi(points.x, maxi(points.y, points.z)) > 64:
		return null
	var count := points.x * points.y * points.z * 3
	var bytes := Marshalls.base64_to_raw(wire.d as String).decompress_dynamic(count * 3, FileAccess.COMPRESSION_DEFLATE)
	var shape := PackedInt32Array()
	shape.resize(count)
	var at_byte := 0
	for i in count:
		var code := 0
		var bits := 0
		while true:
			if at_byte >= bytes.size() or bits > 21:
				return null
			var byte := bytes[at_byte]
			at_byte += 1
			code |= (byte & 127) << bits
			bits += 7
			if byte < 128:
				break
		var step := code >> 1 if code & 1 == 0 else -(code >> 1) - 1
		shape[i] = step + (shape[i - 3] if i >= 3 else 0)
		if absi(shape[i]) > MAX_MM:
			return null
	return CharpyFrame.new(Vector3(int(wire.o[0]), int(wire.o[1]), int(wire.o[2])) / 1000.0, int(wire.c) / 1000.0, points).bent(shape)
