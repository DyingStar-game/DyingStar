class_name Handrails
extends RefCounted
## The handrails a hand may rest on (BodyRigs): the line along the top of each, in the frame of a node that may move, a lift's
## platform say. What builds a railing tells them here; a rail goes with its node.

## Rails further than this (m) from a body are not looked at.
const NEAR_M: float = 12.0

static var _rails: Array[Rail] = []


## One straight rail: where its top runs from and to, in the frame of [member node] (m).
class Rail:
	var node: Node3D = null
	var from: Vector3 = Vector3.ZERO
	var to: Vector3 = Vector3.ZERO


## The top of a rail runs from [param from] to [param to] (m), in the frame of [param node].
static func add(node: Node3D, from: Vector3, to: Vector3) -> void:
	var rail := Rail.new()
	rail.node = node
	rail.from = from
	rail.to = to
	_rails.append(rail)


## The rails near [param at] (world); the ones whose node is gone are forgotten.
static func near(at: Vector3) -> Array[Rail]:
	var out: Array[Rail] = []
	for i in range(_rails.size() - 1, -1, -1):
		var rail: Rail = _rails[i]
		if not is_instance_valid(rail.node):
			_rails.remove_at(i)
		elif rail.node.is_visible_in_tree():
			var middle: Vector3 = (rail.from + rail.to) * 0.5
			if (rail.node.global_transform * middle).distance_to(at) < NEAR_M + rail.from.distance_to(rail.to) * 0.5:
				out.append(rail)
	return out


## The place of [param rail] nearest to [param at] (its node's frame), kept [param margin] (m) off its ends. Pure.
static func nearest_on(rail: Rail, at: Vector3, margin: float) -> Vector3:
	var along: Vector3 = rail.to - rail.from
	var length: float = along.length()
	if length < 1e-4:
		return rail.from
	var way: float = (at - rail.from).dot(along) / length
	return rail.from + along / length * clampf(way, minf(margin, length * 0.5), maxf(length - margin, length * 0.5))


## The rails a line of segments makes, [param pieces] being [from, to] each: those that follow one another in a straight line
## are one. Pure.
static func joined(pieces: Array) -> Array:
	var out: Array = []
	for piece: Array in pieces:
		var last: Array = out[-1] if not out.is_empty() else []
		if not last.is_empty() and (piece[0] as Vector3).distance_to(last[1]) < 0.05 \
				and ((piece[1] - piece[0]) as Vector3).normalized().dot(((last[1] - last[0]) as Vector3).normalized()) > 0.999:
			last[1] = piece[1]
		elif not last.is_empty() and (piece[1] as Vector3).distance_to(last[0]) < 0.05 \
				and ((piece[1] - piece[0]) as Vector3).normalized().dot(((last[1] - last[0]) as Vector3).normalized()) > 0.999:
			last[0] = piece[0]
		else:
			out.append([piece[0], piece[1]])
	return out
