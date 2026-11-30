extends GutTest
## A carried load stays under the eye, whatever the character's height. It used to hang at a fixed chest
## height (Player.carry_mount_offset) while the eye follows the stature chosen in the character creator:
## a short character's camera ended up inside the battery it carried (playtest 2026-11-29).

const SERVER := preload("res://scenes/player/player_server.gd")
const PLAYER := "res://scenes/player/player.gd"
## The battery's collision box (battery_t1.tscn), centred on its origin.
const BATTERY_HALF := Vector3(0.15, 0.2, 0.3)
## The rest eye of the base body (player.tscn's CameraPivot).
const REST_EYE := 1.617


func _offset() -> Vector3:
	return (load(PLAYER) as GDScript).get_property_default_value("carry_mount_offset")


## Top of the mounted box, body frame.
func _top(mount: Transform3D, half: Vector3) -> float:
	var top: float = -INF
	for corner in 8:
		var p := Vector3(half.x * (1 if corner & 1 else -1), half.y * (1 if corner & 2 else -1),
				half.z * (1 if corner & 4 else -1))
		top = maxf(top, (mount * p).y)
	return top


func test_the_load_stays_under_the_eye_at_every_stature() -> void:
	for stature: float in [HumanMacros.MIN_STATURE, 1.0, HumanMacros.MAX_STATURE]:
		var eye: float = REST_EYE * stature
		var mount: Transform3D = SERVER.carry_mount(_offset(), eye, REST_EYE, Basis.IDENTITY, Vector3.ZERO,
				BATTERY_HALF)
		assert_lte(_top(mount, BATTERY_HALF), eye - SERVER.CARRY_EYE_CLEARANCE_M + 0.001,
				"stature %.2f: the battery's top under the eye" % stature)


func test_a_load_turned_upright_is_lowered() -> void:
	var upright := Basis(Vector3.RIGHT, PI * 0.5)  # its 0.6 m length now vertical
	var eye: float = REST_EYE * HumanMacros.MIN_STATURE
	var mount: Transform3D = SERVER.carry_mount(_offset(), eye, REST_EYE, upright, Vector3.ZERO, BATTERY_HALF)
	assert_lte(_top(mount, BATTERY_HALF), eye - SERVER.CARRY_EYE_CLEARANCE_M + 0.001, "upright: still under the eye")


func test_a_taller_character_holds_it_higher() -> void:
	var low: Transform3D = SERVER.carry_mount(_offset(), REST_EYE * HumanMacros.MIN_STATURE, REST_EYE,
			Basis.IDENTITY, Vector3.ZERO, BATTERY_HALF)
	var high: Transform3D = SERVER.carry_mount(_offset(), REST_EYE * HumanMacros.MAX_STATURE, REST_EYE,
			Basis.IDENTITY, Vector3.ZERO, BATTERY_HALF)
	assert_gt(high.origin.y, low.origin.y, "the chest follows the height")


func test_an_eye_out_of_range_does_not_drag_the_load_down() -> void:
	# A VR head ducking: the eye the client sends goes far below any stature's.
	var ducked: Transform3D = SERVER.carry_mount(_offset(), 0.5, REST_EYE, Basis.IDENTITY, Vector3.ZERO, BATTERY_HALF)
	var shortest: Transform3D = SERVER.carry_mount(_offset(), REST_EYE * HumanMacros.MIN_STATURE, REST_EYE,
			Basis.IDENTITY, Vector3.ZERO, BATTERY_HALF)
	assert_almost_eq(ducked.origin.y, shortest.origin.y, 0.001, "held as by the shortest body")


func test_the_collision_centre_is_what_is_pinned() -> void:
	var center := Vector3(0.4, 0.1, 0.0)  # a cut rock piece: its box off its origin
	var mount: Transform3D = SERVER.carry_mount(_offset(), REST_EYE, REST_EYE, Basis.IDENTITY, center, BATTERY_HALF)
	assert_almost_eq((mount * center).x, _offset().x, 0.001, "the box centre sits on the mount")
	assert_almost_eq((mount * center).z, _offset().z, 0.001, "the box centre sits on the mount")
