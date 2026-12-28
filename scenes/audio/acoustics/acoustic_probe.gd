class_name AcousticProbe
extends RefCounted
## Asks the world what stands between a sound and an ear: walls, cabs, the rock of a cave, the room it rings
## in, the air that carries it. CLIENT only. Knows nothing of what makes the sound: a voice, a step, a siren.
##
##   var path: SoundPath = AcousticProbe.probe(engine, engine.global_position, listener, ear, [engine.get_rid()])
##   acoustic_bus.follow(path)
##
## Rays see buildings, vehicles and props, and are cast from a physics frame only (elsewhere nothing is in the
## way). A client has no collision for the rock of a cave: there the place itself is asked (rock_at).

## How far aside (m) a way around an obstacle is looked for.
const DETOUR_M: float = 1.6
## How far (m) the walls of a room are looked for.
const ROOM_REACH_M: float = 40.0
## How far (m) those walls are looked for: a station's hall is wide.
const SEALED_REACH_M: float = 150.0
## Points of a line asked for rock (25 us each), and the shortest line (m) worth asking.
const ROCK_POINTS: int = 5
const ROCK_FROM_M: float = 5.0
## Our own place is asked for once for all the voices heard from it, this often (ms).
const OWN_ROCK_MS: int = 250

## Bodies whose families are remembered, at most (all forgotten past it).
const FAMILIES_KEPT: int = 2048

static var _ray := ReusableRay.new()
static var _families: Dictionary = {}  # collider id -> {shape: family}
static var _own_rock: float = 0.0
static var _own_rock_ms: int = -OWN_ROCK_MS


## How a sound made at [param from] by [param source] reaches [param ear], on [param listener] (null: nobody's).
## [param skip]: bodies in nobody's way (their own, what they hold). [param was_carried]: air carried it until
## now. [param boxed_in]: when both are in one vehicle, the source sits in its cab.
static func probe(source: Node3D, from: Vector3, listener: Node3D, ear: Vector3, skip: Array[RID] = [],
		was_carried: bool = false, boxed_in: bool = false) -> SoundPath:
	var out := SoundPath.new()
	var distance_m: float = ear.distance_to(from)
	var source_vehicle: Node3D = vehicle_of(source)
	var own_vehicle: Node3D = vehicle_of(listener)
	var together: bool = source_vehicle != null and source_vehicle == own_vehicle
	var space: PhysicsDirectSpaceState3D = source.get_world_3d().direct_space_state
	var seen_through: Array[RID] = skip.duplicate()
	if not together:
		for vehicle: Node3D in [source_vehicle, own_vehicle]:
			if vehicle is CollisionObject3D:
				seen_through.append((vehicle as CollisionObject3D).get_rid())
		if space != null:
			out.muffle = obstacle(space, ear, from, _up_of(source), seen_through)
			for vehicle: Node3D in [source_vehicle, own_vehicle]:
				if is_closed_cab(vehicle):
					out.muffle = AcousticRules.through(out.muffle, AcousticRules.cab_of(_family_of_vehicle(vehicle)))
	var rock: float = rock_at(source, from)
	var own_rock: float = _rock_around_us(listener, ear) if listener != null else rock
	if together and boxed_in and is_closed_cab(own_vehicle):
		_ring_in_cab(out, own_vehicle)
	else:
		_ring(out, null if together and boxed_in else space, from, _up_of(source), seen_through, rock)
	if not together:
		out.muffle = AcousticRules.through(out.muffle, AcousticRules.rock_muffle(own_rock, rock, distance_m))
		if rock > 0.0 and own_rock > 0.0 and out.muffle < AcousticRules.ROCK_BETWEEN_MUFFLE:
			out.muffle = maxf(out.muffle, AcousticRules.bend_muffle(_rock_between(ear, from)))
	# Further away less of the sound itself reaches us, and as much of the room.
	out.wet = minf(out.wet * (1.0 + distance_m / 25.0), 0.75)

	var air: float = air_at(source, from)
	if not together and space != null:
		out.carried = _holds_air(space, source, from, air, source_vehicle, rock, skip, was_carried) \
				and (listener == null or _holds_air(space, listener, ear, air_at(listener, ear), own_vehicle,
						own_rock, skip, was_carried))
	if not out.carried:
		out.muffle = 0.0
		out.wet = 0.0
		return out
	out.gain_db = AcousticRules.air_db(maxf(air, AcousticRules.NORMAL_AIR) if air < AcousticRules.SILENT_AIR else air)
	out.gain_db += AcousticRules.guided_db(minf(rock, own_rock), distance_m)
	return out


## The place around [param body] at [param at], for sounds made right there, by us: how it rings, nothing in the
## way and nothing taken off, and whether there is air ([param was_carried]: there was until now).
static func place(body: Node3D, at: Vector3, skip: Array[RID] = [], was_carried: bool = false) -> SoundPath:
	var out := SoundPath.new()
	var space: PhysicsDirectSpaceState3D = body.get_world_3d().direct_space_state
	var rock: float = rock_at(body, at)
	_ring(out, space, at, _up_of(body), skip, rock)
	out.carried = space == null \
			or _holds_air(space, body, at, air_at(body, at), vehicle_of(body), rock, skip, was_carried)
	return out


## How the place around [param from] rings, into [param out].
static func _ring(out: SoundPath, space: PhysicsDirectSpaceState3D, from: Vector3, up: Vector3, skip: Array[RID],
		rock: float) -> void:
	var room := Vector2.ZERO
	var families: Array[StringName] = []
	if space != null and rock < 1.0:  # deep in the rock no ray meets a thing, and each costs (55 us in a village's world)
		var walls: Vector2 = _walls(space, from, up, skip, ROOM_REACH_M, families)
		room = AcousticRules.room_of(int(walls.x), 9, walls.y)
	var colour: Vector3 = AcousticRules.colour_of(families)
	out.bright = lerpf(colour.y, 0.8, rock)
	out.ring = colour.z * (1.0 - rock)
	var sheets: float = AcousticRules.RING_WET * colour.z if room.x > 0.0 else 0.0
	out.wet = maxf(room.x * colour.x + sheets, 0.5 * rock)
	out.room = maxf(room.y, 0.85 * rock)
	out.hard = rock


## How the closed cab of [param vehicle] rings for those who sit in it: a cupboard of what it is made of. The
## rock of a mine around it stays outside.
static func _ring_in_cab(out: SoundPath, vehicle: Node) -> void:
	var colour: Vector3 = AcousticRules.colour_of([_family_of_vehicle(vehicle)])
	out.wet = AcousticRules.CAB_WET * colour.x
	out.bright = colour.y
	out.ring = colour.z


## Whether there is air to carry a sound at [param point]: the world's, or the one a closed place holds: a
## cabin with its doors shut, a cave, the halls of a station.
static func _holds_air(space: PhysicsDirectSpaceState3D, body: Node3D, point: Vector3, air: float,
		vehicle: Node3D, rock: float, skip: Array[RID], was_carried: bool) -> bool:
	if AcousticRules.holds_air(air, false, 0, was_carried) or rock > 0.0 or is_closed_cab(vehicle):
		return true
	var up: Vector3 = _up_of(body)
	if not _ray.cast(space, point, point + up * SEALED_REACH_M, Globals.MASK_OBSTACLE, skip):
		return false
	return AcousticRules.holds_air(air, true, int(_walls(space, point, up, skip, SEALED_REACH_M).x), was_carried)


## The vehicle [param body] is in, seated or walking about in it (a ship's cabin), or null.
static func vehicle_of(body: Node) -> Node3D:
	var walk: Node = body.get_parent() if body != null else null
	while walk != null and not (walk is Vehicle):
		walk = walk.get_parent()
	return walk as Node3D


## [param body] and what it holds, which keeps its collision while carried: a crate in one's arms is no wall.
static func bodies_on(body: Node) -> Array[RID]:
	var out: Array[RID] = []
	if body == null:
		return out
	if body is CollisionObject3D:
		out.append((body as CollisionObject3D).get_rid())
	for child: Node in body.get_children():
		if child is CollisionObject3D:
			out.append((child as CollisionObject3D).get_rid())
	return out


## A cab with doors, all of them shut. The hatches of its lockers, opened from outside only, are none of its doors.
static func is_closed_cab(vehicle: Node) -> bool:
	if vehicle == null:
		return false
	var doors: PackedStringArray = _cab_doors(vehicle)
	for door: String in doors:
		if vehicle.is_door_open(door):
			return false
	return not doors.is_empty()


## How much rock is around [param point], 0 (outside) .. 1: in a cave, or down a mine.
static func rock_at(body: Node, point: Vector3) -> float:
	var mine: float = MineSite.underground_at(point)
	var planet: Planet = Planet.of(body)
	if planet == null or planet.planet_data == null or planet.planet_data.stargrot_plans.is_empty():
		return mine
	var local: Vector3 = planet.to_local(point)
	var site: CavePlacement = CavePlanetRegistry.site_at(planet.planet_data, local)
	if site == null:
		return mine
	return CaveAmbience.buried_at(CaveAmbience.depth_in(site, local), mine)


static func _rock_around_us(own: Node, ear: Vector3) -> float:
	var now: int = Time.get_ticks_msec()
	if now - _own_rock_ms >= OWN_ROCK_MS:
		_own_rock_ms = now
		_own_rock = rock_at(own, ear)
	return _own_rock


## The share of the line from [param ear] to [param from] that runs through a mine's rock, which no ray meets on
## a client: a few points of it, asked of the mine they are both in. A cave's bends are told by the distance alone.
static func _rock_between(ear: Vector3, from: Vector3) -> float:
	var mine: MineSite = MineSite.mine_at(from)
	if mine == null or ear.distance_to(from) < ROCK_FROM_M:
		return 0.0
	var solid: int = 0
	for i in range(1, ROCK_POINTS + 1):
		if not mine.contains_global(ear.lerp(from, float(i) / (ROCK_POINTS + 1))):
			solid += 1
	return float(solid) / ROCK_POINTS


## The density of the air (kg/m3) at [param point]: the planet's at that height, none in space.
static func air_at(body: Node, point: Vector3) -> float:
	var planet: Planet = Planet.of(body)
	if planet == null:
		return 0.0
	var profile: AtmosphereProfile = planet.planet_data.atmosphere_profile if planet.planet_data != null else null
	if profile == null:
		return AcousticRules.NORMAL_AIR  # not described: a test ground
	if not profile.has_atmosphere():
		return 0.0
	if profile.surface_pressure_pa <= 0.0:
		return AcousticRules.NORMAL_AIR  # not imported yet
	return profile.air_density(planet.elevation_of(point))


static func _up_of(body: Node3D) -> Vector3:
	return body.global_basis.y.normalized()


## What stands between [param ear] and [param from]: 0 with a clear line, less than 1 when the sound finds a
## way around, 1 behind a wall.
static func obstacle(space: PhysicsDirectSpaceState3D, ear: Vector3, from: Vector3, up: Vector3,
		skip: Array[RID]) -> float:
	if not _ray.cast(space, ear, from, Globals.MASK_OBSTACLE, skip):
		return 0.0
	# By the obstacle itself, where the way around it is the shortest.
	var at: Vector3 = _ray.hit.position
	var wall: float = AcousticRules.wall_of(_family_hit())
	var side: Vector3 = (from - ear).cross(up).normalized() * DETOUR_M
	var ways: int = 0
	for aside: Vector3 in [side, -side, up * DETOUR_M]:
		if not _ray.cast(space, ear, at + aside, Globals.MASK_OBSTACLE, skip) \
				and not _ray.cast(space, at + aside, from, Globals.MASK_OBSTACLE, skip):
			ways += 1
	return AcousticRules.around(ways, 3) * wall


## (how many of nine rays meet a wall within [param reach], how far they are on average); the ground left out.
## What each is made of goes into [param families], when given.
static func _walls(space: PhysicsDirectSpaceState3D, from: Vector3, up: Vector3, skip: Array[RID],
		reach: float, families: Variant = null) -> Vector2:
	var a: Vector3 = up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	var b: Vector3 = up.cross(a)
	var hits: int = 0
	var total_m: float = 0.0
	for dir: Vector3 in [up, a, -a, b, -b, (a + up).normalized(), (up - a).normalized(),
			(b + up).normalized(), (up - b).normalized()]:
		if _ray.cast(space, from, from + dir * reach, Globals.MASK_OBSTACLE, skip):
			hits += 1
			total_m += from.distance_to(_ray.hit.position)
			if families != null:
				families.append(_family_hit())
	return Vector2(hits, total_m / maxf(hits, 1.0))


## The family of what the last ray met. Asked for once per shape: a wall does not change, and looking through
## the meshes of a building at each ray would cost more than all the rest.
static func _family_hit() -> StringName:
	var known: Dictionary = _known(_ray.hit.collider_id)
	var shape: int = _ray.hit.collider_shape
	if not known.has(shape):
		known[shape] = SurfaceProbe.family_of_hit(_ray.hit.collider, _ray.hit.position)
	return known[shape]


## The doors of [param vehicle] that open on its inside: those with a handle in there. All of them when none has
## one (a ship's ramp): then nothing tells a locker.
static func _cab_doors(vehicle: Node) -> PackedStringArray:
	var known: Dictionary = _known(vehicle.get_instance_id())
	if not known.has("doors"):
		var inside := PackedStringArray()
		for handle: VehicleDoorHandle in vehicle.find_children("*", "VehicleDoorHandle", true, false):
			if handle.indoor_shape != null and not inside.has(handle.door_id):
				inside.append(handle.door_id)
		known["doors"] = inside if not inside.is_empty() else vehicle.door_ids()
	return known["doors"]


## What most of [param vehicle] is made of.
static func _family_of_vehicle(vehicle: Node) -> StringName:
	var known: Dictionary = _known(vehicle.get_instance_id())
	if not known.has("whole"):
		known["whole"] = SurfaceProbe.dominant_family(vehicle)
	return known["whole"]


static func _known(id: int) -> Dictionary:
	if not _families.has(id):
		if _families.size() >= FAMILIES_KEPT:
			_families.clear()
		_families[id] = {}
	return _families[id]
