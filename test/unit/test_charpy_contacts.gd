extends GutTest
## CharpyContacts (and its C# twin) and CharpyWatch on small physics scenes: boxes thrown at a wall or at
## each other, no gravity (the project's default is 0).

const MASS := 100.0
const SPEED := 5.0  # m/s, 18 km/h: well above V0 (4 km/h)


func _wall(x: float) -> StaticBody3D:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = Vector3(1.0, 6.0, 6.0)
	wall.add_child(shape)
	wall.position = Vector3(x, 0.0, 0.0)
	add_child_autofree(wall)
	return wall


func _box(x: float, speed: float) -> RigidBody3D:
	var box := RigidBody3D.new()
	box.name = "Box%d" % roundi(x * 10.0)
	box.mass = MASS
	box.gravity_scale = 0.0
	box.can_sleep = false
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	box.add_child(shape)
	box.position = Vector3(x, 0.0, 0.0)
	add_child_autofree(box)
	box.linear_velocity = Vector3(speed, 0.0, 0.0)
	return box


func _watch() -> Array:
	var watch := CharpyWatch.new()
	add_child_autofree(watch)
	var got: Array = []
	watch.impact_measured.connect(func(impact: Dictionary) -> void: got.append(impact))
	return [watch, got]


func test_a_box_into_a_wall_is_one_impact_with_its_energy() -> void:
	_wall(2.0)
	var box := _box(0.0, SPEED)
	var w := _watch()
	(w[0] as CharpyWatch).watch(box)
	assert_true(box.contact_monitor, "watching turns contact reporting on")
	await wait_physics_frames(40)
	var got: Array = w[1]
	assert_eq(got.size(), 1, "one blow, however many ticks the contact lasts")
	if got.is_empty():
		return
	var impact: Dictionary = got[0]
	var ke := 0.5 * MASS * SPEED * SPEED
	assert_eq(impact.kind, "static")
	assert_true(impact.audible)
	assert_almost_eq(float(impact.share_j), float(impact.energy_j), 1e-6, "a wall takes no share: the box all of it")
	assert_true(impact.measured, "a watched body: velocities from before the blow")
	assert_between(float(impact.energy_j), 0.5 * ke, 1.05 * ke, "what the box lost, at most its energy")
	assert_almost_eq(float(impact.closing_ms), SPEED, 0.5)
	assert_lt((impact.normal as Vector3).x, -0.9, "the normal points from the wall towards the box")


func test_two_watched_boxes_meeting_are_one_impact() -> void:
	var a := _box(-1.0, SPEED)
	var b := _box(1.0, -SPEED)
	var w := _watch()
	(w[0] as CharpyWatch).watch(a)
	(w[0] as CharpyWatch).watch(b)
	await wait_physics_frames(40)
	var got: Array = w[1]
	assert_eq(got.size(), 2, "the pair is measured once, and each body gets it from its side")
	if got.size() != 2:
		return
	var first: RigidBody3D = a if a.get_instance_id() < b.get_instance_id() else b
	var audible := got.filter(func(i: Dictionary) -> bool: return i.audible)
	assert_eq(audible.size(), 1, "one blow, one sound")
	assert_eq(audible[0].get("other") != first, true, "the sound is the lowest id's: its other is not itself")
	var energy: float = got[0].energy_j
	assert_eq(got[1].energy_j, energy, "the same blow")
	assert_between(energy, 0.0, 2.05 * 0.5 * MASS * SPEED * SPEED)
	for impact: Dictionary in got:
		assert_eq(impact.kind, "rigid")
		assert_almost_eq(float(impact.share_j), energy / 2.0, energy * 0.01, "two boxes alike: half each")
	assert_almost_eq((got[0].normal as Vector3).dot(got[1].normal), -1.0, 0.01, "each normal points at its body")


func test_a_box_brushing_slowly_is_no_impact() -> void:
	_wall(2.0)
	var box := _box(0.0, 0.8)  # 2.9 km/h, under V0
	var w := _watch()
	(w[0] as CharpyWatch).watch(box)
	await wait_physics_frames(120)
	assert_eq((w[1] as Array).size(), 0)


func test_an_unwatched_body_is_forgotten() -> void:
	_wall(2.0)
	var box := _box(0.0, SPEED)
	var w := _watch()
	var watch: CharpyWatch = w[0]
	watch.watch(box)
	watch.unwatch(box)
	assert_false(watch.is_watching(box))
	await wait_physics_frames(40)
	assert_eq((w[1] as Array).size(), 0)


func test_the_csharp_twin_gives_the_same_rows() -> void:
	var script := NativeScript.load_usable(CharpyContacts.NATIVE_PATH, ["Watch", "Unwatch", "Gather",
			"PreviousVelocity"])
	if script == null:
		pass_test("C# assembly not built: the GDScript reference runs alone")
		return
	_wall(2.0)
	var box := _box(0.0, SPEED)
	box.contact_monitor = true
	box.max_contacts_reported = CharpyWatch.MAX_CONTACTS
	var ref := CharpyContacts.new()
	var native := CharpyContacts.NativeAdapter.new(script.new())
	ref.watch(box.get_rid())
	native.watch(box.get_rid())
	var rows_seen := 0
	for tick in 40:
		await wait_physics_frames(1)
		var a := ref.gather(1.0 / 60.0, 0.0, CharpyWatch.V0_MS)
		var b := native.gather(1.0 / 60.0, 0.0, CharpyWatch.V0_MS)
		assert_eq(a.size(), b.size(), "tick %d: same number of rows" % tick)
		if a.size() != b.size():
			return
		for i in a.size():
			assert_almost_eq(a[i], b[i], 1e-6, "tick %d, number %d" % [tick, i])
		assert_almost_eq(ref.previous_velocity(0), native.previous_velocity(0), Vector3.ONE * 1e-6)
		rows_seen += a.size()
	assert_gt(rows_seen, 0, "the box did hit the wall")
