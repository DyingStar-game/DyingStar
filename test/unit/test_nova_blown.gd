extends GutTest
## The server's trunks and the great cyclone (NovaBlown): those its wind has thrown down stop nobody, the others and the rocks do; a
## crash meanwhile puts none of them back.

const ROCKS := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const BLOWN := preload("res://scenes/planet/nova/nova_blown.gd")
const SCARS := preload("res://scenes/planet/nova/nova_scars.gd")
const RADIUS := 6000000.0


func before_each() -> void:
	SCARS.clear()


## 900 trunks that stand up to 30 to 90 m/s, a rock every tenth.
func _body() -> StaticBody3D:
	var trunk := BoxShape3D.new()
	var parts: Array = []
	for i in 900:
		var at := Vector3(float(i % 30) * 30.0 + 0.5, 0.0, floorf(i / 30.0) * 30.0 + 0.5)
		parts.append([Transform3D(Basis.IDENTITY, at), trunk, 0, null, INF if i % 10 == 0 else 30.0 + i / 15.0])
	return ROCKS.make_body(parts, "k", Vector3(0.0, RADIUS, 0.0))


func _down(body: StaticBody3D) -> int:
	var out := 0
	for piece: Array in ROCKS.pieces_of(body):
		var solid: StaticBody3D = piece[0]
		for owner_id in solid.get_shape_owners():
			out += int(solid.is_shape_owner_disabled(owner_id))
	return out


func _blow(body: StaticBody3D, top: float, slope := Vector3.ZERO) -> void:
	for piece: Array in ROCKS.pieces_of(body):
		BLOWN._put(piece[0], BLOWN.down(piece[0].get_meta(&"holds"), piece[2], {"top": top, "slope": slope}), piece[1])


func test_what_the_wind_took_stops_nobody() -> void:
	var body := _body()
	add_child_autofree(body)
	assert_eq(_down(body), 0)
	_blow(body, 29.0)
	assert_eq(_down(body), 0, "they stand")
	_blow(body, 60.0)
	assert_eq(_down(body), 405, "half the trunks, no rock")
	_blow(body, 500.0)
	assert_eq(_down(body), 810)
	_blow(body, 0.0)
	assert_eq(_down(body), 0, "grown again")


func test_the_wind_changes_along_the_body() -> void:
	var body := _body()
	add_child_autofree(body)
	_blow(body, 25.0, Vector3(0.0, 0.0, 0.1))
	assert_between(_down(body), 300, 800)


func test_a_crash_puts_none_of_them_back() -> void:
	var body := _body()
	add_child_autofree(body)
	_blow(body, 60.0)
	for piece: Array in ROCKS.pieces_of(body):
		ROCKS.set_felled(piece[0], ROCKS.felled(piece[2], piece[1], SCARS.near("", piece[1], ROCKS.FELL_M)))
	assert_eq(_down(body), 405)
