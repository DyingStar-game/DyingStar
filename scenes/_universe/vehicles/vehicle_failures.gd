class_name VehicleFailures
extends RefCounted
## Charpy, layer 5 (failures): what the damage breaks, read from the replicated VehicleDamage on both sides
## -- a jammed door, a broken lamp, a torn-off wheel -- and which wheels a blow reaches. Rules only: it
## knows the damage and its thresholds, never a node; the Vehicle applies what it says (hides a wheel,
## cuts its suspension, keeps a door shut, darkens a lamp).

## A door (or bay hatch) zone under this health (0..1) is jammed.
var door_jam_health: float = 0.4
## A lamp under a dent at least this deep (m) is broken.
var lamp_break_depth_m: float = 0.03
## A wheel under this health (0..1) is torn off.
var wheel_tear_health: float = 0.5
## How far (m) past its tyre a blow still reaches a wheel, from its hub.
var wheel_reach_m: float = 0.4

var _damage: VehicleDamage = null


func _init(damage: VehicleDamage) -> void:
	_damage = damage


## Whether door [param door_id] is jammed: its zone is under door_jam_health.
func is_door_jammed(door_id: String) -> bool:
	return _damage.health(door_id) < door_jam_health


## Whether a lamp at [param at] (m, vehicle frame) is broken: a dent at least lamp_break_depth_m deep covers
## it, by the dent's own outline (CharpyDents.footprint).
func is_lamp_broken(at: Vector3) -> bool:
	if not _damage.is_damaged():
		return false
	for dent in _damage.dents():
		if float(dent.depth) >= lamp_break_depth_m and CharpyDents.footprint(at, dent) < 1.0:
			return true
	return false


## The damage zone of [param wheel]: its own name (one per wheel, never a col_* zone's).
static func wheel_zone(wheel: VehicleWheel3D) -> String:
	return str(wheel.name)


## Where [param wheel]'s hub rests (m, vehicle frame): its node is the top of the suspension, the wheel
## hangs a rest length below it.
static func wheel_hub(wheel: VehicleWheel3D) -> Vector3:
	return wheel.position + wheel.transform.basis * Vector3(0.0, -wheel.wheel_rest_length, 0.0)


## Whether [param wheel] is torn off: its health is under wheel_tear_health.
func is_wheel_torn(wheel: VehicleWheel3D) -> bool:
	return _damage.health(wheel_zone(wheel)) < wheel_tear_health


## SERVER: a blow of [param energy_j] J at [param local] (m, vehicle frame) taken by every one of
## [param wheels] it reaches (its tyre plus wheel_reach_m from its hub). Returns the wheels it reached.
func charge_wheels(wheels: Array[VehicleWheel3D], local: Vector3, energy_j: float) -> Array[VehicleWheel3D]:
	var reached: Array[VehicleWheel3D] = []
	for wheel in wheels:
		if wheel_hub(wheel).distance_to(local) <= wheel.wheel_radius + wheel_reach_m:
			_damage.wear(wheel_zone(wheel), energy_j)
			reached.append(wheel)
	return reached
