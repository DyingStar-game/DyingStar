extends GutTest

## CrowdBodies.wanted: which citizens of the crowd need a collision body, and where -- the same plan the clients draw.
##
## Run:
##   godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_crowd_bodies.gd

const VILLAGE := "0f2f6a1e-8c0a-4c43-9d0e-2a3a8f8f0001"
const PLACES: Array = [
	{ "kind": "home", "pos": Vector3(0, 0, 0) },
	{ "kind": "work", "pos": Vector3(100, 0, 0) },
	{ "kind": "leisure", "pos": Vector3(50, 0, 50) },
]
const NOON := 12.0


func _snapshot(size: int, cap: int = 0) -> CrowdSnapshot:
	return CrowdSnapshot.from_facts({ "villageId": VILLAGE, "identitySeed": "42:" + VILLAGE, "crowd": size, "revision": 1,
			"drawCap": cap })


func _scene(snap: CrowdSnapshot, players_local: Array = []) -> Dictionary:
	return CrowdScene.positions(snap, PLACES, null, NOON, players_local, PackedVector3Array())


func test_a_citizen_next_to_a_player_has_a_body_where_the_scene_puts_them() -> void:
	var snap := _snapshot(40)
	var xform := Transform3D(Basis.IDENTITY, Vector3(1000.0, 0.0, 0.0))
	var scene := _scene(snap)
	var pos: PackedVector3Array = scene["pos"]
	var hidden: PackedByteArray = scene["hidden"]
	var visible := -1
	for c in pos.size():
		if hidden[c] == 0:
			visible = c
			break
	assert_gte(visible, 0, "somebody is out at noon")
	var world := xform * (pos[visible] + Vector3(0.0, CrowdBodies.BODY_HEIGHT_M * 0.5, 0.0))
	var wanted := CrowdBodies.wanted(scene, xform, [world + Vector3(1.0, 0.0, 0.0)])
	assert_true(wanted.has(visible))
	assert_eq(wanted[visible], world, "the very position the clients draw: village frame, plus half a body")


func test_nobody_near_nobody_needs_a_body() -> void:
	var scene := _scene(_snapshot(40))
	assert_true(CrowdBodies.wanted(scene, Transform3D.IDENTITY, [Vector3(5000.0, 0.0, 5000.0)]).is_empty())
	assert_true(CrowdBodies.wanted(scene, Transform3D.IDENTITY, []).is_empty(), "no player at all")


func test_the_pool_is_never_exceeded() -> void:
	var scene := _scene(_snapshot(900, 900))
	var wanted := CrowdBodies.wanted(scene, Transform3D.IDENTITY, [Vector3(100.0, 0.9, 0.0)], 500.0)
	assert_gt(wanted.size(), 0)
	assert_lte(wanted.size(), CrowdBodies.POOL_MAX)


func test_nobody_hidden_has_a_body() -> void:
	var scene := _scene(_snapshot(300))
	var hidden: PackedByteArray = scene["hidden"]
	var wanted := CrowdBodies.wanted(scene, Transform3D.IDENTITY, [Vector3(50.0, 0.9, 20.0)], 500.0)
	for citizen: int in wanted:
		assert_eq(hidden[citizen], 0)


func test_the_server_and_a_client_get_the_same_scene() -> void:
	var a := _scene(_snapshot(300))
	var b := CrowdScene.positions(CrowdSnapshot.from_wire(VILLAGE, _snapshot(300).to_wire()), PLACES, null, NOON, [],
			PackedVector3Array())
	assert_eq(a["pos"], b["pos"])
	assert_eq(a["hidden"], b["hidden"])


func test_the_beats_worked_out_ahead_give_the_same_bodies_one_beat_later() -> void:
	var places: Array = [{ "kind": "home", "pos": Vector3.ZERO }, { "kind": "work", "pos": Vector3(5, 0, 0) }]
	var snapshot := CrowdSnapshot.new()
	snapshot.identity_seed = "ahead"
	snapshot.size = 60
	snapshot.draw_cap = 60
	var space := PhysicsServer3D.space_create()
	var now := CrowdBodies.new()
	var ahead := CrowdBodies.new()
	now.step(space, snapshot, places, null, Transform3D.IDENTITY, 12.0, [Vector3.ZERO], 0.2)
	ahead.step_ahead(space, snapshot, places, null, Transform3D.IDENTITY, 12.0, [Vector3.ZERO], 0.2)
	assert_eq(ahead.in_play(), 0, "asked for, not there yet")
	while not WorkerThreadPool.is_task_completed(ahead._task):
		OS.delay_msec(1)
	ahead.step_ahead(space, snapshot, places, null, Transform3D.IDENTITY, 12.0, [Vector3.ZERO], 0.2)
	assert_gt(now.in_play(), 0)
	assert_eq(ahead._last, now._last)
	now.release()
	ahead.release()
	PhysicsServer3D.free_rid(space)


func test_in_a_dense_crowd_the_closest_have_the_bodies() -> void:
	var pos := PackedVector3Array()
	var hidden := PackedByteArray()
	var n := CrowdBodies.POOL_MAX * 2
	for c in n:
		pos.append(Vector3(10.0 * (n - c) / n, 0, 0))  # the last citizens are the closest
		hidden.append(0)
	var out := CrowdBodies.wanted({ "pos": pos, "hidden": hidden }, Transform3D.IDENTITY, [Vector3.ZERO])
	assert_eq(out.size(), CrowdBodies.POOL_MAX)
	assert_true(out.has(n - 1), "the one against the player")
	assert_false(out.has(0), "the farthest goes without")


func test_between_two_looks_at_everyone_the_bodies_are_where_a_whole_look_puts_them() -> void:
	var village := "scenes/_universe/structures/urban/villages/ares_village_mining.tscn"
	var places := CrowdPlaces.of_scene(village)
	var routes := CrowdPlaces.routes_of_scene(village)
	var snapshot := CrowdSnapshot.new()
	snapshot.identity_seed = "beats"
	snapshot.size = 4000
	snapshot.draw_cap = 4000
	snapshot.day_s = 90000.0
	var players := [routes.node_at(3, 0.0)]
	var first := CrowdScene.positions(snapshot, places, routes, 19.5, players, PackedVector3Array(), PackedInt32Array(), players)
	var hour := 19.5 + 0.2 / 3750.0
	var whole := CrowdScene.positions(snapshot, places, routes, hour, players, first["pos"], PackedInt32Array(), players)
	var watched := CrowdBodies.watch(first["pos"], players)
	var part := CrowdScene.positions_of(watched, snapshot, places, routes, hour, players, first["pos"], PackedInt32Array())
	var a := CrowdBodies.wanted(whole, Transform3D.IDENTITY, players)
	var b := CrowdBodies.wanted(part, Transform3D.IDENTITY, players, CrowdBodies.REACH_M, watched)
	assert_gt(a.size(), 0)
	assert_lt(watched.size(), 2000, "a part of the village only")
	assert_eq(b.keys(), a.keys())
	for c: int in a:
		assert_almost_eq(b.get(c, Vector3.INF), a[c], Vector3(0.02, 0.02, 0.02))


func test_a_lent_citizen_loses_its_body_at_once() -> void:
	var bodies := CrowdBodies.new()
	var space := PhysicsServer3D.space_create()
	bodies.apply(space, { 3: Vector3.ZERO, 5: Vector3.ONE }, 0.2)
	bodies.drop(PackedInt32Array([5, 9]))
	assert_eq(bodies.in_play(), 1)
	bodies.release()
	PhysicsServer3D.free_rid(space)
