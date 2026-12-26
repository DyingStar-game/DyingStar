class_name CrowdRoutes
extends RefCounted

## The streets a village's background crowd walks along, read from the roads its layout draws (LayoutRoads: the file the
## server and every client already hold), so a citizen goes from one place to the next by the streets instead of in a
## straight line through whatever stands between. Pure: the same roads give the same graph, the same routes and the same
## positions on every machine -- nodes are numbered in the order the roads list them, ties are broken by that number, and
## only sums, products and square roots are used.
##
## A road's end that lies within [constant JOIN_M] of another road's line joins it (the branch is cut into the other).
## A place is reached from the street node nearest to it: the last few metres, from the street to the building's
## origin, are a straight line (the layout does not say where a door is). With no road, or none that links two places,
## the walk is the straight line it was.

## A road's end this close to another road's line (m) is a branch of it.
const JOIN_M := 1.0
## Street nodes closer than this (m) are the same node.
const KEY_M := 0.05

## What stands above the ground along them (slabs, ramps), or null.
var floors: CrowdFloors = null
## Where one takes shelter from a storm, or null (not built before CrowdScene.prepare).
const Shelters := preload("res://scenes/_universe/characters/crowd/crowd_shelters.gd")
var shelters: Shelters = null
## (village seed, meeting point) -> where its group stands, from its street node (CrowdPlan._corner_middle). Kept.
var middles: Dictionary = {}
var _nodes: Array[Vector3] = []
## Per node: [[neighbour, length], ...].
var _adj: Array = []
var _ids: Dictionary = {}
var _anchors: Dictionary = {}
var _routes: Dictionary = {}
var _paths: Dictionary = {}
var _trees: Dictionary = {}


## The streets of [param roads] (`{ points: PackedVector2Array }` in the layout's x, z, as LayoutRoads lists them).
static func from_roads(roads: Array) -> CrowdRoutes:
	var out := CrowdRoutes.new()
	var segs: Array = []  # [a, b, road index]
	for ri in roads.size():
		var pts: PackedVector2Array = roads[ri]["points"]
		for k in range(pts.size() - 1):
			if pts[k].distance_squared_to(pts[k + 1]) > 1e-8:
				segs.append([pts[k], pts[k + 1], ri])
	var splits: Array = []
	for _s in segs.size():
		splits.append([])
	var joins: Array = []  # [the end, where it meets the other road]
	for ri in roads.size():
		var pts: PackedVector2Array = roads[ri]["points"]
		if pts.size() < 2:
			continue
		for end: Vector2 in [pts[0], pts[pts.size() - 1]]:
			var best := JOIN_M
			var hit := -1
			var hit_t := 0.0
			var hit_p := Vector2.ZERO
			for si in segs.size():
				if int(segs[si][2]) == ri:
					continue
				var a: Vector2 = segs[si][0]
				var ab: Vector2 = (segs[si][1] as Vector2) - a
				var t := clampf((end - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
				var p := a + ab * t
				var d := end.distance_to(p)
				if d < best:
					best = d
					hit = si
					hit_t = t
					hit_p = p
			if hit >= 0:
				(splits[hit] as Array).append([hit_t, hit_p])
				joins.append([end, hit_p])
	for si in segs.size():
		var cuts: Array = splits[si]
		cuts.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0] or (x[0] == y[0] and (x[1] as Vector2).x < (y[1] as Vector2).x))
		var chain: Array[Vector2] = [segs[si][0]]
		for c: Array in cuts:
			chain.append(c[1])
		chain.append(segs[si][1])
		for k in range(chain.size() - 1):
			out._edge(out._id(chain[k]), out._id(chain[k + 1]))
	for j: Array in joins:
		out._edge(out._id(j[0]), out._id(j[1]))
	return out


func has_roads() -> bool:
	return not _nodes.is_empty()


## Number of street nodes (for tests and the log).
func node_count() -> int:
	return _nodes.size()


func _id(v: Vector2) -> int:
	var key := Vector2i(roundi(v.x / KEY_M), roundi(v.y / KEY_M))
	if not _ids.has(key):
		_ids[key] = _nodes.size()
		_nodes.append(Vector3(v.x, 0.0, v.y))
		_adj.append([])
	return _ids[key]


func _edge(a: int, b: int) -> void:
	if a == b:
		return
	var length := _nodes[a].distance_to(_nodes[b])
	(_adj[a] as Array).append([b, length])
	(_adj[b] as Array).append([a, length])


## The street node nearest to [param pos] (the first of them on a tie), or -1 without streets. Only x and z count.
func nearest_node(pos: Vector3) -> int:
	var best := -1
	var best_d := INF
	for k in _nodes.size():
		var d := Vector2(_nodes[k].x - pos.x, _nodes[k].z - pos.z).length_squared()
		if d < best_d:
			best_d = d
			best = k
	return best


## Where place [param place] (at [param pos]) is entered from: its street node, or [param pos] without streets. Kept.
func anchor_of(place: int, pos: Vector3) -> Vector3:
	if not _anchors.has(place):
		var n := nearest_node(pos)
		_anchors[place] = pos if n < 0 else Vector3(_nodes[n].x, pos.y, _nodes[n].z)
	return _anchors[place]


## The street node [param node], at height [param y].
func node_at(node: int, y: float) -> Vector3:
	return Vector3(_nodes[node].x, y, _nodes[node].z)


## The nodes from [param from_id] to [param to_id], or empty when no street links them. The whole tree of shortest ways
## from a node is worked out once and kept (_trees): a village asks for hundreds of ways from the same few points.
func _dijkstra(from_id: int, to_id: int) -> PackedInt32Array:
	if not _trees.has(from_id):
		_trees[from_id] = _tree(from_id)
	var prev: PackedInt32Array = _trees[from_id]
	if from_id != to_id and prev[to_id] < 0:
		return PackedInt32Array()
	var path := PackedInt32Array()
	var at := to_id
	while at != -1:
		path.append(at)
		at = prev[at]
	path.reverse()
	return path


## Per node: the one before it on the shortest way from [param from_id] (-1: none). The nearest open node
## is taken first, the lowest number on a tie: ties are broken the same way on every machine.
func _tree(from_id: int) -> PackedInt32Array:
	var n := _nodes.size()
	var dist := PackedFloat64Array()
	dist.resize(n)
	dist.fill(INF)
	var prev := PackedInt32Array()
	prev.resize(n)
	prev.fill(-1)
	var done := PackedByteArray()
	done.resize(n)
	dist[from_id] = 0.0
	var open := PackedInt32Array([from_id])
	while not open.is_empty():
		var pick := 0
		for k in range(1, open.size()):
			var a := open[k]
			var b := open[pick]
			if dist[a] < dist[b] or (dist[a] == dist[b] and a < b):
				pick = k
		var u := open[pick]
		open.remove_at(pick)
		done[u] = 1
		for e: Array in _adj[u]:
			var v: int = e[0]
			var nd: float = dist[u] + float(e[1])
			if done[v] == 0 and nd < dist[v]:
				if dist[v] == INF:
					open.append(v)
				dist[v] = nd
				prev[v] = u
	return prev


## The way from place [param i] (at [param a]) to place [param j] (at [param b]): `{ points, cum }`, the points of the
## walk and the distance reached at each. Kept.
func route(i: int, a: Vector3, j: int, b: Vector3) -> Dictionary:
	var key := [i, j, a, b]
	if _routes.has(key):
		return _routes[key]
	var pts := PackedVector3Array([a])
	var ids := PackedInt32Array()
	var ni := nearest_node(a)
	var nj := nearest_node(b)
	if ni >= 0 and nj >= 0:
		var pair := Vector2i(ni, nj)
		if not _paths.has(pair):
			_paths[pair] = _dijkstra(ni, nj)
		ids = _paths[pair]
	for id in ids:
		pts.append(Vector3(_nodes[id].x, a.y, _nodes[id].z))
	pts.append(b)
	var cum := PackedFloat64Array([0.0])
	for k in range(1, pts.size()):
		cum.append(cum[k - 1] + pts[k - 1].distance_to(pts[k]))
	_routes[key] = { "points": pts, "cum": cum }
	return _routes[key]


## The length (m) of the walk from place [param i] to place [param j].
func route_length(i: int, a: Vector3, j: int, b: Vector3) -> float:
	var cum: PackedFloat64Array = route(i, a, j, b)["cum"]
	return cum[cum.size() - 1]


## The point at the fraction [param t] (0..1) of the way from place [param i] to place [param j].
func point_at(i: int, a: Vector3, j: int, b: Vector3, t: float) -> Vector3:
	return point_on(route(i, a, j, b), a, b, t)


## The point at the fraction [param t] (0..1) of [param way] (a route from [param a] to [param b]).
static func point_on(way: Dictionary, a: Vector3, b: Vector3, t: float) -> Vector3:
	var pts: PackedVector3Array = way["points"]
	var cum: PackedFloat64Array = way["cum"]
	var total: float = cum[cum.size() - 1]
	if total <= 0.0:
		return a
	var reached := clampf(t, 0.0, 1.0) * total
	for k in range(1, pts.size()):
		if reached <= cum[k]:
			var span: float = cum[k] - cum[k - 1]
			return pts[k - 1] if span <= 0.0 else pts[k - 1].lerp(pts[k], (reached - cum[k - 1]) / span)
	return b
