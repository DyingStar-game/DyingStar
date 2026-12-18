@tool
extends RefCounted

## The TurnTable's game lighting, left for Blender.
##
## Blender's "DyingStar Visual Settings" (tools/blender_scripts/addons/dyingstar_material_library/
## visual_settings.py) lights the artist's scene as the TurnTable does. Blender cannot run the game's sky shader,
## so the TurnTable hands over what it computed: the sky as a panorama (an HDR image of the radiance the asset is
## lit by) and its sun (direction, colour, energy). Whatever planet and sun height are chosen in the TurnTable is
## what Blender gets: a new body of air needs nothing here.
##
## The panorama is the sky's radiance cubemap, the one Godot lights and reflects with, which holds no star disc
## (sky.gdshader leaves it out of that pass): the sun travels as a light, never twice.

const DIR := "res://.godot/dyingstar/game_light"
const SKY_FILE := "sky.exr"
const LIGHT_FILE := "light.json"
## Size of the panorama, pixels: enough for the light an asset receives, not a backdrop to look at.
const SIZE := Vector2i(1024, 512)
## Seconds the lighting must stay unchanged before it is written: a slider being dragged writes once, at the end.
const DELAY := 0.5


## What Blender needs of the sun and the sky, as JSON-ready values. [param to_star] points from the asset at the
## star, in Godot's axes (Y up); [param energy] is the DirectionalLight3D's.
static func describe(planet: String, elevation: float, azimuth: float, to_star: Vector3, colour: Color,
		energy: float, angular_diameter: float, sky_energy: float) -> Dictionary:
	var linear := colour.srgb_to_linear()
	return {
		"planet": planet,
		"elevation_deg": elevation,
		"azimuth_deg": azimuth,
		"sun": {
			"to_star": [to_star.x, to_star.y, to_star.z],
			"color_linear": [linear.r, linear.g, linear.b],
			"energy": energy,
			"angular_diameter_deg": angular_diameter,
		},
		"sky": {"file": SKY_FILE, "energy": sky_energy, "axes": "godot_panorama"},
	}


## Write the sky of [param environment] and [param info] (describe()) for Blender. Returns OK, or why not.
static func write(environment: Environment, info: Dictionary) -> Error:
	if environment == null or environment.sky == null:
		return ERR_UNCONFIGURED
	var folder := ProjectSettings.globalize_path(DIR)
	var made := DirAccess.make_dir_recursive_absolute(folder)
	if made != OK:
		return made
	var image := RenderingServer.sky_bake_panorama(environment.sky.get_rid(),
			environment.background_energy_multiplier, false, SIZE)
	if image == null or image.is_empty():
		return ERR_UNAVAILABLE  # a renderer without a sky (headless), or a radiance not drawn yet
	var saved := image.save_exr(folder.path_join(SKY_FILE))
	if saved != OK:
		return saved
	# The description last: Blender reloads when it changes, by which time the image is complete.
	var file := FileAccess.open(folder.path_join(LIGHT_FILE), FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(info, "  "))
	file.close()
	return OK
