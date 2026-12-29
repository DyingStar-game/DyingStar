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


func test_the_fine_tiles_are_where_one_stands_far_from_the_centre() -> void:
	var rel := DmFineField.Relief.new()
	rel.data = PlanetData.new()
	rel.data.radius = RADIUS
	rel.c = HEALPix.lonlat2vec(CENTRE.x, CENTRE.y)
	rel.east = Vector3.UP.cross(rel.c).normalized()
	rel.north = rel.c.cross(rel.east)
	# Up to 2 000 km from it, as the longest ranges of tarsis_3 go.
	for x: float in [0.0, 30000.0, 180000.0, 1100000.0, 2000000.0]:
		var at := Vector2(x, -0.5 * x)
		assert_lt(rel.plane_of(rel.dir_at(at.x, at.y) * (RADIUS + 5000.0)).distance_to(at), 3.0, "%.0f km" % (x / 1000.0))
	assert_gt(rel.plane_of(-rel.c * RADIUS).length(), RADIUS, "nothing of it on the other side of the planet")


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
	assert_almost_eq(col.g, 0.8, 1e-5, "the plain's colour rides in COLOR.gba (dm_massif tints the rock with it)")
	assert_almost_eq(col.a, 0.4, 1e-5)


func test_the_rock_reads_the_real_height_and_joins_across_tiles() -> void:
	if not MountainRelief.dm_massif_available():
		return
	var m := _native(CENTRE)
	var gn := 7
	var flat := PackedFloat64Array()
	flat.resize(gn * gn)
	var mask := flat.duplicate()
	mask.fill(1.0)
	var tint := PackedFloat64Array()
	tint.resize(3 * gn * gn)
	var origin := HEALPix.lonlat2vec(CENTRE.x, CENTRE.y) * RADIUS
	var top := 0.0
	for pitch: float in [4.0, 64.0]:
		var gp := 16.0 * pitch
		var looks := []
		for x0: float in [0.0, 64.0 * pitch]:
			var arr: Array = m.BuildDrawnTile(RADIUS, x0, 0.0, 64, pitch, flat, gn, x0 - gp, -gp, gp, mask, tint, origin, 8.0, 6.0)
			var solid: Array = m.BuildTile(RADIUS, x0, 0.0, 64, pitch, flat, gn, x0 - gp, -gp, gp, mask, tint, origin, 8.0, 6.0)
			assert_eq(arr[0], solid[0], "the client draws the very ground the server collides with")
			var look: PackedColorArray = arr[4]
			assert_eq(look.size(), (arr[0] as PackedVector3Array).size(), "one look a vertex, skirt included")
			looks.append(look)
		var apart := 0.0
		for j in 65:
			var west: Color = looks[0][j * 65 + 64]
			var east: Color = looks[1][j * 65]
			apart = maxf(apart, maxf(absf(west.r - east.r), maxf(absf(west.g - east.g), maxf(absf(west.b - east.b), absf(west.a - east.a)))))
			top = maxf(top, west.r)
		assert_lt(apart, 1e-3, "two tiles agree on their shared edge (pitch %.0f m)" % pitch)
	assert_gt(top, 250.0, "the height is in metres, not clamped at 250 m")


func test_the_rock_is_broken_into_blocks() -> void:
	if not MountainRelief.dm_massif_available():
		return
	# Read on three 4 m tiles of the massif: many different blocks.
	var m := _native(CENTRE)
	var gn := 7
	var flat := PackedFloat64Array()
	flat.resize(gn * gn)
	var mask := flat.duplicate()
	mask.fill(1.0)
	var origin := HEALPix.lonlat2vec(CENTRE.x, CENTRE.y) * RADIUS
	var blocks := {}
	var sky_low := 1.0
	var sound := true
	for x0: float in [0.0, 1024.0, 2048.0]:
		var arr: Array = m.BuildDrawnTile(RADIUS, x0, 0.0, 64, 4.0, flat, gn, x0 - 64.0, -64.0, 64.0, mask, PackedFloat64Array(),
				origin, 8.0, 6.0)
		for c: Color in arr[4]:
			sound = sound and is_finite(c.r) and absf(c.g) <= 1.0 and c.b >= 0.0 and c.b <= 1.0 and c.a >= 0.0 and c.a <= 1.0
			blocks[roundi(c.b * 100.0)] = true
			sky_low = minf(sky_low, c.a)
	assert_true(sound, "every number in its range")
	assert_gt(blocks.size(), 8, "blocks of many kinds (%d)" % blocks.size())
	assert_lt(sky_low, 0.8, "corners the sky hardly reaches (%.2f)" % sky_low)


func test_each_massif_has_its_own_rock() -> void:
	var node: GDScript = load("res://scenes/planet/volcano/dm_fine_mesh.gd")
	var dust := Color(0.45, 0.42, 0.40)
	var palettes := {}
	for look_seed in range(1, 60):
		var a: ShaderMaterial = node.massif_material(Vector3.RIGHT, Vector3.UP, Vector3.FORWARD, dust, look_seed)
		var b: ShaderMaterial = node.massif_material(Vector3.RIGHT, Vector3.UP, Vector3.FORWARD, dust, look_seed)
		assert_eq(a.get_shader_parameter("massif_offset"), b.get_shader_parameter("massif_offset"), "the seed alone decides")
		palettes[a.get_shader_parameter("rock_rust")] = true
	assert_eq(palettes.size(), node.MASSIF_PALETTES.size(), "every palette is drawn")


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


## What the scatter asks of a planet's data, with one massif on it.
class OneMassif extends RefCounted:
	var export_nside := 1024
	var radius := RADIUS
	var zones: Array = []

	func get_chunk_mountain_zones(_nside: int, _ipix: int) -> Array:
		return zones

	func get_chunk_volcanoes(_nside: int, _ipix: int) -> Array:
		return []


func test_the_pieces_of_cliff_lie_on_the_steep_walls_only() -> void:
	if not MountainRelief.dm_massif_available() or not MountainRelief.native_available():
		return
	const SIDE := 8192
	const RES := 4
	const REACH := 48.0
	var data := OneMassif.new()
	data.zones = [MountainRelief.prepare_zone(_record(), _mpd)]
	var zones := {"sites": [[load("res://scenes/planet/nova/sites/massif_site.gd"), data]], "radius": RADIUS}
	var mesh := BoxMesh.new()
	mesh.size = Vector3(2.0 * REACH, 30.0, 2.0 * REACH)
	var nside := SIDE << 4
	var desc := {"variant": 0, "slot": 11, "seed": 7, "nside": nside, "clump_cells": 1, "clump_share": 1.0,
		"cell_side_m": HEALPix.pixel_side_length(nside, RADIUS), "view_m": 2600.0, "view_limit": 0.0, "spill": 0.0,
		"density": 1.0, "scale_min": 0.6, "scale_max": 1.5, "sink": 0.15, "align": 1.0, "cos_slope": cos(deg_to_rad(78.0)),
		"wall_cos": cos(deg_to_rad(50.0)), "site": 5, "on_massif": true, "meshes": [mesh],
		"heights": PackedFloat32Array([30.0]), "reaches": PackedFloat32Array([REACH]),
		"solid_scales": PackedFloat32Array([NovaScatter.solid_scale(mesh.get_aabb(), 0.15)])}
	# The chunks of a few of its steep walls.
	var chunks := {}
	for i in 1600:
		@warning_ignore("integer_division")
		var d := HEALPix.lonlat2vec(CENTRE.x + (i % 40 - 20) * 0.005, CENTRE.y + (i / 40 - 20) * 0.005)
		var rock := MountainRelief.dm_massif_surface(data, d)
		var wall := MountainRelief.dm_massif_wall(data, d, REACH, rock)
		if chunks.size() < 12 and not wall.is_empty() and (wall[1] as Vector3).dot(d) < cos(deg_to_rad(52.0)):
			chunks[HEALPix.vec2pix_nest(SIDE, d)] = true
	var laid := 0
	for ipix: int in chunks:
		var dirs: Array = HEALPix.get_pixel_grid(SIDE, ipix, RES)
		var center := PlanetChunk.snap_to_f32(HEALPix.pix2vec_nest(SIDE, ipix) * RADIUS)
		var grid := PackedVector3Array()
		for yi in RES + 1:
			for xi in RES + 1:
				grid.append((dirs[yi][xi] as Vector3) * RADIUS - center)
		var vid := PackedInt32Array()
		vid.resize(grid.size())
		var ground := NovaScatter.Ground.new(RES, grid, vid, center)
		var client := NovaScatter.lay_chunk([desc], SIDE, ipix, ground, zones)
		assert_eq(NovaScatter.lay_chunk([desc], SIDE, ipix, ground, zones, [], true), client, "the server lays the same cliffs")
		for key: Array in client:
			var rows: PackedFloat32Array = client[key]
			for at in range(0, rows.size(), NovaScatter.ROW):
				laid += 1
				var piece := NovaScatter.row_transform(rows, at)
				var up := (center + piece.origin).normalized()
				var slope := rad_to_deg(piece.basis.y.normalized().angle_to(up))
				assert_between(slope, 49.9, 78.1, "against a steep wall")
				assert_gt(piece.basis.x.dot(up), 0.0, "its head up the wall")
	assert_gt(laid, 10, "the massif's walls carry cliffs")


func test_the_pieces_of_cliff_are_solid_and_carry_their_look() -> void:
	var folder := "res://assets/planets/tarsis_3/environment/massif_cliff/"
	var names := ["band_01", "band_02", "band_03", "band_04", "spur_01", "spur_02", "spur_03", "roof_01", "roof_02", "roof_03"]
	for piece: String in names:
		var path := folder + "massif_cliff_%s.glb" % piece
		var mesh := NovaScatter.load_mesh(path)
		if mesh == null:
			fail_test("%s is missing" % path)
			continue
		mesh.set_meta("nova_path", path)
		var shapes := NovaScatter.solid_shapes(mesh)
		assert_eq(shapes.size(), 1, "%s: one shape" % piece)
		assert_true(shapes[0][0] is ConcavePolygonShape3D, "%s: its overhangs collide as they are drawn, no hull" % piece)
		assert_ne(mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR], null, "%s: its cracks and blocks are in its colours" % piece)
