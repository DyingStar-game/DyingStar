@tool
extends Resource
## What a star is, from its own figures (the system's data, services/resourcesDynamic tarsis.json, stars[0]),
## and what those figures make it look like. StarView draws the star from it.
##
## The derived group is worked out once from the first one (grey Eddington atmosphere and Planck's law seen by the
## CIE observer; checked on the Sun's measured limb): nothing in it is chosen by eye.

const SOLAR_RADIUS_M := 6.957e8

## Name shown to the players.
@export var star_name: String = ""
## Spectral class letter (K: orange dwarf).
@export var spectral_type: String = ""
## Stage of its life (MS: main sequence, it burns its hydrogen).
@export var stage: String = ""
## Age, billions of years: an older star spins slower and carries fewer spots.
@export var age_gyr: float = 0.0
## Mass, in Suns.
@export var mass_sun: float = 0.0
## Radius, in Suns: with the distance it gives the size of the disc in the sky.
@export var radius_sun: float = 0.0
## Total light given off, watts: with the distance it gives how strong the starlight is.
@export var luminosity_w: float = 0.0
## Temperature of the surface, kelvins: the colour of the star.
@export var temperature_k: float = 0.0

@export_group("Derived")
## Linear colour of the whole disc, brightest channel 1 (the same as AtmosphereProfile.star_color).
@export var color: Color = Color.WHITE
## Darkening of the disc's edge per channel: I(mu) / I(1) = 1 - u (1 - mu^a). Higher = darker edge.
@export var limb_u: Vector3 = Vector3.ZERO
## Exponent a of that law, per channel. Higher = the darkening starts nearer the middle.
@export var limb_a: Vector3 = Vector3.ONE
## Planck's law round the star's temperature, per channel: I(T) / I(T0) = exp(k (1 - T0 / T)). Higher = a cool spot is darker.
@export var planck_k: Vector3 = Vector3.ONE
## Mean width of a granule, in star radii: the Sun's 1300 km scaled by temperature over gravity.
@export var granule_radii: float = 0.00169
## Days one turn takes at the equator, from the star's age and colour (Barnes 2007).
@export var rotation_days: float = 25.0


func radius_m() -> float:
	return radius_sun * SOLAR_RADIUS_M


## Sine of the disc's angular radius seen from [param distance_m] of the centre. Never 1: the eye stays outside.
func sin_radius_at(distance_m: float) -> float:
	return clampf(radius_m() / maxf(distance_m, 1.0), 0.0, 0.9999)


## Starlight received at [param distance_m], W/m2.
func irradiance_at(distance_m: float) -> float:
	return luminosity_w / (4.0 * PI * maxf(distance_m, radius_m()) ** 2)
