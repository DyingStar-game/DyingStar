class_name CitizenStandIn
extends RefCounted
## CLIENT: the body that stands for a citizen of a village's crowd (the `lent` property, CrowdBorrowServer): their look,
## colours, size and pose at once, drawn from the plan as the crowd draws them. The replicated look comes up to a second
## later, and has neither their size nor their pose.

const GuardGear := preload("res://scenes/_universe/characters/crowd/guard_gear.gd")
const CrowdTalk := preload("res://scenes/_universe/characters/crowd/crowd_talk.gd")

var _citizen: Dictionary = {}


## Whether the body stands for somebody.
func is_on() -> bool:
	return not _citizen.is_empty()


## Stand for the citizen of [param lent], null for nobody any more: the look is then the caller's to give back.
## [param looks] and [param animator] are the body's (null on a rig without). False when nothing changed.
func stand_for(lent: Variant, looks: Node, animator: Node, tree: SceneTree) -> bool:
	var citizen: Dictionary = lent if lent is Dictionary else {}
	if citizen == _citizen:
		return false
	_citizen = citizen
	var guard := str(citizen.get("r", "")) == CrowdStatus.GUARD
	if looks != null:
		GuardGear.wear(looks, guard)
	if not is_on():
		if animator != null:
			animator.set_size(1.0, 1.0)
		return true
	var village_seed := int(citizen.get("s", 0))
	var number := int(citizen.get("c", 0))
	if looks != null:
		looks.dye = CrowdLooks.dye_of(village_seed, number, guard)
		looks.set_appearance(CrowdLooks.citizen_look(village_seed, number))
	var pose: Array = CrowdTalk.take_place(tree, str(citizen.get("v", "")), CrowdRules.place_of(number))
	if animator != null:
		animator.set_size(CrowdLooks.width_of(village_seed, number), CrowdLooks.height_of(village_seed, number))
		if not pose.is_empty():
			animator.take_pose(pose[0], pose[1])
	return true
