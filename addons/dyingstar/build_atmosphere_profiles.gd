@tool
extends EditorScript

## Generates the AtmosphereProfile resource of every body whose atmosphere the
## system JSON describes.
##
## Single responsibility: turn a composition into scattering constants. The JSON
## served by services/resourcesDynamic is the source of truth for what the air
## is made of; this script does the physics ONCE, at edit time, so the client
## never integrates anything at runtime. The written .tres files are derived --
## never hand-edit them, regenerate them (same rule as build_shared_materials).
##
## Run it after the system data changes: the editor menu DyingStar > Rebuild atmosphere profiles, or
## from the script editor (File > Run, or Ctrl+Shift+X).
##
## The Mie/haze parameters cannot be derived from a gas mix: they come from an
## offline Mie-scattering computation on the suspended dust, and are pinned in
## HAZE below, with the study that produced them.

## Physical constants, SI. N_REF is the Loschmidt number, the number density the
## published refractive indices are measured at (273.15 K, 101325 Pa) -- mixing an
## index measured there with a density taken at another temperature is a silent
## 5 % error, so the two must be quoted together.
const K_BOLTZMANN := 1.380649e-23
const H_PLANCK := 6.62607015e-34
const C_LIGHT := 2.99792458e8
const R_GAS := 8.314462618
const N_REF := 2.6867811e25
const G_CONST := 6.67430e-11
const M_EARTH := 5.972e24
const R_SUN := 6.957e8
const L_SUN := 3.828e26
const T_SUN := 5772.0
const AU := 1.495978707e11

## RGB sampling wavelengths, micrometres.
const LAMBDA_R := 0.680
const LAMBDA_G := 0.550
const LAMBDA_B := 0.440

## Molar masses, kg/mol. A gas absent from this table cannot be handled: its
## refractivity is not sourced, and silently dropping it would renormalise the
## mix and produce a wrong beta. Bodies using one are skipped and reported.
## kg/mol. Sets the scale height, so a missing entry does not merely lose a gas --
## it makes the whole atmosphere the wrong height. _unknown_gases() reports any gas
## absent from here, and _refractivity() must learn the same gas at the same time.
const MOLAR_MASS := {
	"N2": 0.0280134,
	"O2": 0.0319988,
	"Ar": 0.0399480,
	"CO2": 0.0440095,
	"CH4": 0.0160425,
	"H2": 0.00201588,
	"He": 0.00400260,
	"Ne": 0.0201797,
	"H2O": 0.0180153,
	"NH3": 0.0170305,
	"SO2": 0.0640638,
	"C2H6": 0.0300690,
	"HCN": 0.0270253,
	"NO2": 0.0460055,
	"O3": 0.0479982,
}

## Haze, ground albedo and star colour cannot be derived from the JSON. Keyed by
## the Godot planet name, which is the body's SLOT in the system ("tarsis_3" is the
## third planet), not its identity. Sandbox and Gaea swapped slots when Sandbox moved
## in to 0.55 AU, so this key moved from tarsis_4 to tarsis_3 with it -- get that
## wrong and the corundum veil ends up on the wrong world, silently.
## See the atmosphere study for the derivation.
##
## Sandbox: mie_beta is calibrated so the vertical optical depth is 1.9037 with
## the capped density profile below, whose integral is haze_top = 3500 m. That
## depth is what pins the planet's published 0.32 albedo, so changing the profile
## means recomputing beta. mie_albedo is exactly 1.0 because corundum (Al2O3) has
## k close to 0 in the visible: the veil redistributes light, it never darkens.
const HAZE := {
	"tarsis_3": {
		"mie_beta": Vector3(5.544043e-04, 5.439069e-04, 5.322673e-04),
		"mie_g": 0.691,
		"mie_albedo": 1.0,
		"haze_top": 4000.0,
		"haze_bottom": 500.0,
		"haze_falloff": 500.0,
		"ground_albedo": 0.15,
	},
	# The jungle's planet: damp air full of spores, thin and golden, thickest at the ground (no slab, no dust sea). Chosen by eye.
	"tarsis_4": {
		"mie_beta": Vector3(4.6e-05, 3.7e-05, 2.3e-05),
		"mie_g": 0.76,
		"mie_albedo": 0.97,
		"mie_scale_height": 900.0,
		"haze_top": 0.0,
		"haze_bottom": 0.0,
		"haze_falloff": 0.0,
		"ground_albedo": 0.0,
	},
}

## Earth air, used to validate the whole chain: everyone knows what a blue sky
## looks like, so a wrong model shows up here and not on an alien planet.
const EARTH_MIX := {"N2": 0.78084, "O2": 0.20946, "Ar": 0.00934, "CO2": 0.00036}
const EARTH_PRESSURE_BAR := 1.01325
const EARTH_TEMPERATURE := 288.15
const EARTH_GRAVITY := 9.80665
const EARTH_RADIUS := 6371000.0
const EARTH_ATMOSPHERE_TOP := 100000.0

const OUTPUT_DIR := "res://scenes/planet/atmospheres"

## The system JSON lives in the sibling `services` repository, outside res://.
## Resolved from the project folder so it follows the standard workspace layout.
const SYSTEM_JSON_RELATIVE := "../services/resourcesDynamic/data/system/tarsis.json"

## Build without writing: every profile goes into [member built] (body name -> AtmosphereProfile) instead of
## its file. What test_derived_profiles_current runs, on the tool's source compiled as a plain script.
var dry_run := false
var built: Dictionary = {}


## Outcome of a build pass, so the run reports without parsing logs.
class Report extends RefCounted:
	var written: PackedStringArray = []
	var skipped: PackedStringArray = []
	var warnings: PackedStringArray = []
	var errors: PackedStringArray = []


func _run() -> void:
	var report := Report.new()
	var system := _read_system_json(report)
	if not system.is_empty():
		_build_system(system, report)
	_build_earth_reference(report)
	_register_written_resources(report)
	_print_report(report)


## Registers the generated resources so they appear in the FileSystem dock.
func _register_written_resources(report: Report) -> void:
	var filesystem := EditorInterface.get_resource_filesystem()
	for path in report.written:
		filesystem.update_file(path)


func _read_system_json(report: Report) -> Dictionary:
	var path := system_json_path()
	if not FileAccess.file_exists(path):
		report.errors.append("System JSON not found at %s" % path)
		return {}
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		report.errors.append("%s is not valid JSON." % path)
		return {}
	report.warnings.append("Read %s" % path)
	return parsed as Dictionary


func _build_system(system: Dictionary, report: Report) -> void:
	var flat: Dictionary = system.get("flat", {})
	var structured: Dictionary = system.get("structured", {})
	var star := _read_star(structured, report)
	if star.is_empty():
		return
	var planets: Array = structured.get("planets", [])
	for index in planets.size():
		_build_planet(planets[index], index, flat, star, report)
		for moon: Dictionary in planets[index].get("moons", []):
			_build_moon(moon, index, planets[index], star, report)


## Star constants shared by every body. temp_K is RE-DERIVED from luminosity and
## radius rather than trusted: Stefan-Boltzmann ties the three together, and a
## generator that gets the exponent wrong publishes a temperature contradicting
## its own luminosity. The luminosity is the figure the rest of the file agrees with.
func _read_star(structured: Dictionary, report: Report) -> Dictionary:
	var stars: Array = structured.get("stars", [])
	if stars.is_empty():
		report.errors.append("The system JSON declares no star.")
		return {}
	var star: Dictionary = stars[0]
	var luminosity_w: float = float(star.get("luminosity_W", 0.0))
	var radius_sun: float = float(star.get("radius_Sun", 0.0))
	if luminosity_w <= 0.0 or radius_sun <= 0.0:
		report.errors.append("The star has no usable luminosity/radius.")
		return {}
	var luminosity_lsun: float = luminosity_w / L_SUN
	var derived_temp: float = T_SUN * pow(luminosity_lsun / (radius_sun * radius_sun), 0.25)
	var published_temp: float = float(star.get("temp_K", 0.0))
	if published_temp > 0.0 and absf(derived_temp - published_temp) > 0.01 * derived_temp:
		report.warnings.append(
			"Star temp_K reads %.0f K, but its own luminosity and radius give %.0f K. Using %.0f K."
			% [published_temp, derived_temp, derived_temp]
		)
	return {
		"luminosity_w": luminosity_w,
		"radius_m": radius_sun * R_SUN,
		"temperature": derived_temp,
		"color": _blackbody_color(derived_temp),
	}


func _build_planet(planet: Dictionary, index: int, flat: Dictionary, star: Dictionary, report: Report) -> void:
	var planet_name := "tarsis_%d" % (index + 1)
	var atmosphere: Dictionary = planet.get("atmosphere", {})
	var radius: float = float(planet.get("radius_km", 0.0)) * 1000.0
	_build_body({
		"name": planet_name,
		"display": str(flat.get("P%d_Name" % (index + 1), planet_name)),
		"gases": atmosphere.get("gases_pct", {}),
		"pressure_bar": float(atmosphere.get("pressure_bar", 0.0)),
		"thickness_km": float(atmosphere.get("thickness_km", 0.0)),
		"temperature": float(flat.get("P%d_T_Surface_K" % (index + 1), 0.0)),
		"radius": radius,
		"gravity": G_CONST * float(planet.get("mass_Me", 0.0)) * M_EARTH / (radius * radius) if radius > 0.0 else 0.0,
		"distance": float(planet.get("semi_major_AU", 0.0)) * AU,
	}, star, report)


## A moon's air, by the same physics as a planet's: written as tarsis_<planet>_<moon>, the name of its
## scene. The JSON nests it under atmosphere.meta and gives no surface temperature: the mean of its day
## and night ones stands for it (its equilibrium one when they are missing). The JSON also publishes a
## scale height, which the moon's own mass, radius and gases contradict (P5_M2: 7.6 km published,
## R T / (M g) = 17.8 km): the derived one is used, as for a planet, and the gap reported.
func _build_moon(moon: Dictionary, planet_index: int, planet: Dictionary, star: Dictionary,
		report: Report) -> void:
	var atmosphere: Dictionary = moon.get("atmosphere", {})
	var meta: Dictionary = atmosphere.get("meta", {})
	var temps: Dictionary = moon.get("temperatures", {})
	var temperature: float = float(temps.get("Teq_K", 0.0))
	if temps.has("T_day_K") and temps.has("T_night_K"):
		temperature = 0.5 * (float(temps["T_day_K"]) + float(temps["T_night_K"]))
	var radius: float = float(moon.get("radius_km", 0.0)) * 1000.0
	var mass: float = float(moon.get("mass_kg", 0.0))
	if mass <= 0.0:
		mass = float(moon.get("mass_Me", 0.0)) * M_EARTH
	var body_name := "tarsis_%d_%d" % [planet_index + 1, int(moon.get("index", 0))]
	var profile := _build_body({
		"name": body_name,
		"display": str(moon.get("name", body_name)),
		"gases": atmosphere.get("gases_pct", {}),
		"pressure_bar": float(meta.get("pressure_bar", 0.0)),
		"thickness_km": float(meta.get("thickness_km", 0.0)),
		"temperature": temperature,
		"radius": radius,
		"gravity": G_CONST * mass / (radius * radius) if radius > 0.0 else 0.0,
		"distance": float(planet.get("semi_major_AU", 0.0)) * AU,  # the star sees the moon where its planet is
	}, star, report)
	var published_km: float = float(meta.get("scale_height_km", 0.0))
	if profile != null and published_km > 0.0:
		var derived_km: float = profile.rayleigh_scale_height / 1000.0
		if absf(derived_km - published_km) > 0.2 * published_km:
			report.warnings.append("%s (%s): the JSON's scale height %.1f km contradicts its mass, radius and gases "
					% [body_name, moon.get("name", ""), published_km]
					+ "(R T / (M g) = %.1f km). The derived one is used." % derived_km)


## One body's profile from [param body] {name, display, gases, pressure_bar, thickness_km, temperature,
## radius, gravity, distance}, written to OUTPUT_DIR; null when it was skipped (and why is reported).
func _build_body(body: Dictionary, star: Dictionary, report: Report) -> AtmosphereProfile:
	var body_name: String = body["name"]
	var display_name: String = body["display"]
	var gases: Dictionary = body["gases"]
	var thickness_km: float = body["thickness_km"]
	var pressure_bar: float = body["pressure_bar"]
	if gases.is_empty() or thickness_km <= 0.0 or pressure_bar <= 0.0:
		report.skipped.append("%s (%s): airless" % [body_name, display_name])
		return null
	var unknown := _unknown_gases(gases)
	if not unknown.is_empty():
		report.skipped.append(
			"%s (%s): no sourced refractivity for %s" % [body_name, display_name, ", ".join(unknown)]
		)
		return null
	var temperature: float = body["temperature"]
	if temperature <= 0.0:
		report.skipped.append("%s (%s): no surface temperature" % [body_name, display_name])
		return null

	var mix := _normalised_mix(gases, body_name, display_name, report)
	var gravity: float = body["gravity"]
	var distance: float = body["distance"]

	var profile := AtmosphereProfile.new()
	profile.planet_radius = body["radius"]
	profile.atmosphere_top = thickness_km * 1000.0
	profile.gravity = gravity
	profile.rayleigh_scale_height = _scale_height(mix, temperature, gravity)
	profile.rayleigh_beta = _rayleigh_beta(mix, pressure_bar, temperature)
	profile.surface_pressure_pa = pressure_bar * 1e5  # air_density: the doors' wind
	profile.star_temperature = star["temperature"]
	profile.star_color = star["color"]
	profile.star_irradiance = star["luminosity_w"] / (4.0 * PI * distance * distance)
	profile.star_angular_diameter = rad_to_deg(2.0 * atan(star["radius_m"] / distance))
	_apply_haze(profile, body_name, display_name, report)
	_write_profile(profile, body_name, report)
	return profile


## Gas fractions, renormalised to 1. The JSON publishes percentages that do not
## always add up (Sandbox once shipped a mix summing to 106 %), and a mix that
## does not close is a data bug worth naming, not something to rescale in silence.
func _normalised_mix(gases: Dictionary, planet_name: String, display_name: String, report: Report) -> Dictionary:
	var total := 0.0
	for gas in gases:
		total += float(gases[gas])
	if absf(total - 100.0) > 0.5:
		report.warnings.append(
			"%s (%s): the gas mix adds up to %.2f %%, not 100 %%. Renormalised, but the data is wrong."
			% [planet_name, display_name, total]
		)
	var mix := {}
	for gas in gases:
		mix[gas] = float(gases[gas]) / total
	return mix


func _unknown_gases(gases: Dictionary) -> PackedStringArray:
	var unknown := PackedStringArray()
	for gas in gases:
		if not MOLAR_MASS.has(gas):
			unknown.append(str(gas))
	return unknown


## Molar mass of the mix, kg/mol.
func _molar_mass(mix: Dictionary) -> float:
	var mass := 0.0
	for gas in mix:
		mass += float(mix[gas]) * float(MOLAR_MASS[gas])
	return mass


## H = R T / (M g): the altitude over which pressure falls by a factor e.
func _scale_height(mix: Dictionary, temperature: float, gravity: float) -> float:
	return R_GAS * temperature / (_molar_mass(mix) * gravity)


## beta = N0 * sum(x_i * sigma_i), evaluated at 680 / 550 / 440 nm, in 1/m.
func _rayleigh_beta(mix: Dictionary, pressure_bar: float, temperature: float) -> Vector3:
	var number_density := pressure_bar * 1e5 / (K_BOLTZMANN * temperature)
	return Vector3(
		number_density * _cross_section_mix(mix, LAMBDA_R),
		number_density * _cross_section_mix(mix, LAMBDA_G),
		number_density * _cross_section_mix(mix, LAMBDA_B)
	)


func _cross_section_mix(mix: Dictionary, lambda_um: float) -> float:
	var total := 0.0
	for gas in mix:
		total += float(mix[gas]) * _cross_section(str(gas), lambda_um)
	return total


## Rayleigh cross-section of one gas, m^2:
##   sigma = 24 pi^3 (n^2-1)^2 / (lambda^4 N_ref^2 (n^2+2)^2) * F_king
func _cross_section(gas: String, lambda_um: float) -> float:
	var n := 1.0 + _refractivity(gas, lambda_um)
	var n2 := n * n
	var lambda_m := lambda_um * 1e-6
	var numerator := 24.0 * PI * PI * PI * pow(n2 - 1.0, 2.0)
	var denominator := pow(lambda_m, 4.0) * N_REF * N_REF * pow(n2 + 2.0, 2.0)
	return numerator / denominator * _king_factor(gas, lambda_um)


## n - 1 at 273.15 K / 101325 Pa. N2 and O2 carry their dispersion formula (they
## are most of Earth-like air and the wavelength dependence matters); the others are
## flat values at ~550 nm, where their dispersion across the visible is well under
## the uncertainty on the value itself.
##
## An unknown gas returns 0, which does not mean "a bit less blue" -- it means that
## fraction of the air scatters NOTHING. The mix is renormalised to 1 before this is
## called, so an unlisted gas silently dilutes every other one. That was the state of
## Tarsis 5 and 6: 86-87 % H2 and 12 % He, neither listed, so the two gas giants had
## essentially no sky at all. Add the gas here before adding it to a planet.
func _refractivity(gas: String, lambda_um: float) -> float:
	var inverse_um := 1.0 / lambda_um
	match gas:
		"N2":
			return (6855.200 + 3243157.0 / (144.0 - inverse_um * inverse_um)) * 1e-8
		"O2":
			var inverse_cm := 1.0 / (lambda_um * 1e-4)
			return (20564.8 + 2.480899e13 / (4.09e9 - inverse_cm * inverse_cm)) * 1e-8
		"Ar":
			return 2.825e-4
		"CO2":
			return 4.49e-4
		"CH4":
			return 4.41e-4
		# --- well measured, and each is the bulk of some body's air -------------------
		"H2":
			return 1.36e-4   # the giants are 86-87 % this
		"He":
			return 3.50e-5   # barely refracts: a helium sky is nearly colourless
		"Ne":
			return 6.71e-5   # 22 % of Gaea's new moon
		"H2O":
			return 2.56e-4   # vapour, at the same reference density as the rest
		"NH3":
			return 3.76e-4
		"SO2":
			return 6.86e-4
		"C2H6":
			return 7.50e-4
		# --- rougher, and deliberately so ---------------------------------------------
		# These three never exceed 0.2 % of any atmosphere here, so a 10 % error on the
		# value moves no sky by anything anyone could see. Replace them with measured
		# figures before promoting any of them to a major constituent.
		"HCN":
			return 4.6e-4
		"NO2":
			return 5.0e-4
		"O3":
			return 5.4e-4
	return 0.0


## King correction factor: how much a molecule's anisotropy raises its scattering
## above the ideal isotropic case.
func _king_factor(gas: String, lambda_um: float) -> float:
	var l2 := lambda_um * lambda_um
	match gas:
		"N2":
			return 1.034 + 3.17e-4 / l2
		"O2":
			return 1.096 + 1.385e-3 / l2 + 1.448e-4 / (l2 * l2)
		"CO2":
			return 1.15
		# F_king = (6 + 3d) / (6 - 7d) from the depolarisation d. Monatomic gases are
		# perfectly isotropic, so He, Ne and Ar are exactly 1 and fall through below.
		"H2":
			return 1.036
		"H2O":
			return 1.003
		"NH3":
			return 1.009
		"SO2":
			return 1.13
		"C2H6":
			return 1.05
	return 1.0


func _apply_haze(profile: AtmosphereProfile, planet_name: String, display_name: String, report: Report) -> void:
	if not HAZE.has(planet_name):
		report.warnings.append(
			"%s (%s): no haze data, written with Rayleigh only." % [planet_name, display_name]
		)
		return
	var haze: Dictionary = HAZE[planet_name]
	profile.mie_beta = haze["mie_beta"]
	profile.mie_g = haze["mie_g"]
	profile.mie_albedo = haze["mie_albedo"]
	profile.mie_scale_height = haze.get("mie_scale_height", profile.mie_scale_height)
	profile.haze_top = haze["haze_top"]
	profile.haze_bottom = haze["haze_bottom"]
	profile.haze_falloff = haze["haze_falloff"]
	profile.ground_albedo = haze["ground_albedo"]


## Earth, through the exact same code path as any alien body. Its Rayleigh optical
## depth at 550 nm must come out at 0.0970 (Bodhaine 1999 measures 0.0973); if it
## does not, the model is wrong, and no amount of tuning Sandbox will fix that.
func _build_earth_reference(report: Report) -> void:
	var profile := AtmosphereProfile.new()
	profile.planet_radius = EARTH_RADIUS
	profile.atmosphere_top = EARTH_ATMOSPHERE_TOP
	profile.gravity = EARTH_GRAVITY
	profile.rayleigh_scale_height = _scale_height(EARTH_MIX, EARTH_TEMPERATURE, EARTH_GRAVITY)
	profile.rayleigh_beta = _rayleigh_beta(EARTH_MIX, EARTH_PRESSURE_BAR, EARTH_TEMPERATURE)
	profile.surface_pressure_pa = EARTH_PRESSURE_BAR * 1e5
	# Haze and ozone are measured, not derived from a gas mix.
	profile.mie_beta = Vector3(2.1e-05, 2.1e-05, 2.1e-05)
	profile.mie_g = 0.76
	profile.mie_albedo = 0.9
	profile.mie_scale_height = 1200.0
	profile.absorption_beta = Vector3(0.650e-06, 1.881e-06, 0.085e-06)
	profile.ground_albedo = 0.15
	profile.star_temperature = T_SUN
	profile.star_color = _blackbody_color(T_SUN)
	profile.star_irradiance = 1361.0
	profile.star_angular_diameter = 0.5334
	var optical_depth: float = profile.rayleigh_beta.y * profile.rayleigh_scale_height
	report.warnings.append(
		"Earth check: zenith Rayleigh optical depth at 550 nm = %.4f (Bodhaine 1999: 0.0973)."
		% optical_depth
	)
	_write_profile(profile, "earth_reference", report)


## Linear colour of a black body at [param temperature], normalised so its
## brightest channel is 1. The magnitude of the light belongs to star_irradiance,
## so only the hue is kept here: a cooler star does not become a dimmer one.
##
## Planck spectrum through the CIE 1931 observer, then XYZ to linear sRGB. The
## observer uses Wyman's multi-lobe Gaussian fit rather than a sampled table:
## a handful of coefficients reproduce it to well under a perceptible step.
func _blackbody_color(temperature: float) -> Color:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	for nanometres in range(380, 781):
		var radiance := _planck(float(nanometres), temperature)
		x += radiance * _cie_x(float(nanometres))
		y += radiance * _cie_y(float(nanometres))
		z += radiance * _cie_z(float(nanometres))
	var red := maxf(0.0, 3.2406 * x - 1.5372 * y - 0.4986 * z)
	var green := maxf(0.0, -0.9689 * x + 1.8758 * y + 0.0415 * z)
	var blue := maxf(0.0, 0.0557 * x - 0.2040 * y + 1.0570 * z)
	var brightest := maxf(red, maxf(green, blue))
	if brightest <= 0.0:
		return Color.WHITE
	return Color(red / brightest, green / brightest, blue / brightest)


## Spectral radiance of a black body, W/m3/sr, at [param nanometres] and [param temperature].
func _planck(nanometres: float, temperature: float) -> float:
	var wavelength := nanometres * 1e-9
	var exponent := H_PLANCK * C_LIGHT / (wavelength * K_BOLTZMANN * temperature)
	return 2.0 * H_PLANCK * C_LIGHT * C_LIGHT / pow(wavelength, 5.0) / (exp(exponent) - 1.0)


## One asymmetric Gaussian lobe of the colour-matching fit.
func _cie_lobe(nanometres: float, centre: float, width_low: float, width_high: float) -> float:
	var width := width_low if nanometres < centre else width_high
	var t := (nanometres - centre) / width
	return exp(-0.5 * t * t)


func _cie_x(nanometres: float) -> float:
	var orange := 1.056 * _cie_lobe(nanometres, 599.8, 37.9, 31.0)
	var violet := 0.362 * _cie_lobe(nanometres, 442.0, 16.0, 26.7)
	var dip := 0.065 * _cie_lobe(nanometres, 501.1, 20.4, 26.2)
	return orange + violet - dip


func _cie_y(nanometres: float) -> float:
	var yellow := 0.821 * _cie_lobe(nanometres, 568.8, 46.9, 40.5)
	var green := 0.286 * _cie_lobe(nanometres, 530.9, 16.3, 31.1)
	return yellow + green


func _cie_z(nanometres: float) -> float:
	var blue := 1.217 * _cie_lobe(nanometres, 437.0, 11.8, 36.0)
	var indigo := 0.681 * _cie_lobe(nanometres, 459.0, 26.0, 13.8)
	return blue + indigo


## Where the system JSON is read: [constant SYSTEM_JSON_RELATIVE] beside the project, or under the services
## checkout named by DS_SERVICES_DIR (the CI clones it next to the project; a test may point elsewhere).
static func system_json_path() -> String:
	var services: String = OS.get_environment("DS_SERVICES_DIR")
	if not services.is_empty():
		return services.path_join("resourcesDynamic/data/system/tarsis.json")
	return ProjectSettings.globalize_path("res://").path_join(SYSTEM_JSON_RELATIVE).simplify_path()


## Writes [param profile] over its file, keeping the file's uid: a profile saved as a new resource loses it,
## and the planet scenes that reference the file by uid would lose their sky.
func _write_profile(profile: AtmosphereProfile, body_name: String, report: Report) -> void:
	if dry_run:
		built[body_name] = profile
		return
	var path := "%s/%s.tres" % [OUTPUT_DIR, body_name]
	var uid := ResourceLoader.get_resource_uid(path) if ResourceLoader.exists(path) else ResourceUID.INVALID_ID
	var error := ResourceSaver.save(profile, path)
	if error != OK:
		report.errors.append("Could not write %s (error %d)." % [path, error])
		return
	if uid != ResourceUID.INVALID_ID:
		ResourceSaver.set_uid(path, uid)
	report.written.append(path)


func _print_report(report: Report) -> void:
	print("--- atmosphere profiles ---")
	for line in report.warnings:
		print("  note:    ", line)
	for line in report.skipped:
		print("  skipped: ", line)
	for line in report.written:
		print("  written: ", line)
	for line in report.errors:
		printerr("  ERROR:   ", line)
	print("%d written, %d skipped, %d errors."
		% [report.written.size(), report.skipped.size(), report.errors.size()])
