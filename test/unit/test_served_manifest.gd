extends GutTest
## The tile service may still serve an older map than the repository's manifest.json: its heights are read at its own scale
## (PlanetData.manifest_path), and what was made for the newest map's sea stays off.

const DIR := "user://test_served_manifest"
const NEWEST := {"radius": 1000.0, "nside": 4, "tile_res": 8, "height_offset": -8900.0, "max_height": 17000.0, "data_version": "new"}
const OLDER := {"radius": 1000.0, "nside": 2, "tile_res": 5, "height_offset": 0.0, "max_height": 1000.0, "data_version": "old"}


func before_all() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	_write("manifest.json", NEWEST)
	_write("manifest_old.json", OLDER)


func after_all() -> void:
	for file: String in ["manifest.json", "manifest_old.json"]:
		DirAccess.remove_absolute(DIR.path_join(file))
	DirAccess.remove_absolute(DIR)


func _write(file: String, manifest: Dictionary) -> void:
	var f := FileAccess.open(DIR.path_join(file), FileAccess.WRITE)
	f.store_string(JSON.stringify(manifest))
	f.close()


func _served(version: String) -> PlanetData:
	var data := PlanetData.new()
	data.planet_name = "served_manifest"
	data.chunk_heightmaps_dir = DIR
	data.sea_surface = true
	assert_true(data.apply_chunk_manifest())
	var source := RemoteTileSource.new()
	source.version = version
	data.remote_source = source
	return data


func test_the_newest_map_is_read_with_its_own_manifest() -> void:
	var data := _served("new")
	assert_eq([data.height_offset, data.max_height, data.export_nside, data.chunk_heightmap_res], [-8900.0, 17000.0, 4, 8])
	assert_true(data.sea_surface)


func test_an_older_map_is_read_at_its_own_scale_and_has_no_sea() -> void:
	var data := _served("old")
	assert_eq([data.height_offset, data.max_height, data.export_nside, data.chunk_heightmap_res], [0.0, 1000.0, 2, 5])
	assert_eq(data.chunk_data_version, "old")
	assert_false(data.sea_surface, "no ground of it lies under the sea")
	data.prepare_rivers()
	assert_false(data.has_rivers())
	data.apply_chunk_manifest()
	assert_eq(data.max_height, 1000.0, "asked again, the same manifest")


func test_a_map_nobody_kept_the_manifest_of_is_read_with_the_newest() -> void:
	assert_eq(_served("unknown").max_height, 17000.0)
