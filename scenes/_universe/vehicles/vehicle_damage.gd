class_name VehicleDamage
extends VehicleNetPart
## Charpy, layer 3 (state): what the blows did to the vehicle, written by the server alone and kept until a
## repair. The health of each zone (a col_* collision zone: cab, bed...) and at most MAX_DENTS dents.
##
## The health is the truth, the dents are the visual memory: no game rule reads the dents, so merging two
## of them never changes the game. Both live in the one "damage" key, sent whole (the persistence service
## keeps the last value it got), absent while the vehicle was never hit, and cleared together by a repair.
## Replicated as STATE (a player coming into range sees the dents), unlike the blows themselves
## (VehicleImpacts, an event).
##
## On the wire: {"v": 1, "parts": [zone names], "hp": [health 0..255 per part], "dents": [[part, x, y, z
## (cm, vehicle frame), dx, dy, dz (direction the metal was pushed, x127), radius (cm), depth (mm)]...]}.
## Integers quantised by the server: every client decodes the same dent.
##
## A blow of E joules pushes the metal in by E / crush_force_n (the mean force the panel resists with while
## it crumples), capped at max_dent_m, and takes E / zone_energy_j of the zone's health. With the defaults,
## the truck into a wall at 50 km/h (~130 kJ, crash-test bench) crumples ~0.5 m and loses ~45 % of its cab;
## at 8 km/h (~5 kJ) a 2 cm dent and 2 %.

const KEY := "damage"
const VERSION := 1
## Dents kept per vehicle: past it, the two closest of a part merge.
const MAX_DENTS := 16
## Numbers per dent on the wire.
const DENT_SIZE := 9
const FULL_HP := 255
## Widest dent (cm), merged ones included.
const MAX_RADIUS_CM := 120

## Mean force (N) a panel resists with while it crumples: dent depth = energy / this.
var crush_force_n: float = 260000.0
## Deepest dent (m), however hard the blow.
var max_dent_m: float = 0.5
## Energy (J) that takes a zone from full health to none.
var zone_energy_j: float = 300000.0
## A blow pushing the metal in by less than this (m) leaves no dent (the health still drops).
var min_dent_m: float = 0.003

## Bumped whenever the damage changes (a blow, a repair, a value received): who draws it redraws then.
var changes: int = 0

var _parts: PackedStringArray = PackedStringArray()
var _hp: PackedInt32Array = PackedInt32Array()
var _dents: Array[PackedInt32Array] = []
var _touched: bool = false  # hit or repaired since spawned: from then on the key is always sent
var _sent: Variant = null


## SERVER: a blow of [param energy_j] J on [param zone] at [param local] (m, vehicle frame), the metal
## pushed along [param push] (vehicle frame, towards the inside). Returns the dent depth (m), 0 = none.
func hit(zone: String, energy_j: float, local: Vector3, push: Vector3) -> float:
	if energy_j <= 0.0:
		return 0.0
	var part := _part_index(zone)
	var loss := roundi(FULL_HP * energy_j / maxf(zone_energy_j, 1.0))
	_hp[part] = maxi(_hp[part] - maxi(loss, 1), 0)
	_touched = true
	changes += 1
	var depth := minf(energy_j / maxf(crush_force_n, 1.0), max_dent_m)
	if depth < min_dent_m:
		return 0.0
	var radius := clampf(0.2 + 1.5 * depth, 0.2, 0.9)
	var dir := push.normalized() if push.length_squared() > 1e-8 else Vector3.ZERO
	var dent := _quantise(part, local, dir, radius, depth)
	var near := _dent_within(dent, 0.5)
	if near >= 0:
		_dents[near] = _merge(_dents[near], dent)
	else:
		_dents.append(dent)
		if _dents.size() > MAX_DENTS:
			_merge_closest()
	return depth


## SERVER: as new (an admin's "repair", a workshop): every zone at full health, no dent.
func repair() -> void:
	_parts = PackedStringArray()
	_hp = PackedInt32Array()
	_dents.clear()
	_touched = true
	changes += 1


## Health of [param zone], 0..1 (1 = never hit).
func health(zone: String) -> float:
	var i := _parts.find(zone)
	return 1.0 if i < 0 else float(_hp[i]) / FULL_HP


## The zones hit since the last repair, in the order they were first hit.
func zones() -> PackedStringArray:
	return _parts


## Whether the vehicle carries any damage.
func is_damaged() -> bool:
	return not _dents.is_empty() or Array(_hp).any(func(hp: int) -> bool: return hp < FULL_HP)


## The dents, decoded: {zone, position (m, vehicle frame), push (unit vector), radius (m), depth (m)}.
func dents() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d in _dents:
		out.append({"zone": _parts[d[0]] if d[0] < _parts.size() else "",
				"position": Vector3(d[1], d[2], d[3]) / 100.0,
				"push": Vector3(d[4], d[5], d[6]) / 127.0,
				"radius": d[7] / 100.0, "depth": d[8] / 1000.0})
	return out


func write_changes(data: Dictionary) -> void:
	if not _touched:
		return  # never hit: no key, nothing to store or send
	var value := _value()
	if _sent != null and _sent == value:
		return
	data[KEY] = value
	_sent = value.duplicate(true)


func forget_sent() -> void:
	_sent = null


## Both sides: the client shows what it got; the server, rebuilt from the database, carries on from it.
## A value it cannot read (another version, malformed) is left alone: better no dents than wrong ones.
## The same value again (a snapshot resent) changes nothing: whoever draws the dents does not redraw.
func read(data: Dictionary) -> void:
	if not data.has(KEY) or not (data[KEY] is Dictionary):
		return
	var value: Dictionary = data[KEY]
	if int(value.get("v", 0)) != VERSION or not (value.get("parts") is Array) or not (value.get("hp") is Array) \
			or not (value.get("dents") is Array) or (value.parts as Array).size() != (value.hp as Array).size():
		return
	var parts := PackedStringArray()
	var hp := PackedInt32Array()
	for i in (value.parts as Array).size():
		parts.append(str(value.parts[i]))
		hp.append(clampi(int(value.hp[i]), 0, FULL_HP))  # ints come back as floats from the JSON
	var dents_in: Array[PackedInt32Array] = []
	for raw: Variant in value.dents:
		if not (raw is Array) or (raw as Array).size() != DENT_SIZE or int(raw[0]) >= parts.size():
			continue
		var d := PackedInt32Array()
		for n: Variant in raw:
			d.append(int(n))
		dents_in.append(d)
	if _touched and parts == _parts and hp == _hp and dents_in == _dents:
		return
	_parts = parts
	_hp = hp
	_dents = dents_in
	_touched = true
	changes += 1
	_sent = _value()


func _value() -> Dictionary:
	var dents_out: Array = []
	for d in _dents:
		dents_out.append(Array(d))
	return {"v": VERSION, "parts": Array(_parts), "hp": Array(_hp), "dents": dents_out}


func _part_index(zone: String) -> int:
	var i := _parts.find(zone)
	if i < 0:
		_parts.append(zone)
		_hp.append(FULL_HP)
		i = _parts.size() - 1
	return i


static func _quantise(part: int, local: Vector3, dir: Vector3, radius: float, depth: float) -> PackedInt32Array:
	return PackedInt32Array([part, roundi(local.x * 100.0), roundi(local.y * 100.0), roundi(local.z * 100.0),
			roundi(dir.x * 127.0), roundi(dir.y * 127.0), roundi(dir.z * 127.0), roundi(radius * 100.0),
			roundi(depth * 1000.0)])


## Index of a dent of the same part whose centre is within [param share] of its radius from [param dent]'s
## (a second blow on the same spot deepens it), or -1.
func _dent_within(dent: PackedInt32Array, share: float) -> int:
	for i in _dents.size():
		var d := _dents[i]
		if d[0] == dent[0] and _gap_cm(d, dent) < share * maxi(d[7], dent[7]):
			return i
	return -1


## Merge the two closest dents of a part into one.
func _merge_closest() -> void:
	var best := [-1, -1]
	var best_gap := INF
	for i in _dents.size():
		for j in range(i + 1, _dents.size()):
			if _dents[i][0] == _dents[j][0] and _gap_cm(_dents[i], _dents[j]) < best_gap:
				best_gap = _gap_cm(_dents[i], _dents[j])
				best = [i, j]
	if best[0] < 0:
		_dents.remove_at(0)  # every dent on its own part: the oldest goes (it is only the visual memory)
		return
	_dents[best[0]] = _merge(_dents[best[0]], _dents[best[1]])
	_dents.remove_at(best[1])


## One dent from [param a] and [param b]: centre and direction weighted by depth, deeper than either (up
## to max_dent_m), wide enough to cover both (up to MAX_RADIUS_CM).
func _merge(a: PackedInt32Array, b: PackedInt32Array) -> PackedInt32Array:
	var wa := float(maxi(a[8], 1))
	var wb := float(maxi(b[8], 1))
	var out := PackedInt32Array(a)
	for k in range(1, 4):
		out[k] = roundi((a[k] * wa + b[k] * wb) / (wa + wb))
	var dir := (Vector3(a[4], a[5], a[6]) * wa + Vector3(b[4], b[5], b[6]) * wb).normalized() * 127.0
	out[4] = roundi(dir.x)
	out[5] = roundi(dir.y)
	out[6] = roundi(dir.z)
	out[7] = mini(maxi(maxi(a[7], b[7]), roundi(_gap_cm(a, b) * 0.5) + mini(a[7], b[7])), MAX_RADIUS_CM)
	out[8] = mini(maxi(a[8], b[8]) + roundi(mini(a[8], b[8]) * 0.5), roundi(max_dent_m * 1000.0))
	return out


static func _gap_cm(a: PackedInt32Array, b: PackedInt32Array) -> float:
	return Vector3(a[1] - b[1], a[2] - b[2], a[3] - b[3]).length()
