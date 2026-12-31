extends RefCounted

## Who counts for a citizen of a village's crowd: a relative, a friend, somebody they cannot stand. Drawn from the village's
## seed and who is there now, each way the same (she is his sister, he is her brother), so nothing is stored; the NPC's client
## makes words of them (services/npc, client/ties.rs). Used by path (no class_name).

const CitizenName := preload("res://scenes/_universe/characters/crowd/citizen_name.gd")

const KIN := "kin"
const FRIEND := "friend"
const RIVAL := "rival"
## Relatives are looked for among this many neighbours: those of one surname, two by two.
const BLOCK := 100
## This share of those pairs are of one family; the others only have the same name.
const KIN_SHARE := 0.75
## This share of the brigades' pairs do not stand each other.
const RIVAL_SHARE := 0.4
## Offsets of the friend and of the rival in the brigade (each way the same: a XOR of the rank).
const FRIEND_XOR := 1
const RIVAL_XOR := 2


## The ties of the place [param place] of a crowd of [param size]: `[{ "place": int, "bond": String }]`. [param holder]: `(place: int)
## -> int`, the number of who holds it now; [param is_female]: `(place: int) -> bool`; [param is_new]: `(place: int) -> bool`, who came
## with the last convoy: they know those who came with them alone. Pure.
static func of(village_seed: int, place: int, size: int, holder: Callable, is_female: Callable, is_new: Callable) -> Array:
	var out: Array = []
	var new: bool = is_new.call(place)
	var kin := _kin(village_seed, place, size, holder, is_female)
	if kin >= 0 and is_new.call(kin) == new:
		out.append({ "place": kin, "bond": KIN })
	for tie: Array in [[FRIEND_XOR, FRIEND, 1.0], [RIVAL_XOR, RIVAL, RIVAL_SHARE]]:
		var rank: int = (place % CrowdPlan.BRIGADE) ^ int(tie[0])
		var other := place - place % CrowdPlan.BRIGADE + rank
		if rank >= CrowdPlan.BRIGADE or other >= size or other == kin or is_new.call(other) != new:
			continue
		if CrowdPlan.unit(village_seed, mini(place, other), 70 + int(tie[0])) < float(tie[2]):
			out.append({ "place": other, "bond": tie[1] })
	return out


## The relative of [param place], -1 for none.
static func _kin(village_seed: int, place: int, size: int, holder: Callable, is_female: Callable) -> int:
	var name := _surname(village_seed, place, holder, is_female)
	var same := PackedInt32Array()
	var first := place - place % BLOCK
	for c in range(first, mini(first + BLOCK, size)):
		if _surname(village_seed, c, holder, is_female) == name:
			same.append(c)
	var at := same.find(place) ^ 1
	if at >= same.size() or CrowdPlan.unit(village_seed, mini(place, same[at]), 70) >= KIN_SHARE:
		return -1
	return same[at]


static func _surname(village_seed: int, place: int, holder: Callable, is_female: Callable) -> String:
	return CitizenName.of(village_seed, holder.call(place), is_female.call(place)).get_slice(" ", 1)
