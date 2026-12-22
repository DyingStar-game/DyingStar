extends GutTest
## AtmosphereProfile._optical_depth has its density functions written out for speed (64 steps, several rays a
## frame): it must give what the plain integral gives, to the last bit.

const STEPS := AtmosphereProfile.EXTINCTION_STEPS


func test_the_written_out_integral_is_the_plain_one() -> void:
	for profile in _profiles():
		for altitude: float in [-1700.0, 0.0, 12.5, 5130.0, 5626.3, 40000.0, 119000.0]:
			for sin_e: float in [-0.03, 0.0, 0.004, 0.11, 0.5, 1.0]:
				for mie_scale: float in [0.0, 1.0, 0.37]:
					var origin := Vector3(0.0, profile.planet_radius + altitude, 0.0)
					var dir := Vector3(sqrt(1.0 - sin_e * sin_e), sin_e, 0.0)
					var distance: float = 1000.0 + 90000.0 * (1.2 - sin_e)
					var fast: Vector3 = profile._optical_depth(origin, dir, distance, STEPS, mie_scale)
					var plain: Vector3 = _plain(profile, origin, dir, distance, mie_scale)
					if fast != plain or not (fast.x == plain.x and fast.y == plain.y and fast.z == plain.z):
						fail_test("altitude %s sin %s mie %s: %s, not %s" % [altitude, sin_e, mie_scale, fast, plain])
						return
	pass_test("every ray the same")


func test_another_number_of_steps_has_its_own_ends() -> void:
	assert_eq(Array(AtmosphereProfile._step_ends(2)), [0.25, 1.0])
	assert_eq(AtmosphereProfile._step_ends(STEPS).size(), STEPS)
	assert_eq(Array(AtmosphereProfile._step_ends(2)), [0.25, 1.0], "kept")


## A dust slab (Tarsis 3's kind), an exponential haze, an absorbing layer, and pure air.
func _profiles() -> Array[AtmosphereProfile]:
	var out: Array[AtmosphereProfile] = []
	for kind in 4:
		var p := AtmosphereProfile.new()
		p.planet_radius = 6371000.0 if kind % 2 == 0 else 3000000.0
		p.rayleigh_beta = Vector3(5.8e-6, 13.5e-6, 33.1e-6)
		p.rayleigh_scale_height = 8100.0
		p.mie_beta = Vector3(2.1e-5, 1.7e-5, 1.1e-5) if kind < 3 else Vector3.ZERO
		p.mie_scale_height = 1200.0
		p.haze_top = 3500.0 if kind == 0 else 0.0
		p.haze_bottom = 100.0
		p.haze_falloff = 250.0
		p.absorption_beta = Vector3(0.65e-6, 1.88e-6, 0.08e-6) if kind == 2 else Vector3.ZERO
		p.absorption_center = 25000.0
		p.absorption_width = 15000.0
		out.append(p)
	return out


func _plain(p: AtmosphereProfile, origin: Vector3, dir: Vector3, distance: float, mie_scale: float) -> Vector3:
	var depth := Vector3.ZERO
	var near := 0.0
	for i in STEPS:
		var far: float = distance * pow(float(i + 1) / float(STEPS), 2.0)
		var point: Vector3 = origin + dir * ((near + far) * 0.5)
		var altitude: float = maxf(0.0, point.length() - p.planet_radius)
		depth += (
			p.rayleigh_beta * p.rayleigh_density(altitude)
			+ p.mie_beta * mie_scale * p.mie_density(altitude)
			+ p.absorption_beta * p.absorption_density(altitude)
		) * (far - near)
		near = far
	return depth
