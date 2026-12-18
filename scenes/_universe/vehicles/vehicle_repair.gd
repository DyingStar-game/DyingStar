class_name VehicleRepair
extends RefCounted
## Charpy, layer 9 (repair), on the server: what a repair may do, on the replicated VehicleDamage. Two
## gestures for now (the workshop's full repair comes later):
## - a FIELD REPAIR, the wrench (RepairTool): each stroke at a point takes the nearest dent in by
##   DENT_STEP_M and gives the zone there HEALTH_STEP back, never past FIELD_CEILING -- a field repair
##   is not a new part;
## - a WHEEL REFIT: a loose wheel put down on the hub of a torn-off one is bolted back on, as new. Not
##   while the zone it is bolted to is still broken (VehicleFailures.is_mount_gone): mend that first.
## The client only asks; the player's tool, reach and pace are checked here.

## Health a field repair stops at (0..1).
const FIELD_CEILING := 0.8
## Health one stroke gives back (0..1).
const HEALTH_STEP := 0.1
## How much shallower (m) one stroke makes the nearest dent.
const DENT_STEP_M := 0.05
## How far (m) past a dent's edge a stroke still reaches it.
const DENT_REACH_M := 0.3
## How far (m) from the player the point mended may be.
const REACH_M := 3.0
## Shortest time (s) between two strokes of one player.
const STROKE_S := 0.5
## How close (m) to a torn-off wheel's hub a loose wheel must be put down to be refitted.
const WHEEL_FIT_M := 0.8


## SERVER: one stroke of the wrench on [param vehicle] at [param local] (m, its frame): the zone there (the
## nearest col_* one) and the nearest dent. Returns whether anything was mended (false: nothing to do there,
## or the zone already at FIELD_CEILING with no dent near).
static func mend(vehicle: Vehicle, local: Vector3) -> bool:
	var zone := vehicle.charpy_zone(-1, local)
	return vehicle.damage.mend(zone, local, HEALTH_STEP, FIELD_CEILING, DENT_STEP_M, DENT_REACH_M)


## SERVER: one stroke of the wrench on [param target] at [param local] (m, its frame): a vehicle (mend) or the
## host of a CharpyBody (its one zone). Returns whether anything was mended.
static func mend_target(target: Node3D, local: Vector3) -> bool:
	if target is Vehicle:
		return mend(target as Vehicle, local)
	var charpy := CharpyBody.of(target)
	return charpy != null and charpy.server_mend(local)


## The torn-off wheel of [param vehicle] whose hub is within WHEEL_FIT_M of [param world_point], ready to
## take a wheel back (its mount holds again); null when none.
static func wheel_to_refit(vehicle: Vehicle, world_point: Vector3) -> VehicleWheel3D:
	var local := vehicle.to_local(world_point)
	for node in vehicle.find_children("*", "VehicleWheel3D", true, false):
		var wheel := node as VehicleWheel3D
		var zone := VehicleFailures.wheel_zone(wheel)
		if vehicle.failures.is_wheel_torn(wheel) and not vehicle.failures.is_mount_gone(zone) \
				and VehicleFailures.wheel_hub(wheel).distance_to(local) <= WHEEL_FIT_M:
			return wheel
	return null


## What the wrench's readout says about [param vehicle] at [param local] (m, its frame): "wheel" when a
## torn-off wheel's hub is within WHEEL_FIT_M (put a loose wheel down there), "mount" when that hub's mount
## is still broken (mend it first), "done" when the zone is at FIELD_CEILING, else "mend".
static func readout(vehicle: Vehicle, local: Vector3) -> String:
	for node in vehicle.find_children("*", "VehicleWheel3D", true, false):
		var wheel := node as VehicleWheel3D
		if vehicle.failures.is_wheel_torn(wheel) and VehicleFailures.wheel_hub(wheel).distance_to(local) <= WHEEL_FIT_M:
			return "mount" if vehicle.failures.is_mount_gone(VehicleFailures.wheel_zone(wheel)) else "wheel"
	return "done" if vehicle.damage.health(vehicle.charpy_zone(-1, local)) >= CharpyHealth.REPAIRED_AT else "mend"


## SERVER: [param wheel] of [param vehicle] bolted back on: its zone as new.
static func refit(vehicle: Vehicle, wheel: VehicleWheel3D) -> void:
	vehicle.damage.restore(VehicleFailures.wheel_zone(wheel))


## Whether [param item] is a loose wheel (VehicleDebris.LOOSE_WHEEL_SCENE).
static func is_loose_wheel(item: Node) -> bool:
	return item != null and item.scene_file_path == VehicleDebris.LOOSE_WHEEL_SCENE
