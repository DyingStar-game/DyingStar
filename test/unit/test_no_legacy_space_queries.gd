extends GutTest
## Guard: the game's physics queries write into a reused result object (Godot 4.8's *_into methods,
## ReusableRay for rays), never into a Dictionary or an Array built per call.
##
## intersect_ray() and its siblings allocate their answer at every call: 77 us for the weather masks'
## 160 m scan against 20 us into a reused PhysicsIntersectShapeResult3D, a ray 1.35 against 0.44 us
## (test/perf/eye_sweep_bench.gd, 2026-12-11). A reused result keeps the last hit after a miss: read it
## only when the query returned true (test_space_query_into.gd pins that).

## Files allowed to call one of the allocating queries, and why. Paths from res://.
const ALLOWED : Dictionary = {
	# TriangleMesh.intersect_ray: a mesh, not the physics space; it has no *_into form.
	"res://levels/menu_stage/drawn_ground.gd": "TriangleMesh.intersect_ray, not a physics query",
}
const SKIPPED_DIRS : Array[String] = ["res://addons", "res://.godot", "res://test", "res://build"]
const LEGACY := "\\.(intersect_ray|intersect_point|intersect_shape|cast_motion|collide_shape|get_rest_info)\\s*\\("


func test_no_script_makes_an_allocating_physics_query() -> void:
	var legacy := RegEx.create_from_string(LEGACY)
	var offenders : PackedStringArray = []
	for path in _files("res://"):
		if path in ALLOWED:
			continue
		var lines : PackedStringArray = FileAccess.get_file_as_string(path).split("\n")
		for i in lines.size():
			var found := legacy.search(lines[i])
			if found != null:
				offenders.append("%s:%d %s()" % [path, i + 1, found.get_string(1)])
	assert_eq(offenders, PackedStringArray(),
			"use the *_into form with a reused result (ReusableRay for a ray), or add the file to ALLOWED with a reason")


func test_the_guard_sees_a_legacy_query_and_not_its_into_form() -> void:
	var legacy := RegEx.create_from_string(LEGACY)
	assert_not_null(legacy.search("var hit := space.intersect_ray(query)"))
	assert_not_null(legacy.search("for hit in space.intersect_shape (q, 64):"))
	assert_null(legacy.search("if space.intersect_ray_into(query, _hit):"))
	assert_null(legacy.search("space.cast_motion_into(q, _cast)"))


func test_every_allowed_file_still_exists() -> void:
	for path in ALLOWED:
		assert_true(FileAccess.file_exists(path), "%s is listed but gone: remove it from ALLOWED" % path)


func _files(dir_path: String) -> PackedStringArray:
	var out : PackedStringArray = []
	if dir_path.trim_suffix("/") in SKIPPED_DIRS:
		return out
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	for sub in dir.get_directories():
		out.append_array(_files(dir_path.path_join(sub)))
	for file in dir.get_files():
		if file.ends_with(".gd"):
			out.append(dir_path.path_join(file))
	return out
