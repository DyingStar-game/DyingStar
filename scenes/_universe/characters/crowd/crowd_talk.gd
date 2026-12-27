extends RefCounted

## CLIENT: who of a village's crowd the player looks at and may talk to, and what the server answered (CrowdBorrowServer).
## One entry for "the person under the crosshair": players and NPCs are to join it (docs/CROWD.md, « Interaction avec une
## personne »). Used by path (no class_name).

## Off until the game's servers have talking NPCs to lend and Horizon relays `crowd_talk`: the key would answer nothing.
## The environment variable DS_CROWD_TALK=1 turns it on.
const ON := false
## A little less than the server accepts (CrowdBorrowServer.TALK_REACH_M): they may take a step meanwhile.
const REACH_M := 3.2
## What the server refuses with -> what the player reads.
const WHY := {
	"too_far": "%%HUD_TALK_TOO_FAR",
	"no_parleur": "%%HUD_TALK_BUSY",
	"player_limit": "%%HUD_TALK_BUSY",
	"ending": "%%HUD_TALK_LEAVING",
	"storm": "%%HUD_TALK_STORM",
}

static var _on := ON or OS.get_environment("DS_CROWD_TALK") == "1"


## The person [param camera] looks at: `{ village: Node3D, citizen: int }`, {} for nobody.
static func aimed(camera: Camera3D) -> Dictionary:
	if not _on or camera == null or not camera.is_inside_tree():
		return {}
	for node: Node in camera.get_tree().get_nodes_in_group(CrowdBorrowServer.POI_VILLAGES.GROUP):
		var citizen: int = node.call("crowd_citizen_at", camera.global_position, -camera.global_basis.z, REACH_M)
		if citizen >= 0:
			return { "village": node, "citizen": citizen }
	return {}


## Ask to talk to [param person] ([method aimed]).
static func ask(player: Node, person: Dictionary) -> void:
	(person["village"] as Node).call("client_talk_to", player, person["citizen"])


## What to tell the player of the server's [param answer] (a translation key), "" when they may talk.
static func refusal(answer: Variant) -> String:
	if not answer is Dictionary or bool((answer as Dictionary).get("ok", false)):
		return ""
	return WHY.get(str((answer as Dictionary).get("why", "")), "%%HUD_TALK_LEAVING")


## The name to show for a body named [param name]: a citizen played by a parleur is a stranger ([param stranger]), never
## "Parleur A".
static func shown_name(name: String, stranger: String = "") -> String:
	return stranger if name.begins_with(CrowdBorrowServer.PARLEUR_PREFIX) else name


## A body takes the place of [param citizen] of the village [param uuid]: they are not drawn here from now on. Returns the pose
## they were in (VillageCrowd.give_way), [] when they were not drawn.
static func take_place(tree: SceneTree, uuid: String, citizen: int) -> Array:
	for node: Node in tree.get_nodes_in_group(CrowdBorrowServer.POI_VILLAGES.GROUP):
		var sync := PropSync.of(node)
		var view := node.get_node_or_null("VillageCrowd") as VillageCrowd
		if sync != null and sync.uuid == uuid and view != null:
			return view.give_way(citizen)
	return []
