@tool
class_name DispenserItem
extends Resource

## Something an ItemDispenser hands out that is not a vehicle component (whose VehicleComponentSpec
## already carries the same three fields): a ration, a tool. A new item is a .tres in a catalogue
## folder (DispenserCatalog), nothing else.

## Offered by its machine: off, the item stays in its folder but is neither listed on the screen nor
## served to a client that asks for it (an item put aside for now, such as the test ship).
@export var enabled: bool = true
## Its name on the screen: a translation key (%%ITEM_FOOD_NUTRIGRIS).
@export var display_name: String = ""
## Its pictogram on the screen (white on transparent, tinted by the machine).
@export var icon: Texture2D
## The networked prop scene handed out.
@export_file("*.tscn") var scene_path: String = ""
## How many come out per delivery, side by side in the hatch.
@export_range(1, 6) var count: int = 1
## Where it lies from the hatch's marker (m, in the marker's frame; -Z = the way a vehicle faces). Zero: on
## the marker. The ship is moved forward, its rear ramp opening clear of the garage's terminal behind it.
@export var spawn_offset: Vector3 = Vector3.ZERO
## The tool it is, when it is one a player owns only one of (ToolProp.kind: "mining", "repair"): a player
## who owns one is refused. Empty: anyone may take as many as they like.
@export var tool_kind: String = ""
