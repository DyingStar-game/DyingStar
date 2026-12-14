extends RefCounted
## The prevailing wind of a body, for what the wind shapes on the ground (dunes, sand shadows, wind-cut stones).
##
## A climate, not the weather of the moment: a pure function of the latitude, the same on every machine and
## for ever, so the scatter can turn its objects by it (NovaScatter, "Orientation au vent"). Three belts a
## hemisphere, as on a rotating planet: trade winds blowing west from the equator to 30 degrees, westerlies
## blowing east around 45 degrees, polar easterlies beyond 60 degrees, each bent towards the equator or the
## pole as it turns. No trigonometry: polynomials of the direction's own coordinates, bit for bit alike everywhere.

## Share of the wind blowing along the meridian where the belts turn (0 = always due east or west).
const MERIDIAN_SHARE := 0.35


## The unit vector the wind blows TOWARDS at [param up] (a unit direction from the body's centre, +Y its north
## pole), tangent to the ground. At a pole (no east there): any fixed tangent.
static func prevailing(up: Vector3) -> Vector3:
	var s := clampf(up.y, -1.0, 1.0)  # sine of the latitude
	var c2 := 1.0 - s * s
	if c2 < 1e-9:
		return Vector3.RIGHT
	var c := sqrt(c2)
	var east := Vector3(up.z, 0.0, -up.x) / c
	var north := Vector3(-up.x * s, c2, -up.z * s) / c
	# cos and sin of four times the latitude: -1 at the equator (west), +1 at 45 degrees (east), -1 at the pole.
	var cos4 := 1.0 - 8.0 * s * s * c2
	var sin4 := 4.0 * s * c * (1.0 - 2.0 * s * s)
	return (east * -cos4 - north * (MERIDIAN_SHARE * sin4)).normalized()
