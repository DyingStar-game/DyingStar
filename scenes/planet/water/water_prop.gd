class_name WaterProp
extends RefCounted
## A prop that moves (a crate, a drum, a rock) in the water: it floats, drifts with the current or sinks, as WaterFloat says. One per prop
## awake on the server (PropSync); away from any water it costs a look at the planet now and then, and nothing in the physics.

## The cells its hull is read with: this share of its size, within these (m); and the share of its inside that no water can take.
const CELL := 0.12
const SMALLEST_M := 0.06
const LARGEST_M := 0.4
const SOLID := 0.1

var _float: WaterFloat = null
var _held := false
var _could_sleep := true


## Each physics step of [param body] awake.
func update(body: RigidBody3D, delta: float) -> void:
	if _float == null:
		var size := InteriorGi.local_aabb(body).size
		_float = WaterFloat.new(body.scene_file_path if body.scene_file_path != "" else str(body.name),
				clampf(CELL * maxf(size.x, maxf(size.y, size.z)), SMALLEST_M, LARGEST_M), SOLID)
	_float.update(body, delta)
	var near := _float.place != null
	if near != _held:
		_held = near
		PhysicsServer3D.body_set_force_integration_callback(body.get_rid(), _float.push if near else Callable())
		if near:
			_could_sleep = body.can_sleep
		else:
			body.can_sleep = _could_sleep
	if near:
		# On the waves, asleep, it would stay hung in the air as they go by.
		body.can_sleep = _could_sleep and not (_float.wet and _float.place.sea != null)


## Lets go of [param body]: carried off, or gone.
func leave(body: RigidBody3D) -> void:
	if _held:
		_held = false
		body.can_sleep = _could_sleep
		PhysicsServer3D.body_set_force_integration_callback(body.get_rid(), Callable())
	_float = null
