@tool
extends RefCounted

## The game's daylight as numbers, in one place: the look of the frame (AgX and what follows it), the sky
## shader's constants for a body's air, the sky's exposure, the sun's colour and strength through that air.
##
## Two readers, one source: the running game (AtmosphereRenderer, PlayerSunLight delegate here) and the
## editor's Asset TurnTable, which lights an asset as the game would without a player or a planet. A change to
## the game's look made here is the TurnTable's at once; a copy of these numbers in the tool would have drifted
## at the first tuning of the sky.
##
## Pure: no node, no autoload, @tool so the editor may call it. The camera-dependent parts (where the planet is
## from the eye, the dust sea, the weather) stay with AtmosphereRenderer.

## The look of the frame (apply_look): exposure before the AgX tone mapper, then saturation and contrast after
## it (1 = unchanged). Chosen by the team in the render lab, 2026-11-27/28.
const LOOK_EXPOSURE := 1.45
const LOOK_SATURATION := 0.9
const LOOK_CONTRAST := 1.12

## The sun's energy before the air takes its share (PlayerSunLight.sun_energy): it carries the whole of daytime.
const SUN_ENERGY := 2.0
## A shadow stops all of the direct light; the sky's ambient fills it (PlayerSunLight, measured 2026-10-23).
const SUN_SHADOW_OPACITY := 1.0
const SUN_SHADOW_BLUR := 1.649


## The game's look of the frame: the AgX tone mapper (natural highlights, Blender's default: an asset looks in
## game as it did in Blender), its own contrast and white left at the engine's, lifted by LOOK_EXPOSURE, then a
## touch more contrast and a touch less saturation after it.
static func apply_look(env: Environment) -> void:
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = LOOK_EXPOSURE
	env.adjustment_enabled = true
	env.adjustment_saturation = LOOK_SATURATION
	env.adjustment_contrast = LOOK_CONTRAST


## The sky shader's constants that come from the body's air alone (sky.gdshader, atmosphere_common.gdshaderinc).
## Not in it: where the planet is from the eye, the star's direction, the step counts, the exposure, the haze.
static func sky_uniforms(profile: AtmosphereProfile) -> Dictionary:
	return {
		"planet_radius": profile.planet_radius,
		"atmosphere_top": profile.atmosphere_top,
		"rayleigh_beta": profile.rayleigh_beta,
		"rayleigh_scale_height": profile.rayleigh_scale_height,
		"mie_g": profile.mie_g,
		"mie_albedo": profile.mie_albedo,
		"mie_scale_height": maxf(profile.mie_scale_height, 1.0),
		"absorption_beta": profile.absorption_beta,
		"absorption_center": profile.absorption_center,
		"absorption_width": maxf(profile.absorption_width, 1.0),
		"star_irradiance": profile.star_irradiance,
		"star_color": Vector3(profile.star_color.r, profile.star_color.g, profile.star_color.b),
	}


## The haze slab of a clear sky (no dust sea), raised by [param lift] metres (a measurement switch of the game).
static func haze_uniforms(profile: AtmosphereProfile, lift: float = 0.0) -> Dictionary:
	return {"mie_beta": profile.mie_beta, "haze_top": profile.haze_top + lift, "haze_bottom": profile.haze_bottom + lift,
			"haze_falloff": maxf(profile.haze_falloff, 1.0)}


## How bright the sky is drawn next to a sun of [param sun_energy]: the star's irradiance mapped onto the light's
## engine energy, so sky and sunlit ground keep the ratio they have in nature.
static func sky_exposure(profile: AtmosphereProfile, sun_energy: float, scale: float = 1.0) -> float:
	if profile.star_irradiance <= 0.0:
		return 0.0
	return PI * sun_energy / profile.star_irradiance * scale


## Split a transmittance into a HUE and a BRIGHTNESS, exactly: the colour is the transmittance divided by its
## strongest channel (the energy carries that channel). Never re-normalised to white: a K star keeps its warmth
## through any amount of air.
static func star_tint(extinction: Color) -> Color:
	var brightest := maxf(extinction.r, maxf(extinction.g, extinction.b))
	if brightest <= 0.0:
		return Color.WHITE
	return Color(extinction.r / brightest, extinction.g / brightest, extinction.b / brightest)


## The sun of a body of air [param profile] seen from [param altitude] metres with the star [param sin_elevation]
## above the horizon: {color, energy}, as PlayerSunLight lights the ground (no altitude cross-fade, no mine).
static func sun_light(profile: AtmosphereProfile, altitude: float, sin_elevation: float) -> Dictionary:
	var air := Color.WHITE
	if profile != null and profile.has_atmosphere():
		air = profile.transmittance_to_star(altitude, sin_elevation)
	elif sin_elevation <= 0.0:
		air = Color.BLACK
	var brightest := maxf(air.r, maxf(air.g, air.b))
	return {"color": star_tint(air), "energy": SUN_ENERGY * brightest}


## Orientation for a light shining FROM a body TOWARD the viewer, given the unit vector [param to_source]
## pointing at that body. Built explicitly, never with look_at(): at astronomic coordinates its target comes out
## wrong. A DirectionalLight shines along its -Z, so its +Z axis must BE to_source.
static func aim_basis(to_source: Vector3, up_reference: Vector3, fallback_axis: Vector3) -> Basis:
	var up_ref: Vector3 = up_reference
	if absf(up_reference.dot(to_source)) >= 0.999:
		up_ref = fallback_axis
	var x_axis: Vector3 = up_ref.cross(to_source)
	if x_axis.length_squared() < 0.000001:
		x_axis = fallback_axis.cross(to_source)  # degenerate: source straight overhead
	x_axis = x_axis.normalized()
	var y_axis: Vector3 = to_source.cross(x_axis).normalized()
	return Basis(x_axis, y_axis, to_source)
