extends GutTest
## The system's star as it is drawn (StarView, StarProfile): its size and strength against the bodies' own atmosphere
## profiles, its spots, and the exposure it must give back.

const StarView := preload("res://scenes/player/star_view.gd")
const AU := 1.495978707e11
const PROFILE := StarView.PROFILE


func test_the_star_is_the_one_the_atmospheres_were_built_for() -> void:
	for path: String in ["tarsis_1", "tarsis_3", "tarsis_4"]:
		var air: AtmosphereProfile = load("res://scenes/planet/atmospheres/%s.tres" % path)
		# The distance the body's irradiance was worked out at, then the disc's size from it.
		var distance: float = sqrt(PROFILE.luminosity_w / (4.0 * PI * air.star_irradiance))
		var diameter: float = rad_to_deg(2.0 * asin(PROFILE.sin_radius_at(distance)))
		assert_almost_eq(diameter, air.star_angular_diameter, air.star_angular_diameter * 0.01, path)
		assert_almost_eq(PROFILE.color.g, air.star_color.g, 0.002, path)
		assert_almost_eq(PROFILE.color.b, air.star_color.b, 0.002, path)


func test_the_shaders_defaults_are_this_star() -> void:
	var shader: Shader = load("res://scenes/_universe/environment/sky.gdshader")
	for pair: Array in [["star_limb_u", PROFILE.limb_u], ["star_limb_a", PROFILE.limb_a], ["star_planck_k", PROFILE.planck_k]]:
		var value: Variant = RenderingServer.shader_get_parameter_default(shader.get_rid(), pair[0])
		if value == null:
			pending("no shader defaults without a renderer")
			return
		assert_almost_eq(value, pair[1], Vector3.ONE * 1.0e-4, pair[0])


func test_the_spots_fit_the_shader_and_are_the_same_for_everyone() -> void:
	for day in range(0, 400, 7):
		var t: float = 1.76e9 + day * 86400.0
		var spots: PackedVector4Array = StarView.spots_at(t)
		assert_lte(spots.size(), StarView.SPOTS_MAX)
		assert_eq(spots, StarView.spots_at(t))
		for s: Vector4 in spots:
			var dir := Vector3(s.x, s.y, s.z)
			assert_almost_eq(dir.length(), 1.0, 1.0e-4)
			assert_lt(absf(dir.y), sin(deg_to_rad(45.0)), "no spot near the poles")
			assert_between(s.w, 0.0, 0.06)


func test_the_spots_come_and_go_slowly() -> void:
	var t := 1.76e9
	var widest := 0.0
	for hour in range(1, 24 * 60):
		var now := 0.0
		for s: Vector4 in StarView.spots_at(t + hour * 3600.0):
			now += s.w * s.w
		if hour > 1:
			assert_almost_eq(now, widest, 4.0e-4, "hour %d" % hour)
		widest = now


func test_the_air_flattens_the_disc_only_near_the_horizon() -> void:
	assert_almost_eq(StarView.squash_at(60.0, 1.0), 1.0, 0.002)
	assert_almost_eq(StarView.squash_at(0.0, 1.0), 0.83, 0.05, "the setting Sun is about a sixth flatter")
	assert_eq(StarView.squash_at(0.0, 0.0), 1.0, "no air, no refraction")


func test_no_planet_is_near_enough_for_the_exposure_to_change() -> void:
	var seen := 0
	for file: String in ResourceLoader.list_directory("res://scenes/planet/atmospheres"):
		var air: AtmosphereProfile = load("res://scenes/planet/atmospheres".path_join(file)) as AtmosphereProfile
		if air != null:
			seen += 1
			assert_lt(air.star_angular_diameter, StarView.NEAR_DEG.x, file)
	assert_gt(seen, 10)


func test_the_exposure_is_given_back() -> void:
	var camera := Camera3D.new()
	add_child_autofree(camera)
	var env := Environment.new()
	env.tonemap_exposure = 1.45
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var before: float = env.tonemap_exposure
	env.adjustment_enabled = true
	var view := StarView.new(ShaderMaterial.new())
	var ahead := Vector3(0.0, 0.0, -1.0)
	var far := func() -> void:
		for k in 200:
			view.update(camera, env, ahead, 0.65 * AU, Basis.IDENTITY, Vector3.ONE, Vector3.UP, 1.0, 1, 0.1)
			view.apply_exposure()
	far.call()
	assert_eq(env.tonemap_exposure, before, "from a planet the picture is left as it was")
	assert_eq(view.faint_share(), 1.0, "and so are the other stars")
	view.solar_filter = 1.0
	far.call()
	assert_lt(env.tonemap_exposure, 0.01, "behind the filter")
	assert_almost_eq(view.faint_share(), 0.0, 0.01, "no other star through the filter")
	assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_LINEAR)
	# Another owner of the exposure (the forest) writes it every frame: the filter stays over it.
	env.tonemap_exposure = 2.9
	view.apply_exposure()
	assert_lt(env.tonemap_exposure, 0.01, "still behind the filter")
	env.tonemap_exposure = 1.45
	view.solar_filter = 0.0
	far.call()
	assert_eq(env.tonemap_exposure, before, "given back exactly")
	assert_eq(env.tonemap_mode, Environment.TONE_MAPPER_AGX)
	assert_true(env.adjustment_enabled)
