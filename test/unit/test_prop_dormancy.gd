extends GutTest
## PropDormancy: a networked prop far from the camera sleeps (out of the physics space, its meshes drawn
## by a MultiMesh of its parent's), and wakes near, when it moves, or when it leaves the tree. The visits
## are driven by hand (visit_some) from an eye placed here.

const CRATE := "res://scenes/_universe/props/containers/hauling_box.tscn"
const SHELF := "res://scenes/_universe/props/furniture/metal_shelf.tscn"
const FAR := Vector3(0.0, 0.0, 500.0)
const NEAR := Vector3(0.0, 0.0, 1.0)

var _place: Node3D


func before_each() -> void:
	_place = Node3D.new()
	add_child_autofree(_place)


func after_each() -> void:
	for child in _place.get_children():
		PropDormancy.forget(child)


func _crate(at: Vector3 = Vector3.ZERO, parent: Node = null) -> RigidBody3D:
	var crate := (load(CRATE) as PackedScene).instantiate() as RigidBody3D
	ReplicaDress.prepare(crate)
	crate.position = at
	(parent if parent != null else _place).add_child(crate)
	PropDormancy.track(crate)
	return crate


func _visit_all(eye: Vector3) -> void:
	PropDormancy.visit_some(PropDormancy._entries.size(), eye)  # each once


func _batches(under: Node) -> Array[PropBatch]:
	var out: Array[PropBatch] = []
	for holder in under.get_children():
		if holder.has_meta(PropDormancy.HOLDER_META) and not holder.is_queued_for_deletion():
			for batch in holder.get_children():
				if batch is PropBatch and not batch.is_queued_for_deletion():
					out.append(batch)
	return out


func _in_space(body: CollisionObject3D) -> bool:
	return PhysicsServer3D.body_get_space(body.get_rid()).is_valid()


func test_a_far_crate_sleeps_out_of_the_space_drawn_by_a_batch() -> void:
	var crate := _crate()
	assert_true(_in_space(crate), "awake at first")
	_visit_all(FAR)
	assert_true(PropDormancy.is_asleep(crate))
	assert_false(_in_space(crate), "out of the physics space")
	var batches := _batches(_place)
	assert_gt(batches.size(), 0, "its box drawn by its parent's batch")
	assert_true(batches.any(func(b: PropBatch) -> bool: return b.count() == 1))


func test_two_crates_of_one_place_share_the_batch() -> void:
	_crate(Vector3(0.0, 0.0, 0.0))
	_crate(Vector3(1.0, 0.0, 0.0))
	_visit_all(FAR)
	var box_batches := _batches(_place).filter(func(b: PropBatch) -> bool: return b.count() == 2)
	assert_gt(box_batches.size(), 0, "one MultiMesh, two instances")


func test_a_near_crate_wakes_and_its_slot_goes() -> void:
	var crate := _crate()
	_visit_all(FAR)
	_visit_all(NEAR)
	assert_false(PropDormancy.is_asleep(crate))
	assert_true(_in_space(crate), "back in the space")
	assert_eq(_batches(_place).size(), 0, "the empty batches freed")


func test_a_crate_inside_the_margin_stays_as_it_is() -> void:
	var crate := _crate()
	var kind := PropSync.of(crate).dormancy
	_visit_all(Vector3(0.0, 0.0, kind.near_m + kind.margin_m * 0.5))
	assert_false(PropDormancy.is_asleep(crate), "awake: not past near_m + margin_m")
	_visit_all(FAR)
	_visit_all(Vector3(0.0, 0.0, kind.near_m + kind.margin_m * 0.5))
	assert_true(PropDormancy.is_asleep(crate), "asleep: not under near_m")


func test_a_sleeping_crate_that_moves_wakes() -> void:
	var crate := _crate()
	_visit_all(FAR)
	crate.position += Vector3(0.0, 0.5, 0.0)  # a replicated pose
	_visit_all(FAR)
	assert_false(PropDormancy.is_asleep(crate), "woken by its new pose")
	_visit_all(FAR)
	assert_true(PropDormancy.is_asleep(crate), "and asleep again where it now stands")


func test_leaving_the_tree_wakes_it() -> void:
	var crate := _crate()
	_visit_all(FAR)
	_place.remove_child(crate)
	assert_false(PropDormancy.is_asleep(crate), "a reparent hands a normal prop to its next parent")
	assert_eq(_batches(_place).size(), 0)
	_place.add_child(crate)
	assert_true(_in_space(crate), "entering the tree put it back in the space")


func test_a_retired_crate_leaves_its_batch_at_once() -> void:
	var crate := _crate()
	_visit_all(FAR)
	PropDormancy.forget(crate)
	assert_eq(_batches(_place).size(), 0)
	assert_false(PropDormancy.is_asleep(crate))


func test_a_shelf_does_not_count_its_crates_as_its_own() -> void:
	var shelf := (load(SHELF) as PackedScene).instantiate() as Node3D
	_place.add_child(shelf)
	var crate := _crate(Vector3.ZERO, shelf)
	var crate_meshes := PropDormancy.own_geometry(crate)
	for gi in PropDormancy.own_geometry(shelf):
		assert_false(crate_meshes.has(gi), "a crate's mesh is the crate's")
	assert_false(PropDormancy.own_bodies(shelf).has(crate), "and so is its body")


func test_a_prop_without_a_kind_is_not_tracked() -> void:
	var plain := Node3D.new()
	_place.add_child(plain)
	PropDormancy.track(plain)
	assert_false(PropDormancy._by_id.has(plain.get_instance_id()))


func _labels(crate: Node) -> Array:
	return crate.find_children("*", "Label3D", true, false).filter(
			func(l: Label3D) -> bool: return l.is_in_group(PropSerial.LABEL_GROUP))


func test_its_id_labels_are_written_only_once_the_camera_came_near() -> void:
	var crate := _crate()
	PropSync.of(crate).uuid = "8c44b2f9-0000-4000-8000-000000000000"
	assert_true(_labels(crate).all(func(l: Label3D) -> bool: return l.text == ""), "blank while far: nothing shaped")
	_visit_all(FAR)
	assert_true(_labels(crate).all(func(l: Label3D) -> bool: return l.text == ""), "still blank asleep")
	_visit_all(NEAR)
	assert_true(_labels(crate).all(func(l: Label3D) -> bool: return l.text.contains("8C44B2F9")), "written up close")


func test_its_ground_fringe_waits_while_it_sleeps_and_comes_when_it_wakes() -> void:
	var crate := _crate()
	assert_true(PropDormancy.defers_detail(crate), "not looked at yet: put off")
	_visit_all(FAR)
	assert_true(PropDormancy.defers_detail(crate), "asleep: put off")
	var fringe := crate.get_node_or_null(^"TerrainBlend") as TerrainBlend
	assert_not_null(fringe, "ReplicaDress gave it one")
	fringe.owed = true  # a measure came due meanwhile (TerrainBlend._run_schedule)
	_visit_all(NEAR)
	assert_false(PropDormancy.defers_detail(crate), "awake: measured")
	assert_false(fringe.owed, "the measure put off is made")
