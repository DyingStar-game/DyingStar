extends GutTest
## The open sea worked out once a frame (SeaSheet) and its spray: what the processor tells the graphics card, and the sea that both share.

const R := 6_000_000.0
const FRAME := "res://scenes/planet/sea/sea_sheet_frame.glslinc"

var _up := HEALPix.lonlat2vec(-47.5, 4.5)


func _waves(wind: float, technique := SeaWaves.SHEET) -> SeaWaves:
	var anchor := SeaWaves.anchor_for(_up * R)
	var w := SeaWaves.new()
	w.configure(technique, 2, wind, anchor.cross(Vector3.UP).normalized(), anchor, 200000.0, 0.8, 1)
	return w


func _uniforms(w: SeaWaves) -> Dictionary:
	var u := w.gerstner_uniforms()
	u["sea_foam_jacobian"] = w.foam_jacobian()
	return u


func _table() -> PackedVector4Array:
	var t := PackedVector4Array()
	t.resize(SeaShore.TABLE_N)
	t.fill(Vector4.ONE)
	return t


func test_the_displaced_sea_is_the_one_things_float_on() -> void:
	var sheet := _waves(14.0)
	var summed := _waves(14.0, SeaWaves.GERSTNER)
	assert_true(SeaWaves.sums_waves(SeaWaves.SHEET), "its vertices sum the same waves")
	var displaced := func(w: Dictionary) -> bool: return w.vertex
	assert_eq(sheet.waves.filter(displaced).size(), summed.waves.filter(displaced).size())
	for i in 5:
		var p := sheet.anchor * R + sheet.b1 * 37.0 * i + sheet.b2 * 91.0 * i
		assert_almost_eq(sheet.height_at(p, 12.5 * i), summed.height_at(p, 12.5 * i), 1e-6)


func test_the_frame_is_as_long_as_the_card_reads_it() -> void:
	var declared := 0
	var one := RegEx.create_from_string("(?m)^\\tvec4 \\w+(?:\\[(\\d+)\\])?;")
	for found in one.search_all(FileAccess.get_file_as_string(FRAME)):
		declared += maxi(int(found.get_string(1)), 1)
	assert_eq(declared, SeaSheet.FRAME_VEC4)
	var w := _waves(14.0)
	var s := SeaSheet.new(1)
	s._lay(w.anchor)
	s._follow_wind(w, 1.0)
	s._clock = 100.0
	var at := _up * R
	assert_eq(s._frame(at, Vector2.ZERO, 4, true, 0.016, _uniforms(w)).size(), 16 * declared, "no bed near")
	s.bed_under(PlaceholderTexture2D.new(), 4000.0, w.b1, w.b2, Vector3.ZERO, 12.0, _table())
	assert_eq(s._frame(at, Vector2.ZERO, 4, false, 0.016, _uniforms(w)).size(), 16 * declared, "a bed near")


func test_crests_break_as_rarely_as_the_wind_says() -> void:
	assert_almost_eq(SeaWaves.rare(0.5), 0.0, 1e-3)
	assert_almost_eq(SeaWaves.rare(0.0228), 2.0, 2e-2)
	var was := -1.0
	for wind: float in [7.0, 12.0, 18.0, 26.0]:
		var w := _waves(wind)
		var u := _uniforms(w)
		var s := SeaSheet.new(1)
		s.set_waves(u, w.b1)
		s._follow_wind(w, 1.0)
		s._lay(w.anchor)
		s._measure(true)
		assert_between(s._breaks[0], 0.0, 1.0, "a crest is pinched before it breaks")
		assert_gt(s._drawn[0], s._drawn[2], "wider texels hold fewer waves")
		assert_gt(s._drawn[0], was, "a stronger wind, a steeper sea")
		was = s._drawn[0]
		s._measure(false)
		assert_eq(s._breaks[0], -1.0, "no foam asked for: nothing breaks")


func test_far_whitecaps_lie_across_the_wind() -> void:
	var w := _waves(14.0)
	var s := SeaSheet.new(1)
	s._lay(w.anchor)
	s._follow_wind(w, 1.0)
	s._clock = 21.0
	var turns := s._turn_spots()
	assert_almost_eq(absf(turns[0].z - turns[1].z), 0.5, 1e-3, "one grows while the other goes")
	assert_gt((s._spots[0][0] as Vector3).normalized().dot(w.b1), 0.98)
	assert_gt(absf((s._spots[0][1] as Vector3).normalized().dot(w.b2)), 0.98)
	var laid: Vector3 = s._spots[0][0]
	s._wind = Vector3(-s._wind.y, s._wind.x, s._wind.z)
	s._clock = 21.0 + 0.5
	s._turn_spots()
	assert_eq(s._spots[0][0], laid, "a turn keeps its way")
	s._clock = 21.0 + SeaSheet.SPOTS_S
	s._turn_spots()
	assert_lt(absf((s._spots[0][0] as Vector3).normalized().dot(w.b1)), 0.2, "the next one follows the wind")


func test_foam_lasts_longer_in_a_gale() -> void:
	var calm := SeaSheet.foam_lives(7.0)
	var gale := SeaSheet.foam_lives(24.0)
	assert_true(calm.x < calm.y and gale.x < gale.y, "the lace outlives the crest's foam")
	assert_true(gale.x > calm.x and gale.y > calm.y)


func test_the_surf_holds_the_swell_too() -> void:
	var w := _waves(2.0)
	assert_eq(w.swell.size(), SeaWaves.SWELL_WAVES[0] + SeaWaves.SWELL_WAVES[1])
	var with := SeaShore.depth_table(w.omega_peak, w.alpha, w.hs, w.swell)
	var without := SeaShore.depth_table(w.omega_peak, w.alpha, w.hs)
	assert_lt(with[6].x, without[6].x, "in shallow water the swell breaks as well")


func test_spray_only_in_a_strong_wind_and_near() -> void:
	var w := _waves(20.0)
	var sheet := SeaSheet.new(1)
	sheet._lay(w.anchor)
	sheet._follow_wind(w, 1.0)
	sheet._clock = 3.0
	sheet._frame(_up * R, Vector2.ZERO, 4, true, 0.016, _uniforms(w))
	var told := sheet._told(_up * R, Vector2.ZERO, 4, _uniforms(w), 5.0)
	var spray := SeaSpray.new(1)
	add_child_autofree(spray)
	spray.follow(_up * R, 5.0, w.b1, 20.0, sheet, told, 9.0)
	assert_false(spray.visible, "no picture yet: nothing to be torn from")
	sheet.ready = true
	spray.follow(_up * R, 5.0, w.b1, 20.0, sheet, told, 9.0)
	assert_true(spray.visible)
	assert_almost_eq(spray.basis.y.dot(_up), 1.0, 1e-6)
	assert_gt(spray.basis.x.dot(w.b1), 0.99, "its X is the wind's way")
	spray.follow(_up * R, 5.0, w.b1, 6.0, sheet, told, 9.0)
	assert_false(spray.visible, "a breeze tears nothing")
	spray.follow(_up * R, 400.0, w.b1, 20.0, sheet, told, 9.0)
	assert_false(spray.visible, "from a plane it is not seen")
