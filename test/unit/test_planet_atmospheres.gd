extends GutTest
## Every planet the atmosphere generator wrote a profile for wears it: its sky, and the air its vehicles
## drive in (AtmosphereProfile.air_density), are its own wherever a player is sent. Only Tarsis 3 had
## one: a player teleported elsewhere got no air at all. Read from the files: loading a planet scene
## headless pulls its whole terrain.

const ATMOSPHERES := "res://scenes/planet/atmospheres/"
const SYSTEM := "res://scenes/systems/tarsis/"


func test_every_generated_profile_is_worn_by_its_planet() -> void:
	var checked := 0
	for file: String in DirAccess.get_files_at(ATMOSPHERES):
		if not (file.begins_with("tarsis_") and file.ends_with(".tres")):
			continue  # earth_reference: the model's check, not a body of the game
		var scene := SYSTEM + file.get_basename() + ".tscn"
		assert_true(FileAccess.file_exists(scene), "%s has a planet scene" % file)
		var text := FileAccess.get_file_as_string(scene)
		assert_string_contains(text, 'path="%s%s"' % [ATMOSPHERES, file], "%s wears %s" % [scene.get_file(), file])
		assert_string_contains(text, "atmosphere_profile = ExtResource(", "%s: on its PlanetData" % scene.get_file())
		checked += 1
	assert_gte(checked, 8, "the eight planets of Tarsis")


func test_each_profile_carries_its_pressure() -> void:
	for file: String in DirAccess.get_files_at(ATMOSPHERES):
		if file.ends_with(".tres"):
			var air := load(ATMOSPHERES + file) as AtmosphereProfile
			assert_gt(air.surface_pressure_pa, 0.0, "%s: regenerated with its surface pressure" % file)
			assert_gt(air.air_density(0.0), 0.0, "%s: air to drive in" % file)


func test_the_evening_comes_from_the_air() -> void:
	# What a chameleon stone turns with (AtmosphereProfile.evening_sines): the light's own integral.
	var air := (load(ATMOSPHERES + "tarsis_3.tres") as AtmosphereProfile).duplicate() as AtmosphereProfile
	var evening := air.evening_sines()
	assert_almost_eq(evening.x, 0.17, 0.003, "tarsis_3: full with the star 10 degrees up")
	assert_almost_eq(evening.y, 0.40, 0.003, "tarsis_3: it begins at 24")
	for k in 2:
		var light := air.transmittance_to_star(0.0, evening[k], 0.0)
		var left := AtmosphereProfile.EVENING_FULL if k == 0 else AtmosphereProfile.EVENING_BEGINS
		assert_almost_eq(light.b / light.r, left, 0.002, "the light is that red there")
	air.mie_beta *= 10.0
	assert_eq(air.evening_sines(), evening, "dust makes no evening")
	air.rayleigh_beta *= 1.5
	var thicker := air.evening_sines()
	assert_gt(thicker.x, evening.x, "thicker air: full earlier")
	assert_gt(thicker.y, evening.y, "thicker air: it begins earlier")
	air.rayleigh_beta *= 100.0
	assert_gte(air.evening_sines().x, 0.99, "air that reddens the light at any height: always evening")
	assert_lt(AtmosphereProfile.new().evening_sines().y, 0.02, "no air: as the star sets")
	for file: String in DirAccess.get_files_at(ATMOSPHERES):
		if file.ends_with(".tres"):
			var sines := (load(ATMOSPHERES + file) as AtmosphereProfile).evening_sines()
			assert_gt(sines.y, sines.x, "%s: two ends for the shader" % file)
