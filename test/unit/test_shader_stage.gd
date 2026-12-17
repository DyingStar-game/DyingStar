extends GutTest
## The shaders compiled behind the splash at the first launch (shader_stage.gd), and what they are compiled with
## (RenderPrimer).

const Stage := preload("res://scenes/globals/shader_stage.gd")
const Primer := preload("res://scenes/globals/render_primer.gd")

var _before: String = ""
var _count_before: int = 0


func before_each() -> void:
	_before = Stage.recorded()
	_count_before = Stage.recorded_count()


func after_each() -> void:
	Stage.remember(_before, _count_before)


func test_the_stage_is_over_for_good_once_remembered() -> void:
	Stage.remember("another game or driver")
	assert_ne(Stage.recorded(), Stage.signature(), "an update: the stage is asked for again")
	Stage.remember(Stage.signature())
	assert_eq(Stage.recorded(), Stage.signature(), "and not after it ran")
	assert_eq(Stage.signature(), Stage.signature(), "the same machine, the same signature")
	assert_false(Stage.needed(), "never where nothing is drawn")


func test_skipping_it_says_over_once_and_remembers_nothing() -> void:
	Stage.remember("before")
	var stage: Node = autofree(Stage.new())
	watch_signals(stage)
	stage._finish("skipped")
	stage._finish("skipped")
	assert_signal_emit_count(stage, "over", 1)
	assert_eq(Stage.recorded(), "before", "asked again at the next launch")


func test_the_picture_s_steps_are_the_player_s_own() -> void:
	var plain: Array = Primer.steps_for({&"glow_enabled": true, &"ssao_enabled": false})
	assert_eq(plain, [&"sky", &"glow_enabled", &"viewport", &"lamp", &"probe"], "an effect switched off is not compiled")
	var env := Environment.new()
	for effect: StringName in Primer.effects_of(SettingsManager.render):
		assert_true(effect in env, "%s is an Environment property" % effect)
	var viewport: SubViewport = autofree(SubViewport.new())
	for option in Primer.VIEWPORT_OPTIONS:
		assert_true(option in viewport and option in get_tree().root, "%s is a viewport's" % option)


func test_the_probe_is_on_at_once_and_gives_its_place_back() -> void:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	add_child_autofree(viewport)
	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 0.0, 6.0)
	viewport.add_child(camera)
	var before: int = InteriorProbe.on_count
	var primer: RefCounted = Primer.new(viewport, camera, get_tree().root, {})
	primer._steps.assign([&"sky", &"probe"])
	for i in Primer.FRAMES + 1:
		primer.advance()
	assert_eq(InteriorProbe.on_count, before + 1, "drawn, and counted among the renderer's few places")
	for i in Primer.FRAMES:
		primer.advance()
	await get_tree().process_frame
	assert_eq(InteriorProbe.on_count, before, "freed, its place given back")


func test_its_texts_are_translated() -> void:
	var csv := FileAccess.get_file_as_string("res://tools/localization/localisation.csv")
	for key in ["%%SHADERS_STAGE,", "%%SHADERS_STAGE_WHY,", "%%SHADERS_STAGE_SKIP,"]:
		assert_string_contains(csv, "\n" + key)


func test_it_counts_the_shaders_out_of_the_last_total_known_here() -> void:
	assert_eq(Stage.count_text(142, 456), "142 / 456")
	assert_eq(Stage.count_text(470, 456), "470 / 470", "more than expected: never past the total")
	Stage.remember("an older game", 431)
	assert_eq(Stage.recorded_count(), 431, "after an update, the total is this machine's own")
	var csv := FileAccess.get_file_as_string("res://tools/localization/localisation.csv")
	for line in csv.split("\n"):
		if line.begins_with("%%SHADERS_STAGE,"):
			assert_eq(line.count("%s"), 2, "the count's place, in English and in French: %s" % line)


func test_the_warm_up_tells_when_it_is_done() -> void:
	var warmup: Node = autofree((load(Stage.WARMUP_SCRIPT) as GDScript).new())
	assert_false(warmup.call("is_done"))
