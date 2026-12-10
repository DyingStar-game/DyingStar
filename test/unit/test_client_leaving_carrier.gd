extends GutTest
## A player who leaves while carrying: Horizon tells the other clients they left before the game server's
## drop of their load reaches them. The carried crate is a child of their body on those clients: freed with
## it, it was gone there while it lay on the ground for everyone else (playtest 2026-12-10, PR #641).

const CLIENT := "res://server/client.gd"
const PROP_SYNC := "res://scenes/globals/prop_sync.gd"


func test_a_leaving_carrier_sets_its_load_down_before_going() -> void:
	var client: Node = (load(CLIENT) as GDScript).new()
	var ground := Node3D.new()
	add_child_autofree(ground)
	var carrier := Node3D.new()
	carrier.position = Vector3(10.0, 0.0, 0.0)
	ground.add_child(carrier)
	var crate := RigidBody3D.new()
	crate.position = Vector3(0.0, 1.0, 0.5)
	var sync: Node = (load(PROP_SYNC) as GDScript).new()
	sync.name = "PropSync"
	crate.add_child(sync)
	carrier.add_child(crate)
	var other := Node3D.new()  # a part of the body itself, not networked: it goes with the body
	carrier.add_child(other)
	var where := crate.global_position

	client.call("_set_down_carried", carrier)

	assert_eq(crate.get_parent(), ground, "the crate is on the ground, not in the hands of a body about to go")
	assert_almost_eq(crate.global_position, where, Vector3.ONE * 0.001, "where it was carried")
	assert_eq(other.get_parent(), carrier, "the body's own parts stay with it")
	client.free()
