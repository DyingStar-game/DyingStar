class_name VehicleFailures
extends RefCounted
## Charpy, layers 5 to 8 (failures): what the damage breaks, read from the replicated VehicleDamage on both
## sides -- a jammed door, a broken lamp, a torn-off wheel, smoke, a wreck -- and what a blow knocks loose (the
## wheels it reaches, a fitted part, the load). Rules only: it knows the damage and its thresholds, never a
## node; the Vehicle applies what it says (hides a wheel, cuts its suspension, keeps a door shut, darkens a
## lamp, throws a part out, refuses the ignition).

## A door (or bay hatch) zone under this health (0..1) is jammed.
var door_jam_health: float = 0.4
## A door pulled out of shape by this much (m) leaves its hinges.
var door_tear_m: float = 0.4
## The zones of parts that come off whole (wheels, doors, hatches): one lost is a part to put back, not
## damage the body took, so total_damage leaves them out. zone name -> true, set by the Vehicle.
var parts: Dictionary = {}
## A lamp under a dent at least this deep (m) is broken.
var lamp_break_depth_m: float = 0.03
## A wheel under this health (0..1) is torn off.
var wheel_tear_health: float = 0.5
## How far (m) past its tyre a blow still reaches a wheel, from its hub.
var wheel_reach_m: float = 0.4
## A wheel or a fitted part whose mount -- the zone it is bolted to -- falls under this health (0..1) comes
## off, wherever the blow landed: nothing holds it any more.
var mount_loose_health: float = 0.25
## The zone each wheel and each bay is bolted to, by its name (the Vehicle fills it: the nearest zone).
var mounts: Dictionary = {}
## A blow of at least this much energy (J) knocks a fitted part out of its bay...
var component_eject_j: float = 80000.0
## ...when it lands this close (m) to the bay.
var component_reach_m: float = 0.8
## A blow of at least this much energy (J) shakes the whole load loose.
var cargo_spill_j: float = 50000.0
## Damage summed over the zones (1 = one zone gone) from which the vehicle smokes.
var smoke_from: float = 0.6
## Damage summed over the zones from which the vehicle is a wreck: it no longer starts.
var wreck_at: float = 2.5

var _damage: VehicleDamage = null


func _init(damage: VehicleDamage) -> void:
	_damage = damage


## Whether door [param door_id] (a cab door or a bay hatch) is torn off: its zone at none -- worn out by
## blows, or thrown off with the part of its bay (Vehicle._eject_component).
func is_door_torn(door_id: String) -> bool:
	return _damage.health(door_id) <= 0.0


## Share (0..1) of a door's health gone when the body crushed around it pulled it [param bent] (m) out of shape: jammed long
## before it is torn off.
func door_strain(bent: float) -> float:
	return clampf(bent / maxf(door_tear_m, 0.01), 0.0, 1.0)


## Whether door [param door_id] is jammed: its zone is under door_jam_health.
func is_door_jammed(door_id: String) -> bool:
	return _damage.health(door_id) < door_jam_health


## Whether a lamp at [param at] (m, vehicle frame) is broken: a dent at least lamp_break_depth_m deep covers
## it, by the dent's own outline (CharpyDents.footprint).
func is_lamp_broken(at: Vector3) -> bool:
	if not _damage.is_damaged():
		return false
	for dent in _damage.dents():
		if float(dent.get("scar", dent.depth)) >= lamp_break_depth_m and CharpyDents.footprint(at, dent) < 1.0:
			return true
	return false


## The damage zone of [param wheel]: its own name (one per wheel, never a col_* zone's).
static func wheel_zone(wheel: VehicleWheel3D) -> String:
	return str(wheel.name)


## Where [param wheel]'s hub rests (m, vehicle frame): its node is the top of the suspension, the wheel
## hangs a rest length below it.
static func wheel_hub(wheel: VehicleWheel3D) -> Vector3:
	return wheel.position + wheel.transform.basis * Vector3(0.0, -wheel.wheel_rest_length, 0.0)


## Whether [param wheel] is torn off: its health is under wheel_tear_health, or its mount is gone.
func is_wheel_torn(wheel: VehicleWheel3D) -> bool:
	return _damage.health(wheel_zone(wheel)) < wheel_tear_health or is_mount_gone(wheel_zone(wheel))


## Whether the zone [param part] (a wheel's or a bay's name) is bolted to is under mount_loose_health.
func is_mount_gone(part: String) -> bool:
	return mounts.has(part) and _damage.health(str(mounts[part])) < mount_loose_health


## SERVER: a blow of [param energy_j] J at [param local] (m, vehicle frame) taken by every one of
## [param wheels] it reaches (its tyre plus wheel_reach_m from its hub). Returns the wheels it reached.
func charge_wheels(wheels: Array[VehicleWheel3D], local: Vector3, energy_j: float) -> Array[VehicleWheel3D]:
	var reached: Array[VehicleWheel3D] = []
	for wheel in wheels:
		if wheel_hub(wheel).distance_to(local) <= wheel.wheel_radius + wheel_reach_m:
			_damage.wear(wheel_zone(wheel), energy_j)
			reached.append(wheel)
	return reached


## SERVER: whether a blow of [param energy_j] J at [param local] knocks the part in a bay at [param bay]
## (both m, vehicle frame) out of it.
func ejects(bay: Vector3, local: Vector3, energy_j: float) -> bool:
	return energy_j >= component_eject_j and bay.distance_to(local) <= component_reach_m


## SERVER: whether a blow of [param energy_j] J shakes the load out of the bed.
func spills_cargo(energy_j: float) -> bool:
	return energy_j >= cargo_spill_j


## The damage the body took, summed over every zone hit but the parts' (0 = as new, 1 = one zone gone).
func total_damage() -> float:
	var total := 0.0
	for zone in _damage.zones():
		if not parts.has(zone):
			total += 1.0 - _damage.health(zone)
	return total


## How much the vehicle smokes, 0..1: none under smoke_from, all of it at wreck_at.
func smoke_level() -> float:
	if wreck_at <= smoke_from:
		return 1.0 if is_wrecked() else 0.0
	return clampf((total_damage() - smoke_from) / (wreck_at - smoke_from), 0.0, 1.0)


## Whether the vehicle is a wreck: its damage reached wreck_at. A wreck never starts again until repaired;
## it stays where it is, a prop like any other.
func is_wrecked() -> bool:
	return total_damage() >= wreck_at
