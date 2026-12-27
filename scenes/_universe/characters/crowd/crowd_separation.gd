class_name CrowdSeparation
extends RefCounted

## Citizens never overlap where a player can see it. Two that would stand or pass inside each other are eased apart
## sideways: a citizen on the move steps to their right (as pedestrians pass), so two that meet head on go to opposite
## sides and cross without touching; one standing still is pushed straight away from whoever is on them. The ease is
## continuous in the distance (nothing jumps as two come together or part), and does not depend on who is "in front":
## it never flips as they cross.
##
## Pure, and the same for the clients that draw the crowd and the server that gives it bodies: the same positions in, the
## same steps out. The neighbours are found on a grid, so the work follows the number of citizens, not its square.

## Two citizens this near (m, on the ground) feel each other.
const REACH_M := 1.0
## The nearest two citizens end up to each other (m), even when their plans put them on the same spot.
const GAP_M := 0.7
## A citizen that moved less than this since the last look (m) has no heading.
const STILL_M := 0.03
## The most a citizen is eased (m) by the ones they pass.
const MAX_STEP_M := 0.8
## Then whoever still overlaps is pushed apart, both the same way back, this many times over: in a throng, a step away from
## one is a step into another. The most this moves a citizen (m).
const ROUNDS := 8
const MAX_PUSH_M := 1.4

const NATIVE_PATH := "res://scenes/_universe/characters/crowd/CrowdSeparationNative.cs"
static var _native: Object = null
static var _warmed := false


## Get the C# twin ready, when the assembly has it (main thread, where C# objects are made). Without it the GDScript below
## gives the same steps, some twenty times slower.
static func warm() -> void:
	if _warmed:
		return
	_warmed = true
	var script := NativeScript.load_usable(NATIVE_PATH, ["Offsets"])
	_native = script.new() if script != null else null



## The steps (one per citizen, along the ground) that keep [param pos] apart; [param dir] is each citizen's heading
## (zero when still), [param hidden] those not in play (asleep, inside), which neither move nor push.
static func offsets(pos: PackedVector3Array, dir: PackedVector3Array, hidden: PackedByteArray) -> PackedVector3Array:
	if _native != null:
		return _native.call(&"Offsets", pos, dir, hidden, REACH_M, GAP_M, MAX_STEP_M, MAX_PUSH_M, ROUNDS)
	return offsets_in_gdscript(pos, dir, hidden)


static func offsets_in_gdscript(pos: PackedVector3Array, dir: PackedVector3Array, hidden: PackedByteArray) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(pos.size())
	# The citizens of a cell as a chain: the last one met, then for each the one met before (-1: none). No list per cell:
	# a Packed*Array taken out of a dictionary by a cast is a copy, what is added to it is lost.
	var last_in: Dictionary = {}
	var before := PackedInt32Array()
	before.resize(pos.size())
	for i in pos.size():
		if hidden[i] == 0:
			var cell := Vector2i(floori(pos[i].x / REACH_M), floori(pos[i].z / REACH_M))
			before[i] = last_in.get(cell, -1)
			last_in[cell] = i
	var k := (GAP_M * 0.5) / REACH_M
	for i in pos.size():
		if hidden[i] != 0:
			continue
		var cell := Vector2i(floori(pos[i].x / REACH_M), floori(pos[i].z / REACH_M))
		var step := Vector3.ZERO
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var other: int = last_in.get(cell + Vector2i(dx, dz), -1)
				while other >= 0:
					var j := other
					other = before[j]
					if j == i or absf(pos[j].y - pos[i].y) > 2.5:
						continue
					var away := Vector3(pos[i].x - pos[j].x, 0.0, pos[i].z - pos[j].z)
					var d := away.length()
					if d >= REACH_M:
						continue
					var push := (REACH_M - d) * k
					if dir[i].length_squared() > 0.0:
						step += dir[i].cross(Vector3.UP).normalized() * push  # to their right
					elif d > 0.0001:
						step += away / d * push
					else:
						step += Vector3(1.0, 0.0, 0.0) * push if i < j else Vector3(-1.0, 0.0, 0.0) * push
		out[i] = step.limit_length(MAX_STEP_M)
	_part_ways(pos, hidden, out)
	return out


## Push apart, in [param out] (the steps so far), those who are still nearer than GAP_M. Everyone moves at once in a round,
## so the order of the citizens changes nothing.
static func _part_ways(pos: PackedVector3Array, hidden: PackedByteArray, out: PackedVector3Array) -> void:
	var who := PackedInt32Array()
	var x := PackedFloat64Array()
	var z := PackedFloat64Array()
	var last_in: Dictionary = {}
	var before := PackedInt32Array()
	for i in pos.size():
		if hidden[i] == 0:
			var at := pos[i] + out[i]
			var cell := Vector2i(floori(at.x / REACH_M), floori(at.z / REACH_M))
			before.append(last_in.get(cell, -1))
			last_in[cell] = who.size()
			who.append(i)
			x.append(at.x)
			z.append(at.z)
	# The pairs that may come to touch, once for all the rounds.
	var a := PackedInt32Array()
	var b := PackedInt32Array()
	for k in who.size():
		var cell := Vector2i(floori(x[k] / REACH_M), floori(z[k] / REACH_M))
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var j: int = last_in.get(cell + Vector2i(dx, dz), -1)
				while j >= 0:
					if j < k and absf(pos[who[j]].y - pos[who[k]].y) <= 2.5 \
							and Vector2(x[j] - x[k], z[j] - z[k]).length_squared() < 1.7 * REACH_M * REACH_M:
						a.append(k)
						b.append(j)
					j = before[j]
	if a.is_empty():
		return
	var from_x := x.duplicate()
	var from_z := z.duplicate()
	var push_x := PackedFloat64Array()
	var push_z := PackedFloat64Array()
	push_x.resize(who.size())
	push_z.resize(who.size())
	for _round in ROUNDS:
		push_x.fill(0.0)
		push_z.fill(0.0)
		var moved := false
		for p in a.size():
			var i := a[p]
			var j := b[p]
			var ax := x[i] - x[j]
			var az := z[i] - z[j]
			var d2 := ax * ax + az * az
			if d2 >= GAP_M * GAP_M:
				continue
			moved = true
			var d := sqrt(d2)
			if d < 0.001:  # on the very same spot: a way of their own
				var turn := float(hash(Vector2i(who[i], who[j])) % 628) * 0.01
				ax = cos(turn)
				az = sin(turn)
				d = 1.0
				d2 = 0.0
			var by := (GAP_M - (d if d2 > 0.0 else 0.0)) * 0.4 / d
			push_x[i] += ax * by
			push_z[i] += az * by
			push_x[j] -= ax * by
			push_z[j] -= az * by
		if not moved:
			break
		for k in who.size():
			x[k] += push_x[k]
			z[k] += push_z[k]
	for k in who.size():
		out[who[k]] += Vector3(x[k] - from_x[k], 0.0, z[k] - from_z[k]).limit_length(MAX_PUSH_M)
