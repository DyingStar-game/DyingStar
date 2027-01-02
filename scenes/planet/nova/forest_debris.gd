extends Node3D
## CLIENT: what flies where a ship breaks trees (ForestScar): splinters off the trunk where the hull strikes it, the boughs and leaves
## it shakes down, the plants the hull mows, the dust where the trunk lands. Each machine works it out from the scar alone, for the
## trees it has just seen fall: who comes later finds them lying, and nothing flies. It goes once all has settled.
## Its frame is on the ground where the way begins, +Y up; the scar's is the planet's. Loaded by path (no class_name).

const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Debris := preload("res://scenes/planet/nova/nova_debris.gd")

## Broken longer ago than this (s), nothing flies off a tree any more.
const LATE_S := 1.5
## For a trunk a metre thick.
const SPLINTERS := 130.0
const BOUGHS := 130.0
## For a metre of the way, where the hull goes by low enough to mow the plants.
const MOWN := 2.5
const MOWS_UNDER_M := 3.0
## How long all lies before it is gone (s).
const SETTLED_S := 13.0
const DUST := Color(0.205, 0.155, 0.11, 0.5)

var _splinters: GPUParticles3D
var _leaves: GPUParticles3D
var _dust: GPUParticles3D
var _looks: Array[ShaderMaterial] = []
var _day := DayLight.new()
var _rng := RandomNumberGenerator.new()
var _due: Array = []  # [the scars' clock, what is thrown then]
var _mown_m := 0.0  # how far along the way the plants are mown already
var _last := 0.0


## Whether anything is drawn on this machine.
static func seen() -> bool:
	return DisplayServer.get_name() != "headless"


## Ready where [param scar] begins, under [param parent] (ForestScar).
static func under(parent: Node3D, scar: Dictionary) -> Node3D:
	var out: Node3D = load("res://scenes/planet/nova/forest_debris.gd").new()
	var start: Vector3 = (scar.points as PackedVector3Array)[0]
	var axes: Array = Planet.local_axes(start)
	out.transform = parent.transform.affine_inverse() * Transform3D(Basis(axes[0], start.normalized(), -(axes[1] as Vector3)), start)
	out._last = Scars.clock
	parent.add_child(out)
	return out


func _ready() -> void:
	_rng.seed = hash(position)
	_splinters = Debris.splinters(700)
	_leaves = Debris.leaves(1200)
	_dust = Debris.puffs(260, 6.0, {"settle": 0.25, "drag": 0.9, "growth": 3.2}, {"opacity": 0.4})
	for emitter: GPUParticles3D in [_splinters, _leaves, _dust]:
		emitter.visibility_aabb = AABB(Vector3.ONE * -400.0, Vector3.ONE * 800.0)
		_looks.append(Debris.look_of(emitter))
		add_child(emitter)


func _process(_delta: float) -> void:
	Debris.light(_day, self, _looks)
	var now := Scars.clock
	var later: Array = []
	for one: Array in _due:
		if now >= one[0]:
			(one[1] as Callable).call()
			_last = now
		else:
			later.append(one)
	_due = later
	if _due.is_empty() and now - _last > SETTLED_S:
		queue_free()


## [param scar] has just broken the trunk that stood at [param foot] (the planet's frame), [param radius] thick (half its width) and
## [param high] tall (m).
func broke(scar: Dictionary, foot: Vector3, radius: float, high: float) -> void:
	var there := Scars.place(scar, foot)
	if absf(there.age) > LATE_S:
		return
	var way := _way_at(scar, there.along)
	var ahead: Vector3 = way.ahead
	var at := _here(foot)
	var ground := at.y
	var struck := clampf(float(there.belly) + 1.0, 0.5, high)
	var speed: float = way.speed
	for i in ceili(2.0 * radius * SPLINTERS):
		var out := _about(1.0)
		Debris.splinter(_splinters, _rng, at + Vector3(out.x * radius, struck + _rng.randf_range(-0.6, 1.8), out.z * radius),
				ahead * speed * _rng.randf_range(0.05, 0.45) + out * _rng.randf_range(1.0, 7.0) + Vector3.UP * _rng.randf_range(0.0, 8.0),
				_rng.randf_range(0.25, 1.0), ground)
	# As it falls (foliage_cull.glsl, topple): how long it takes, and which way, on the whole.
	var takes := sqrt(2.0 * (struck + 0.3 * maxf(high - struck, 1.0)) / 9.0) * 1.05
	var boughs := ceili(2.0 * radius * BOUGHS / 4.0)
	for k in 3:
		var down := k / 3.0
		_due.append([Scars.clock + takes * down * 0.8, func() -> void:
			var lean := down * down * 1.4
			for i in boughs:
				var up := high * _rng.randf_range(0.6, 1.1)
				var from := at + Vector3.UP * up * cos(lean) + ahead * up * sin(lean) + _about(2.5)
				Debris.leaf(_leaves, _rng, from, ahead * _rng.randf_range(0.0, 5.0) + _about(3.0), ground)])
	_due.append([Scars.clock + takes, func() -> void:
		for i in boughs:
			var on := at + ahead * high * _rng.randf_range(0.5, 1.1) + _about(2.5) + Vector3.UP * 0.4
			Debris.leaf(_leaves, _rng, on, _about(3.0) + Vector3.UP * _rng.randf_range(1.0, 5.0), ground)
		for i in ceili(high):
			Debris.puff(_dust, at + ahead * high * _rng.randf_range(0.1, 1.0) + _about(0.8) + Vector3.UP * 0.3,
					_about(2.5) + Vector3.UP * _rng.randf_range(0.3, 1.8), DUST, _rng.randf_range(0.8, 2.0))])


## The plants under the hull of [param scar] are mown as far as it has gone.
func mow(scar: Dictionary) -> void:
	var along: PackedFloat32Array = scar.along
	var points: PackedVector3Array = scar.points
	for i in points.size() - 1:
		var from := maxf(along[i], _mown_m)
		if along[i + 1] <= from or scar.belly[i] > MOWS_UNDER_M or _age(scar, i + 1) > LATE_S:
			continue
		var way := _way_at(scar, along[i + 1])
		for k in ceili((along[i + 1] - from) * MOWN):
			var t := inverse_lerp(along[i], along[i + 1], _rng.randf_range(from, along[i + 1]))
			var at := _here(points[i].lerp(points[i + 1], t))
			var side := (way.ahead as Vector3).cross(Vector3.UP) * _rng.randf_range(-1.0, 1.0) * float(scar.half_m)
			Debris.leaf(_leaves, _rng, at + side + Vector3.UP * _rng.randf_range(0.2, 1.5),
					side * 1.2 + (way.ahead as Vector3) * way.speed * _rng.randf_range(0.05, 0.3) + Vector3.UP * _rng.randf_range(1.0, 6.0), at.y)
	_mown_m = along[-1]


## How long ago the hull went by point [param i] of [param scar] (s).
static func _age(scar: Dictionary, i: int) -> float:
	return Scars.clock - float(scar.start) - float(scar.at[i])


## Which way the hull went (this frame, flat) [param along] metres from the start of [param scar], and how fast (m/s).
func _way_at(scar: Dictionary, along: float) -> Dictionary:
	var points: PackedVector3Array = scar.points
	var i := clampi((scar.along as PackedFloat32Array).bsearch(along) - 1, 0, points.size() - 2)
	var way := _here(points[i + 1]) - _here(points[i])
	return {"ahead": Vector3(way.x, 0.0, way.z).normalized(), "speed": way.length() / maxf(scar.at[i + 1] - scar.at[i], 0.01)}


## [param at] (the planet's frame), in this one.
func _here(at: Vector3) -> Vector3:
	return transform.affine_inverse() * (get_parent() as Node3D).transform.affine_inverse() * at


## Somewhere around, flat, [param far] metres away at most.
func _about(far: float) -> Vector3:
	return Vector3.RIGHT.rotated(Vector3.UP, _rng.randf() * TAU) * far * sqrt(_rng.randf())
