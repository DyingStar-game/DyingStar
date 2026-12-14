extends GutTest
## DmMassifNative: the mountain massifs shaped by Dying Mountain (relief = "dying_mountain" on a mountain_range
## record). The relief is a function of the point of the sphere alone, so every piece of a massif cut by the
## exporter's tiles, and every plane it is meshed in, stands on the same mountains; its outline only says where
## (the mask). Its terrain layer adds nothing: the fine mesh is the ground.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_dm_massif.gd

const RADIUS := 6356000.0
const CENTRE := Vector2(-40.0, 25.0)

var _mpd: float = RADIUS * PI / 180.0


func _record(style: Dictionary = {}) -> Dictionary:
	var ring := PackedVector2Array()
	for i in 24:
		var t := TAU * i / 24.0
		ring.append(CENTRE + Vector2(0.18 * cos(t) / cos(deg_to_rad(CENTRE.y)), 0.18 * sin(t)))
	var z := {"name": "essai", "seed": 4242, "amplitude_m": 2400.0, "lift_m": 0.0, "wavelength_m": 7000.0,
			"feather_m": 2000.0, "relief": VolcanoRelief.RELIEF_DM, "dm_lon": CENTRE.x, "dm_lat": CENTRE.y,
			"polygon": ring, "coverage": "partial"}
	z.merge(style, true)
	return z


func _native(centre: Vector2) -> RefCounted:
	var m: RefCounted = load("res://scenes/planet/native/DmMassifNative.cs").new()
	m.Configure(HEALPix.lonlat2vec(centre.x, centre.y), RADIUS, 2400.0, 7000.0, 4242)
	return m


func before_all() -> void:
	if not MountainRelief.dm_massif_available():
		pending("no C# assembly")


func test_the_record_switches_the_shape() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var zone := MountainRelief.prepare_zone(_record(), _mpd)
	assert_true(zone.dm != null, "relief = dying_mountain builds the Dying Mountain massif")
	assert_eq(zone.prm.amplitude_m, 0.0, "its terrain layer adds nothing")
	assert_eq(zone.prm.lift_m, 0.0)
	assert_true(zone.dm_key.begins_with("essai_4242_"), "one key a massif")
	var plain := MountainRelief.prepare_zone(_record({"relief": ""}), _mpd)
	assert_true(plain.dm == null, "no relief field: Godot's noise massif")
	assert_eq(plain.prm.amplitude_m, 2400.0)


func test_every_piece_names_the_same_massif() -> void:
	if not MountainRelief.dm_massif_available():
		return
	# Two pieces of one record, as the exporter cuts it into tiles: different outlines, the same centre.
	var a := _record()
	var b := _record()
	var half := PackedVector2Array()
	for p: Vector2 in a.polygon:
		half.append(Vector2(minf(p.x, CENTRE.x), p.y))
	b.polygon = half
	var za := MountainRelief.prepare_zone(a, _mpd)
	var zb := MountainRelief.prepare_zone(b, _mpd)
	assert_eq(za.dm_key, zb.dm_key, "one field for both pieces")
	assert_eq(za.dm.Centre(), zb.dm.Centre(), "one plane")


func test_the_relief_does_not_depend_on_the_plane() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var m1 := _native(CENTRE)
	var m2 := _native(CENTRE + Vector2(0.3, -0.2))
	var worst := 0.0
	var top := 0.0
	for i in 40:
		var d := HEALPix.lonlat2vec(CENTRE.x + 0.004 * i - 0.08, CENTRE.y + 0.0031 * i - 0.06)
		for spacing in [4.0, 64.0]:
			var h1: float = m1.HeightAt(d, RADIUS, spacing, 1.0)
			var h2: float = m2.HeightAt(d, RADIUS, spacing, 1.0)
			worst = maxf(worst, absf(h1 - h2))
			top = maxf(top, h1)
	assert_lt(worst, 1e-6, "the same mountains whatever plane meshes them (worst %.9f m)" % worst)
	assert_gt(top, 100.0, "and there are mountains (highest %.0f m)" % top)


func test_the_mask_bounds_the_massif() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var m := _native(CENTRE)
	var top := 0.0
	for i in 400:
		var d := HEALPix.lonlat2vec(CENTRE.x + 0.0007 * (i % 20) - 0.007, CENTRE.y + 0.0007 * (i / 20) - 0.007)
		assert_eq(m.HeightAt(d, RADIUS, 16.0, 0.0), 0.0, "nothing outside the outline")
		var h: float = m.HeightAt(d, RADIUS, 16.0, 1.0)
		assert_true(h >= 0.0, "never below the ground")
		top = maxf(top, h)
		var lower: float = m.HeightAt(d, RADIUS, 16.0, 0.3)
		assert_true(lower <= h + 1e-9, "lower near the edge")
	assert_lt(top, 2400.0 * 1.5, "summits stay near the record's height (%.0f m)" % top)


func test_a_tile_is_a_function_of_its_coordinates() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var m := _native(CENTRE)
	var gn := 7
	var ground := PackedFloat64Array()
	var mask := PackedFloat64Array()
	ground.resize(gn * gn)
	mask.resize(gn * gn)
	for k in gn * gn:
		ground[k] = 120.0
		mask[k] = 1.0
	var origin := HEALPix.lonlat2vec(CENTRE.x, CENTRE.y) * RADIUS
	var tint := PackedFloat64Array()
	tint.resize(3 * gn * gn)
	for k in gn * gn:
		tint[3 * k] = 0.8
		tint[3 * k + 1] = 0.6
		tint[3 * k + 2] = 0.4
	var a: Array = m.BuildTile(RADIUS, 0.0, 0.0, 64, 4.0, ground, gn, -64.0, -64.0, 64.0, mask, tint, origin, 8.0, 6.0)
	var b: Array = m.BuildTile(RADIUS, 0.0, 0.0, 64, 4.0, ground, gn, -64.0, -64.0, 64.0, mask, tint, origin, 8.0, 6.0)
	assert_eq((a[0] as PackedVector3Array).size(), 65 * 65 + 4 * 64, "65 × 65 vertices and the skirt")
	assert_eq(a[0], b[0], "the same tile twice")
	var col: Color = (a[3] as PackedColorArray)[0]
	assert_almost_eq(col.g, 0.8, 1e-5, "the plain's colour rides in COLOR.gba (dm_roche tints the rock with it)")
	assert_almost_eq(col.a, 0.4, 1e-5)


func test_a_plain_inside_names_its_massif() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var massif := MountainRelief.prepare_zone(_record(), _mpd)
	var hole := MountainRelief.prepare_zone(_record({"relief": MountainRelief.RELIEF_DM_HOLE}), _mpd)
	assert_true(hole.dm == null, "a plain is not a massif")
	assert_eq(hole.dm_hole_of, massif.dm_key, "it opens its massif's mask")
	assert_eq(hole.prm.amplitude_m, 0.0, "and adds no terrain")


func test_the_mask_reads_the_record_outline() -> void:
	if not MountainRelief.dm_massif_available() or not MountainRelief.native_available():
		return
	var zone := MountainRelief.prepare_zone(_record(), _mpd)
	# The call DmFineField's mask makes (every argument given: Godot does not fill C# defaults).
	assert_almost_eq(float(zone.native.Envelope(CENTRE.x, CENTRE.y, _mpd, -1.0)), 1.0, 1e-9, "the heart of the massif")
	assert_eq(float(zone.native.Envelope(CENTRE.x + 1.0, CENTRE.y, _mpd, -1.0)), 0.0, "outside its outline")


func test_the_scatter_knows_the_foot_of_the_walls() -> void:
	var site: GDScript = load("res://scenes/planet/nova/sites/massif_site.gd")
	assert_eq(site.massif_zone(0.0), "", "off the massif")
	assert_eq(site.massif_zone(0.2), "massif/foot", "where it rises from the plain")
	assert_eq(site.massif_zone(0.9), "massif", "under its rock")
	var sites: GDScript = load("res://scenes/planet/nova/nova_sites.gd")
	var foot: int = sites.SITES.map(func(e: Array) -> String: return e[0]).find("massif/foot")
	assert_true(sites.keeps(foot, "massif/foot") and not sites.keeps(foot, "massif"), "a foot layer lies at the foot only")
