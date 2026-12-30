extends GutTest
## The shore of the level sea (ocean step 5, SeaShore / sea_shore.gdshaderinc / SeaSkyLut). What this file checks:
##   1. each wave's own depth limit: TMA's limits (nothing on a dry bed, everything in deep water), the short waves
##      live on a few centimetres of water while the swell does not (step 4 held them all alike), and the whole
##      Gerstner sea's significant height stays under 0.78 d at every depth of the table;
##   2. the CPU twin of the Gerstner sea with the shore: deep water unchanged, shallow water held;
##   3. the swash: periodic in the shore's 256 s loop, deterministic, a bore's ballistic run-up peaking at its height,
##      Stockdon's run-up statistics (a dissipative beach and a steep one), the film thick under the level and dry
##      above the front;
##   4. the analytic shore waves: their phase grows with depth (they travel toward the shore), they never stand higher
##      than 0.78 d, they belong to the shore only (no weight offshore), the breaking depth is where the shoaled wave
##      meets 0.78 d;
##   5. the shader and its twin share their constants (the phase table, the sky table's blur levels);
##   6. Nova's new body settings and their defaults; the sea's bake version (cache key) unchanged.
##
## Run:
##   godot --path . -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_sea_shore.gd -gexit

const R := 5875000.0
const INC := "res://assets/_universe/environment/terrain/sea_shore.gdshaderinc"


func _waves(wind := 7.0, quality := 1) -> SeaWaves:
	var anchor := SeaWaves.anchor_for(HEALPix.lonlat2vec(9.77, -42.57) * R)
	var dir := anchor.cross(Vector3.UP).normalized()
	var w := SeaWaves.new()
	w.configure(SeaWaves.GERSTNER, quality, wind, dir, anchor)
	return w


func _shore(wind := 7.0, mode := 1) -> SeaShore:
	var s := SeaShore.new()
	s.configure(_waves(wind), mode)
	return s


func test_tma_limits() -> void:
	assert_almost_eq(SeaShore.tma(1.0, 0.0), 0.0, 1e-12, "a dry bed holds no wave")
	assert_almost_eq(SeaShore.tma(1.0, 100.0), 1.0, 1e-12, "deep water holds them all")
	assert_almost_eq(SeaShore.deep_share(1.0, 100.0), 1.0, 1e-12)
	assert_almost_eq(SeaShore.deep_share(1.0, 0.05), 0.0, 1e-12, "the swell feels 5 cm of bottom")
	# A 3 cm capillary-gravity ripple (omega ~ 47 rad/s) on 2 cm of water: most of it lives.
	assert_gt(SeaShore.tma(47.0, 0.02), 0.9)
	assert_almost_eq(SeaShore.shoal(1.0, 1000.0), 1.0, 1e-3, "no shoaling in deep water")
	assert_gt(SeaShore.shoal(1.0, 0.5), 1.2, "the swell grows in half a metre of water")


func test_short_waves_survive_the_film_the_swell_does_not() -> void:
	var w := _waves(7.0)
	var s := SeaShore.new()
	s.configure(w, 1)
	var depth := 0.05
	var kept := s.table_at(depth, 0)
	var shortest: Dictionary = w.waves[w.waves.size() - 1]
	var longest: Dictionary = w.waves[0]
	var f_short := SeaShore.wave_factor(TAU * float(shortest.f), depth, kept, 1)
	var f_long := SeaShore.wave_factor(TAU * float(longest.f), depth, kept, 1)
	var step4 := clampf(SeaWaves.BREAK_RATIO * depth / w.hs, 0.0, 1.0)
	assert_gt(f_short, 0.5, "the %.2f m ripple lives on 5 cm of water" % float(shortest.lambda))
	assert_lt(f_long, 0.05, "the %.0f m swell does not" % float(longest.lambda))
	assert_lt(step4, 0.05, "step 4 held the ripple as much as the swell (%.3f)" % step4)
	assert_gt(f_short, 10.0 * step4)


func test_whole_sea_under_breaking_at_every_depth() -> void:
	for wind: float in [2.0, 7.0, 15.0]:
		var w := _waves(wind, 2)
		for mode: int in [1, 2]:
			var s := SeaShore.new()
			s.configure(w, mode)
			for i in SeaShore.TABLE_N:
				var d := SeaShore.table_depth(i)
				var kept := s.table_at(d, 2 if mode == 2 else 0)
				var m0 := 0.0
				for wave: Dictionary in w.waves:
					var f := SeaShore.wave_factor(TAU * float(wave.f), d, kept, mode)
					m0 += 0.5 * pow(float(wave.a) * f, 2.0)
				# The table is fitted to the spectrum, the Gerstner set samples it: 10 % of slack.
				assert_lt(4.0 * sqrt(m0), 1.1 * SeaShore.GAMMA * d + 1e-4,
						"wind %.0f m/s, mode %d, %.3f m deep: Hs under 0.78 d" % [wind, mode, d])
			assert_almost_eq(s.table[SeaShore.TABLE_N - 1].x if mode == 1 else s.table[SeaShore.TABLE_N - 1].z,
					1.0, 1e-6, "46 m of water holds the whole %.0f m/s sea" % wind)


func test_gerstner_twin_with_the_shore() -> void:
	var w := _waves(7.0)
	var s := SeaShore.new()
	s.configure(w, 1)
	var p := w.anchor * R + w.b1 * 123.0 + w.b2 * 45.0
	var deep := w.gerstner_displacement(p, 17.0)
	var deep_shore := w.gerstner_displacement(p, 17.0, 200.0, s)
	assert_almost_eq(deep_shore.w, deep.w, 1e-6, "200 m of water: the same sea")
	var shallow := w.gerstner_displacement(p, 17.0, 0.3, s)
	assert_lt(absf(shallow.w), SeaShore.GAMMA * 0.3, "30 cm of water: under breaking")
	var h := w.height_at(p, 17.0, 0.3, 4, s)
	assert_true(is_finite(h))


func test_swash_is_periodic_and_deterministic() -> void:
	var s := _shore(7.0)
	var p := Vector3(1234.5, 6789.25, 4321.0)
	for beta: float in [0.0028, 0.03, 0.08]:
		var site := SeaShore.site(p, beta)
		var st := s.runup_stats(float(site.beta))
		for t: float in [0.0, 13.3, 100.0, 250.0]:
			var a := s.front(site, t, st)
			var b := s.front(site, t + SeaShore.LOOP_S, st)
			assert_almost_eq(a.x, b.x, 1e-6, "front periodic in 256 s (beta %.4f, t %.1f)" % [beta, t])
			assert_almost_eq(a.y, b.y, 1e-6)
			assert_true(a.x >= a.y - 1e-9, "the front is never under the level")
		assert_almost_eq(s.water_on(p, 0.05, beta, 42.0), s.water_on(p, 0.05, beta, 42.0), 0.0, "deterministic")
	# The 8192 m wrap: the same place seen from both sides of it.
	assert_almost_eq(SeaShore.vnoise(Vector3(0.3, 1.7, 2.2), 128), SeaShore.vnoise(Vector3(128.3, 1.7, 130.2), 128),
			1e-9, "the noise closes over its period")


func test_ballistic_run_up() -> void:
	var r := 0.3
	var beta := 0.05
	var rise := sqrt(2.0 * r / SeaShore.G) / beta
	assert_almost_eq(SeaShore.ballistic(rise, r, beta), r, 1e-9, "the front stops at its run-up")
	assert_lt(SeaShore.ballistic(0.5 * rise, r, beta), r)
	assert_almost_eq(SeaShore.ballistic(2.4 * rise + 0.01, r, beta), 0.0, 1e-9, "back at the level")
	assert_almost_eq(SeaShore.ballistic(-1.0, r, beta), 0.0, 1e-12)


func test_stockdon_run_up() -> void:
	var s := _shore(7.0)
	var flat := s.runup_stats(0.0028)
	var steep := s.runup_stats(0.08)
	# A dissipative beach: the infragravity swash rules, R2 ~ 0.043 sqrt(H0 L0) (Stockdon's own fit for it).
	assert_almost_eq(flat.w, 0.043 * sqrt(s.hs * s.l0), 0.3 * flat.w, "R2 on the 0.28 %% beach: %.2f m" % flat.w)
	assert_gt(flat.z, 5.0 * flat.y, "infragravity over incident on a flat beach")
	assert_gt(steep.y, flat.y * 10.0, "a steep beach's incident swash is larger")
	assert_gt(steep.w, flat.w)
	assert_lt(flat.w, 0.6, "under a metre: the chunks keep their sea 1 m over the still water")


func test_a_great_storm_stays_on_the_sheet() -> void:
	var s := _shore(60.0)
	for beta: float in [0.0028, 0.05, 0.15]:
		var st := s.runup_stats(beta)
		assert_lte(st.w, SeaShore.RUNUP_MOST + 1e-6)
		var site := SeaShore.site(Vector3(10, 20, 30), beta, true)
		for i in 128:
			assert_lt(s.front(site, i * 2.0, st).x, 1.85, "the front stays on the drawn sea")


func test_film() -> void:
	assert_gt(SeaShore.film(-0.2, 0.05, 0.1), 0.25, "under the level: the level's depth and the lens")
	assert_gt(SeaShore.film(0.08, 0.05, 0.1), 0.0, "between the level and the front: the run-up's lens")
	assert_lt(SeaShore.film(0.08, 0.05, 0.1), 0.0401)
	assert_lt(SeaShore.film(0.2, 0.05, 0.1), 0.0, "over the front: dry")


func test_analytic_shore_waves() -> void:
	var s := _shore(7.0)
	assert_gt(s.break_depth, 0.3)
	var omega := TAU * s.f_bore
	assert_almost_eq(0.75 * s.hs * SeaShore.shoal(omega, s.break_depth), SeaShore.GAMMA * s.break_depth,
			0.01 * s.break_depth, "the breaking depth: the shoaled wave meets 0.78 d")
	var prev := -1.0
	for d: float in [0.1, 0.5, 1.0, 2.0, 5.0, 20.0]:
		var ph := SeaShore.phase(omega, d, 0.01)
		assert_gt(ph, prev, "the phase grows seaward: the crests travel to the shore")
		prev = ph
	var p := Vector3(100.0, 200.0, 300.0)
	for t: float in [0.0, 1.0, 2.5, 4.0]:
		for d: float in [0.05, 0.3, 1.0]:
			var w := s.shore_wave(p, d, 0.005, t)
			assert_lt(absf(w.x), SeaShore.GAMMA * d * 0.51 + 1e-6, "%.2f m deep: under breaking" % d)
	assert_almost_eq(s.shore_wave(p, 4.0 * s.break_depth, 0.005, 1.0).y, 0.0, 1e-9, "no shore wave offshore")
	assert_almost_eq(s.shore_wave(p, 0.2 * s.break_depth, 0.005, 1.0).z, 1.0, 1e-6, "a bore in the inner surf")


func test_phase_table_is_the_integral() -> void:
	# F(U) = integral of du / sqrt(tanh u), by Simpson on v = sqrt(u) (du = 2 v dv), at U = 1 and U = 9.
	for u_end: float in [1.0, 9.0]:
		var n := 2000
		var v_end := sqrt(u_end)
		var acc := 0.0
		for i in n + 1:
			var v := v_end * i / n
			var f := 2.0 if v == 0.0 else 2.0 * v / sqrt(tanh(v * v))
			acc += f * (1.0 if i == 0 or i == n else (4.0 if i % 2 == 1 else 2.0))
		var integral := acc * v_end / n / 3.0
		assert_almost_eq(SeaShore.phase(sqrt(SeaShore.G * u_end), 1.0, 1.0), integral, 0.02)


func _shader_floats(path: String, marker: String) -> PackedFloat64Array:
	var text := FileAccess.get_file_as_string(path)
	var a := text.find(marker)
	var b := text.find(");", a)
	var inner := text.substr(a, b - a)
	inner = inner.substr(inner.find("](") + 2)
	var out := PackedFloat64Array()
	for part: String in inner.replace("\n", " ").replace("\t", " ").split(",", false):
		out.append(float(part.strip_edges()))
	return out


func test_shader_and_twin_share_constants() -> void:
	var table := _shader_floats(INC, "const float SHORE_PHASE[25]")
	assert_eq(table.size(), SeaShore.PHASE_TABLE.size())
	for i in table.size():
		assert_almost_eq(table[i], SeaShore.PHASE_TABLE[i], 1e-9)
	var common := _shader_floats("res://assets/_universe/environment/terrain/sea_common.gdshaderinc",
			"const float SEA_LUT_SIGMA[SEA_LUT_LEVELS]")
	var blur := _shader_floats("res://assets/_universe/environment/terrain/sea_sky_lut_blur.gdshader",
			"const float SIGMA[LEVELS]")
	assert_eq(common.size(), SeaSkyLut.LEVELS)
	assert_eq(common, blur, "the sea reads the blur levels the table was made with")


func test_smooth_bed_keeps_a_slope() -> void:
	# The near mesh's smooth bed (SeaNearPatch.box_blur): a plane beach stays the same plane inside, a bump goes.
	var n := 32
	var v := PackedFloat32Array()
	v.resize(n * n)
	for j in n:
		for i in n:
			v[j * n + i] = 0.01 * i + (0.05 if i == 16 and j == 16 else 0.0)
	var s := SeaNearPatch.box_blur(v, n, 3)
	assert_almost_eq(s[16 * n + 10], 0.10, 1e-5, "the slope kept")
	assert_lt(absf(s[16 * n + 16] - 0.16), 0.05 / 49.0 + 1e-5, "a 5 cm bump spread over 7 x 7 texels")


func test_nova_settings_and_cache_key() -> void:
	assert_eq(int(NovaSchema.default_of("body/sea_shore")), 1, "analytic shore by default")
	assert_eq((NovaSchema.field("body/sea_shore")[7] as Array).size(), 3)
	for key: String in ["body/sea_swash", "body/sea_shallow_waves", "body/sea_fine_ripples", "body/sea_sky_blur",
			"body/sea_caustics"]:
		assert_eq(NovaSchema.default_of(key), true, key)
		assert_gt(str(NovaSchema.field(key)[6]).length(), 40, "%s has its help text" % key)
	assert_eq(PlanetChunk.SEA_BAKE_VERSION, 3, "nothing baked changes: no cache key moves")
