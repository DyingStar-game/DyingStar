class_name CaveAmbience
extends AudioStreamPlayer

## CLIENT, own player only: the air of a cave or of a mine, a low loop that rises as the player goes in and
## dies away as they come out. PlaceWatcher tells how far inside they are (hear), every time it looks.
##
## Not positional: a cave is all around. The level follows the distance to the nearest way out -- nothing at
## the mouth, full FULL_DEPTH_M inside -- or how far underground a mine says they are, and moves slowly
## (FADE_S), so a step across the porch is no switch. Down there the weather is not heard any more
## (buried_at, WeatherAudio): the wind stays at the mouth.

const STREAM: AudioStream = preload("res://assets/_universe/audio/sfx/environment/cave-ambience.ogg")
## How far (m) from the nearest opening the ambience is at its full level.
const FULL_DEPTH_M := 15.0
## Its full level (dB): a presence under the footsteps, never a music.
const FULL_DB := -17.0
## How far (m) from the nearest opening the weather outside is no longer heard.
const BURIED_M := 8.0
## Seconds from silence to full, and back.
const FADE_S := 4.0
## Under this share of the full level it is stopped.
const SILENT := 0.001

## Where the level is going, and where it is, 0..1.
var _goal: float = 0.0
var _level: float = 0.0


## The distance (m) from [param point] to the nearest of [param openings] (their origins, same frame): how
## deep a player stands in a cave. -1 with no opening. Pure.
static func depth_from(openings: PackedVector3Array, point: Vector3) -> float:
	var nearest: float = -1.0
	for opening: Vector3 in openings:
		var d: float = opening.distance_to(point)
		if nearest < 0.0 or d < nearest:
			nearest = d
	return nearest


## How deep (m) [param local] (planet frame) stands in the cave [param site]: depth_from its openings.
static func depth_in(site: CavePlacement, local: Vector3) -> float:
	var mouths := PackedVector3Array()
	for opening: Dictionary in site.openings():
		mouths.append((opening.frame as Transform3D).origin)
	return depth_from(mouths, local)


## The share of the full level heard [param depth_m] inside (negative: outside): none at the mouth, all of
## it from FULL_DEPTH_M, eased between. Pure.
static func level_at(depth_m: float) -> float:
	return smoothstep(0.0, FULL_DEPTH_M, depth_m) if depth_m > 0.0 else 0.0


## How much of the weather's sound the rock takes off, 0 (open air) .. 1 (none left): by the depth in a
## cave ([param depth_m], negative outside) or how far underground a mine is ([param mine], 0..1). Pure.
static func buried_at(depth_m: float, mine: float = 0.0) -> float:
	return maxf(clampf(depth_m / BURIED_M, 0.0, 1.0), clampf(mine, 0.0, 1.0))


func _init() -> void:
	stream = STREAM
	bus = Sfx3D.SFX_BUS
	volume_db = -80.0
	set_process(false)


## The player stands [param depth_m] inside a cave (negative: in none), or [param mine] (0..1) underground
## in a mine.
func hear(depth_m: float, mine: float = 0.0) -> void:
	var goal: float = maxf(level_at(depth_m), clampf(mine, 0.0, 1.0))
	if (goal > 0.0) != (_goal > 0.0):
		print("[Cave] ambience %s (depth %.0f m, mine %.2f)" % ["on" if goal > 0.0 else "off", depth_m, mine])
	_goal = goal
	if not is_equal_approx(_goal, _level):
		set_process(true)


func _process(delta: float) -> void:
	_level = move_toward(_level, _goal, delta / FADE_S)
	if _level <= SILENT:
		stop()
	else:
		volume_db = FULL_DB + linear_to_db(_level)
		if not playing:
			play(randf() * stream.get_length())
	if is_equal_approx(_level, _goal):
		set_process(false)
