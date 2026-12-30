extends GutTest
## The mist over the forest and the openings of its canopy: they go on when the ground's frame is laid again under a camera that
## has flown far (2026-12-23: the mist changed shape at once in mid-flight), and the openings are where the planet has them.

const Field := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
const EYE := Vector3(4100000.0, 1200000.0, -4600000.0)


func _apart(a: float, b: float, turn: float) -> float:
	return absf(wrapf(a - b, -turn * 0.5, turn * 0.5))


func test_the_patterns_go_on_when_the_frame_is_laid_again() -> void:
	var field = autofree(Field.new())
	var up := EYE.normalized()
	var east := Vector3.UP.cross(up).normalized()
	var axes := Basis(east, up, east.cross(up))
	field._ground = Transform3D(axes, EYE - axes * Vector3(400123.0, 5.0, -312345.0))
	var e := Vector3(400123.0, 5.0, -312345.0)
	field._gaps_frame = field._openings(EYE, axes, Vector2(e.x, e.z))
	var before: Vector2 = field._gaps_frame * Vector2(e.x, e.z)
	var there: Vector3 = field._lay_again(EYE, e)
	assert_almost_eq((field._ground.affine_inverse() * EYE).distance_to(there), 0.0, 0.01, "the camera is where the frame says")
	for turn: float in [2900.0, 610.0]:
		assert_almost_eq(_apart(there.x, e.x, turn), 0.0, 0.01, "mist, east")
		assert_almost_eq(_apart(there.z, e.z, turn), 0.0, 0.01, "mist, north")
	var after: Vector2 = field._gaps_frame * Vector2(there.x, there.z)
	for turn: float in [48.0, 210.0, 61.0]:
		assert_almost_eq(_apart(after.x, before.x, turn), 0.0, 0.05, "openings, east")
		assert_almost_eq(_apart(after.y, before.y, turn), 0.0, 0.05, "openings, north")


func test_two_players_see_the_same_openings() -> void:
	var field = autofree(Field.new())
	var up := EYE.normalized()
	var seen := []
	for turn: float in [0.3, 2.1]:  # two frames that have nothing in common, and two places to count from
		var x := Vector3.UP.cross(up).normalized().rotated(up, turn)
		var axes := Basis(x, up, x.cross(up))
		var from: Vector3 = EYE + axes.x * turn * 20.0
		var ground := Transform3D(axes, from + axes.z * 900.0 * turn)
		var at_ := ground.affine_inverse() * from
		var to: Transform2D = field._openings(from, axes, Vector2(at_.x, at_.z))
		var tree := ground.affine_inverse() * (EYE + Vector3.UP.cross(up).normalized() * 12.0)
		seen.append(to * Vector2(tree.x, tree.z))
	assert_almost_eq(_apart(seen[0].x, seen[1].x, 102480.0), 0.0, 0.5)
	assert_almost_eq(_apart(seen[0].y, seen[1].y, 102480.0), 0.0, 0.5)
