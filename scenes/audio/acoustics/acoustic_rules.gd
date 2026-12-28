class_name AcousticRules
extends RefCounted
## What walls, rooms, rock and air do to a sound: pure functions and their numbers, no scene and no ray.
## AcousticProbe feeds them with what it finds in the world.

## Lowest cut-off (Hz), and what is taken off the level (dB), behind a full wall.
const WALL_CUTOFF_HZ: float = 450.0
const WALL_DB: float = -10.0
const OPEN_CUTOFF_HZ: float = 20000.0
## What is left of a wall when the voice finds one way around it (a door, a corner), and all of them (a post,
## a crate): 1 = as good as a wall.
const CORNER_MUFFLE: float = 0.55
const POST_MUFFLE: float = 0.15
## A closed cab of sheet metal, for whoever is on its other side.
const CAB_MUFFLE: float = 0.55
## Share of a sound that a closed cab sends back to whoever sits in it: little, but not nothing.
const CAB_WET: float = 0.1
## Walls this far on average (m) make the smallest and the largest room.
const ROOM_SMALL_M: float = 1.5
const ROOM_LARGE_M: float = 22.0
## Under this share of directions closed the place is open air: a street, a yard.
const ROOM_FROM: float = 0.45
## Air a sound is normal in, and air too thin to carry one (kg/m3).
const NORMAL_AIR: float = 1.2
const SILENT_AIR: float = 0.03
## The share of it that is heard (dB for dB): the other sounds of the game do not follow the air, and a voice
## that did was the only faint thing on a high plateau. Named simplification.
const AIR_SHARE: float = 0.5
## Thin air takes this much off at most, dense air adds this much at most (dB).
const THIN_AIR_DB: float = -14.0
const DENSE_AIR_DB: float = 3.0
## Where the air is that thin, a place is closed, and holds its own, with a roof and this many of the nine
## directions walled in; a voice already on air stays so with fewer: a corridor's end is no switch.
const SEALED_FROM: int = 8
const SEALED_UNTIL: int = 6
## In a cave, a voice this far (m) is wholly round a bend.
const CAVE_BENDS_FROM_M: float = 12.0
const CAVE_BENDS_TO_M: float = 60.0
## A bend underground: how muffled when the line between two people just cuts into the rock, and when it is wholly
## in it: the galleries still lead the sound round. (With a street corner's 0.55 a call 20 m away was 15 dB under
## the mine's own noise.)
const BEND_MUFFLE: float = 0.3
const ROCK_BETWEEN_MUFFLE: float = 0.7
## A gallery keeps a sound between its walls: past this (m) it loses half as much with the distance as in the open,
## and this much less at most (dB).
const GUIDED_FROM_M: float = 4.0
const GUIDED_DB: float = 10.0
## How much of a wall each family of material makes (SurfaceProbe: the families of the material library), 1 =
## as much as can be. A new material is a line here. Named simplification: nobody knows how thick a wall is, so
## a family stands for its usual thickness: a sheet of metal, a pane of glass, a poured wall. A family left out
## is a full wall.
const WALL_OF_FAMILY: Dictionary = {
	&"metal": 0.72, &"glass": 0.66, &"plastic": 0.62, &"composite": 0.72, &"energy": 0.62,
	&"vegetation": 0.82, &"fabric": 0.35, &"rubber": 0.6, &"organic": 0.6,
}
## What a room of each family does to the sound it sends back: (how much of it, bright, ring), see SoundPath.
## A family left out is PLAIN_ROOM.
const ROOM_OF_FAMILY: Dictionary = {
	&"metal": Vector3(1.2, 1.0, 1.0), &"glass": Vector3(1.1, 0.8, 0.4), &"concrete": Vector3(1.35, 0.5, 0.0),
	&"stone": Vector3(1.3, 0.6, 0.0), &"rock": Vector3(1.2, 0.8, 0.0), &"mineral": Vector3(1.2, 0.8, 0.0),
	&"plastic": Vector3(0.9, 0.1, 0.0), &"composite": Vector3(0.9, 0.0, 0.0),
	&"vegetation": Vector3(0.6, -0.6, 0.0), &"fabric": Vector3(0.4, -1.0, 0.0), &"rubber": Vector3(0.5, -1.0, 0.0),
	&"organic": Vector3(0.5, -0.8, 0.0), &"sand": Vector3(0.5, -0.8, 0.0), &"snow": Vector3(0.3, -1.0, 0.0),
	&"ground": Vector3(0.6, -0.5, 0.0),
}
## What sheets of metal add to the share of a sound sent back, however small the place: a container of 12 m was
## as dead as a bedroom without (heard and measured in the game).
const RING_WET: float = 0.1
const PLAIN_ROOM := Vector3(1.0, 0.0, 0.0)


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
	return clampf(AIR_SHARE * linear_to_db(density / NORMAL_AIR), THIN_AIR_DB, DENSE_AIR_DB)


## Rock between two players, one [param mine] (0..1) in it and the other [param theirs], [param distance_m]
## apart: the mouth of the cave between them, or its bends.
static func rock_muffle(mine: float, theirs: float, distance_m: float) -> float:
	var bends: float = 0.6 * minf(mine, theirs) * smoothstep(CAVE_BENDS_FROM_M, CAVE_BENDS_TO_M, distance_m)
	return through(absf(mine - theirs) * 0.8, bends)


## Whether a place holds a sound: the world's air of [param density] (kg/m3), or its own behind a roof and
## [param walls] of nine directions closed. [param was_carried]: it held it until now, for the edges.
static func holds_air(density: float, roofed: bool, walls: int, was_carried: bool) -> bool:
	if density >= SILENT_AIR * (1.0 if was_carried else 1.5):
		return true
	return roofed and walls >= (SEALED_UNTIL if was_carried else SEALED_FROM)


## How much of a wall [param family] makes, 0..1.
static func wall_of(family: StringName) -> float:
	return WALL_OF_FAMILY.get(family, 1.0)


## A closed cab made of [param family]; one that does not say is sheet metal.
static func cab_of(family: StringName) -> float:
	return minf(CAB_MUFFLE * wall_of(family) / wall_of(&"metal"), 1.0) if family != &"" else CAB_MUFFLE


## The colour of a room from the family of each wall met: the mean of (share sent back, bright, ring).
static func colour_of(families: Array[StringName]) -> Vector3:
	var sum := Vector3.ZERO
	for family: StringName in families:
		sum += ROOM_OF_FAMILY.get(family, PLAIN_ROOM)
	return sum / families.size() if not families.is_empty() else PLAIN_ROOM


## The muffling of a bend underground: [param share] (0..1) of the straight line between the two is rock.
static func bend_muffle(share: float) -> float:
	return lerpf(BEND_MUFFLE, ROCK_BETWEEN_MUFFLE, clampf(share, 0.0, 1.0)) if share > 0.0 else 0.0


## What a gallery gives back (dB) of a sound [param distance_m] away, with [param rock] (0..1) around both ends.
static func guided_db(rock: float, distance_m: float) -> float:
	return clampf(rock * 0.5 * linear_to_db(maxf(distance_m, 0.1) / GUIDED_FROM_M), 0.0, GUIDED_DB)
