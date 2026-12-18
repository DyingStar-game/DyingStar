class_name CharpyHammer
extends RefCounted
## Charpy's admin hammer: a blow made up from a shape and a speed, the way CharpyWatch would have measured
## it had the vehicle run into that obstacle at that speed. Shared by the client tool (CharpyHammerTool,
## which shows the estimate) and the server (PlayerServer "admin_charpy_hit", which builds the blow and
## hands it to Vehicle.charpy_impact -- dents, sound, jammed doors and broken lamps follow as in a crash).

## Slowest and fastest blow (km/h), and the step of a wheel notch.
const MIN_KMH := 5
const MAX_KMH := 300
const STEP_KMH := 5
## Share of the sliding speed's energy a glancing blow spends on the metal (the rest goes on in the slide).
const SLIDE_LOSS := 0.1
## What the vehicle runs into, in the order the tool cycles through them:
##   label       -- what the tool's strip shows;
##   major/minor -- the contact's long and short width (m), as CharpyWatch.patch_of measures them;
##   graze_deg   -- 0: straight at the surface; above, the angle between the run and the surface.
const SHAPES := {
	"pole": {"label": "%%CHARPY_SHAPE_POLE", "major": 0.25, "minor": 0.25, "graze_deg": 0.0},
	"bumper": {"label": "%%CHARPY_SHAPE_BUMPER", "major": 1.8, "minor": 0.4, "graze_deg": 0.0},
	"wall": {"label": "%%CHARPY_SHAPE_WALL", "major": 3.0, "minor": 2.0, "graze_deg": 0.0},
	"slide": {"label": "%%CHARPY_SHAPE_SLIDE", "major": 1.2, "minor": 0.5, "graze_deg": 20.0},
}


## The shape after [param shape] going [param step] places through SHAPES (wrapping round).
static func next_shape(shape: String, step: int) -> String:
	var keys := SHAPES.keys()
	var at := maxi(keys.find(shape), 0)
	return str(keys[posmod(at + step, keys.size())])


## [param kmh] moved by [param notches] wheel notches, within MIN_KMH..MAX_KMH.
static func next_kmh(kmh: int, notches: int) -> int:
	return clampi(kmh + notches * STEP_KMH, MIN_KMH, MAX_KMH)


## Speed towards the surface and along it (m/s) of a run at [param kmh] with [param shape].
static func speeds(shape: String, kmh: float) -> Vector2:
	var v := kmh / 3.6
	var graze := deg_to_rad(float(SHAPES.get(shape, SHAPES.pole).graze_deg))
	if graze <= 0.0:
		return Vector2(v, 0.0)
	return Vector2(v * sin(graze), v * cos(graze))


## Energy (J) a body of [param mass_kg] spends on its metal running into [param shape] at [param kmh]: the
## kinetic energy of its run towards the surface (an obstacle that does not give takes it all), and
## SLIDE_LOSS of the run along it.
static func energy_j(shape: String, kmh: float, mass_kg: float) -> float:
	var s := speeds(shape, kmh)
	return 0.5 * mass_kg * (s.x * s.x + SLIDE_LOSS * s.y * s.y)


## The blow, in the CharpyWatch form Vehicle.charpy_impact reads (world frame), of [param body] (its
## mass and its up) running into [param shape] at [param kmh], at [param point] where its surface faces
## [param outward]. [param aim]: the way the admin looks -- along it a glancing blow slides.
static func impact_of(body: Node3D, shape: String, kmh: float, point: Vector3, outward: Vector3,
		aim: Vector3) -> Dictionary:
	var n := outward.normalized()
	var s := speeds(shape, kmh)
	var energy := energy_j(shape, kmh, CharpyBody.hit_mass_of(body))
	var up := body.global_transform.basis.y.normalized()
	var across := up.cross(n)  # level across the face: a bumper and a wall lie that way
	if across.length_squared() < 1e-4:  # the roof or the floor: across the body
		across = body.global_transform.basis.x
	var slide_dir := aim - n * aim.dot(n)  # where the look runs along the surface
	if slide_dir.length_squared() < 1e-4:
		slide_dir = across
	slide_dir = slide_dir.normalized()
	var preset: Dictionary = SHAPES.get(shape, SHAPES.pole)
	return {
		"point": point, "normal": -n, "energy_j": energy, "share_j": energy, "kind": "static", "shape": -1,
		"closing_ms": s.x, "slide": slide_dir * s.y, "audible": true,
		"patch": {"major": float(preset.major), "minor": float(preset.minor),
				"axis": slide_dir if s.y > 0.0 else across.normalized()},
	}
