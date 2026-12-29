extends GutTest
## The waves of the level sea (ocean step 3, SeaWaves / SeaFftNative / SeaNearPatch). What this file checks:
##   1. the sea state is a pure function of (wind, direction, anchor, fetch, chop, seed): the same twice, another
##      seed another sea;
##   2. every Gerstner wave vector is an integer lattice vector (periodic in the 8192 m wrap), tangent at the anchor,
##      of the wavelength its dispersion was computed from; every frequency a multiple of 1 / LOOP_S;
##   3. the displacement is periodic in the wrap and in time (the shader's wrapped, float-safe coordinates give the
##      CPU's numbers), and height_at undoes the horizontal displacement (what a buoy rides on);
##   4. the spectrum: JONSWAP's energy gives the significant height of the Gerstner set; the GDScript spectrum is the
##      C# one (when the assembly is built); the FFT bands' significant heights add up to the same sea;
##   5. the foam threshold follows Monahan's coverage (its light Koepke's 0.22 mean); whitecaps grow with the wind;
##   6. the near mesh: every odd vertex of a ring's outer edge has its two even neighbours in the next ring;
##   7. Nova's new body settings and their defaults; the enum is coerced to its range;
##   8. nothing of a body without a level sea changes: the sea's bake version (cache key) is the step-2 one.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_sea_waves.gd -gexit

const R := 5875000.0


func _waves(wind := 7.0, seed := 1, quality := 1, technique := SeaWaves.GERSTNER) -> SeaWaves:
	var anchor := SeaWaves.anchor_for(HEALPix.lonlat2vec(-48.5, 2.4) * R)
	var dir := anchor.cross(Vector3.UP).normalized()
	var w := SeaWaves.new()
	w.configure(technique, quality, wind, dir, anchor, 200000.0, 0.8, seed)
	return w


func test_sea_state_is_deterministic() -> void:
	var a := _waves()
	var b := _waves()
	assert_eq(a.waves.size(), b.waves.size())
	var same := true
	for i in a.waves.size():
		same = same and a.waves[i].n == b.waves[i].n and is_equal_approx(a.waves[i].a, b.waves[i].a) \
				and is_equal_approx(a.waves[i].phase, b.waves[i].phase)
	assert_true(same, "the same inputs give the same waves")
	var c := _waves(7.0, 2)
	var differ := false
	for i in mini(a.waves.size(), c.waves.size()):
		differ = differ or not is_equal_approx(a.waves[i].phase, c.waves[i].phase)
	assert_true(differ, "another seed, another sea")


func test_lattice_tangent_and_dispersion() -> void:
	var w := _waves(15.0, 1, 2)
	assert_eq(w.waves.size(), SeaWaves.GERSTNER_VERTEX[2] + SeaWaves.GERSTNER_DETAIL[2] + w.swell.size())
	for wave: Dictionary in w.waves:
		var n: Vector3 = wave.n
		assert_eq(n, Vector3(roundf(n.x), roundf(n.y), roundf(n.z)), "integer lattice vector")
		var k := n * (TAU / SeaWaves.WRAP)
		# The rounding leaves at most half a lattice step along the radial.
		assert_lt(absf(k.dot(w.anchor)), 0.87 * TAU / SeaWaves.WRAP + 1e-9, "tangent at the anchor")
		var steps: float = float(wave.f) * SeaWaves.LOOP_S
		assert_almost_eq(steps, roundf(steps), 1e-6, "frequency a multiple of 1 / LOOP_S")
		assert_almost_eq(float(wave.k), TAU / float(wave.lambda), 1e-9)
		# Its frequency is the deep-water dispersion of its own (lattice) wave vector, to one quantum.
		assert_almost_eq(float(wave.f), SeaWaves.dispersion(float(wave.k)) / TAU, 0.5 / SeaWaves.LOOP_S + 1e-9)


func test_displacement_periodic_in_wrap_and_time() -> void:
	var w := _waves()
	var p := (w.anchor * R + w.b1 * 123.4 + w.b2 * -57.8).normalized() * R
	var d0 := w.gerstner_displacement(p, 10.0)
	var d1 := w.gerstner_displacement(p, 10.0 + SeaWaves.LOOP_S)
	assert_almost_eq(d0.w, d1.w, 1e-9, "periodic in time")
	# The same point 8192 m further along x: the wrap the shader evaluates on (same radial, same waves).
	var q := p + Vector3(SeaWaves.WRAP, 0.0, 0.0)
	var d2 := w.gerstner_displacement(q, 10.0)
	assert_almost_eq(d2.w, d0.w, 1e-6, "periodic in the 8192 m wrap")
	assert_gt(absf(d0.w) + absf(w.gerstner_displacement(p + w.b1 * 7.0, 10.0).w), 0.0, "there are waves")


func test_height_at_undoes_the_horizontal_displacement() -> void:
	var w := _waves(10.0)
	var worst := 0.0
	for i in 20:
		var x := (w.anchor * R + w.b1 * (i * 37.0) + w.b2 * (i * -11.0)).normalized() * R
		var d := w.gerstner_displacement(x, 3.0)
		var up := x.normalized()
		var dh := Vector3(d.x, d.y, d.z)
		dh -= up * dh.dot(up)
		var moved := (x + dh).normalized() * R
		worst = maxf(worst, absf(w.height_at(moved, 3.0, INF, 8) - d.w))
	assert_lt(worst, 0.01, "a buoy's height within 1 cm of the displaced surface (8 fixed-point steps)")


func test_significant_height_matches_spectrum() -> void:
	var w := _waves(10.0, 1, 2)
	# The Gerstner set's energy is JONSWAP's integral over its bins: Hs within 10 % of the integral itself.
	var m0 := 0.0
	var omega := 0.3 * w.omega_peak
	while omega < 30.0:
		var d := omega * 0.002
		m0 += SeaWaves.jonswap(omega, w.omega_peak, w.alpha) * d
		omega += d
	assert_almost_eq(w.hs, 4.0 * sqrt(m0), 0.1 * 4.0 * sqrt(m0))
	assert_gt(_waves(15.0).hs, _waves(7.0).hs, "a stronger wind, a higher sea")
	assert_gt(SeaWaves.whitecap_coverage(15.0), 10.0 * SeaWaves.whitecap_coverage(7.0), "whitecaps grow with U^3.4")
	assert_almost_eq(SeaWaves.whitecap_coverage(10.0), 0.0099, 0.001, "Monahan: about 1 % at 10 m/s")
	# Koepke: the foam's mean reflectance over Monahan's coverage is 0.22, drawn at the fresh foam's 0.7.
	assert_almost_eq(SeaWaves.foam_coverage(15.0) * SeaWaves.FOAM_FRESH_ALBEDO,
			SeaWaves.whitecap_coverage(15.0) * 0.22, 1e-6, "foam light = Koepke's 0.22 x Monahan's coverage")


func test_csharp_spectrum_is_the_gdscript_one() -> void:
	var script := NativeScript.load_usable("res://scenes/planet/sea/SeaFftNative.cs", ["Configure", "H0", "Bake"])
	if script == null:
		pending("C# assembly not built: SeaFftNative unavailable")
		return
	var fft: RefCounted = script.new()
	for omega: float in [0.4, 0.9, 1.3, 3.0, 9.0]:
		assert_almost_eq(float(fft.JonswapOf(omega, 1.1, 0.009)), SeaWaves.jonswap(omega, 1.1, 0.009), 1e-12)
		assert_almost_eq(float(fft.SpreadingOf(0.4, omega, 1.1)), SeaWaves.spreading(0.4, omega, 1.1), 1e-12)


func test_fft_bands_make_the_sea() -> void:
	var script := NativeScript.load_usable("res://scenes/planet/sea/SeaFftNative.cs", ["Configure", "H0", "Bake"])
	if script == null:
		pending("C# assembly not built: SeaFftNative unavailable")
		return
	var w := _waves(7.0, 1, 0, SeaWaves.BAKED)
	var fft: RefCounted = script.new()
	var arr := w.cascade_arrays()
	fft.Configure(w.wind_speed, w.fetch_m, w.chop, w.omega_peak, w.alpha, w.seed, w.b1, w.b2, w.anchor, arr.m, arr.bands)
	var out: Dictionary = fft.Bake(32, 4)
	assert_eq((out.disp as Array).size(), 16, "4 cascades x 4 frames")
	var hs: PackedFloat64Array = fft.SignificantHeight()
	var total := 0.0
	for h in hs:
		total += h * h
	# The cascades cover the spectrum from the 745 m tile down: the same sea as the Gerstner set, within 25 %.
	assert_almost_eq(sqrt(total), w.hs, 0.25 * w.hs, "the bands' Hs add up to the sea's")
	# The baked height field's variance is the bands' (random phases: within a factor 2).
	var v := 0.0
	var n := 400
	for i in n:
		var p := (w.anchor * R + w.b1 * (i * 13.7) + w.b2 * fmod(i * 7.3, 500.0)).normalized() * R
		var h := float(fft.HeightAt(p, 0.0, 0))
		v += h * h
	var expected := total / 16.0
	assert_between(v / n, 0.4 * expected, 2.5 * expected, "the field's variance is the spectrum's")
	assert_lt(float(fft.FoamJacobian()), 1.0, "foam where the crests bunch")


func test_near_mesh_odd_vertices_sit_on_the_coarser_ring() -> void:
	var m := SeaNearPatch.build_mesh(16, 0.5, 4)
	var arrays := m.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	var have := {}
	for v in verts:
		have[Vector2(snappedf(v.x, 1e-4), snappedf(v.z, 1e-4))] = true
	var odd := 0
	for i in verts.size():
		var o := uv2[i]
		if o == Vector2.ZERO:
			continue
		odd += 1
		var g := Vector2(verts[i].x, verts[i].z)
		for s in [-1.0, 1.0]:
			var nb: Vector2 = g + o * s
			assert_true(have.has(Vector2(snappedf(nb.x, 1e-4), snappedf(nb.y, 1e-4))), "even neighbour exists")
	# Each of the 3 inner rings' outer edges: 4 sides x 16 / 2 odd vertices (corners excluded).
	assert_eq(odd, 3 * 4 * 8)


func test_nova_wave_settings() -> void:
	assert_eq(int(NovaSchema.default_of("body/sea_waves")), SeaWaves.SHEET)
	assert_eq(int(NovaSchema.default_of("body/sea_wave_quality")), 1)
	assert_eq(NovaSchema.coerce("body/sea_waves", 9), SeaWaves.SHEET, "an enum is held in its range")
	assert_eq((NovaSchema.field("body/sea_waves")[7] as Array).size(), 5, "five techniques named")
	assert_eq(NovaSchema.default_of("body/sea_near_mesh"), true)
	assert_almost_eq(float(NovaSchema.default_of("body/sea_fetch_km")), 200.0, 1e-9)


func test_other_bodies_untouched() -> void:
	# The waves add no baked data: the sea's bake (and Tarsis 4's cache key) stays step 2's, and a body without a
	# level sea never builds a driver (PlanetSea.read_settings needs PlanetData.sea_surface).
	assert_eq(PlanetChunk.SEA_BAKE_VERSION, 3)
	var pd := PlanetData.new()
	assert_false(pd.sea_surface, "no level sea by default")
