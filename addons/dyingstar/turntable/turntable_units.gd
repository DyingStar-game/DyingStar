@tool
extends RefCounted

## Lengths as the TurnTable shows them. The project works in metres (Blender's default unit, "1 UV unit = 1
## meter" in the materials guide), but no page states "1 engine unit = 1 m" outright: every length here is
## the engine's unit read as metres, and the screen says so once (UNIT_NOTE).
##
## Pure: no editor, no node, unit-tested.

## Shown once beside the dimensions: the convention is implied by the docs, not written down.
const UNIT_NOTE := "1 unit = 1 m (implied by the docs, not yet written down)"


## [param metres] for a reader: millimetres under a centimetre, centimetres under a metre, metres beyond,
## with the digits that matter at that size.
static func length_text(metres: float) -> String:
	var size := absf(metres)
	if size < 0.01:
		return "%.1f mm" % (metres * 1000.0)
	if size < 1.0:
		return "%.1f cm" % (metres * 100.0)
	if size < 100.0:
		return "%.2f m" % metres
	return "%.0f m" % metres


## A round grid step for an asset filling [param bounds]: a power of ten (or 2 or 5 times one) such that the
## asset spans a few cells, so a bolt and a building both get a readable grid.
static func grid_spacing(bounds: AABB) -> float:
	var span := maxf(maxf(bounds.size.x, bounds.size.z), 0.001)
	var raw := span / 4.0
	var decade := pow(10.0, floorf(log(raw) / log(10.0)))
	for step: float in [1.0, 2.0, 5.0]:
		if decade * step >= raw:
			return decade * step
	return decade * 10.0
