class_name CrowdScene
extends RefCounted

## Where the drawn citizens of a village are now, as everyone is to see them: the plan of each (CrowdPlan), a step aside
## for the players they would walk into (CrowdAvoid), and a step apart from each other (CrowdSeparation). The clients draw
## this and the server places the bodies of the citizens near a player on it, so they are the same citizens at the same
## places. Pure.

## A citizen who moved farther than this between two looks (m) did not walk it (a new hour, a reset): shown there at once.
const JUMP_M := 4.0
## Citizens farther than this (m) from whoever may see them pass through each other are not eased apart (`around`).
const APART_M := 50.0
## Nobody steps aside for a player farther than this (m).
const PLAYERS_M := 10.0
## A big crowd is worked out in parts of this many citizens, MAX_PARTS at once at most (the game keeps the other cores).
const PART := 2500
const MAX_PARTS := 6
## The same for the few around the players (positions_of), which the server works out at each beat.
const PART_OF := 1500
## Held while days are worked out: the plan then remembers (the snapshot's profiles, and the routes' ways, which every village
## of one layout shares). Never held while waiting for a group: with every worker of the pool behind it, that group would have
## none left to run on, and the game froze for good (8 villages on 8 workers, 2026-12-26). Once everybody's day is known
## (CrowdSnapshot.has_days) a look only reads, and the villages look at the same time.
static var _lock := Mutex.new()


## The bounds of a village's crowd for the renderer: a flat box of [param reach_m] around the village's centre. Its
## instances move every look and the renderer's own bounds may lag a frame behind (nothing drawn until they catch up).
static func bounds(reach_m: float) -> AABB:
	return AABB(Vector3(-reach_m, -50.0, -reach_m), Vector3(2.0 * reach_m, 150.0, 2.0 * reach_m))


## `{ pos: PackedVector3Array, hidden: PackedByteArray, activity: PackedInt32Array, dir: PackedVector3Array, face: PackedVector3Array,
## aim: PackedVector3Array }` (dir: where
## each one is heading, flat and unit, zero when still: what they mean to do, never how they were pushed, else those who stand go round in
## circles) for the citizens 0..snapshot.drawn()-1,
## in the village's frame, `face` where those who stand look (zero for the others), `aim` where those on their way head, whoever pushes
## them (length 2: they run) ([param players_local]: the players' positions in it). [param _prev]: the `pos` of the last call
## (not needed any more). [param held]: the citizens lent to a talking NPC
## (CrowdBorrows): they are not drawn (nor given a body), their place is the NPC's. [param around]: the points (same frame)
## near which citizens must not overlap; empty = everywhere. [param cars]: the vehicles they step out of the way of (CrowdAvoid.car).
static func positions(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, hour: float, players_local: Array,
		_prev: PackedVector3Array, held: PackedInt32Array = PackedInt32Array(), around: Array = [],
		apart_m: float = APART_M, cars: Array = []) -> Dictionary:
	_know_days(snapshot, places, routes)
	return _positions(snapshot, places, routes, hour, players_local, held, around, apart_m, cars)


## Everybody's day, and their run when the alarm sounds, known on return: worked out here if they are not.
static func _know_days(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes) -> void:
	if not places.is_empty() and not snapshot.has_days(places, routes):
		prepare(snapshot, places, routes)
	if not snapshot._has_runs():
		_lock.lock()  # the runs ask the routes for ways, as the days do
		snapshot.prepare_runs(places, routes)
		_lock.unlock()


## [param work] (func(part: int)) for each of [param parts], on several workers when there are several. Of high priority: whoever
## asks is a worker too, of low priority, and those waiting must not hold every place their parts could run in (the pool
## keeps some for high priority only).
static func _in_parts(site: String, work: Callable, parts: int) -> void:
	if parts == 1:
		work.call(0)
	else:
		PerfTasks.wait_group(PerfTasks.add_group_task(site, work, parts, -1, true), "crowd")


## Work out the day of every drawn citizen ahead of the looks (any thread; CrowdSnapshot.is_prepared).
static func prepare(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes) -> void:
	_lock.lock()
	if not snapshot.has_days(places, routes):
		snapshot.know_days(places, routes)
	if routes != null and routes.shelters != null:
		routes.shelters.build(places, routes)
	_lock.unlock()


## Per square of [param size] (m), the [param points] in it or in one beside it: who may be within that distance.
static func by_cell(points: Array, size: float) -> Dictionary:
	var out: Dictionary = {}
	for p: Vector3 in points:
		for x in range(-1, 2):
			for z in range(-1, 2):
				(out.get_or_add(Vector2i(floori(p.x / size) + x, floori(p.z / size) + z), []) as Array).append(p)
	return out


## [method positions] for the citizens [param only] alone; the others stay where [param prev] has them, hidden. For the
## server, which needs those close to a player at each beat and the whole village now and then (CrowdBodies).
static func positions_of(only: PackedInt32Array, snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, hour: float,
		players_local: Array, prev: PackedVector3Array, held: PackedInt32Array, cars: Array = []) -> Dictionary:
	var pos := prev.duplicate()
	var dir := PackedVector3Array()
	var hidden := PackedByteArray()
	dir.resize(pos.size())
	hidden.resize(pos.size())
	hidden.fill(1)
	var players_by := by_cell(players_local, PLAYERS_M)
	# In parts, as _positions: each one's answers apart (threads must not write one array), put together after.
	_know_days(snapshot, places, routes)
	var tasks := clampi(ceili(float(only.size()) / PART_OF), 1, MAX_PARTS)
	var parts: Array = []
	parts.resize(tasks)
	var work := func(i: int) -> void:
		var ats := PackedVector3Array()
		var seen := PackedByteArray()
		var heads := PackedVector3Array()
		for k in range(only.size() * i / tasks, only.size() * (i + 1) / tasks):
			var c := only[k]
			var plan := snapshot.plan(c, hour, places, routes)
			var at: Vector3 = plan["pos"]
			var here := not bool(plan["hidden"]) and not held.has(c)
			if here:
				var cell := Vector2i(floori(at.x / PLAYERS_M), floori(at.z / PLAYERS_M))
				if players_by.has(cell):
					at += CrowdAvoid.offset(at, players_by[cell])
				at += CrowdAvoid.cars_offset(at, cars)
			ats.append(at)
			seen.append(1 if here else 0)
			heads.append((plan.get("aim", Vector3.ZERO) as Vector3).normalized())
		parts[i] = [ats, seen, heads]
	_in_parts("crowd:part_of", work, tasks)
	var k := 0
	for part: Array in parts:
		var ats: PackedVector3Array = part[0]
		var seen: PackedByteArray = part[1]
		var heads: PackedVector3Array = part[2]
		for m in ats.size():
			var c := only[k]
			k += 1
			hidden[c] = 1 - seen[m]
			dir[c] = heads[m]
			pos[c] = ats[m]
	var eased := CrowdSeparation.offsets(pos, dir, hidden)
	var floors: CrowdFloors = routes.floors if routes != null else null
	for c in only:
		pos[c] += eased[c]
		if not cars.is_empty():
			pos[c] += CrowdAvoid.out_of_cars(pos[c], cars)
	if snapshot.ground != null:
		pos = snapshot.ground.stand(pos, hidden, only)
	for c in only:
		if floors != null and hidden[c] == 0:
			pos[c].y = maxf(pos[c].y, floors.height_at(pos[c]))
	return { "pos": pos, "hidden": hidden }


static func _positions(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, hour: float, players_local: Array,
		held: PackedInt32Array, around: Array, apart_m: float, cars: Array) -> Dictionary:
	var n := snapshot.drawn() if not places.is_empty() else 0
	var parts: Array = []
	var players_by := by_cell(players_local, apart_m)
	var around_by := by_cell(around, apart_m)
	var tasks := clampi(ceili(float(n) / PART), 1, MAX_PARTS)
	parts.resize(tasks)
	var work := func(i: int) -> void:
		parts[i] = _part(snapshot, places, routes, hour, players_by, around_by, apart_m, n * i / tasks, n * (i + 1) / tasks, cars)
	_in_parts("crowd:part", work, tasks)
	var pos := PackedVector3Array()
	var dir := PackedVector3Array()
	var face := PackedVector3Array()
	var hidden := PackedByteArray()
	var apart := PackedByteArray()
	var activity := PackedInt32Array()
	var aim := PackedVector3Array()
	var beat: Dictionary = {}
	for part: Array in parts:
		pos.append_array(part[0])
		dir.append_array(part[1])
		face.append_array(part[2])
		hidden.append_array(part[3])
		apart.append_array(part[4])
		activity.append_array(part[5])
		aim.append_array(part[6])
		beat.merge(part[7])
	for c in held:
		if c >= 0 and c < n:
			hidden[c] = 1
			apart[c] = 1
	var eased := CrowdSeparation.offsets(pos, dir, apart)
	var floors: CrowdFloors = routes.floors if routes != null else null
	for c in n:
		if apart[c] == 0:
			pos[c] += eased[c]
			if not cars.is_empty():
				pos[c] += CrowdAvoid.out_of_cars(pos[c], cars)
	if snapshot.ground != null:
		pos = snapshot.ground.stand(pos, hidden)
	for c in n:
		if apart[c] == 0 and floors != null:
			pos[c].y = maxf(pos[c].y, floors.height_at(pos[c]))
	return { "pos": pos, "hidden": hidden, "activity": activity, "dir": dir, "face": face, "aim": aim, "beat": beat }


## The citizens [param from] to [param to] (not included): [pos, dir, face, hidden, who is not to be eased apart, activity].
## Those not eased apart are given their floor here. Any thread, several at once when everybody's day is worked out.
static func _part(snapshot: CrowdSnapshot, places: Array, routes: CrowdRoutes, hour: float, players_by: Dictionary,
		around_by: Dictionary, apart_m: float, from: int, to: int, cars: Array) -> Array:
	var n := to - from
	var pos := PackedVector3Array()
	var dir := PackedVector3Array()
	var face := PackedVector3Array()
	var hidden := PackedByteArray()
	var apart := PackedByteArray()
	var activity := PackedInt32Array()
	pos.resize(n)
	dir.resize(n)
	face.resize(n)
	var aim := PackedVector3Array()
	aim.resize(n)
	var beat: Dictionary = {}  # citizen -> how far they are in a movement made once (0..1)
	hidden.resize(n)
	apart.resize(n)
	activity.resize(n)
	var floors: CrowdFloors = routes.floors if routes != null else null
	for i in n:
		var c := from + i
		var plan := snapshot.plan(c, hour, places, routes)
		var at: Vector3 = plan["pos"]
		var out_of_sight: bool = plan["hidden"]
		var cell := Vector2i(floori(at.x / apart_m), floori(at.z / apart_m))
		if not out_of_sight and players_by.has(cell):
			at += CrowdAvoid.offset(at, players_by[cell])
		if not out_of_sight and not cars.is_empty():
			at += CrowdAvoid.cars_offset(at, cars)
		hidden[i] = 1 if out_of_sight else 0
		activity[i] = int(plan["activity"])
		face[i] = plan.get("face", Vector3.ZERO)
		aim[i] = plan.get("aim", Vector3.ZERO)
		dir[i] = aim[i].normalized()
		if plan.has("beat"):
			beat[c] = plan["beat"]
		if not out_of_sight:
			var near := around_by.is_empty()
			for p: Vector3 in around_by.get(cell, []):
				if p.distance_squared_to(at) < apart_m * apart_m:
					near = true
					break
			if not near:
				apart[i] = 1
				if floors != null:
					at.y = maxf(at.y, floors.height_at(at))
		else:
			apart[i] = 1
		pos[i] = at
	return [pos, dir, face, hidden, apart, activity, aim, beat]
