extends RefCounted
## Which of the things the rays meet have moved, and whether others came or went. A few are looked at each frame, each in its turn; one
## that moved is looked at every frame until it has stood still for a while.

const RaySurvey := preload("res://scenes/planet/rays/ray_survey.gd")
## Looked at each frame, in turn.
const SLICE := 250
## Frames something must stand still before it is left alone, and the most that are followed at once.
const STILL := 90
const MOST := 600
## What is not felt: metres, and the same at a metre from the middle.
const FELT := 0.001


class Worn:
	extends RefCounted
	var node: Node3D
	var mesh: Mesh
	var copies: Array = []  # [its copy in the rays' world, how the mesh stands in the node]
	var place: Transform3D
	var still := 0


## Whether what stands there is no longer what was noted.
var stale := false

var _worn: Array[Worn] = []
var _moving: Array[Worn] = []
var _nodes: Array[VisualInstance3D] = []
var _seen: PackedByteArray = []  # whether each of them was to be seen
var _turn := 0
var _node_turn := 0


## [param worn]: RayScene.worn, [param nodes]: RaySurvey.nodes.
func _init(worn: Array, nodes: Array[VisualInstance3D]) -> void:
	var by_node := {}
	for one: Array in worn:
		if not is_instance_valid(one[0]):
			stale = true
			continue
		if not by_node.has(one[0]):
			var found := Worn.new()
			found.node = one[0]
			found.mesh = RaySurvey.mesh_of(one[0])
			found.place = (one[3] as Transform3D) * (one[2] as Transform3D).affine_inverse()
			by_node[one[0]] = found
			_worn.append(found)
		(by_node[one[0]] as Worn).copies.append([one[1], one[2]])
	_nodes = nodes
	_seen.resize(nodes.size())
	for i in nodes.size():
		_seen[i] = int(is_instance_valid(nodes[i]) and nodes[i].is_visible_in_tree())


## What moved since the last look: [its copy, where it stands now]…, in the frame [param home] leads to.
func look(home: Transform3D) -> Array:
	_look_at_nodes()
	for i in mini(SLICE, _worn.size()):
		_turn = (_turn + 1) % _worn.size()
		var one := _worn[_turn]
		if not is_instance_valid(one.node) or not one.node.is_inside_tree() or RaySurvey.mesh_of(one.node) != one.mesh:
			stale = true
		elif one.still == 0 and _moving.size() < MOST and not _same(one.place, home * one.node.global_transform):
			one.still = 1
			_moving.append(one)
	var moves := []
	for one: Worn in _moving.duplicate():
		if not is_instance_valid(one.node) or not one.node.is_inside_tree():
			_moving.erase(one)
			continue
		var place := home * one.node.global_transform
		if _same(one.place, place):
			one.still += 1
			if one.still > STILL:
				one.still = 0
				_moving.erase(one)
			continue
		one.still = 1
		one.place = place
		for copy: Array in one.copies:
			moves.append([copy[0], place * (copy[1] as Transform3D)])
	return moves


func following() -> int:
	return _moving.size()


func _look_at_nodes() -> void:
	for i in mini(SLICE, _nodes.size()):
		_node_turn = (_node_turn + 1) % _nodes.size()
		var node: Variant = _nodes[_node_turn]
		if int(is_instance_valid(node) and (node as Node3D).is_visible_in_tree()) != _seen[_node_turn]:
			stale = true


static func _same(a: Transform3D, b: Transform3D) -> bool:
	return a.origin.distance_squared_to(b.origin) < FELT * FELT and a.basis.x.distance_squared_to(b.basis.x) < FELT * FELT \
			and a.basis.y.distance_squared_to(b.basis.y) < FELT * FELT
