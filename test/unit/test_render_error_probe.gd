extends GutTest

## RenderErrorProbe (client.ini debug_render_errors): which engine errors it counts, and how its search narrows the
## 3D instances down to the one that brings them (RenderErrorProbeKinds).
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_render_error_probe.gd

const K := preload("res://scenes/globals/render_error_probe_kinds.gd")
const PROBE := preload("res://scenes/globals/render_error_probe.gd")


func test_the_prod_log_errors_are_recognised() -> void:
	assert_eq(K.classify("draw_list_draw", "Parameter \"uniform_set\" is null."), K.UNIFORM_SET)
	assert_eq(K.classify("draw_list_bind_uniform_set", "Parameter \"uniform_set\" is null."), K.UNIFORM_SET,
			"the same error before 4.8's batched binding")
	assert_eq(K.classify("material_casts_shadows", "Parameter \"material\" is null."), K.MATERIAL)
	assert_eq(K.classify("material_update_dependency", "Parameter \"material\" is null."), K.MATERIAL)
	assert_eq(K.classify("_render_reflection_probe_step", "Parameter \"scenario\" is null."), K.SCENARIO)


func test_a_debug_build_message_on_a_freed_set_counts_too() -> void:
	assert_eq(K.classify("draw_list_draw", "Method/function failed.",
			"Uniforms supplied for set (2, which was just freed) are not the same format"), K.UNIFORM_SET)


func test_other_errors_are_left_alone() -> void:
	assert_eq(K.classify("get_value", "Couldn't find the given section \"server\" and key \"port\""), -1)
	assert_eq(K.classify("draw_list_draw", "Parameter \"pipeline\" is null."), -1)
	assert_eq(K.classify("instance_set_base", "Parameter \"material\" is null."), -1,
			"a material error outside the material storage is another story")


func test_summary_names_only_the_kinds_seen() -> void:
	assert_eq(K.summary(PackedInt64Array([1203, 0, 3])), "uniform_set 1203 · scenario 3")
	assert_eq(K.summary(PackedInt64Array([0, 0, 0])), "")


func test_halves_shrink_to_one() -> void:
	var suspects: Array[int] = [1, 2, 3, 4, 5]
	assert_eq(K.first_half(suspects), [1, 2, 3] as Array[int])
	var two: Array[int] = [7, 8]
	assert_eq(K.first_half(two), [7] as Array[int])
	var one: Array[int] = [9]
	assert_eq(K.first_half(one), [9] as Array[int])


func test_narrow_keeps_the_hidden_half_when_it_silenced_the_errors() -> void:
	var suspects: Array[int] = [1, 2, 3, 4, 5]
	var hidden: Array[int] = [1, 2, 3]
	assert_eq(K.narrow(suspects, hidden, true), [1, 2, 3] as Array[int])
	assert_eq(K.narrow(suspects, hidden, false), [4, 5] as Array[int])


func test_the_search_finds_the_culprit_among_many() -> void:
	# The errors fall while 37 is drawn: halving must end on it, whatever its place.
	var culprit := 37
	var suspects: Array[int] = []
	for i in 100:
		suspects.append(i)
	var steps := 0
	while suspects.size() > 1:
		var hidden: Array[int] = K.first_half(suspects)
		suspects = K.narrow(suspects, hidden, hidden.has(culprit))
		steps += 1
	assert_eq(suspects, [culprit] as Array[int])
	assert_lte(steps, 7, "log2(100) steps")


func test_a_suspect_that_changes_nothing_is_a_false_lead() -> void:
	assert_true(K.dropped(7.0, 6.0), "one error a frame less: a moon chunk of the 2026-12-19 session")
	assert_false(K.dropped(7.0, 7.0), "the bollards of that session: nothing changed")
	assert_false(K.dropped(7.0, 6.5))


func test_the_pass_of_a_culprit() -> void:
	assert_eq(K.pass_of(7.0, 6.0, 6.0, 7.0), "SHADOW pass (its shadow casting)")
	assert_eq(K.pass_of(7.0, 6.0, 7.0, 6.0), "REFLECTION PROBE pass")
	assert_eq(K.pass_of(7.0, 6.0, 7.0, 7.0), "MAIN pass (its own draw, not its shadow nor a probe)")
	assert_eq(K.pass_of(7.0, 7.0, 7.0, 7.0), "undecided")


## Brings "uniform_set" errors every frame while [member culprit] is drawn (not hidden by the probe).
class Injector extends Node:
	var probe: Node
	var culprit: int

	func _init() -> void:
		process_priority = -1_000_000  # before the probe, which counts at the end of the frame

	func _process(_delta: float) -> void:
		if not (probe.get("_hidden") as Array).has(culprit) and not (probe.get("_culprits") as Array).has(culprit):
			probe.get("_catcher").counts[0] += 5


func test_the_probe_names_the_instance_that_brings_the_errors() -> void:
	var meshes: Array[MeshInstance3D] = []
	for i in 5:
		var mesh := MeshInstance3D.new()
		mesh.mesh = BoxMesh.new()
		add_child_autofree(mesh)
		meshes.append(mesh)
	var probe: Node = PROBE.new()
	add_child_autofree(probe)
	var injector := Injector.new()
	injector.probe = probe
	injector.culprit = meshes[3].get_instance_id()
	add_child_autofree(injector)
	for frame in 200:
		await get_tree().process_frame
		if not (probe.get("found") as Array).is_empty() and not probe.get("_searching"):
			break
	assert_eq(probe.get("found"), [meshes[3].get_instance_id()] as Array[int], "the fourth mesh, and it alone")
	assert_false(probe.get("_searching"), "the search is over")
	assert_true((probe.get("_hidden") as Array).is_empty(), "nothing left hidden")
	assert_eq(meshes[3].cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "its shadow setting untouched")
	injector.queue_free()


func test_a_material_error_lists_the_instances_just_added() -> void:
	var probe: Node = PROBE.new()
	add_child_autofree(probe)
	var mesh := MeshInstance3D.new()
	add_child_autofree(mesh)
	var recent: Array = probe.get("_recent")
	assert_eq(recent.size(), 1)
	assert_eq(recent[0][1], "+")
	assert_eq(int(recent[0][4]), mesh.get_instance_id())
