extends GutTest
## Graphics > Ray tracing (RayLight): the option on a machine that can and one that cannot, what the scripts and the shaders must agree
## on, and the long buffers its meshes come and go in.

const DIR := "res://scenes/planet/rays/"
const RayLight := preload("res://scenes/planet/rays/ray_light.gd")
const RayLightEffect := preload("res://scenes/planet/rays/ray_light_effect.gd")
const RayLamps := preload("res://scenes/planet/rays/ray_lamps.gd")
const RayLook := preload("res://scenes/planet/rays/ray_look.gd")
const RayWorkers := preload("res://scenes/planet/rays/ray_workers.gd")
const RayMaterials := preload("res://scenes/planet/rays/ray_materials.gd")
const RayScene := preload("res://scenes/planet/rays/ray_scene.gd")
const RaySurvey := preload("res://scenes/planet/rays/ray_survey.gd")
const RayThing := preload("res://scenes/planet/rays/ray_thing.gd")
const RayWatch := preload("res://scenes/planet/rays/ray_watch.gd")
const Stretches := preload("res://scenes/planet/rays/stretches.gd")
const Field := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
const PLANTS := "res://scenes/planet/nova/foliage/foliage.gdshader"
const HIGH := 2


class Pupil:
	extends RayMaterials
	var learnt: Array = []

	func _learn(_shader: RID, shapes: Dictionary) -> void:
		learnt.append(shapes)


func _settings(caps: Dictionary) -> RenderSettings:
	var s := RenderSettings.new(ConfigFile.new(), func() -> void: pass, caps)
	s.ensure_initialized(false)
	return s


func _text(path: String) -> String:
	return FileAccess.get_file_as_string(path).replace("\r\n", "\n")


func test_the_option_is_off_and_greyed_without_ray_queries() -> void:
	var s := _settings({"method": "forward_plus", "ray_query": false})
	s.set_value(RayLight.OPTION, HIGH)
	assert_eq(s.effective(RayLight.OPTION), 0, "asked for, not applied")
	assert_eq(s.get_value(RayLight.OPTION), HIGH, "kept for another card")
	assert_eq(s.availability(RayLight.OPTION), "%%MENU_GFX_WHY_RAY_QUERY")
	s.set_value("ssao", 2)
	assert_eq(s.effective("ssao"), 2, "nothing does it in its place")


func test_the_option_applies_with_ray_queries_under_forward_plus_alone() -> void:
	var s := _settings({"method": "forward_plus", "ray_query": true})
	assert_eq(s.effective(RayLight.OPTION), 0, "off until asked for")
	s.set_value(RayLight.OPTION, HIGH)
	assert_eq(s.effective(RayLight.OPTION), HIGH)
	assert_eq(s.availability(RayLight.OPTION), "")
	var mobile := _settings({"method": "mobile", "ray_query": true})
	mobile.set_value(RayLight.OPTION, HIGH)
	assert_eq(mobile.effective(RayLight.OPTION), 0)


func test_what_the_rays_do_better_is_off_while_they_are_on() -> void:
	var s := _settings({"method": "forward_plus", "ray_query": true})
	for key: String in ["ssao", "ssil"]:
		s.set_value(key, 3)
	for level: int in [1, HIGH]:
		s.set_value(RayLight.OPTION, level)
		for key: String in ["ssao", "ssil"]:
			assert_eq(s.effective(key), 0, "%s at level %d" % [key, level])
			assert_eq(s.availability(key), "%%MENU_GFX_WHY_RAY_LIGHT")
	s.set_value(RayLight.OPTION, 0)
	assert_eq([s.effective("ssao"), s.effective("ssil")], [3, 3], "the player's choice comes back")


func test_no_preset_turns_it_on() -> void:
	assert_eq(GraphicsOptions.find(RayLight.OPTION).presets, [0, 0, 0, 0])


func test_each_choice_of_the_option_means_something() -> void:
	var choices: Array = GraphicsOptions.find(RayLight.OPTION).choices
	assert_eq(choices.map(func(choice: Array) -> int: return choice[0]), range(RayLight.LEVELS.size()))
	for level: Vector2i in RayLight.LEVELS.slice(1):
		assert_has([2, 4], level.x, "a block thrower() knows (ray_frame.glslinc)")
		assert_gt(level.y, 0)


func test_the_materials_take_nothing_while_it_is_off() -> void:
	assert_eq((ProjectSettings.get_setting("shader_globals/ray_light_ends") as Dictionary).value, Vector4.ZERO, "no share by default")
	assert_string_contains(_text(PLANTS), "ray_light.gdshaderinc")
	assert_string_contains(_text(PLANTS), "RAY_LIGHT(rays, found)")


func test_the_scripts_and_the_shaders_agree() -> void:
	var trace := _text(DIR + "ray_trace.glsl")
	assert_string_contains(trace, "const float REACH = %.1f;" % RayLight.REACH_M)
	assert_string_contains(trace, "sheets[%d];" % RaySurvey.SHEETS)
	assert_string_contains(trace, "const uint PLAIN = %du;" % RayScene.PLAIN)
	assert_string_contains(trace, "const uint BOUNCES = %du, SUN = %du;" % [RayThing.BOUNCES, RayThing.SUN])
	assert_between(1.5, RayLamps.ROUND, RayLamps.PANEL, "what lamp_light() knows a panel by")
	assert_lt(RayLamps.ROUND, -1.5, "and a lamp that shines all round")
	assert_lt(RayLight.ENDS_M.y, RayLight.REACH_M, "the rays know the world as far as they light it")
	assert_eq(RayLightEffect.REACHES.size() % 2, 0, "the last round ends in the picture handed out")
	var frame := _text(DIR + "ray_frame.glslinc")
	var block := frame.substr(frame.find("uniform Frame {"), frame.find("} f;") - frame.find("uniform Frame {"))
	assert_eq(block.count("\tmat4 ") * 16 + block.count("\tvec4 ") * 4 + block.count("\tivec4 ") * 4, RayLightEffect.FRAME)


func test_what_hangs_far_over_shines_as_the_forest_is_drawn() -> void:
	var colours := RegEx.create_from_string("vec3\\(0\\.84.*?0\\.28")
	var drawn := colours.search(_text("res://scenes/planet/nova/foliage/foliage.gdshaderinc"))
	var thrown := colours.search(_text(DIR + "ray_trace.glsl"))
	assert_not_null(drawn)
	assert_eq(thrown.get_string(), drawn.get_string(), "foliage_under and forest_light")


func test_stretches_come_and_go() -> void:
	var s := Stretches.new(100)
	assert_eq(s.take(40), 0)
	assert_eq(s.take(30), 40)
	assert_eq(s.take(40), -1, "no gap is long enough")
	s.give(0, 40)
	assert_eq(s.take(50), -1, "nor two that do not touch")
	s.give(40, 30)
	assert_eq(s.take(100), 0, "all of it again")


func test_a_level_of_detail_is_the_one_drawn() -> void:
	var tree := {"info": {"etage": "canopee", "vue": {"rayon": 20.0}}, "view": 0, "meshes": [1, 2, 3, 4]}
	assert_eq(Field.level_ends(tree, 1000.0), [Field.TREE_CLOSE_M, 25.0, 54.0, 140.0])
	tree.meshes = [1, 2, 3]
	assert_eq(Field.level_ends(tree, 1000.0), [25.0, 54.0, 140.0, 1000.0])
	var bush := {"info": {"etage": "sol"}, "view": -1, "meshes": [1, 2, 3, 4]}
	assert_eq(Field.level_ends(bush, 60.0), [8.0, 14.0, 24.0, 60.0])
	bush.info["niveaux"] = [5.0, 200.0]
	assert_eq(Field.level_ends(bush, 60.0), [5.0, 60.0, 60.0, 60.0], "its own, never past what is drawn")
	assert_eq(RaySurvey.level_at([8.0, 14.0, 24.0, 60.0], 3.0), 0)
	assert_eq(RaySurvey.level_at([8.0, 14.0, 24.0, 60.0], 20.0), 2)
	assert_eq(RaySurvey.level_at([8.0, 14.0, 24.0, 60.0], 61.0), 4, "no longer drawn")


# ── What materials look like to a ray ──


func test_a_lit_screen_shines_and_sends_nothing_back() -> void:
	var screen := StandardMaterial3D.new()
	screen.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	screen.albedo_color = Color.RED
	var look := RayLook.new(screen)
	assert_true(look.shines())
	assert_eq(look.glow, Color.RED)
	assert_eq(look.colour, Color.BLACK)


func test_what_lets_light_by_stops_no_ray() -> void:
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	assert_false(RayLook.new(glass).solid)
	assert_true(RayLook.new(StandardMaterial3D.new()).solid)
	assert_false(RayLook.is_solid("shader_type spatial; void fragment() { ALPHA = 0.5; }"))
	assert_false(RayLook.is_solid("shader_type spatial; render_mode blend_add, unshaded; void fragment() { }"))
	assert_true(RayLook.is_solid("shader_type spatial; void fragment() { ALBEDO = vec3(1.0); }"))


func test_a_lit_shader_takes_the_rays_light_at_the_end_of_its_fragment() -> void:
	var lines := PackedStringArray(["BEFORE;", "AFTER;"])
	var code := "shader_type spatial; void fragment() { if (a) { b; } c; } void light() { d; }"
	assert_eq(RayMaterials.lit_by_rays(code, lines).replace("\n", " "),
			"shader_type spatial; BEFORE; void fragment() { if (a) { b; } c;  AFTER;} void light() { d; }")
	assert_string_contains(RayMaterials.lit_by_rays("shader_type spatial;", lines), "void fragment() {AFTER;}")


func test_a_shader_the_rays_do_not_light_is_left_as_it_is() -> void:
	var lines := PackedStringArray(["BEFORE;", "AFTER;"])
	for code: String in ["shader_type canvas_item; void fragment() { }", "shader_type spatial; void fragment() { ALPHA = 0.5; }",
			"shader_type spatial; render_mode unshaded; void fragment() { }",
			"shader_type spatial; render_mode ambient_light_disabled; void fragment() { }",
			"shader_type spatial; global uniform vec4 ray_light_ends; void fragment() { }"]:
		assert_eq(RayMaterials.lit_by_rays(code, lines), code)


func test_a_standard_material_is_known_with_what_it_paints() -> void:
	var taught := Pupil.new()
	add_child_autofree(taught)
	var two := [StandardMaterial3D.new(), StandardMaterial3D.new()]
	two[1].cull_mode = BaseMaterial3D.CULL_DISABLED
	var shapes := [{[0, false]: BoxMesh.new()}, {[0, false]: SphereMesh.new()}]
	taught.teach({two[0]: shapes[0], two[1]: shapes[1]})
	await wait_process_frames(2)
	assert_eq(taught.learnt, shapes, "the engine answered for each, in the order it was asked")


func test_the_player_is_told_while_the_materials_are_made_ready() -> void:
	var rays := RayLight.new()
	add_child_autofree(rays)
	rays.set_process(false)
	var said: Array[String] = []
	rays.tell = func(line: String) -> void: said.append(line)
	rays._tell_progress(3, RayLight.LONG_S - 1.0)
	rays._tell_progress(0, 1.0)
	assert_eq(said, [] as Array[String], "nothing when it is short, as from the second time on")
	for s in 90:
		rays._tell_progress(3, 1.0)
	assert_eq(said, [tr("%%RAY_LIGHT_GETS_READY")] as Array[String], "once, however long it lasts")
	for s in 20:
		rays._tell_progress(int(s > 5), 1.0)
	assert_eq(said, [tr("%%RAY_LIGHT_GETS_READY"), tr("%%RAY_LIGHT_READY")] as Array[String], "then that it is there, once")


func test_what_nothing_paints_takes_the_light_too() -> void:
	var node := MeshInstance3D.new()
	node.mesh = BoxMesh.new()
	add_child_autofree(node)
	var painted := RaySurvey._painted(node, node.mesh, 0)
	assert_eq(painted, RayLook.bare(), "the engine's own look, in a material that can be taught")
	assert_eq(node.get_active_material(0), painted, "worn by the mesh")
	assert_almost_eq(RayLook.new(painted).colour.r, 0.6, 0.01, "as light as it is drawn")
	node.material_override = StandardMaterial3D.new()
	assert_eq(RaySurvey._painted(node, node.mesh, 0), node.material_override, "what the game paints stays")


func test_the_workers_are_through_when_all_that_came_before_is_done() -> void:
	var done := [false]
	var long := WorkerThreadPool.add_task(func() -> void:
		OS.delay_msec(150)
		done[0] = true, true)
	var workers := RayWorkers.new()
	var frames := 0
	while not workers.are_through() and frames < 600:
		await wait_process_frames(1)
		frames += 1
	assert_true(done[0], "not before")
	assert_lt(frames, 600, "and every worker answers")
	WorkerThreadPool.wait_for_task_completion(long)


# ── What is drawn round the eye ──


func _stage() -> Node3D:
	var stage := Node3D.new()
	add_child_autofree(stage)
	return stage


func _box(at: Vector3, material: Material, on: Node3D) -> MeshInstance3D:
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	box.material_override = material
	on.add_child(box)
	box.position = at
	return box


func _lamp(at: Vector3, on: Node3D) -> OmniLight3D:
	var lamp := OmniLight3D.new()
	on.add_child(lamp)
	lamp.position = at
	return lamp


func _survey(stage: Node3D) -> RaySurvey:
	var survey := RaySurvey.new(Vector3.ZERO, 100.0)
	var ids := PackedInt64Array()
	for node in stage.find_children("*", "VisualInstance3D", true, false):
		ids.append(node.get_instance_id())
	await survey.note_nodes(ids, stage, null, null)
	survey.sort()
	return survey


func test_a_headlight_counts_once() -> void:
	var stage := _stage()
	var shine := StandardMaterial3D.new()
	shine.emission_enabled = true
	shine.emission = Color.WHITE
	_box(Vector3(5.0, 0.0, 0.0), shine, stage)
	_box(Vector3(-5.0, 0.0, 0.0), shine, stage)
	var lamp := _lamp(Vector3(5.0, 0.0, 0.8), stage)
	var by_side := func(survey: RaySurvey) -> Dictionary:
		var out := {}
		for thing: RayThing in survey.things:
			for place in thing.places:
				out[signf(place.origin.x)] = thing.look.shines()
		return out
	assert_eq(by_side.call(await _survey(stage)), {-1.0: true, 1.0: false}, "the one with a lamp lights by its lamp alone")
	lamp.hide()
	assert_eq(by_side.call(await _survey(stage)), {-1.0: true, 1.0: true}, "the lamp is out")


func test_what_is_hidden_tiny_or_far_is_not_met() -> void:
	var stage := _stage()
	var plain := StandardMaterial3D.new()
	_box(Vector3(0.0, 0.0, 3.0), plain, stage).hide()
	_box(Vector3(0.0, 0.0, 200.0), plain, stage)
	_box(Vector3(0.0, 3.0, 0.0), plain, stage).scale = Vector3.ONE * 0.05
	var survey: RaySurvey = await _survey(stage)
	assert_eq(survey.things.size(), 0)
	assert_eq(survey.nodes.size(), 3, "but known, for RayWatch")
	assert_eq(survey.materials.keys(), [plain], "and its material is taught")


func test_what_is_built_of_boxes_is_met_as_the_whole_they_make() -> void:
	var stage := _stage()
	var hull := CSGCombiner3D.new()
	stage.add_child(hull)
	hull.position = Vector3(3.0, 0.0, 0.0)
	for i in 2:
		var wall := CSGBox3D.new()
		hull.add_child(wall)
		wall.position.y = i * 2.0
	await wait_process_frames(2)  # the engine makes the whole at the end of the frame
	var survey: RaySurvey = await _survey(stage)
	assert_eq(survey.things.size(), 1, "a ship's hull")
	assert_almost_eq(survey.things[0].mesh.get_aabb().size, Vector3(1.0, 3.0, 1.0), Vector3.ONE * 0.001)
	var watch := RayWatch.new([[hull, "copy", Transform3D.IDENTITY, hull.global_transform]], survey.nodes)
	hull.get_child(0).position.x = 2.0
	await wait_process_frames(2)
	watch.look(Transform3D.IDENTITY)
	assert_true(watch.stale, "a ramp that opens makes another whole")


func test_someone_is_one_hollow_shape() -> void:
	var stage := _stage()
	var bones := Skeleton3D.new()
	stage.add_child(bones)
	bones.position = Vector3(2.0, 0.0, 0.0)
	for i in 3:
		var clothes := _box(Vector3.ZERO, StandardMaterial3D.new(), bones)
		clothes.skin = Skin.new()
		clothes.skeleton = clothes.get_path_to(bones)
	var survey: RaySurvey = await _survey(stage)
	assert_eq(survey.things.size(), 1)
	assert_true(survey.things[0].hollow, "rays from the body itself get out")
	assert_eq(survey.things[0].places.size(), 1)
	assert_almost_eq(survey.things[0].places[0].origin, Vector3(2.0, 0.0, 0.0), Vector3.ONE * 0.001)


func test_what_moves_is_followed_and_what_goes_makes_the_world_old() -> void:
	var stage := _stage()
	var box := _box(Vector3.ZERO, StandardMaterial3D.new(), stage)
	var fit := Transform3D(Basis.IDENTITY, Vector3.UP)
	var nodes: Array[VisualInstance3D] = [box]
	var watch := RayWatch.new([[box, "copy", fit, box.global_transform * fit]], nodes)
	assert_eq(watch.look(Transform3D.IDENTITY), [])
	box.position.x = 2.0
	assert_eq(watch.look(Transform3D.IDENTITY), [["copy", Transform3D(Basis.IDENTITY, Vector3(2.0, 1.0, 0.0))]])
	assert_eq([watch.look(Transform3D.IDENTITY), watch.following()], [[], 1], "still, but looked at")
	for i in RayWatch.STILL:
		watch.look(Transform3D.IDENTITY)
	assert_eq(watch.following(), 0)
	assert_false(watch.stale)
	box.hide()
	watch.look(Transform3D.IDENTITY)
	assert_true(watch.stale)


func test_the_horizon_sinks_as_the_eye_rises() -> void:
	assert_eq(RayLight.horizon(1.0), 0.0, "on the ground")
	assert_eq(RayLight.horizon(1.0001), 0.0, "in a hole")
	assert_almost_eq(RayLight.horizon(0.5), -0.866, 0.001, "a radius up, the body is 30 degrees wide each side")


func test_the_lamps_that_count_most_come_first() -> void:
	var stage := _stage()
	var far := _lamp(Vector3(0.0, 0.0, 40.0), stage)
	var near := _lamp(Vector3(0.0, 0.0, 3.0), stage)
	var out := _lamp(Vector3.ZERO, stage)
	out.light_energy = 0.0
	var numbers := RayLamps.read([far, near, out], Transform3D.IDENTITY, Vector3(0.0, 0.0, 1.0), Vector3.ZERO)
	assert_eq(numbers.size(), 2 * RayLamps.FLOATS, "the one that is out is left out")
	assert_eq(numbers.slice(0, 4), PackedFloat32Array([0.0, 0.0, 2.0, near.omni_range]), "counted from the anchor")
	assert_eq(numbers[11], RayLamps.ROUND)
