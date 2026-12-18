extends GutTest
## DustSeaMap's disk cache: a map built once for a planet's look is read back the next time, bit for bit,
## without building it again; another look builds again and drops the old file; a planet's file never
## takes another planet's along (tarsis_3 / tarsis_30). A map freed mid-build does not hold the main thread.
## And the published map (tools/bake_dust_sea_map.gd): taken before any of that, and what the game refuses of it.

const KEY := "gut_planet_3_0123456789abcdef"
const OTHER_PLANET := "gut_planet_30_0123456789abcdef"


func before_each() -> void:
	_clean()


func after_each() -> void:
	_clean()


func _clean() -> void:
	for f: String in DirAccess.get_files_at(DustSeaMap.CACHE_DIR):
		if f.begins_with("gut_planet_"):
			DirAccess.remove_absolute(DustSeaMap.CACHE_DIR + f)


## Builds a map with [param key] to the end, [param calls] counting the ground colours asked.
func _build(key: String, calls: Array) -> DustSeaMap:
	var map := DustSeaMap.new()
	var colour := func(d: Vector3) -> Color:
		calls[0] += 1
		return Color(absf(d.x), absf(d.y), absf(d.z))
	var deadline := Time.get_ticks_msec() + 60000
	while not map.update(colour, key) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(5)
	return map


func test_a_built_map_is_read_back_without_building() -> void:
	var calls := [0]
	var first := _build(KEY, calls)
	assert_true(first.ready)
	assert_gt(calls[0], DustSeaMap.WIDTH * DustSeaMap.HEIGHT - 1, "the first map asks every texel's colour")
	assert_true(FileAccess.file_exists(DustSeaMap.cache_path(KEY)), "and is kept")
	calls[0] = 0
	var again := _build(KEY, calls)
	assert_true(again.ready)
	assert_eq(calls[0], 0, "the second one asks no colour at all")
	assert_eq(again.texture.get_image().get_data(), first.texture.get_image().get_data(), "the same texels")


func test_another_look_builds_again_and_drops_the_old_map() -> void:
	var calls := [0]
	_build(KEY, calls)
	_build(OTHER_PLANET, calls)
	var newer := "gut_planet_3_fedcba9876543210"
	calls[0] = 0
	_build(newer, calls)
	assert_gt(calls[0], 0, "a new look is built")
	assert_false(FileAccess.file_exists(DustSeaMap.cache_path(KEY)), "the planet's older map is gone")
	assert_true(FileAccess.file_exists(DustSeaMap.cache_path(OTHER_PLANET)), "another planet's map is not")


func test_no_key_no_file() -> void:
	var calls := [0]
	_build("", calls)
	assert_eq(DustSeaMap.cache_key(null), "")
	assert_false(DirAccess.get_files_at(DustSeaMap.CACHE_DIR).has(DustSeaMap.cache_path("").get_file()))


## The menu's planet freed as the player enters the universe, its map still building: waited for to its end, the
## game stayed frozen on the loading splash for minutes (2026-12-15).
func test_a_map_freed_mid_build_does_not_wait_for_the_whole_map() -> void:
	var calls := [0]
	var colour := func(d: Vector3) -> Color:
		calls[0] += 1
		OS.delay_usec(1000)  # 32 768 of them: over 30 s for the whole map
		return Color(absf(d.x), absf(d.y), absf(d.z))
	var map := DustSeaMap.new()
	map.update(colour, KEY)
	var deadline := Time.get_ticks_msec() + 10000
	while calls[0] < 10 and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)
	assert_gt(calls[0], 9, "the worker is building")
	var started := Time.get_ticks_msec()
	map = null
	assert_lt(Time.get_ticks_msec() - started, 2000, "freed at once")
	assert_lt(calls[0], DustSeaMap.WIDTH * DustSeaMap.HEIGHT / 2, "the build was cut short")
	assert_false(FileAccess.file_exists(DustSeaMap.cache_path(KEY)), "and no unfinished map is kept")


## A map's texels, as a bake computes them.
func _texels() -> PackedFloat32Array:
	var texels := PackedFloat32Array()
	texels.resize(DustSeaMap.WIDTH * DustSeaMap.HEIGHT * 3)
	for k in texels.size():
		texels[k] = float(k % 977) / 977.0
	return texels


func _published(texels: PackedFloat32Array, done: bool = true) -> DustSeaMap.PublishedMap:
	var bake := DustSeaMap.PublishedMap.new()
	bake.done = done
	bake.texels = texels
	return bake


func test_the_published_file_reads_back() -> void:
	var texels := _texels()
	var back := DustSeaMap.decode_bake(DustSeaMap.encode_bake(texels, "modifiers=a"))
	assert_eq(back.get("source"), "modifiers=a")
	var read: PackedFloat32Array = back.get("texels", PackedFloat32Array())
	assert_eq(read.size(), texels.size())
	var worst := 0.0
	for k in mini(read.size(), texels.size()):
		worst = maxf(worst, absf(read[k] - texels[k]))
	assert_lt(worst, 0.0005, "half floats: half a thousandth at worst")


func test_a_file_the_game_cannot_read_is_refused() -> void:
	assert_eq(DustSeaMap.decode_bake(PackedByteArray()), {})
	assert_eq(DustSeaMap.decode_bake("<html>not found</html>".to_utf8_buffer()), {})
	var doc: Dictionary = bytes_to_var(DustSeaMap.encode_bake(_texels(), ""))
	doc.format = DustSeaMap.FORMAT + 1
	assert_eq(DustSeaMap.decode_bake(var_to_bytes(doc)), {}, "a map of another rule")


func test_the_published_map_is_taken_without_building() -> void:
	var calls := [0]
	var colour := func(_d: Vector3) -> Color:
		calls[0] += 1
		return Color.WHITE
	var map := DustSeaMap.new()
	assert_false(map.update(colour, KEY, _published(PackedFloat32Array(), false)), "still on its way: wait")
	assert_true(map.update(colour, KEY, _published(_texels())), "there: taken at once")
	assert_true(map.ready)
	assert_eq(calls[0], 0, "no ground colour asked")


func test_nothing_published_builds_the_map() -> void:
	var calls := [0]
	var map := DustSeaMap.new()
	var colour := func(d: Vector3) -> Color:
		calls[0] += 1
		return Color(absf(d.x), absf(d.y), absf(d.z))
	var deadline := Time.get_ticks_msec() + 60000
	while not map.update(colour, KEY, _published(PackedFloat32Array())) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(5)
	assert_true(map.ready)
	assert_gt(calls[0], DustSeaMap.WIDTH * DustSeaMap.HEIGHT - 1)
