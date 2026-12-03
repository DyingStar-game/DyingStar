extends GutTest
## What the Asset TurnTable knows of a validation wherever it is kept (addons/dyingstar/turntable/review_store.gd):
## the statuses and their style, whether the model changed since its last decision, and the folder that keeps the
## team's rules.json (the decisions themselves live in the Discord forum, review_service.gd).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_review_store.gd -gexit

const Store := preload("res://addons/dyingstar/turntable/review_store.gd")

const ROOT := "user://turntable_review_test"


func after_each() -> void:
	for file in [".gdignore", "README.md"]:
		DirAccess.remove_absolute(ROOT.path_join(file))
	DirAccess.remove_absolute(ROOT)


func test_changed_since_the_decision() -> void:
	assert_false(Store.changed_since_decision({"fingerprint": ""}, "abc"), "no decision yet, nothing to compare")
	assert_false(Store.changed_since_decision({}, "abc"), "nor without a fingerprint at all")
	assert_false(Store.changed_since_decision({"fingerprint": "abc"}, "abc"))
	assert_true(Store.changed_since_decision({"fingerprint": "abc"}, "xyz"), "the model was re-exported since")


func test_every_status_has_its_label_and_colour() -> void:
	assert_eq(Store.status_style(Store.TO_FIX)[0], "To fix")
	assert_eq(Store.status_style(Store.VALIDATED)[0], "Validated")
	assert_eq(Store.status_style(&"SOMETHING")[0], "SOMETHING", "an unknown status is shown as it is")


func test_the_rules_folder_is_never_imported() -> void:
	Store.ensure_root(ROOT)
	assert_true(FileAccess.file_exists(ROOT.path_join(".gdignore")), "Godot never imports the folder")
	assert_string_contains(FileAccess.get_file_as_string(ROOT.path_join("README.md")), "Discord",
			"its README says where the decisions are")
