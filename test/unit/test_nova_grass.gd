extends GutTest
## The grass (GrassField, GrassSpecies, GrassKeeper, NovaSchema.GRASS): what the processor decides. The blades themselves are
## grown by the graphics card: seen in Nova, not here.

const Field := preload("res://scenes/planet/nova/grass/grass_field.gd")
const Species := preload("res://scenes/planet/nova/grass/grass_species.gd")
const Keeper := preload("res://scenes/planet/nova/grass/grass_keeper.gd")
const Massif := preload("res://scenes/planet/nova/grass/grass_massif.gd")
const RADIUS := 5875000.0


func _defaults() -> Dictionary:
	var out := {}
	for f: Array in NovaSchema.GRASS:
		out[f[0]] = NovaSchema.default_of(f[0])
	return out


func test_every_setting_has_a_default_in_its_bounds() -> void:
	for f: Array in NovaSchema.GRASS:
		assert_eq(NovaSchema.field(f[0]), f, "%s is found by its key" % f[0])
		assert_eq(NovaSchema.coerce(f[0], f[2]), f[2], "%s: its default is within its bounds" % f[0])


func test_the_settings_make_a_whole_species() -> void:
	var s := Species.from_settings(_defaults())
	assert_eq(s.keys().size(), Species.DEFAULT.size(), "nothing more than a species' keys")
	for k: String in Species.DEFAULT:
		assert_true(s.has(k), "%s is there" % k)
	assert_almost_eq(float(s.width), 0.007, 1e-6, "the width goes from millimetres to metres")
	assert_almost_eq(float(s.lean), deg_to_rad(28.0), 1e-6, "the lean goes from degrees to radians")


func test_the_ground_seen_from_afar() -> void:
	var both: Array[Color] = Species.from_afar(Species.of(Species.SAVANNA))
	assert_lt(both[0].get_luminance(), both[1].get_luminance(), "the litter is darker than the meadow")
	assert_between(both[0].a, 0.0, 1.0, "a share of the ground")
	var none: Array[Color] = Species.from_afar(Species.of({"density": 0.0}))
	assert_eq(none[0].a, 0.0, "no blades, no litter")


func test_same_species_are_kept_once_and_bad_variants_left_out() -> void:
	var f: Node3D = autofree(Field.new())
	f.set_species({3: Species.of({}), 7: Species.of({}), 9: Species.of(Species.MEADOW), 300: Species.of({})})
	assert_eq(f._species.size(), 2, "two kinds of grass for three variants")
	assert_eq(f._sort_of[3], f._sort_of[7])
	assert_ne(f._sort_of[3], f._sort_of[9])
	assert_eq(f._sort_of[4], 0, "a variant with no grass")


func test_the_finest_cells_are_near_the_size_asked() -> void:
	var f: Node3D = autofree(Field.new())
	for r: float in [500000.0, RADIUS, 6371000.0]:
		f.radius = r
		assert_between(f._cell_m() / Field.CELL_ABOUT_M, 0.70, 1.42, "radius %.0f" % r)


## A flat square of ground round [param middle], as PlanetTerrain's meshes carry it, told to the field without a card.
func _chunk(f: Node3D, slot: int, middle: Vector3, half_m: float) -> void:
	var order: int = f._finest() - 12
	f._slots[slot] = {"slot": slot, "center": middle, "face": 0, "ix": 5, "iy": 9, "order": order, "res": 32, "up": Vector3.UP,
			"altitude": 100.0, "covered": false, "share": 1.0, "mid": middle, "ball": half_m * 1.5, "corner": Vector3(-half_m, 0.0, -half_m),
			"ex": Vector3(2.0 * half_m, 0.0, 0.0), "ey": Vector3(0.0, 0.0, 2.0 * half_m)}


func test_the_tiles_looked_at_surround_the_eye() -> void:
	var f: Node3D = autofree(Field.new())
	f.radius = RADIUS
	var side: float = f._cell_m() * 4096.0
	_chunk(f, 0, Vector3.ZERO, side * 0.5)
	var jobs: PackedInt32Array = f._jobs(Vector3(0.0, 1.7, 0.0))
	assert_gt(jobs.size(), 0, "there is grass to grow")
	assert_eq(jobs.size() % 8, 0, "eight numbers a job")
	@warning_ignore("integer_division")
	for j in jobs.size() / 8:
		var x0 := jobs[j * 8 + 4]
		var wide := jobs[j * 8 + 6]
		var tiles := jobs[j * 8 + 7]
		@warning_ignore("integer_division")
		assert_between(tiles / 2, x0, x0 + wide - 1, "the eye's own tile is in the window of level %d" % jobs[j * 8 + 1])
		assert_eq(tiles, 256 >> jobs[j * 8 + 1], "half as many tiles a side at each level")


func test_the_shore_is_told_with_the_variants() -> void:
	var f: Node3D = autofree(Field.new())
	f.set_species({2: Species.of({"shore_min": 70.0, "shore_max": 1000.0}), 5: Species.of({})})
	f.shore_of = func(dir: Vector3) -> float: return dir.x * 1000.0
	var grid := PackedVector3Array()
	var vid := PackedInt32Array()
	var bare := PackedInt32Array()
	for j in 33:
		for i in 33:
			grid.append(Vector3(i / 100.0, 1.0, 0.0))
			vid.append(2 if i % 2 == 0 else -1)
			bare.append(5)
	var out: PackedInt32Array = f._kinds(vid, grid, 32, Vector3.ZERO)
	assert_eq(out[33 * 4 + 6] & 0xFFFF, 2, "the variant is still there")
	assert_eq(out[1] & 0xFFFF, 0xFFFF, "and none is none")
	for i: int in [4, 6, 30]:
		assert_almost_eq(float((out[33 * 7 + i] >> 16) & 0xFFFF), grid[i].normalized().x * 1000.0, 3.0, "metres inland at %d" % i)
	out = f._kinds(bare, grid, 32, Vector3.ZERO)
	assert_eq(out, bare, "a grass that does not mind the sea asks nothing")


func test_what_covers_a_chunk_is_told_only_where_something_does() -> void:
	var grid := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT])
	var out: Array = []
	Field._ask_cover(out, func(_c: Vector3, _g: PackedVector3Array, _r: int) -> PackedInt32Array:
		return PackedInt32Array([255, 40 << 8]), Vector3.ZERO, grid, 1)
	assert_eq((out[0] as PackedByteArray).to_int32_array(), PackedInt32Array([255, 40 << 8]))
	out.clear()
	Field._ask_cover(out, func(_c: Vector3, _g: PackedVector3Array, _r: int) -> PackedInt32Array:
		return PackedInt32Array(), Vector3.ZERO, grid, 1)
	assert_eq(out.size(), 0, "nothing covers it: nothing to send")


func test_a_mountains_tiles_have_a_grid_of_their_own() -> void:
	var f: Node3D = autofree(Field.new())
	f.radius = RADIUS
	var a: Dictionary = f._place_in_grid({"side": 256.0, "ix": -3, "iy": 2, "face": 40})
	var b: Dictionary = f._place_in_grid({"side": 256.0, "ix": -2, "iy": 2, "face": 40})
	assert_eq(b.ix - a.ix, 1, "neighbours are neighbours, on either side of the middle")
	assert_gt(int(a.ix), 0)
	var cell := 256.0 / float(1 << (f._finest() - int(a.order)))
	assert_between(cell / f._cell_m(), 0.5, 1.0, "its cells are no larger than the planet's")
	assert_almost_eq(float(a.share), pow(cell / f._cell_m(), 2.0), 1e-6, "as many blades to the square metre")
	assert_eq(f._place_in_grid({"nside": 8192, "ipix": 5}).share, 1.0)
	var window: int = f._window()
	f._least_share = 0.5
	assert_gt(f._window(), window, "smaller cells: more of them to look at")


func test_a_massifs_tile_carries_grass_on_its_lower_slopes() -> void:
	var n := 65 * 65
	var at := PackedVector3Array()
	at.resize(n + 256)
	var rise := PackedColorArray()
	rise.resize(n + 256)
	var look := PackedColorArray()
	look.resize(n + 256)
	for k in n:
		rise[k] = Color(0.0 if k < 65 * 32 else 1.0, 0.0, 0.0)
		look[k] = Color(0.5 if k < 65 * 8 else 40.0, 0.0, 0.0)
	var ids := PackedInt32Array()
	ids.resize(25)
	ids.fill(9)
	var mesh := ArrayMesh.new()
	Massif._carry(mesh, ids, [at, null, null, rise, look])
	var vid: PackedInt32Array = mesh.get_meta("nova_vid")
	var cover: PackedInt32Array = mesh.get_meta("grass_cover")
	assert_eq((mesh.get_meta("nova_grid") as PackedVector3Array).size(), n, "without its skirt")
	assert_eq([vid[0], cover[0] & 0xFF], [9, 255], "still under the terrain: bare")
	assert_eq([vid[65 * 20], cover[65 * 20] & 0xFF], [9, 0], "the first slopes")
	assert_eq(cover[65 * 40] & 0xFF, 255, "the massif's own ground")
	assert_eq(cover[65 * 20] >> 8, 63, "no river near")
	rise.fill(Color(1.0, 0.0, 0.0))
	mesh = ArrayMesh.new()
	Massif._carry(mesh, ids, [at, null, null, rise, look])
	assert_false(mesh.has_meta("grass_cover"), "no grass high up: nothing kept")


func test_a_massif_is_climbed_where_it_is_drawn() -> void:
	assert_lt(Massif.drawn_over_plain(5.0), 0.0, "its mesh is still under the plain")
	assert_almost_eq(Massif.drawn_over_plain(20.0), 20.0, 0.001, "past its foot, its own height")
	assert_eq(Massif.SINK_M, DmFineField.RIM_SINK_M + DmFineField.MASSIF_SINK_PER_PITCH * Massif.PITCH_M, "as deep as DmFineField sinks it")
	assert_eq([Massif.TILE_M, Massif.PITCH_M], DmFineField.LEVELS[-1], "the finest tiles")
	assert_eq(Massif.buries(Vector3(0.0, RADIUS, 0.0), PackedVector3Array(), 4, PlanetData.new()).size(), 0, "too few vertices to read")


func test_ground_out_of_reach_costs_nothing() -> void:
	var f: Node3D = autofree(Field.new())
	f.radius = RADIUS
	_chunk(f, 0, Vector3(5000.0, 0.0, 0.0), 90.0)
	assert_eq(f._jobs(Vector3.ZERO).size(), 0)


func test_the_foliage_option_never_overfills_the_lists() -> void:
	var f: Node3D = autofree(Field.new())
	f.set_range(0.5)
	assert_lt(f.reach_m, Field.REACH_M)
	assert_lt(f.full_m, Field.FULL_M)
	f.set_range(2.0)
	assert_gt(f.reach_m, Field.REACH_M)
	# The number of blades goes as the square of full_m: 48 700 midway ones in the densest meadow, for 65 536 places.
	assert_lt(48700.0 * pow(f.full_m / Field.FULL_M, 2.0), float(Field.LISTS[1][0]))


func test_tufts_apart_keep_their_blades_farther() -> void:
	var f: Node3D = autofree(Field.new())
	f.radius = RADIUS
	f.set_species({1: Species.of({"tufts": 1.0}), 2: Species.of({"tufts": 0.6})})
	assert_true(f._wears(PackedInt32Array([-1, 2, 1]), Field._stands_apart), "a steppe's vertex among them")
	assert_false(f._wears(PackedInt32Array([-1, 2, 2]), Field._stands_apart), "a meadow alone")
	var window: int = f._window()
	f._apart = true
	assert_almost_eq(f._grid_full(), Field.FULL_M * Field.APART_MORE, 0.001)
	assert_gt(f._window(), window, "the cells looked at follow")
	assert_eq(f.full_m, Field.FULL_M, "a meadow's own density stays")


func test_ground_far_under_the_eye_is_left_alone() -> void:
	var f: Node3D = autofree(Field.new())
	f.radius = RADIUS
	var grid := PackedVector3Array()
	for j in 33:
		for i in 33:
			grid.append(Vector3(i * 1000.0, 80.0 if i == 16 else 0.0, j * 1000.0))
	var mesh := ArrayMesh.new()
	mesh.set_meta("nova_grid", grid)
	mesh.set_meta("nova_res", 32)
	assert_true(f._far_under(mesh, Vector3.ZERO, Vector3(16000.0, 75000.0, 16000.0)), "from orbit, whatever the chunk's size")
	assert_false(f._far_under(mesh, Vector3.ZERO, Vector3(16000.0, 300.0, 16000.0)), "within reach of its highest ground")


func test_the_gusts_run_on_when_the_anchor_moves() -> void:
	var f: Node3D = autofree(Field.new())
	var eye := Vector3(0.0, RADIUS, 0.0)
	f._keep_frame(eye)
	var before: Vector2 = f._shift
	var east: Vector3 = f._frame.x
	f._keep_frame(eye + east * (Field.ANCHOR_STEP_M * 0.5))
	assert_eq(f._anchor, eye, "a short walk does not move the anchor")
	f._keep_frame(eye + east * (Field.ANCHOR_STEP_M + 1.0))
	var gone := fposmod(f._shift.x - before.x, Field.GUST_WRAP_M)
	assert_almost_eq(gone, Field.ANCHOR_STEP_M + 1.0, 0.01, "the pattern stays where it was on the ground")


func test_without_a_card_the_old_meadow_stays() -> void:
	var k: RefCounted = Keeper.new()
	assert_false(k.replaces_meadow(PlanetData.new()), "a body without Nova keeps its scattered stalks")


func test_the_keeper_leaves_a_body_without_grass_alone() -> void:
	var k: RefCounted = Keeper.new()
	var data: PlanetData = PlanetData.new()
	var holder: Node3D = add_child_autofree(Node3D.new())
	k.follow(holder, data, {}, Vector3.ZERO)
	assert_eq(holder.get_child_count(), 0, "no field where nothing wears grass")


func test_the_floor_of_a_forests_clearings_is_its_dead_leaves() -> void:
	var clearing: Array[Color] = Species.from_afar(Species.of({"clear": {"seed": 1, "m": 366.8, "share": 0.7, "cell_m": 5.7}}))
	var meadow: Array[Color] = Species.from_afar(Species.of({}))
	assert_gt(clearing[0].r, clearing[0].g, "brown")
	assert_eq(clearing[0].a, meadow[0].a, "over as much of the ground")
	assert_eq(clearing[1], meadow[1], "and the grass is the same from afar")
