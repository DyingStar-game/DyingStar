class_name ToolProp
extends GenericProp

## A tool lying in the world -- a mining tool (handed out by an ARES Mining dispenser) or a repair wrench
## (Charpy, layer 9) -- or one put down by a player. `action` on it does not carry it like a crate: it goes
## into the player's kit (Player.owns_tool) and the prop is gone; `action` with the tool out and nothing
## aimed at puts it down here again, for anyone to take (PlayerServer). One tool of each kind per player.

## The scene a put-down mining tool is spawned from, and the network type of every tool.
const SCENE_PATH: String = "res://scenes/_universe/props/tools/mining_tool_prop.tscn"
const TYPE: String = "tool"
const MINING := "mining"
const REPAIR := "repair"
## Each kind: the scene a put-down one is spawned from, and the key of its name.
const KINDS := {
	MINING: {"scene": SCENE_PATH, "name": "%%ITEM_MINING_TOOL"},
	REPAIR: {"scene": "res://scenes/_universe/props/tools/repair_tool_prop.tscn", "name": "%%ITEM_REPAIR_TOOL"},
}

## Which tool this is: "mining" (the perforator) or "repair" (the wrench).
@export_enum("mining", "repair") var kind: String = MINING


## What it is called, for the take prompt.
func part_name() -> String:
	return tr(str(KINDS.get(kind, KINDS[MINING]).name))


## The scene a put-down tool of [param tool_kind] is spawned from.
static func scene_of(tool_kind: String) -> String:
	return str(KINDS.get(tool_kind, KINDS[MINING]).scene)
