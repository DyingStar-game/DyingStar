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


func test_a_citizen_next_to_a_player_has_a_body_where_the_plan_puts_them() -> void:
	var snap := _snapshot(40)
	var xform := Transform3D(Basis.IDENTITY, Vector3(1000.0, 0.0, 0.0))
	var local: Vector3 = snap.plan(7, NOON, PLACES)["pos"]
	var world := xform * (local + Vector3(0.0, CrowdBodies.BODY_HEIGHT_M * 0.5, 0.0))
	var wanted := CrowdBodies.wanted(snap, PLACES, null, xform, NOON, [world + Vector3(1.0, 0.0, 0.0)])
	assert_true(wanted.has(7))
	assert_eq(wanted[7], world, "the very position the clients draw: village frame, plus half a body")


func test_nobody_near_nobody_needs_a_body() -> void:
	var wanted := CrowdBodies.wanted(_snapshot(40), PLACES, null, Transform3D.IDENTITY, NOON, [Vector3(5000.0, 0.0, 5000.0)])
	assert_true(wanted.is_empty())
	assert_true(CrowdBodies.wanted(_snapshot(40), PLACES, null, Transform3D.IDENTITY, NOON, []).is_empty(), "no player at all")
	assert_true(CrowdBodies.wanted(_snapshot(40), [], null, Transform3D.IDENTITY, NOON, [Vector3.ZERO]).is_empty(), "no place")


func test_a_crowd_stacked_on_one_spot_never_exceeds_the_pool() -> void:
	# At noon every worker stands by the same place: a player there is next to hundreds.
	var wanted := CrowdBodies.wanted(_snapshot(900, 900), PLACES, null, Transform3D.IDENTITY, NOON, [Vector3(100.0, 0.9, 0.0)])
	assert_gt(wanted.size(), 0)
	assert_lte(wanted.size(), CrowdBodies.POOL_MAX)


func test_only_the_drawn_citizens_have_bodies() -> void:
	# A budget of 5: citizens 0..4 only, because the clients draw no others.
	var wanted := CrowdBodies.wanted(_snapshot(900, 5), PLACES, null, Transform3D.IDENTITY, NOON, [Vector3(100.0, 0.9, 0.0)])
	for citizen: int in wanted:
		assert_lt(citizen, 5)


func test_the_server_and_a_client_get_the_same_wanted_set() -> void:
	var a := CrowdBodies.wanted(_snapshot(300), PLACES, null, Transform3D.IDENTITY, NOON, [Vector3(100.0, 0.9, 0.0)])
	var b := CrowdBodies.wanted(CrowdSnapshot.from_wire(VILLAGE, _snapshot(300).to_wire()), PLACES, null, Transform3D.IDENTITY, NOON,
			[Vector3(100.0, 0.9, 0.0)])
	assert_eq(a, b)
