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
