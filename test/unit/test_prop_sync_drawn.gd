extends GutTest
## CLIENT: a prop that another draws for a while (PropSync.draw_at): a crate between the ground and a player's arms. It is drawn there,
## whatever the server says of it meanwhile, then where the server has it; and it is heard landing once it is laid, not before.

const THERE := Vector3(2.0, 0.0, -1.0)


class Crate:
	extends Node3D
	var landed: int = 0

	func on_prop_landed() -> void:
		landed += 1


var _crate: Crate
var _sync: PropSync


func before_each() -> void:
	_crate = Crate.new()
	_sync = PropSync.new()
	_sync.name = "PropSync"
	_crate.add_child(_sync)
	add_child_autofree(_crate)
	_sync.client_channel_data_update(_says(THERE))


func _says(at: Vector3) -> Dictionary:
	return {"position": {"x": at.x, "y": at.y, "z": at.z}, "rotation": {"x": 0.0, "y": 0.5, "z": 0.0}}


## That many frames, the crate drawn one centimetre higher at each.
func _drawn_for(frames: int) -> void:
	for frame in frames:
		_sync.draw_at(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5 + 0.01 * frame, 0.0)))
		await wait_process_frames(1)


func test_it_is_drawn_where_it_is_said_then_where_the_server_has_it() -> void:
	assert_eq(_crate.position, THERE)
	await _drawn_for(5)
	_sync.draw_at(Transform3D(Basis.IDENTITY, Vector3(0.0, 0.54, 0.0)))
	_sync.client_channel_data_update(_says(THERE * 2.0))
	assert_almost_eq(_crate.position, Vector3(0.0, 0.54, 0.0), Vector3.ONE * 1.0e-4, "it does not jump there")
	assert_eq(_sync.placed().origin, THERE * 2.0, "but it is known")
	await wait_process_frames(4)
	assert_almost_eq(_crate.position, THERE * 2.0, Vector3.ONE * 1.0e-4, "nobody draws it any more")
	assert_almost_eq(_crate.rotation.y, 0.5, 0.001)
	assert_false(_sync.is_processing(), "and it costs nothing again")


func test_it_is_heard_landing_once_it_is_laid() -> void:
	_sync._landing_watch = true
	await _drawn_for(20)
	assert_eq(_crate.landed, 0)
	for frame in 20:
		_sync.draw_at(Transform3D(Basis.IDENTITY, Vector3.UP))  # still in the hands, that do not move
		await wait_process_frames(1)
	assert_eq(_crate.landed, 0, "held still is not landed")
	await wait_seconds(PropSync.LANDING_QUIET_S + 0.15)
	assert_eq(_crate.landed, 1)
