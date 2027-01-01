extends GutTest
## The people of a village that goes are kept for the next one (CrowdNear): alive, however the village is taken away. The client
## frees it a leaf at a time over several frames (client.gd _retire): its people were freed before they were kept, and the next
## village to appear added freed nodes, which crashes a release build (preprod, 2027-01-01, a teleport).

const CLIENT_SCRIPT := "res://server/client.gd"
const SEED := 7


func before_each() -> void:
	CrowdNear.forget()


func after_all() -> void:
	CrowdNear.forget()


func _village() -> Node3D:
	var village := Node3D.new()
	var near := CrowdNear.new()
	near.name = "Near"
	near.pool_size = 24
	village.add_child(near)
	add_child(village)
	near.prepare(SEED)
	return village


func _near(village: Node) -> CrowdNear:
	return village.get_node("Near") as CrowdNear


func _alive(slots: Array) -> int:
	return slots.filter(func(slot: CrowdNear.Slot) -> bool: return is_instance_valid(slot.puppet)).size()


## The client takes [param villages] apart, as it does for those out of its range.
func _leave(villages: Array[Node3D]) -> void:
	var client: Node = autofree((load(CLIENT_SCRIPT) as GDScript).new())
	for village in villages:
		client._retire(village)
	var rounds := 0
	while not client._retired.is_empty() and rounds < 2000:
		client._free_retired_some()
		rounds += 1
		await get_tree().process_frame
	assert_true(client._retired.is_empty(), "taken apart to the end")
	await get_tree().process_frame


func test_the_people_outlive_a_village_the_client_takes_apart() -> void:
	var village := _village()
	var count := _near(village)._slots.size()
	assert_gt(count, 0, "the village has its people")
	await _leave([village])
	assert_false(is_instance_valid(village), "the village is gone")
	assert_eq(_alive(CrowdNear._reserve), count, "its people are kept, alive")
	if _alive(CrowdNear._reserve) != CrowdNear._reserve.size():
		CrowdNear._reserve.clear()
		return  # the next village would crash the engine, and the whole run with it
	var next := CrowdNear.new()
	add_child_autofree(next)
	assert_eq(next.get_child_count(), count, "the next village takes them")
	assert_eq(_alive(next._slots), count)
	assert_true(CrowdNear._reserve.is_empty(), "nobody is in two villages")


func test_two_villages_left_at_once_keep_the_people_of_one() -> void:
	var villages: Array[Node3D] = [_village(), _village()]
	var count := _near(villages[0])._slots.size()
	await _leave(villages)
	assert_eq(CrowdNear._reserve.size(), count, "one reserve")
	assert_eq(_alive(CrowdNear._reserve), count, "all alive")


func test_a_village_freed_whole_keeps_its_people_too() -> void:
	var village := _village()
	var count := _near(village)._slots.size()
	village.free()
	assert_eq(CrowdNear._reserve.size(), count)
	assert_eq(_alive(CrowdNear._reserve), count, "all alive")


func test_a_freed_person_is_left_out() -> void:
	var village := _village()
	var near := _near(village)
	var count := near._slots.size()
	near._slots[0].puppet.free()
	village.free()
	assert_eq(CrowdNear._reserve.size(), count - 1, "never kept")
	if CrowdNear._reserve.is_empty():
		return
	CrowdNear._reserve[0].puppet.free()
	var next := CrowdNear.new()
	add_child_autofree(next)
	assert_eq(next.get_child_count(), count - 2, "nor added")
