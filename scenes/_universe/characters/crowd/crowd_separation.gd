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
## The most a citizen is eased (m).
const MAX_STEP_M := 0.8


## The steps (one per citizen, along the ground) that keep [param pos] apart; [param dir] is each citizen's heading
## (zero when still), [param hidden] those not in play (asleep, inside), which neither move nor push.
static func offsets(pos: PackedVector3Array, dir: PackedVector3Array, hidden: PackedByteArray) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(pos.size())
	var cells: Dictionary = {}
	for i in pos.size():
		if hidden[i] == 0:
			var cell := Vector2i(floori(pos[i].x / REACH_M), floori(pos[i].z / REACH_M))
			if not cells.has(cell):
				cells[cell] = PackedInt32Array()
			(cells[cell] as PackedInt32Array).append(i)
	var k := (GAP_M * 0.5) / REACH_M
	for i in pos.size():
		if hidden[i] != 0:
			continue
		var cell := Vector2i(floori(pos[i].x / REACH_M), floori(pos[i].z / REACH_M))
		var step := Vector3.ZERO
		for dx in range(-1, 2):
			for dz in range(-1, 2):
				var near: PackedInt32Array = cells.get(cell + Vector2i(dx, dz), PackedInt32Array())
				for j in near:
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
	return out
