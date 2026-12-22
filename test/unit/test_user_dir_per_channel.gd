extends GutTest
## Each channel has its own user:// folder: the editor and the dev builds godot/app_userdata/DyingStar-dev
## (DyingStar-server-dev for the server), a preprod build DyingStar-preprod, a prod one DyingStar-prod. They
## all used to write in godot/app_userdata/DyingStar, so that a prod client found the preprod's tile and
## chunk caches, shaders and settings, and nobody knew which build had written a log.
##
## The build sets its folder with tools/ci/set_user_dir.sh, a sed of the dev lines of project.godot: this
## keeps those lines what the script looks for, and the builds calling it.

## The lines of project.godot that tools/ci/set_user_dir.sh rewrites ("-dev" -> "-<channel>").
const DEV_LINES: Array[String] = [
	"config/use_custom_user_dir=true",
	"config/custom_user_dir_name=\"godot/app_userdata/DyingStar-dev\"",
	"config/custom_user_dir_name.dedicated_server=\"godot/app_userdata/DyingStar-server-dev\"",
]
## The workflows that export a build, each of which must give it its channel's folder.
const WORKFLOWS: Array[String] = [
	"res://.github/workflows/build-client.yaml",
	"res://.github/workflows/build-server-preprod.yaml",
	"res://.github/workflows/build-server-prod.yaml",
]


func test_dev_user_dir() -> void:
	# Lower case: the folder is "Godot" on Windows, which does not tell the cases apart.
	var dir: String = OS.get_user_data_dir().replace("\\", "/").to_lower()
	var want: String = "server-dev" if OS.has_feature("dedicated_server") else "dev"
	assert_true(dir.ends_with("godot/app_userdata/dyingstar-" + want), "user:// is %s" % dir)


func test_project_holds_the_lines_the_build_rewrites() -> void:
	var lines: PackedStringArray = FileAccess.get_file_as_string("res://project.godot").split("\n")
	for line: String in DEV_LINES:
		assert_true(lines.has(line), "project.godot has no line %s (tools/ci/set_user_dir.sh)" % line)


func test_every_build_sets_its_user_dir() -> void:
	for path: String in WORKFLOWS:
		var text: String = FileAccess.get_file_as_string(path)
		assert_ne(text, "", "%s not read" % path)
		assert_string_contains(text, "tools/ci/set_user_dir.sh", false)
