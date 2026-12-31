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
## On the wire: {"v": 2, "parts": [zone names], "hp": [health 0..255 per part], "dents": [[part, x, y, z
## (cm, vehicle frame), dx, dy, dz (direction the metal was pushed, x127), radius (cm, across), depth (mm),
## angle (degrees, 0..179: the dent's long axis around the push, from CharpyDents.base_axis), aspect (%:
## its length over its width, 100 = round), scar (mm: the deepest it ever was)]...]}. Integers quantised by
## the server: every client decodes the same dent. Versions 1 (no angle, no aspect: round dents) and 2 (no
## scar: as deep as the dent) are still read.
##
## The scar is what a field repair leaves: the wrench takes the metal back out (the depth), not the paint
## scraped off nor the glass cracked around it (both drawn from the scar). A dent taken all the way out stays,
## 0 mm deep, as its scar; only a workshop's repair (repair, restore) clears it.
##
## Version 4 adds "sand": [percent, dx, dy, dz] -- how far the wind's sand wore the body (Charpy, layer 10:
## the paint dulled and pitted, the glass frosted), 0..100, and the side it came from (unit vector, vehicle
## frame, x127). Worn in real time by the weather (CharpyWeathering), never by a field repair; a workshop's
## repair clears it. Versions 1 to 3 read as no sand.
##
## Version 5 adds "frame": the shape the body was crushed into (CharpyFrame), there from the first blow strong enough to
## bend it (CharpyCrash). Such a blow leaves its dent flat, as a scar: the frame moves the metal, the scar takes the paint.
## Versions 1 to 4 read as a frame never bent.
##
## A blow of E joules pushes the metal in by E / crush force, capped at max_dent_m, and takes E /
## zone_energy_j of the zone's health. The crush force is crush_force_n for a contact REFERENCE_WIDTH_M
## wide, scaled by how wide the contact really was (the geometric mean of its two extents): a pole,
## touching along a narrow line, punches a deep narrow dent where a wall flattens a wide shallow one. The
## dent is as wide as the contact plus the metal dragged around it (more for a deeper dent, more again
## past the depth cap: a harder blow folds a wider piece of the body), and longer along the contact's long
## axis, or along the slide when the blow scraped more than it hit. With the defaults, the truck's front
## into a wall at 50 km/h (~130 kJ, crash-test bench) crumples ~0.5 m and loses ~45 % of its cab; at
## 8 km/h (~5 kJ) a 2 cm dent and 2 %; at 100 km/h (~600 kJ) 0.5 m deep but much wider, and the cab is
## gone.

const KEY := "damage"
const VERSION := 5
## Dents kept per vehicle: past it, the two closest of a part merge.
const MAX_DENTS := 16
## Numbers per dent on the wire (version 1: 9, version 2: 11).
const DENT_SIZE := 12
const DENT_SIZE_V1 := 9
const DENT_SIZE_V2 := 11
const FULL_HP := 255
## Widest dent (cm), merged ones included.
const MAX_RADIUS_CM := 150
## Contact width (m) at which a blow meets crush_force_n; the force scales with the real width, between
## WIDTH_SCALE_MIN and WIDTH_SCALE_MAX times.
const REFERENCE_WIDTH_M := 1.5
const WIDTH_SCALE_MIN := 0.25
const WIDTH_SCALE_MAX := 1.5
## A dent's half-width (m) = half the contact's + MIN_RADIUS_M + SPREAD_PER_DEPTH x its depth +
## SPREAD_PAST_CAP x the crush the depth cap held back.
const MIN_RADIUS_M := 0.2
const SPREAD_PER_DEPTH := 0.4
const SPREAD_PAST_CAP := 0.3
## Longest dent, as its length over its width (%).
const MAX_ASPECT_PCT := 400
## A blow whose slide is faster than this share of its closing speed is drawn as a scrape, along the slide.
const SCRAPE_RATIO := 0.5

## Mean force (N) a panel resists with while it crumples: dent depth = energy / this.
var crush_force_n: float = 260000.0
## Deepest dent (m), however hard the blow (a harder one widens it).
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
var _sand: float = 0.0  # 0..1, worn by the wind's sand (the wire keeps it to the percent)
var _sand_from: Vector3 = Vector3.ZERO  # the side it came from (unit, vehicle frame), weighted by what it wore
var _frame: CharpyFrame = null  # the shape the body was crushed into (null: never)
var _frame_wire: Dictionary = {}  # the same as it is sent


## SERVER: a blow of [param energy_j] J on [param zone] at [param local] (m, vehicle frame), the metal
## pushed along [param push] (vehicle frame, towards the inside). [param contact], all in the vehicle frame
## and optional: "major" / "minor" (m, the contact's extents), "axis" (unit vector along major), "slide"
## (m/s, the other body's velocity along the surface) and "closing_ms" (as CharpyWatch measures them).
## Without them the blow meets crush_force_n and leaves a round dent. [param framed]: the frame took this blow (bend), the
## dent is only its scar. Returns the dent depth (m), 0 = none.
func hit(zone: String, energy_j: float, local: Vector3, push: Vector3, contact: Dictionary = {}, framed: bool = false) -> float:
	if energy_j <= 0.0:
		return 0.0
	var part := wear(zone, energy_j)
	var major := float(contact.get("major", 0.0))
	var minor := float(contact.get("minor", 0.0))
	var width := sqrt(maxf(major, 0.05) * maxf(minor, 0.05)) if contact.has("major") else REFERENCE_WIDTH_M
	var force := crush_force_n * clampf(width / REFERENCE_WIDTH_M, WIDTH_SCALE_MIN, WIDTH_SCALE_MAX)
	var crush := energy_j / maxf(force, 1.0)
	var depth := minf(crush, max_dent_m)
	if depth < min_dent_m:
		return 0.0
	var spread := MIN_RADIUS_M + SPREAD_PER_DEPTH * depth + SPREAD_PAST_CAP * (crush - depth)
	var max_r := MAX_RADIUS_CM / 100.0
	var across := minf(0.5 * minor + spread, max_r)
	var along := minf(maxf(0.5 * major + spread, across), max_r * MAX_ASPECT_PCT / 100.0)
	var axis: Vector3 = contact.get("axis", Vector3.ZERO)
	var slide: Vector3 = contact.get("slide", Vector3.ZERO)
	var closing := maxf(float(contact.get("closing_ms", 0.0)), 0.1)
	if slide.length() > SCRAPE_RATIO * closing:  # it scraped along more than it hit: drawn along the slide
		axis = slide.normalized()
		along = minf(maxf(along, across * (1.0 + slide.length() / closing)), across * MAX_ASPECT_PCT / 100.0)
	var dir := push.normalized() if push.length_squared() > 1e-8 else Vector3.ZERO
	var dent := _quantise(part, local, dir, across, depth, axis, along / across)
	if framed:
		dent[8] = 0
	var near := _dent_within(dent, 0.5)
	if near >= 0:
		_dents[near] = _merge(_dents[near], dent)
	else:
		_dents.append(dent)
		if _dents.size() > MAX_DENTS:
			_merge_closest()
	return depth


## SERVER: a blow crushed the body into [param shape].
func bend(shape: CharpyFrame) -> void:
	_set_frame(shape)
	_touched = true
	changes += 1


## The shape the body was crushed into, or null when nothing ever bent it.
func frame() -> CharpyFrame:
	return _frame


func _set_frame(shape: CharpyFrame) -> void:
	_frame = shape
	_frame_wire = shape.to_wire() if shape != null else {}


## SERVER: [param energy_j] J taken by [param zone]'s health alone, no dent (a wheel, a part with no
## metal of its own to dent). Returns the zone's part index.
func wear(zone: String, energy_j: float) -> int:
	var part := _part_index(zone)
	if energy_j <= 0.0:
		return part
	var loss := roundi(FULL_HP * energy_j / maxf(zone_energy_j, 1.0))
	_hp[part] = maxi(_hp[part] - maxi(loss, 1), 0)
	_touched = true
	changes += 1
	return part


## SERVER: as new (an admin's "repair", a workshop): every zone at full health, no dent.
func repair() -> void:
	_parts = PackedStringArray()
	_hp = PackedInt32Array()
	_dents.clear()
	_set_frame(null)
	_sand = 0.0
	_sand_from = Vector3.ZERO
	_touched = true
	changes += 1


## SERVER: the wind's sand wore [param amount] (0..1 of a body worn out) more, blowing from [param from_side]
## (unit vector, vehicle frame: the side it hit). Returns whether what the clients see changed (a new
## percent, or a new side): only then is the key sent again.
func sandblast(amount: float, from_side: Vector3) -> bool:
	if amount <= 0.0 or _sand >= 1.0:
		return false
	var before := _sand_value()
	var side := from_side.normalized() if from_side.length_squared() > 1e-8 else Vector3.ZERO
	_sand_from = (_sand_from * _sand + side * amount).normalized() if _sand + amount > 0.0 else side
	_sand = minf(_sand + amount, 1.0)
	if _sand_value() == before:
		return false
	_touched = true
	changes += 1
	return true


## How far the wind's sand wore the body, 0..1 (to the percent, as every client has it).
func sand() -> float:
	return _sand_value()[0] / 100.0


## The side the wind's sand came from (unit vector, vehicle frame; ZERO with no sand).
func sand_from() -> Vector3:
	var v := _sand_value()
	return Vector3(v[1], v[2], v[3]) / 127.0 if v[0] > 0 else Vector3.ZERO


func _sand_value() -> Array:
	var percent := roundi(_sand * 100.0)
	if percent == 0:
		return [0, 0, 0, 0]  # nothing to see: no side either
	var d := (_sand_from * 127.0).round()
	return [percent, int(d.x), int(d.y), int(d.z)]


## SERVER: one stroke of a field repair (Charpy, layer 9) on [param zone] at [param local] (m, vehicle frame):
## the zone's health back up by [param health_step] (0..1), never past [param ceiling] (a field repair is
## not a new part); the dent nearest [param local], if it is within [param reach_m] of its edge, less deep
## by [param dent_step_m] (m), flat once shallower than min_dent_m -- its scar stays (the paint is not
## mended). The frame bent there is straightened as much, over a reach_m wider. Returns whether anything changed.
func mend(zone: String, local: Vector3, health_step: float, ceiling: float, dent_step_m: float,
		reach_m: float) -> bool:
	var changed := false
	var part := _parts.find(zone)
	if part >= 0 and _hp[part] < roundi(FULL_HP * ceiling):
		_hp[part] = mini(_hp[part] + roundi(FULL_HP * health_step), roundi(FULL_HP * ceiling))
		changed = true
	var nearest := -1
	var nearest_gap := INF
	for i in _dents.size():
		var d := _dents[i]
		var gap := local.distance_to(Vector3(d[1], d[2], d[3]) / 100.0) - d[7] / 100.0
		if d[8] > 0 and gap <= reach_m and gap < nearest_gap:  # a flat one (a scar) has nothing to mend
			nearest_gap = gap
			nearest = i
	if nearest >= 0:
		var dent := _dents[nearest]  # a packed array: a copy, written back
		dent[8] -= roundi(dent_step_m * 1000.0)
		if dent[8] < roundi(min_dent_m * 1000.0):
			dent[8] = 0  # flat: the scar is what is left
		_dents[nearest] = dent
		changed = true
	if _frame != null:
		var rest := _frame.rest_of(local)
		var gone := _frame.at(rest).length()
		if gone > min_dent_m:
			_set_frame(_frame.straightened(rest, 2.0 * reach_m, clampf(dent_step_m / gone, 0.0, 1.0)))
			changed = true
	if changed:
		_touched = true
		changes += 1
	return changed


## SERVER: [param zone] as new, its dents gone (a part replaced: a wheel refitted).
func restore(zone: String) -> void:
	var part := _parts.find(zone)
	if part < 0:
		return
	_hp[part] = FULL_HP
	for i in range(_dents.size() - 1, -1, -1):
		if _dents[i][0] == part:
			_dents.remove_at(i)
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
	return not _dents.is_empty() or _frame != null or _sand_value()[0] > 0 			or Array(_hp).any(func(hp: int) -> bool: return hp < FULL_HP)


## The dents, decoded: {zone, position (m, vehicle frame), push (unit vector), radius (m), depth (m)}.
func dents() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d in _dents:
		var push := Vector3(d[4], d[5], d[6]) / 127.0
		var base := CharpyDents.base_axis(push)
		var angle := deg_to_rad(d[9])
		out.append({"zone": _parts[d[0]] if d[0] < _parts.size() else "",
				"position": Vector3(d[1], d[2], d[3]) / 100.0, "push": push,
				"radius": d[7] / 100.0, "depth": d[8] / 1000.0,
				"axis": base[0] * cos(angle) + base[1] * sin(angle), "aspect": d[10] / 100.0,
				"scar": maxi(d[11], d[8]) / 1000.0})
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
	var version := int(value.get("v", 0))
	if version < 1 or version > VERSION or not (value.get("parts") is Array) or not (value.get("hp") is Array) \
			or not (value.get("dents") is Array) or (value.parts as Array).size() != (value.hp as Array).size():
		return
	var size := DENT_SIZE if version >= 3 else (DENT_SIZE_V2 if version == 2 else DENT_SIZE_V1)
	var parts := PackedStringArray()
	var hp := PackedInt32Array()
	for i in (value.parts as Array).size():
		parts.append(str(value.parts[i]))
		hp.append(clampi(int(value.hp[i]), 0, FULL_HP))  # ints come back as floats from the JSON
	var dents_in: Array[PackedInt32Array] = []
	for raw: Variant in value.dents:
		if not (raw is Array) or (raw as Array).size() != size or int(raw[0]) >= parts.size():
			continue
		var d := PackedInt32Array()
		for n: Variant in raw:
			d.append(int(n))
		if size == DENT_SIZE_V1:
			d.append_array(PackedInt32Array([0, 100]))  # a version-1 dent: round
		if size != DENT_SIZE:
			d.append(d[8])  # before the scar: as deep as the dent
		dents_in.append(d)
	var sand_in: Array = [0, 0, 0, 0]
	if value.get("sand") is Array and (value.sand as Array).size() == 4:
		sand_in = [clampi(int(value.sand[0]), 0, 100), int(value.sand[1]), int(value.sand[2]), int(value.sand[3])]
	var frame_in: Dictionary = value.frame if value.get("frame") is Dictionary else {}
	var same_frame: bool = frame_in.get("d", "") == _frame_wire.get("d", "")
	if _touched and parts == _parts and hp == _hp and dents_in == _dents and sand_in == _sand_value() and same_frame:
		return
	if not same_frame:
		_set_frame(CharpyFrame.from_wire(frame_in))
	_parts = parts
	_hp = hp
	_dents = dents_in
	_sand = sand_in[0] / 100.0
	_sand_from = Vector3(sand_in[1], sand_in[2], sand_in[3]) / 127.0
	_touched = true
	changes += 1
	_sent = _value()


func _value() -> Dictionary:
	var dents_out: Array = []
	for d in _dents:
		dents_out.append(Array(d))
	var value := {"v": VERSION, "parts": Array(_parts), "hp": Array(_hp), "dents": dents_out, "sand": _sand_value()}
	if _frame != null:
		value["frame"] = _frame_wire
	return value


func _part_index(zone: String) -> int:
	var i := _parts.find(zone)
	if i < 0:
		_parts.append(zone)
		_hp.append(FULL_HP)
		i = _parts.size() - 1
	return i


## One dent as integers. Its long [param axis] is written as an angle around the QUANTISED push, from
## CharpyDents.base_axis of it: the clients decode it from the same integers.
static func _quantise(part: int, local: Vector3, dir: Vector3, radius: float, depth: float,
		axis: Vector3 = Vector3.ZERO, aspect: float = 1.0) -> PackedInt32Array:
	var d := PackedInt32Array([part, roundi(local.x * 100.0), roundi(local.y * 100.0), roundi(local.z * 100.0),
			roundi(dir.x * 127.0), roundi(dir.y * 127.0), roundi(dir.z * 127.0), roundi(radius * 100.0),
			roundi(depth * 1000.0), 0, clampi(roundi(aspect * 100.0), 100, MAX_ASPECT_PCT), roundi(depth * 1000.0)])
	var base := CharpyDents.base_axis(Vector3(d[4], d[5], d[6]) / 127.0)
	if axis.length_squared() > 1e-8 and d[10] > 100:
		d[9] = posmod(roundi(rad_to_deg(atan2(axis.dot(base[1]), axis.dot(base[0])))), 180)
	return d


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
## to max_dent_m), wide enough to cover both (up to MAX_RADIUS_CM), shaped like the deeper one. A blow [param b]
## landing INSIDE dent [param a] deepens it where it is: its centre stays, and with it the outline and the marks
## drawn from it (CharpyDents' phases), which would otherwise jump at every blow on the same spot.
func _merge(a: PackedInt32Array, b: PackedInt32Array) -> PackedInt32Array:
	var wa := float(maxi(a[8], 1))
	var wb := float(maxi(b[8], 1))
	var out := PackedInt32Array(a)
	if _gap_cm(a, b) > a[7]:
		for k in range(1, 4):
			out[k] = roundi((a[k] * wa + b[k] * wb) / (wa + wb))
	var dir := (Vector3(a[4], a[5], a[6]) * wa + Vector3(b[4], b[5], b[6]) * wb).normalized() * 127.0
	out[4] = roundi(dir.x)
	out[5] = roundi(dir.y)
	out[6] = roundi(dir.z)
	out[7] = mini(maxi(maxi(a[7], b[7]), roundi(_gap_cm(a, b) * 0.5) + mini(a[7], b[7])), MAX_RADIUS_CM)
	out[8] = mini(maxi(a[8], b[8]) + roundi(mini(a[8], b[8]) * 0.5), roundi(max_dent_m * 1000.0))
	if b[8] > a[8]:
		out[9] = b[9]
		out[10] = b[10]
	out[11] = maxi(maxi(a[11], b[11]), out[8])
	return out


static func _gap_cm(a: PackedInt32Array, b: PackedInt32Array) -> float:
	return Vector3(a[1] - b[1], a[2] - b[2], a[3] - b[3]).length()
