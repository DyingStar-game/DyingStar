@tool
class_name AtmosphereProfile
extends Resource
## Physical description of one body's atmosphere.
##
## Derived ONCE at import time by addons/dyingstar/build_atmosphere_profiles.gd
## from the system JSON that `services/resourcesDynamic` serves; the client
## never recomputes the scattering integrals. The JSON stays the single source
## of truth for composition, pressure and thickness — never hand-edit the
## derived fields here, regenerate them.
##
## Every field is in SI units and in the body's own frame, so one shader can
## serve every body: an airless moon is the same shader with the betas at zero.

## Samples used when integrating the transmittance on the CPU, with the quadratic spacing described
## in _optical_depth. 64 lands within 0.2 % of a 4096-step reference at every altitude; a uniform
## march needs an order of magnitude more to do the same.
const EXTINCTION_STEPS := 64

## How much blue the air leaves in the star's light beside its red (1 = as much: not reddened) where an evening begins and
## where it is full (evening_sines): what Tarsis 3's air leaves with the star 24 and 10 degrees above the horizon.
const EVENING_BEGINS := 0.528
const EVENING_FULL := 0.236

## Step count -> where its steps end (_step_ends).
static var _ends_of: Dictionary = {}

## Radius of the body's reference sphere (m): the ground level altitudes are measured from.
@export var planet_radius: float = 0.0
## Height of the top of the atmosphere above the surface (m). 0 = airless body (no scattering).
@export var atmosphere_top: float = 0.0
## Surface gravity (m/s^2). Used at import to derive rayleigh_scale_height.
@export var gravity: float = 0.0
## Air pressure at the reference sphere (Pa), from the system JSON's pressure_bar. With the scale
## height and the gravity it gives the air's density at any altitude (air_density). 0 = not imported
## yet: regenerate the profiles (build_atmosphere_profiles.gd).
@export var surface_pressure_pa: float = 0.0

@export_group("Rayleigh")
## Scattering coefficient at ground level, 1/m, at 680 / 550 / 440 nm.
## Derived from the gas mix: beta = N0 * sum(x_i * sigma_i). These come out ~15%
## below the Nishita constants every tutorial copies, because those assume a flat
## refractive index instead of a dispersion formula.
@export var rayleigh_beta: Vector3 = Vector3.ZERO
## Rayleigh scale height (m): the altitude over which the gas density drops by a factor e
## (higher = thicker air aloft).
@export var rayleigh_scale_height: float = 0.0

@export_group("Mie / haze")
## Haze (Mie) scattering coefficient, 1/m at 680 / 550 / 440 nm, where the haze density is 1
## (ground level, or inside the slab when haze_top > 0).
@export var mie_beta: Vector3 = Vector3.ZERO
## Henyey-Greenstein asymmetry of the haze, -1..1: higher = more light scattered forward (brighter glow
## around the star).
@export var mie_g: float = 0.0
## 1.0 = non-absorbing (corundum). Below 1.0 the layer also darkens.
@export var mie_albedo: float = 1.0
## 0 = exponential profile with `mie_scale_height`.
## > 0 = a well-mixed SLAB between haze_bottom and haze_top, clear air on both sides.
@export var haze_top: float = 0.0               # m
## Floor of that slab. The dust is lifted and held by wind, so it does not reach the ground: on
## Sandbox it runs from 500 m to 4 km, which leaves the valleys UNDER the veil rather than in it —
## a permanent ceiling overhead and clear air to see across.
@export var haze_bottom: float = 0.0            # m
## Softness (m) of the haze slab's edges: half-width of the fade at both haze_bottom and haze_top.
@export var haze_falloff: float = 0.0
## Haze scale height (m) of the exponential profile. Only used when haze_top == 0.
@export var mie_scale_height: float = 1200.0

@export_group("Absorption")
## Ozone-like band absorption. Vector3.ZERO when the body has none.
@export var absorption_beta: Vector3 = Vector3.ZERO
## Altitude (m) of the centre of the absorption layer, where its density peaks.
@export var absorption_center: float = 25000.0
## Half-width (m) of the absorption layer: its density falls linearly to 0 this far from the centre.
@export var absorption_width: float = 15000.0

@export_group("Star and ground")
## Albedo of the GROUND, not the planetary (Bond) albedo the system JSON
## publishes: the haze above it is most of what the JSON figure measures.
@export var ground_albedo: float = 0.0
## Irradiance of the star at this body's distance (W/m2), above the atmosphere: how bright the sunlight is.
@export var star_irradiance: float = 0.0
## Apparent diameter of the star's disc in the sky (deg).
@export var star_angular_diameter: float = 0.0
## Effective temperature of the star, K. Drives the colour below.
@export var star_temperature: float = 0.0
## Linear colour of the star, normalised so its brightest channel is 1. Derived
## from star_temperature by a Planck spectrum through the CIE observer, so the
## magnitude stays with star_irradiance and only the hue lives here.
@export var star_color: Color = Color.WHITE


## True when this body has air to scatter light. Airless bodies keep a profile
## (radius and gravity are still useful) but must skip the scattering entirely.
func has_atmosphere() -> bool:
	return atmosphere_top > 0.0 and rayleigh_beta.length_squared() > 0.0


## Fraction of the star's light, per channel, that survives the trip down to
## [param altitude] when the star sits at [param sin_elevation] above the local
## horizon (that is up.dot(to_star), so 1 at the zenith and 0 at the horizon).
## Black when the planet itself is in the way.
##
## This mirrors what atmosphere_common.gdshaderinc integrates for the sky: the
## same profiles, the same coefficients. It cannot literally BE the same code —
## one is GLSL, the other GDScript — so the two are written to look alike, and
## the density functions below carry the same names as their shader twins.
## [param mie_scale] multiplies the Mie (dust) coefficients: 0 gives the light after the AIR alone,
## the veil left out (what the wind's dust is lit by before the dust over it, DustLight).
func transmittance_to_star(altitude: float, sin_elevation: float, mie_scale: float = 1.0) -> Color:
	if not has_atmosphere():
		return Color.WHITE  # no air to cross
	var top := planet_radius + atmosphere_top
	var sin_e := clampf(sin_elevation, -1.0, 1.0)
	var cos_e := sqrt(maxf(0.0, 1.0 - sin_e * sin_e))
	var origin := Vector3(0.0, planet_radius + altitude, 0.0)
	var dir := Vector3(cos_e, sin_e, 0.0)
	# The planet's own bulk blocks the ray: that IS the terminator, and it needs
	# no softening constant of its own.
	if _ray_sphere(origin, dir, planet_radius).x > 0.0:
		return Color.BLACK
	var exit := _ray_sphere(origin, dir, top).y
	if exit <= 0.0:
		return Color.WHITE
	var depth := _optical_depth(origin, dir, exit, EXTINCTION_STEPS, mie_scale)
	return Color(exp(-depth.x), exp(-depth.y), exp(-depth.z))


## The sines of the star's height between which this air reddens its light, x where the evening is full and y where it begins: what a
## stone whose colour turns with the light follows (Nova's "Couleur du soir"). By the same integral as the light itself, seen
## from the reference sphere, through the air alone: neither a dust veil nor a storm makes an evening of midday. Air too thin
## to redden the light, or none: the stone turns as the star sets. Air that reddens it at any height: it is always evening.
## 1 500 steps of the integral: once for a body, not every frame.
func evening_sines() -> Vector2:
	var sines := Vector2.ZERO
	for k in 2:
		var left: float = EVENING_FULL if k == 0 else EVENING_BEGINS
		var low := 0.0
		var high := 1.0
		for i in 12:
			var mid := 0.5 * (low + high)
			var light := transmittance_to_star(0.0, mid, 0.0)
			if light.b < left * light.r:
				low = mid
			else:
				high = mid
		sines[k] = high
	sines.y = maxf(sines.y, sines.x + 0.01)  # a shader's smoothstep wants two ends
	return sines


## Entry and exit distances of a ray through a sphere of [param radius] centred
## on the origin of this profile's frame, or (-1, -1) when it misses.
func _ray_sphere(origin: Vector3, dir: Vector3, radius: float) -> Vector2:
	var b := origin.dot(dir)
	var c := origin.length_squared() - radius * radius
	var d := b * b - c
	if d < 0.0:
		return Vector2(-1.0, -1.0)
	d = sqrt(d)
	return Vector2(-b - d, -b + d)


## Optical depth along a ray leaving [param origin], with QUADRATIC step spacing: fine near the
## start, coarse far away.
##
## Uniform steps fail badly here, and silently. The column is 110 km tall while Sandbox's haze is a
## 3.5 km slab at the bottom of it, so 24 even steps of 4.6 km either straddle the slab or miss it
## entirely depending on the observer's altitude — measured 126 % error on the vertical transmittance
## at 2000 m, which read 0.90 instead of 0.40. Since the density always falls off away from the
## observer on these rays, spacing the samples by i^2 puts them where the extinction actually is.
##
## The density functions below are written out here, and the terms that a zero coefficient cancels left out:
## called per step, they made the 64 steps of the 5 to 7 rays of a frame 3.5 % of the main thread
## (session of 2026-12-22). Same operations in the same order: same bits (test_optical_depth.gd).
func _optical_depth(origin: Vector3, dir: Vector3, distance: float, steps: int, mie_scale: float = 1.0) -> Vector3:
	var fars: PackedFloat64Array = _step_ends(steps)
	var depth := Vector3.ZERO
	var near := 0.0
	var mie: Vector3 = mie_beta * mie_scale
	var dusty: bool = mie != Vector3.ZERO
	var absorbs: bool = absorption_beta != Vector3.ZERO
	var slab: bool = haze_top > 0.0
	var b0: float = haze_bottom - haze_falloff
	var b1: float = haze_bottom + haze_falloff
	var t0: float = haze_top - haze_falloff
	var t1: float = haze_top + haze_falloff
	for i in steps:
		var far: float = distance * fars[i]
		# Never below the reference sphere: see atmo_altitude() in the shader. Sandbox's valleys go to
		# -1700 m, and an unclamped depth makes exp(+depth / scale_height) overflow.
		var altitude: float = maxf(0.0, (origin + dir * ((near + far) * 0.5)).length() - planet_radius)
		var here: Vector3 = rayleigh_beta * exp(-altitude / rayleigh_scale_height)  # rayleigh_density
		if dusty:  # mie_density
			if slab:
				here += mie * (smoothstep(b0, b1, altitude) * (1.0 - smoothstep(t0, t1, altitude)))
			else:
				here += mie * exp(-altitude / mie_scale_height)
		if absorbs:  # absorption_density
			here += absorption_beta * maxf(0.0, 1.0 - absf(altitude - absorption_center) / absorption_width)
		depth += here * (far - near)
		near = far
	return depth


## Where each of [param steps] steps ends, as a share of the ray (quadratic), worked out once per count.
static func _step_ends(steps: int) -> PackedFloat64Array:
	var ends: PackedFloat64Array = _ends_of.get(steps, PackedFloat64Array())
	if ends.is_empty():
		for i in steps:
			ends.append(pow(float(i + 1) / float(steps), 2.0))
		var all: Dictionary = _ends_of.duplicate()
		all[steps] = ends
		_ends_of = all  # replaced, never edited in place: a worker may be reading it
	return ends


## Mass density of the air (kg/m3) at [param altitude] (m) above the reference sphere; 0 when the
## pressure was never imported or the body has no air. Hydrostatic and isothermal, the same air the
## scattering uses: rho0 = P0 / (g H) since H = R T / (M g), falling by e every scale height. On
## Tarsis 3: 1.27 at the reference sphere, 0.77 at the villages' 5130 m.
func air_density(altitude: float) -> float:
	if surface_pressure_pa <= 0.0 or gravity <= 0.0 or rayleigh_scale_height <= 0.0:
		return 0.0
	return surface_pressure_pa / (gravity * rayleigh_scale_height) * rayleigh_density(altitude)


## Density profiles, normalised to 1 at ground level. Twins of the shader's.

func rayleigh_density(altitude: float) -> float:
	return exp(-altitude / rayleigh_scale_height)


func mie_density(altitude: float) -> float:
	if haze_top > 0.0:
		var below := smoothstep(haze_bottom - haze_falloff, haze_bottom + haze_falloff, altitude)
		var above := smoothstep(haze_top - haze_falloff, haze_top + haze_falloff, altitude)
		return below * (1.0 - above)
	return exp(-altitude / mie_scale_height)


func absorption_density(altitude: float) -> float:
	return maxf(0.0, 1.0 - absf(altitude - absorption_center) / absorption_width)
