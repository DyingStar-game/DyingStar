class_name VoiceAcoustics
extends RefCounted
## What the world does to a voice between a mouth and our ears: walls, cabs, the rock of a cave, the room
## it rings in, the air that carries it, and the way the speaker faces. CLIENT only.
##
## probe() asks the world (physics frame only) and gives a Hearing; the rules it is made with are pure
## functions, testable without a scene. VoiceSpeaker turns a Hearing into sound.
##
## Rays see buildings, vehicles and props. A client has no collision for the rock of a cave: there the place
## itself is asked (rock_at), so two players in one cave hear it ring, and one outside barely hears one inside.
## In space, or in air too thin to carry it, a voice comes through the suits' radio.

## How a voice reaches us. The defaults are a voice in front of us in the open.
class Hearing extends RefCounted:
	## 0 = nothing in the way .. 1 = behind a wall.
	var muffle: float = 0.0
	## Share of the voice that comes back from the walls, 0..1.
	var wet: float = 0.0
	## Size of the place it rings in, 0 (a cupboard) .. 1 (a cavern).
	var room: float = 0.0
	## Hardness of its walls, 0 (furnished) .. 1 (bare rock).
	var hard: float = 0.0
	## What the air and the back of the head take off (dB, <= 0).
	var gain_db: float = 0.0
	## Heard through the suit's radio, not through air.
	var radio: bool = false

## Lowest cut-off (Hz), and what is taken off the level (dB), behind a full wall.
const WALL_CUTOFF_HZ: float = 450.0
const WALL_DB: float = -10.0
const OPEN_CUTOFF_HZ: float = 20000.0
## What is left of a wall when the voice finds one way around it (a door, a corner), and all of them (a post,
## a crate): 1 = as good as a wall.
const CORNER_MUFFLE: float = 0.55
const POST_MUFFLE: float = 0.15
## A closed cab, for whoever is on its other side.
const CAB_MUFFLE: float = 0.55
## How far aside (m) a way around an obstacle is looked for.
const DETOUR_M: float = 1.6
## How far (m) the walls of a room are looked for.
const ROOM_REACH_M: float = 40.0
## Walls this far on average (m) make the smallest and the largest room.
const ROOM_SMALL_M: float = 1.5
const ROOM_LARGE_M: float = 22.0
## Under this share of directions closed the place is open air: a street, a yard.
const ROOM_FROM: float = 0.45
## Air a voice is normal in, and air too thin for one (kg/m3).
const NORMAL_AIR: float = 1.2
const RADIO_AIR: float = 0.03
## Thin air takes this much off at most, dense air adds this much at most (dB).
const THIN_AIR_DB: float = -14.0
const DENSE_AIR_DB: float = 3.0
## Where the air is that thin, a place is closed, and holds its own, with a roof and this many of the nine
## directions walled in; a voice already on air stays so with fewer: a corridor's end is no switch.
const SEALED_FROM: int = 8
const SEALED_UNTIL: int = 6
## How far (m) those walls are looked for: a station's hall is wide.
const SEALED_REACH_M: float = 150.0
## The mouth is this far (m) under the top of the head, and this high for someone lying down.
const MOUTH_UNDER_TOP_M: float = 0.2
const MOUTH_LYING_M: float = 0.3
## What a speaker who turns their back loses (dB).
const BACK_DB: float = -5.0
## In a cave, a voice this far (m) is wholly round a bend.
const CAVE_BENDS_FROM_M: float = 12.0
const CAVE_BENDS_TO_M: float = 60.0

## Our own place is asked for once for all the voices heard from it, this often (ms).
const OWN_ROCK_MS: int = 250

static var _ray := ReusableRay.new()
static var _own_rock: float = 0.0
static var _own_rock_ms: int = -OWN_ROCK_MS


# ------------------------------------------------------------------------------ rules (pure)

## The low-pass cut-off (Hz) of a voice muffled by [param muffle], in octaves.
static func cutoff_hz(muffle: float) -> float:
	return OPEN_CUTOFF_HZ * pow(WALL_CUTOFF_HZ / OPEN_CUTOFF_HZ, clampf(muffle, 0.0, 1.0))


## Two obstacles in a row: each takes its share of what the other left.
static func through(first: float, second: float) -> float:
	return 1.0 - (1.0 - clampf(first, 0.0, 1.0)) * (1.0 - clampf(second, 0.0, 1.0))


## The muffling of an obstacle [param ways] of [param tried] detours lead around.
static func around(ways: int, tried: int) -> float:
	if ways <= 0 or tried <= 0:
		return 1.0
	return lerpf(CORNER_MUFFLE, POST_MUFFLE, float(ways - 1) / maxf(tried - 1, 1.0))


## The room made by [param hits] walls met out of [param rays], [param mean_m] away on average:
## (share of reverberation, size), both 0..1.
static func room_of(hits: int, rays: int, mean_m: float) -> Vector2:
	if hits <= 0 or rays <= 0:
		return Vector2.ZERO
	var size: float = clampf(inverse_lerp(ROOM_SMALL_M, ROOM_LARGE_M, mean_m), 0.0, 1.0)
	return Vector2(smoothstep(ROOM_FROM, 1.0, float(hits) / float(rays)) * lerpf(0.1, 0.4, size), size)


## What air of [param density] (kg/m3) does to the level of a voice (dB): its pressure follows the density.
static func air_db(density: float) -> float:
	if density <= 0.0:
		return THIN_AIR_DB
	return clampf(linear_to_db(density / NORMAL_AIR), THIN_AIR_DB, DENSE_AIR_DB)


## What the head takes off (dB): none facing us ([param facing] 1), BACK_DB from behind (-1).
static func facing_db(facing: float) -> float:
	return BACK_DB * smoothstep(0.3, -1.0, facing)


## Rock between two players, one [param mine] (0..1) in it and the other [param theirs], [param distance_m]
## apart: the mouth of the cave between them, or its bends.
static func rock_muffle(mine: float, theirs: float, distance_m: float) -> float:
	var bends: float = 0.6 * minf(mine, theirs) * smoothstep(CAVE_BENDS_FROM_M, CAVE_BENDS_TO_M, distance_m)
	return through(absf(mine - theirs) * 0.8, bends)


# ------------------------------------------------------------------------------ the world

## How [param speaker] (a player's body, its mouth at [param mouth]) is heard by [param own], from
## [param ear]. [param was_on_air]: they were heard through air until now, for the edges of it. Physics frame only:
## elsewhere there are no rays, and nothing is in the way.
static func probe(speaker: Node3D, mouth: Vector3, own: Node3D, ear: Vector3, was_on_air: bool = false) -> Hearing:
	var out := Hearing.new()
	var distance_m: float = ear.distance_to(mouth)
	var their_vehicle: Node3D = vehicle_of(speaker)
	var own_vehicle: Node3D = vehicle_of(own)
	var together: bool = their_vehicle != null and their_vehicle == own_vehicle
	var space: PhysicsDirectSpaceState3D = speaker.get_world_3d().direct_space_state
	var skip: Array[RID] = carried_bodies(speaker)
	skip.append_array(carried_bodies(own))
	var room := Vector2.ZERO
	if space != null and together:
		if not is_seated(speaker):  # walking about in a ship: its cabin rings, and stands in nobody's way
			room = _room(space, mouth, _up_of(speaker), skip)
	elif space != null:
		for vehicle: Node3D in [their_vehicle, own_vehicle]:
			if vehicle is CollisionObject3D:
				skip.append((vehicle as CollisionObject3D).get_rid())
		out.muffle = obstacle(space, ear, mouth, _up_of(speaker), skip)
		for vehicle: Node3D in [their_vehicle, own_vehicle]:
			if is_closed_cab(vehicle):
				out.muffle = through(out.muffle, CAB_MUFFLE)
		room = _room(space, mouth, _up_of(speaker), skip)

	var rock: float = rock_at(speaker, mouth)
	var own_rock: float = _rock_around_us(own, ear) if own != null else rock
	if not together:
		out.muffle = through(out.muffle, rock_muffle(own_rock, rock, distance_m))
	out.wet = maxf(room.x, 0.5 * rock)
	out.room = maxf(room.y, 0.85 * rock)
	out.hard = rock
	# Further away less of the voice itself reaches us, and as much of the room.
	out.wet = minf(out.wet * (1.0 + distance_m / 25.0), 0.75)

	var air: float = air_at(speaker, mouth)
	if not together and space != null:
		# Both need air: whoever is outside hears the others on the radio, as they hear them.
		var theirs: bool = _breathes(space, speaker, mouth, air, their_vehicle, rock, was_on_air)
		if not theirs or (own != null and not _breathes(space, own, ear, air_at(own, ear), own_vehicle, own_rock, was_on_air)):
			out.radio = true
			out.muffle = 0.0
			out.wet = 0.0
			return out
	out.gain_db = air_db(maxf(air, NORMAL_AIR) if air < RADIO_AIR else air)
	if distance_m > 0.1:
		out.gain_db += facing_db((-speaker.global_basis.z).normalized().dot((ear - mouth) / distance_m))
	return out


## Air to speak in at [param point]: the world's [param air], or the one a closed place holds: a cabin with
## its doors shut, a cave, the halls of a station.
static func _breathes(space: PhysicsDirectSpaceState3D, body: Node3D, point: Vector3, air: float, vehicle: Node3D,
		rock: float, was_on_air: bool) -> bool:
	if air >= RADIO_AIR * (1.0 if was_on_air else 1.5) or rock > 0.0 or is_closed_cab(vehicle):
		return true
	var up: Vector3 = _up_of(body)
	if not _ray.cast(space, point, point + up * SEALED_REACH_M, Globals.MASK_OBSTACLE, carried_bodies(body)):
		return false
	var walls: Vector2 = _walls(space, point, up, carried_bodies(body), SEALED_REACH_M)
	return int(walls.x) >= (SEALED_UNTIL if was_on_air else SEALED_FROM)


static func is_seated(body: Node) -> bool:
	return body != null and not str(body.get(&"seated_role")) in ["", "<null>"]


## The vehicle [param body] is in, seated or walking about in it (a ship's cabin), or null.
static func vehicle_of(body: Node) -> Node3D:
	var walk: Node = body.get_parent() if body != null else null
	while walk != null and not (walk is Vehicle):
		walk = walk.get_parent()
	return walk as Node3D


## What [param body] holds, which keeps its collision while carried: a crate in one's arms is no wall.
static func carried_bodies(body: Node) -> Array[RID]:
	var out: Array[RID] = []
	if body == null:
		return out
	for child: Node in body.get_children():
		if child is CollisionObject3D:
			out.append((child as CollisionObject3D).get_rid())
	return out


## How high (m) above its feet the mouth of [param body] is: standing, crouched, lying down.
static func mouth_height(body: Node) -> float:
	if body == null or not body.has_method(&"stance_height"):
		return VoiceSpeaker.MOUTH_HEIGHT_M
	if is_instance_valid(body.get(&"lying_on")):
		return MOUTH_LYING_M
	return maxf(float(body.call(&"stance_height")) - MOUTH_UNDER_TOP_M, MOUTH_LYING_M)


## A cab with doors, all of them shut.
static func is_closed_cab(vehicle: Node) -> bool:
	if vehicle == null:
		return false
	var doors: PackedStringArray = vehicle.door_ids()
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
	var mouths := PackedVector3Array()
	for opening: Dictionary in site.openings():
		mouths.append((opening.frame as Transform3D).origin)
	return CaveAmbience.buried_at(CaveAmbience.depth_from(mouths, local), mine)


static func _rock_around_us(own: Node, ear: Vector3) -> float:
	var now: int = Time.get_ticks_msec()
	if now - _own_rock_ms >= OWN_ROCK_MS:
		_own_rock_ms = now
		_own_rock = rock_at(own, ear)
	return _own_rock


## The density of the air (kg/m3) at [param point]: the planet's at that height, none in space.
static func air_at(body: Node, point: Vector3) -> float:
	var planet: Planet = Planet.of(body)
	if planet == null:
		return 0.0
	var profile: AtmosphereProfile = planet.planet_data.atmosphere_profile if planet.planet_data != null else null
	if profile == null:
		return NORMAL_AIR  # not described: a test ground
	if not profile.has_atmosphere():
		return 0.0
	if profile.surface_pressure_pa <= 0.0:
		return NORMAL_AIR  # not imported yet
	return profile.air_density(planet.elevation_of(point))


static func _up_of(body: Node3D) -> Vector3:
	return body.global_basis.y.normalized()


## What stands between [param ear] and [param mouth]: 0 with a clear line, less than 1 when the voice finds a way around, 1 behind a wall.
static func obstacle(space: PhysicsDirectSpaceState3D, ear: Vector3, mouth: Vector3, up: Vector3,
		skip: Array[RID]) -> float:
	if not _ray.cast(space, ear, mouth, Globals.MASK_OBSTACLE, skip):
		return 0.0
	# By the obstacle itself, where the way around it is the shortest.
	var at: Vector3 = _ray.hit.position
	var side: Vector3 = (mouth - ear).cross(up).normalized() * DETOUR_M
	var ways: int = 0
	for aside: Vector3 in [side, -side, up * DETOUR_M]:
		if not _ray.cast(space, ear, at + aside, Globals.MASK_OBSTACLE, skip) \
				and not _ray.cast(space, at + aside, mouth, Globals.MASK_OBSTACLE, skip):
			ways += 1
	return around(ways, 3)


## The room around [param from] (room_of), within ROOM_REACH_M.
static func _room(space: PhysicsDirectSpaceState3D, from: Vector3, up: Vector3, skip: Array[RID]) -> Vector2:
	var walls: Vector2 = _walls(space, from, up, skip, ROOM_REACH_M)
	return room_of(int(walls.x), 9, walls.y)


## (how many of nine rays meet a wall within [param reach], how far they are on average); the ground left out.
static func _walls(space: PhysicsDirectSpaceState3D, from: Vector3, up: Vector3, skip: Array[RID],
		reach: float) -> Vector2:
	var a: Vector3 = up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	var b: Vector3 = up.cross(a)
	var hits: int = 0
	var total_m: float = 0.0
	for dir: Vector3 in [up, a, -a, b, -b, (a + up).normalized(), (up - a).normalized(),
			(b + up).normalized(), (up - b).normalized()]:
		if _ray.cast(space, from, from + dir * reach, Globals.MASK_OBSTACLE, skip):
			hits += 1
			total_m += from.distance_to(_ray.hit.position)
	return Vector2(hits, total_m / maxf(hits, 1.0))
