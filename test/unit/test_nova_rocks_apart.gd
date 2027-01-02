extends GutTest
## A jungle's trunks enter the physics a few pieces at a time (NovaRockCollision.set_apart): in the end the same colliders as laid at
## once, a crash in the middle of it included, and the nearest to a player first.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_nova_rocks_apart.gd

const ROCKS := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const SCARS := preload("res://scenes/planet/nova/nova_scars.gd")
const RADIUS := 6000000.0


func before_each() -> void:
	SCARS.clear()


func after_each() -> void:
	SCARS.clear()


## 900 trunks over 900 m: more than SPLIT, in some hundred pieces.
func _body(key: String) -> StaticBody3D:
	var trunk := BoxShape3D.new()
	var parts: Array = []
	for i in 900:
		parts.append([Transform3D(Basis.IDENTITY, Vector3(float(i % 30) * 30.0 + 0.5, 0.0, float(i / 30) * 30.0 + 0.5)), trunk, null, null, 50.0])
	return ROCKS.make_body(parts, key, Vector3(0.0, RADIUS, 0.0))


## A crash along the middle of them.
func _crash() -> void:
	var points := PackedVector3Array()
	var belly := PackedFloat32Array()
	var at := PackedFloat32Array()
	for i in 41:
		points.append(Vector3(i * 20.0, RADIUS, 450.0))
		belly.append(0.0)
		at.append(i * 0.1)
	SCARS.add({"body": "test", "half_m": 40.0, "keep_s": 0.0, "points": points, "belly": belly, "at": at})


## Every collider: where it stands -> is it in the way.
func _standing(body: StaticBody3D) -> Dictionary:
	var out := {}
	for piece: Node in body.get_children():
		var solid := piece as StaticBody3D
		for owner_id in solid.get_shape_owners():
			out[solid.shape_owner_get_transform(owner_id).origin] = not solid.is_shape_owner_disabled(owner_id)
	return out


func test_a_few_at_a_time_is_the_same_as_at_once() -> void:
	var slow := _body("slow")
	ROCKS.set_apart(slow)
	add_child_autofree(slow)
	assert_eq(slow.get_child_count(), 0, "its pieces are still to come")
	var pieces: int = (slow.get_meta(ROCKS.TO_COME) as Array).size()
	assert_gt(pieces, ROCKS.AT_ONCE)
	ROCKS.nearest_first(slow, PackedVector3Array([Vector3(450.0, 0.0, 450.0)]))
	assert_between(slow.get_child_count(), 1, pieces - 1, "those near the player are there at once")
	for i in 10:
		ROCKS.add_next(slow)
	_crash()
	# As NovaCrash does for what is there; what is still to come falls as it enters.
	var scars := SCARS.near("test", slow.position, ROCKS.FELL_M)
	assert_eq(ROCKS.pieces_near(slow, scars).size() > 0, true)
	for piece: Array in ROCKS.pieces_near(slow, scars):
		if (piece[0] as Node).is_inside_tree():
			ROCKS.set_felled(piece[0], ROCKS.felled(piece[2], piece[1], scars))
	while ROCKS.add_next(slow):
		pass
	assert_false(slow.has_meta(ROCKS.TO_COME))
	assert_eq(slow.get_child_count(), pieces)
	var whole := _body("whole")
	add_child_autofree(whole)
	var a := _standing(slow)
	assert_eq(a.size(), 900)
	assert_eq(a, _standing(whole), "the same trunks, the same ones down")
	assert_true(a.values().has(false), "the crash felled some")


func test_the_nearest_come_first() -> void:
	var body := _body("near")
	ROCKS.set_apart(body)
	add_child_autofree(body)
	var player := Vector3(100.0, 0.0, 100.0)
	ROCKS.nearest_first(body, PackedVector3Array([player]))
	var last := 0.0
	for piece: Node in body.get_children():
		last = maxf(last, player.distance_to(piece.get_meta(&"middle")))
	assert_lt(last, ROCKS.NEAR_M + 0.1)
	while ROCKS.add_next(body):
		var far := player.distance_to(body.get_child(-1).get_meta(&"middle"))
		assert_gte(far, last - 0.01, "never one nearer than those before it")
		last = far
