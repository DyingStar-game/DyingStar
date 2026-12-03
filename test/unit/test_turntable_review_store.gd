extends GutTest
## The Asset TurnTable's validation records (addons/dyingstar/turntable/review_store.gd) live in the repository,
## one JSON file per asset. These checks write records in a temporary folder and read them back: decisions,
## comments, captures, history, the "changed since the decision" fingerprint, and a file git merges line by line.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_review_store.gd -gexit

const Store := preload("res://addons/dyingstar/turntable/review_store.gd")

const ROOT := "user://turntable_review_test"
const ASSET := "res://assets/props/crate.glb"
const ISSUE := {"code": "lods_missing", "severity": &"warning", "provisional": false, "description": "No LOD.",
		"title": "", "explanation": "", "fix": "", "source": ""}


func after_each() -> void:
	_remove(ProjectSettings.globalize_path(ROOT))


func _remove(folder: String) -> void:
	if not DirAccess.dir_exists_absolute(folder):
		return
	for sub in DirAccess.get_directories_at(folder):
		_remove(folder.path_join(sub))
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)


func test_paths_mirror_the_asset() -> void:
	assert_eq(Store.record_path(ASSET), "res://asset_reviews/assets/props/crate.glb.json")
	assert_eq(Store.shots_dir(ASSET), "res://asset_reviews/assets/props/crate.glb.shots")


func test_an_asset_without_record_is_pending() -> void:
	var record := Store.load_record(ASSET, ROOT)
	assert_eq(record["status"], "PENDING")
	assert_eq(record["asset"], ASSET)
	assert_eq(record["name"], "crate")
	assert_eq(record["history"], [])


func test_decision_comment_and_capture_round_trip() -> void:
	var record := Store.load_record(ASSET, ROOT)
	Store.decide(record, Store.TO_FIX, "Alice", "Add the LODs", [ISSUE], "abc", "2026-12-01T10:00:00")
	Store.comment(record, "Bob", "On it", "2026-12-01T11:00:00")
	Store.add_shot(record, "2026-12-01_11-05-00.jpg", "Bob", "", "2026-12-01T11:05:00")
	Store.decide(record, Store.VALIDATED, "Alice", "", [], "def", "2026-12-02T09:00:00")
	assert_eq(Store.save(record, ROOT), OK)
	assert_true(FileAccess.file_exists(ROOT.path_join(".gdignore")), "Godot never imports the review folder")
	assert_true(FileAccess.file_exists(ROOT.path_join("README.md")))
	var back := Store.load_record(ASSET, ROOT)
	assert_eq(back["status"], "VALIDATED")
	assert_eq(back["author"], "Alice")
	assert_eq(back["updated"], "2026-12-02T09:00:00")
	assert_eq((back["history"] as Array).size(), 2, "every decision stays in the history")
	assert_eq(back["history"][0]["issues"], ["lods_missing"], "with the issues seen then")
	assert_eq((back["comments"] as Array).size(), 2, "the decision's comment and Bob's; an empty one is not kept")
	assert_eq(back["shots"][0]["file"], "2026-12-01_11-05-00.jpg")
	assert_eq(back["issues"], [], "the issues of the last decision")


func test_changed_since_the_decision() -> void:
	var record := Store.load_record(ASSET, ROOT)
	assert_false(Store.changed_since_decision(record, "abc"), "no decision yet, nothing to compare")
	Store.decide(record, Store.VALIDATED, "Alice", "", [], "abc", "2026-12-01T10:00:00")
	assert_false(Store.changed_since_decision(record, "abc"))
	assert_true(Store.changed_since_decision(record, "xyz"), "the model was re-exported after its validation")


func test_one_list_entry_a_line_for_git() -> void:
	var record := Store.load_record(ASSET, ROOT)
	Store.comment(record, "Bob", "First", "2026-12-01T11:00:00")
	Store.comment(record, "Bob", "Second", "2026-12-01T12:00:00")
	var lines := Store.to_text(record).split("\n")
	var comment_lines := Array(lines).filter(func(line: String) -> bool: return line.contains("\"text\""))
	assert_eq(comment_lines.size(), 2, "two comments, two lines: two people adding one each merge cleanly")
	assert_true(JSON.parse_string(Store.to_text(record)) is Dictionary, "still valid JSON")


func test_a_damaged_file_reads_as_a_fresh_record() -> void:
	var path := Store.record_path(ASSET, ROOT)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("{ not json")
	file.close()
	assert_eq(Store.load_record(ASSET, ROOT)["status"], "PENDING")
