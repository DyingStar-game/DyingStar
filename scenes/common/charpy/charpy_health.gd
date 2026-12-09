class_name CharpyHealth
extends RefCounted
## Charpy: one health figure for any damageable body (a Vehicle, the host of a CharpyBody), the one the repair
## missions of ARES Infra are about (InfraDamages, services ADR 0022): its WORST zone, 0..1. A vehicle's
## detachable parts (its wheels and doors, VehicleFailures.parts) are left out: they are refitted, not
## mended, and a torn one would keep the vehicle under any threshold for ever; they are the room kept for
## the parts to bring later.
##
## Opened under OPEN_BELOW; repaired from REPAIRED_AT, the wrench's ceiling: the gap between the two keeps a
## body at the edge from opening and closing a mission at each blow and stroke.

## Under this health a body is reported damaged (0..1).
const OPEN_BELOW := 0.6
## From this health a body is repaired (0..1): VehicleRepair.FIELD_CEILING, give or take the byte's rounding.
const REPAIRED_AT := VehicleRepair.FIELD_CEILING - 0.005


## The worst health of [param target] (0..1); 1 for anything Charpy does not damage.
static func of(target: Node) -> float:
	if target is Vehicle:
		var vehicle := target as Vehicle
		return worst(vehicle.damage, vehicle.failures.parts)
	var charpy := CharpyBody.of(target) if target != null else null
	return charpy.damage.health(charpy.zone) if charpy != null else 1.0


## The lowest health of [param damage]'s zones, those of [param skip] left out (1 when none was hit). Pure.
static func worst(damage: VehicleDamage, skip: Dictionary = {}) -> float:
	var out := 1.0
	for zone in damage.zones():
		if not skip.has(zone):
			out = minf(out, damage.health(zone))
	return out


## How many zones of [param damage] (those of [param skip] left out) are still under [param done_at]. Pure.
static func zones_to_mend(damage: VehicleDamage, skip: Dictionary = {}, done_at: float = REPAIRED_AT) -> int:
	var out := 0
	for zone in damage.zones():
		if not skip.has(zone) and damage.health(zone) < done_at:
			out += 1
	return out
