class_name TrafficLooks
extends RefCounted

## What sets one background truck apart from the next: its paint and its registration. The paints are materials the game
## already has and shares, never a copy. Pure, but for the paints' loading.

## The paints of the body ("": the model's own yellow) and how often each is drawn. Only the yellow for now: the players'
## trucks are all yellow, so any other colour would tell a background truck. Shared paints that suit it, for the day players can
## repaint theirs: mat_metal_smart_painted_blue, _darkgrey, _orange, mat_metal_painted_grey_warm, _red (assets/_universe/_shared/materials).
const PAINTS: Array[Array] = [
	["", 1],
]
const _SALT_PAINT := 71


## Which paint truck [param truck] of the village wears: an index of PAINTS.
static func paint_of(village_seed: int, truck: int) -> int:
	var total := 0
	for entry in PAINTS:
		total += int(entry[1])
	var draw := int(CrowdPlan.unit(village_seed, truck, _SALT_PAINT) * total)
	for i in PAINTS.size():
		draw -= int(PAINTS[i][1])
		if draw < 0:
			return i
	return 0


## Its registration, as a player's truck has one (Vehicle.serial).
static func serial_of(village_seed: int, truck: int) -> String:
	return PropSerial.format("ARES", "TRUCK", PropSpawn.stable_uuid("traffic|%d|%d" % [village_seed, truck]), true)
