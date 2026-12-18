extends Camera3D
## The intro's opening shot: from outside, behind the shuttle and to its right as it heads for the planet, the
## camera glides along its flank, in through the first window on the right and into the passenger's eyes,
## where the player takes over. Keyed in the shuttle's frame (the shuttle stands still for the physics, the
## universe moves around it), so the shot is the same at any speed of the way.
##
## The path goes through each key at its time, its speed smooth from one key to the next (a cubic Hermite
## curve whose tangents come from the neighbouring keys); the aim follows a curve of its own, and the lens
## stays a long one outside (a wide lens stretched the planet at the frame's edge) and widens to the player's
## from the window on. The hull's rush is heard as the shot passes closest to it.
##
## The sun shines from behind the shuttle there, its flank only grazed: the planet ahead, bright and huge,
## lights it too (planetshine), on the hull alone (its own render layer: no light enters the cabin) and
## while the shot lasts.

## [seconds from the start, where the camera is, what it looks at] (shuttle frame: nose towards -Z, cabin
## floor at y = 0, first right window from z -23.3 to -21.3, its glass at x 4.2): the side the sun lights at
## the start of the way (it shines from behind, right and above). It goes through that window's back end,
## the nearest to the passenger seated just behind it. The last key, their eyes, is given by begin().
const KEYS: Array = [
	[0.0, Vector3(36.0, 12.0, 82.0), Vector3(1.0, 1.0, -18.0)],
	[6.5, Vector3(19.0, 6.5, 32.0), Vector3(2.5, 2.0, -24.0)],
	[12.0, Vector3(10.5, 2.7, -9.0), Vector3(4.2, 1.7, -23.0)],
	[15.0, Vector3(7.2, 1.45, -21.9), Vector3(0.0, 1.35, -22.6)],
	[16.6, Vector3(4.25, 1.3, -21.8), Vector3(-2.0, 1.3, -23.4)],
]
## From the last outside key to the eyes (s).
const INTO_EYES_S := 2.2
## The lens at the start (degrees of vertical field of view): a long one, the shuttle against the planet.
const FOV_START_DEG := 36.0
## The key from which the lens starts widening (its index in KEYS: the one outside the window).
const WIDEN_FROM_KEY := 3
## Within this distance of the eyes the passenger's head is hidden, as in first person (m).
const HEAD_HIDE_M := 0.45
## The planetshine: where it comes from (shuttle frame, towards the light: ahead, the right, a little above),
## its energy and colour (the planet's sand), and the render layer the hull is put on for it alone.
const PLANETSHINE_FROM := Vector3(0.55, 0.35, -0.75)
const PLANETSHINE_ENERGY := 0.9
const PLANETSHINE_COLOUR := Color(1.0, 0.93, 0.82)
const HULL_LAYER := 1 << 19
const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")
## The rush of the hull going by: when the shot is closest to the hull for its speed (s into the shot, the
## key at 12 s), and when the sound is loudest (s into the file), so the two meet.
const WHOOSH := "res://assets/_universe/audio/sfx/vehicles/spaceship/ship-fly-by.ogg"
const WHOOSH_PASS_S := 12.0
const WHOOSH_PEAK_S := 1.7
const WHOOSH_DB := -6.0

var _times: PackedFloat64Array = []
var _spots: PackedVector3Array = []
var _aims: PackedVector3Array = []
var _end_fov: float = 70.0
var _end_basis: Basis = Basis.IDENTITY
var _age: float = 0.0
var _planetshine: DirectionalLight3D = null


## Starts the shot towards [param eyes] (shuttle frame) with the lens [param fov_deg] there.
func begin(eyes: Transform3D, fov_deg: float) -> void:
	_times.clear()
	_spots.clear()
	_aims.clear()
	for key: Array in KEYS:
		_times.append(float(key[0]))
		_spots.append(key[1])
		_aims.append(key[2])
	_times.append(float(KEYS[KEYS.size() - 1][0]) + INTO_EYES_S)
	_spots.append(eyes.origin)
	_aims.append(eyes.origin - eyes.basis.z * 4.0)
	_end_fov = fov_deg
	_end_basis = eyes.basis
	near = 0.03
	far = 1e13  # the walker's: the planet and the star stay in view
	_light_hull()
	show_at(0.0)


func _exit_tree() -> void:
	if is_instance_valid(_planetshine):
		_planetshine.queue_free()


## The planet's light on the hull: a light of its own, on the hull's render layer only.
func _light_hull() -> void:
	var shuttle := get_parent() as Node3D
	if shuttle == null or _planetshine != null:
		return
	for mesh: MeshInstance3D in CabinScript.parts_of(shuttle, CabinScript.HULL_PARTS):
		mesh.layers |= HULL_LAYER
	_planetshine = DirectionalLight3D.new()
	_planetshine.name = "Planetshine"
	_planetshine.light_cull_mask = HULL_LAYER
	_planetshine.light_energy = PLANETSHINE_ENERGY
	_planetshine.light_color = PLANETSHINE_COLOUR
	_planetshine.shadow_enabled = false
	_planetshine.light_specular = 0.3
	# A DirectionalLight shines along its -Z: its +Z is where the light comes from.
	var from: Vector3 = PLANETSHINE_FROM.normalized()
	_planetshine.transform = Transform3D(Basis.looking_at(-from, Vector3.UP), Vector3.ZERO)
	shuttle.add_child(_planetshine)


## The whole shot's length (s).
func length_s() -> float:
	return _times[_times.size() - 1] if not _times.is_empty() else 0.0


## Moves the shot on by [param delta]; true once it has reached the eyes.
func advance(delta: float) -> bool:
	var whoosh_at: float = WHOOSH_PASS_S - WHOOSH_PEAK_S
	if _age < whoosh_at and _age + delta >= whoosh_at:
		_whoosh()
	_age = minf(_age + delta, length_s())
	show_at(_age)
	return _age >= length_s()


## The hull going by, heard from the camera. Under the shuttle, not the shot: it outlives the shot's end.
func _whoosh() -> void:
	if Sfx3D.muted() or get_parent() == null:
		return
	var player := AudioStreamPlayer.new()
	player.stream = load(WHOOSH) as AudioStream
	player.bus = Sfx3D.SFX_BUS
	player.volume_db = WHOOSH_DB
	player.finished.connect(player.queue_free)
	get_parent().add_child(player)
	player.play()


## How far the camera is from the eyes (m).
func distance_to_eyes() -> float:
	return position.distance_to(_spots[_spots.size() - 1])


## The camera as it is [param at_s] into the shot.
func show_at(at_s: float) -> void:
	_age = clampf(at_s, 0.0, length_s())
	var spot: Vector3 = _hermite(_spots, _age)
	var aim: Vector3 = _hermite(_aims, _age)
	fov = lerpf(FOV_START_DEG, _end_fov, smoothstep(_times[WIDEN_FROM_KEY], length_s(), _age))
	if _age >= length_s():
		transform = Transform3D(_end_basis, spot)  # exactly the eyes' own: no jump when the player takes over
		return
	transform = Transform3D(Basis.looking_at(aim - spot, Vector3.UP), spot)


## [param values] at [param t] on the cubic Hermite curve through the keys: each key's tangent is the slope
## between its neighbours; the shot starts already moving and comes to rest in the eyes.
func _hermite(values: PackedVector3Array, t: float) -> Vector3:
	var last: int = _times.size() - 1
	var i: int = 0
	while i < last - 1 and t > _times[i + 1]:
		i += 1
	var span: float = _times[i + 1] - _times[i]
	var u: float = clampf((t - _times[i]) / span, 0.0, 1.0)
	var m0: Vector3 = _tangent(values, i) * span
	var m1: Vector3 = _tangent(values, i + 1) * span
	var u2: float = u * u
	var u3: float = u2 * u
	return (values[i] * (2.0 * u3 - 3.0 * u2 + 1.0) + m0 * (u3 - 2.0 * u2 + u)
			+ values[i + 1] * (-2.0 * u3 + 3.0 * u2) + m1 * (u3 - u2))


## Speed at key [param i] (units per second).
func _tangent(values: PackedVector3Array, i: int) -> Vector3:
	var last: int = _times.size() - 1
	if i == last:
		return Vector3.ZERO
	if i == 0:
		return (values[1] - values[0]) / (_times[1] - _times[0])
	return (values[i + 1] - values[i - 1]) / (_times[i + 1] - _times[i - 1])
