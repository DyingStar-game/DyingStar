extends "res://scenes/planet/nova/nova_crash_plain.gd"
## A ship that comes down in a forest: it opens the crowns, breaks what stands in its way and stops far sooner than in the open, at
## the end of a trench dug for real. Its engines stay behind, against a trunk. All is damp there: no fire runs through the
## undergrowth, the broken wood burns here and there along the gap, and its white smoke hangs under the crowns.
## Its way is nova_crash.gd's (SPEED, SLOPE, SLIDE_M), what it digs and throws nova_crash_plain.gd's.

## Where the engines come off (m from the touch-down).
const ENGINES_M := 64.0
## The trench goes on that far under the nose (m).
const NOSE_ON_M := 22.0
## Fires in the broken wood: how many metres of the way for one, how long they take to grow and to die (s).
const FIRE_EACH_M := 15.0
const FIRE_GROWS_S := 6.0
const FIRE_LASTS_S := 110.0
const BRAKE_FOREST := SPEED * SPEED / (2.0 * SLIDE_M)
## The trunks on its way hit it in rows this deep (m): what stands there comes at once.
const ROW_M := 15.0
## Half the width of what its nose meets (m). Wood is far weaker across its grain, where a trunk is hit, than along it.
const FACE_M := 5.6
const ACROSS_GRAIN := 0.15
## The length of a trunk that its face carries along (m): the rest breaks off. All of them together take no more than this share of
## its speed, whatever stands there: its way says how it slows down.
const CARRIED_M := 4.5
const TRUNKS_TAKE := 0.12

var _spots: Array[Dictionary] = []  # {at, size, born (s)}: the wood that burns
var _next_spot := 45.0
var _embers: OmniLight3D


func _init() -> void:
	again_m = 0.0
	stop_m = SLIDE_M
	slide_speed = SPEED
	brake = BRAKE_FOREST
	hits = [[0.0, 1.0]]
	engines_off_m = ENGINES_M
	roll_speed = 58.0
	roll_s = 2.6
	roll_aside_m = -15.0
	leaps = PackedFloat32Array([0.9, 0.6, 0.35])
	soil = Color(0.38, 0.28, 0.19)
	dust = Color(0.20, 0.15, 0.105)
	litter = Color(0.20, 0.17, 0.08)
	dust_a_m = 3.5
	heaps_take = 0.1
	brushes = 1.0
	haze_puffs = 1800


func _start_m() -> float:
	return FROM_M


func _belly_at(s: float) -> float:
	return belly(s)


func _time_of(s: float) -> float:
	return time_at(s)


func _way_of(t: float) -> float:
	return way_at(t)


func _stop_m() -> float:
	return SLIDE_M


func _half_m() -> float:
	return HALF_M


## Its nose breaks the trees, well ahead of its middle: they never stand through the hull.
func _felled_from(s: float) -> float:
	return s - 0.9 * NOSE_M


## Besides the ground and the earth, the trunks that really stand on its way (the game's own colliders of them), a row at a time.
func _blows() -> Array[Dictionary]:
	var out := super()
	var rows := {}
	for trunk in _trunks_ahead():
		var row := int(trunk.y / ROW_M)
		if not rows.has(row):
			rows[row] = PackedVector3Array()
		rows[row].append(trunk)
	var wood := CharpyMaterial.of_family(&"vegetation")
	var taken := 0.0  # kg m/s
	var laid: Array[Dictionary] = []
	for row: int in rows:
		var trunks: PackedVector3Array = rows[row]
		var first := INF
		var kg := 0.0
		for q in trunks:
			first = minf(first, q.y)
			kg += wood.density_kg_m3 * PI * q.z * q.z * CARRIED_M
		var t := _time_of(maxf(first - NOSE_M, 0.0))
		taken += kg * SPEED * sqrt(1.0 - clampf((first - NOSE_M) / SLIDE_M, 0.0, 1.0))
		laid.append(_ahead_blow(t, kg, wood.crush_pa() * ACROSS_GRAIN, func(x: float, _y: float) -> float:
			var near := INF
			for q in trunks:
				if absf(x - q.x) <= maxf(q.z, 0.3):
					near = minf(near, q.y - first)
			return near))
	for blow in laid:
		blow.mass *= minf(1.0, TRUNKS_TAKE * Wreck.MASS_KG * SPEED / taken)
	return out + laid


## The trunks its nose will meet: how far right of its way, how far along it (m), how thick (m, half its width).
func _trunks_ahead() -> PackedVector3Array:
	var out := PackedVector3Array()
	var inv := transform.affine_inverse()
	var way := AABB(Vector3(-FACE_M, -40.0, -SLIDE_M - NOSE_M), Vector3(2.0 * FACE_M, 80.0, SLIDE_M + NOSE_M))
	for node in get_tree().get_nodes_in_group(Rocks.GROUP):
		for one: Array in Rocks.pieces_near(node as StaticBody3D, [_scar] as Array[Dictionary]):
			var piece: StaticBody3D = one[0]
			var feet: PackedVector3Array = one[2]
			var owners := piece.get_shape_owners()
			for i in mini(feet.size(), owners.size()):
				var at: Vector3 = inv * ((one[1] as Vector3) + feet[i])
				if way.has_point(at):
					var thick := piece.shape_owner_get_transform(owners[i]).basis.get_scale().x * _half_wide(piece.shape_owner_get_shape(owners[i], 0))
					out.append(Vector3(at.x, -at.z, thick))
	return out


static func _half_wide(shape: Shape3D) -> float:
	if shape is CylinderShape3D or shape is CapsuleShape3D:
		return shape.radius
	return 0.3


## The undergrowth is too damp for a fire to run.
func _scar_more() -> Dictionary:
	return {}


func _stops() -> PackedFloat32Array:
	return PackedFloat32Array([0.0, SLIDE_M])


func _dig(s: float) -> float:
	var over := _spans()
	return smoothstep(over.z - 2.0, over.z + 12.0, s) * (1.0 - smoothstep(over.w - 9.0, over.w + 2.0, s))


## One digging only: the first touch is put out of the way.
func _spans() -> Vector4:
	return Vector4(-1.0e5, -0.9e5, 0.0, SLIDE_M + NOSE_ON_M)


func _lay_bits() -> bool:
	super()
	_lay_leaves()
	return true


func _lay_ship() -> bool:
	super()
	_embers = OmniLight3D.new()
	_embers.light_color = Color(1.0, 0.45, 0.14)
	_embers.omni_range = 38.0
	_embers.light_energy = 0.0
	_embers.position = Vector3(0.0, 5.5, 0.0)
	_engines.add_child(_embers)
	return true


func _pose(t: float) -> Transform3D:
	var s := way_at(t)
	var slid := clampf(s / SLIDE_M, 0.0, 1.0)
	var shake := (1.0 - slid) * smoothstep(-180.0, 0.0, s)
	var pitch := -atan(SLOPE) * (1.0 - smoothstep(-60.0, 25.0, s)) + shake * 0.025 * sin(t * 17.0)
	var roll := shake * 0.07 * sin(t * 6.1) + 0.14 * smoothstep(0.3, 1.0, slid)
	var yaw := 0.24 * slid * slid * (3.0 - 2.0 * slid)
	var y := _bed(s) + belly(s) + BELLY_M - 0.75 * DEEP_M * _dig(s) + shake * 0.25 * sin(t * 11.0)
	return Transform3D(Basis.from_euler(Vector3(pitch, yaw, roll)), Vector3(0.0, y, -s))


## It goes through the crowns and the trunks; what it leaves broken behind it takes fire.
func _more(from: float, ran: float) -> void:
	_break_trees(from, ran, belly(_s), ran / maxf(get_process_delta_time(), 1e-4))
	while _next_spot < _s and _next_spot < SLIDE_M:
		var side := 1.0 if _rng.randf() < 0.5 else -1.0
		var x := side * _rng.randf_range(7.5, 19.0)
		_spots.append({"at": Vector3(x, _under(x, _next_spot) + 0.6, -_next_spot), "size": _rng.randf_range(0.5, 1.5),
				"born": _t + _rng.randf() * 4.0})
		_next_spot += FIRE_EACH_M * _rng.randf_range(0.5, 1.5)


func _after(t: float) -> void:
	_settle(t)
	var step := get_process_delta_time()
	for spot in _spots:
		var age := t - float(spot.born)
		var alive := smoothstep(0.0, FIRE_GROWS_S, age) * (1.0 - smoothstep(0.55 * FIRE_LASTS_S, FIRE_LASTS_S, age))
		if alive <= 0.0:
			continue
		var size: float = float(spot.size) * (0.4 + 0.6 * alive)
		for i in _owed("wood", 13.0 * step * alive):
			var by := Vector3(_rng.randf_range(-1.4, 1.4), _rng.randf_range(-0.3, 0.5), _rng.randf_range(-1.4, 1.4)) * size
			_puff(_flames, spot.at + by, Vector3(by.x * -0.4, _rng.randf_range(1.0, 3.2), by.z * -0.4), Color(0.12, 0.10, 0.08, 0.8),
					_rng.randf_range(0.35, 1.2) * size)
		for i in _owed("damp", 4.5 * step * alive):
			_puff(_haze, spot.at + Vector3(0.0, 1.5 * size, 0.0),
					Vector3(_rng.randf_range(-0.6, 0.6), _rng.randf_range(1.8, 3.4), _rng.randf_range(-0.6, 0.6)),
					Color(0.46, 0.46, 0.45, 0.42), _rng.randf_range(1.0, 1.9) * size)
	var off := t - time_at(ENGINES_M)
	_embers.light_energy = (0.8 + 0.2 * sin(t * 19.0) * sin(t * 7.3)) * 2.2 * smoothstep(0.0, 1.0, off) * (1.0 - smoothstep(150.0, 260.0, off))
