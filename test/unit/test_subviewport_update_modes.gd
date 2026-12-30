extends GutTest
## Guard: no SubViewport redrawn every frame unless someone wrote down why.
##
## A SubViewport in UPDATE_ALWAYS renders every frame whether it is seen or not, and its GPU time is
## NOT in the root viewport's (the benchmark lists them apart). Every truck carried a 1921x1112 screen
## redrawn that way wherever it stood, and the star map rendered its own world and sky from the start
## of the game, closed or not. The engine's default, UPDATE_WHEN_VISIBLE, draws a screen only while it
## is on screen; a script that needs more decides it at run time and is listed below with its reason.

## Files allowed to ask for UPDATE_ALWAYS, and why. Paths from res://.
const ALLOWED : Dictionary = {
	# The settings page IS on screen whenever it exists: it is freed when the menu closes.
	"res://ui/settings_page/settings_page.tscn": "the page exists only while the menu is open",
	# The star chart on the cab's screen: only while hosted there, within max_distance, with the engine on.
	"res://scenes/_universe/vehicles/rear_camera.gd": "the chart only, gated by distance, power and hosting",
	# Live only while the tablet is up and read (set_live); resting, it draws when the clock turns.
	"res://scenes/_universe/props/datapad/wrist_datapad.gd": "live only while the tablet is open on it",
	# One mirror at a time: the nearest on screen within reach; its viewport exists only while it reflects.
	"res://scenes/_universe/props/furniture/hygene/planar_mirror.gd": "made only while it reflects, one at a time",
	# Out of sight in a world of its own, for the few seconds the shaders compile at the menu, then freed.
	"res://scenes/globals/warmup.gd": "drawn only while warming up, a few seconds at the menu",
	# One per brand and screen size, drawn for half a second, then UPDATE_DISABLED for the session.
	"res://ui/screens/screen_stand_in.gd": "drawn 0.5 s once per brand, then disabled",
	# The aerial pass's table: a 1024x36 grid on the camera, which turns every frame; it replaces a march
	# per pixel of ground.
	"res://scenes/player/atmosphere_renderer.gd": "the aerial table follows the camera, 1024x36 texels",
	# VR only: the menus' and HUD's panel is shown by an OpenXR composition layer, not on the screen, so the
	# engine never counts it visible and UPDATE_WHEN_VISIBLE would never draw it.
	"res://scenes/globals/xr_screen.gd": "VR only, shown by the headset's compositor, never on the screen",
	# The level sea's sky table (ocean step 5): 64x64 and 64x320 texels under the camera, which turns every frame;
	# made only for a body with a level sea and body/sea_sky_blur on; it replaces a sky march per pixel of sea.
	"res://scenes/planet/sea/sea_sky_lut.gd": "the sea's sky table follows the camera, 64x64 + 64x320 texels",
	# Does not ask for it: names the mode of each SubViewport in the benchmark report.
	"res://scenes/benchmark/benchmark_facts.gd": "names the mode in the report, never sets it",
	# Live only while a repair is on the screen and it is seen; otherwise drawn once (UPDATE_ONCE).
	"res://ui/screens/wall_screen.gd": "live only during a repair, while the screen is seen",
	# The creator's portraits and what a photo is compared to: made for a picture of a few frames, freed with it.
	"res://ui/character_creator/creator_preview.gd": "drawn for the few frames of one picture, then freed",
	# Authoring benches run by hand, never in the game: each renders its own preview every frame.
	"res://tools/character/face_survey/random_faces.gd": "offline bench: renders faces to files",
	"res://tools/character/face_survey/render_heads.gd": "offline bench: renders heads to files",
	"res://tools/character/face_survey/creator_survey.gd": "offline bench: renders the creator survey to files",
	"res://tools/character/face_survey/passenger_candidates.gd": "offline bench: renders the intro's candidates to files",
	"res://tools/character/face_survey/photo_pairs.gd": "offline bench: renders photo look-alikes to files",
	"res://tools/character/face_survey/look_views.gd": "offline bench: renders what the photo's network learns from",
	"res://tools/character/face_survey/light_stage.gd": "offline bench: renders heads under one lamp after another to files",
	"res://tools/character/hair_groom/hair_bench.gd": "offline bench: hair preview",
	"res://tools/character/hair_groom/hair_motion_bench.gd": "offline bench: hair motion preview",
	"res://tools/stargrot/cave_workbench.gd": "offline workbench, only while its preview is visible",
}
const SKIPPED_DIRS : Array[String] = ["res://addons", "res://.godot", "res://test", "res://build"]


func test_no_subviewport_is_redrawn_every_frame_without_a_reason() -> void:
	var offenders : PackedStringArray = []
	for path in _files("res://"):
		if path in ALLOWED:
			continue
		var text : String = FileAccess.get_file_as_string(path)
		if path.ends_with(".tscn") and text.contains("render_target_update_mode = 4"):
			offenders.append(path + " (scene: render_target_update_mode = 4)")
		elif path.ends_with(".gd") and text.contains("UPDATE_ALWAYS"):
			offenders.append(path + " (script: UPDATE_ALWAYS)")
	assert_eq(offenders, PackedStringArray(), "use UPDATE_WHEN_VISIBLE, or add the file to ALLOWED with a reason")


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
		if file.ends_with(".tscn") or file.ends_with(".gd"):
			out.append(dir_path.path_join(file))
	return out
