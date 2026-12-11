extends RefCounted
## What the intro tells the player to press: its prompts ("[key] what it does") and the game's play hints
## panel, shown on the way whatever the settings say. Shared by the intro's parts (IntroSeatRules,
## IntroCabinPointer, IntroShuttle).

## The play hints' memory in the intro: its own file, so the intro's uses do not teach the game's panel.
const HINTS_MEMORY := "user://intro_hints.cfg"
const MOVE: Array = [&"move_forward", &"move_left", &"move_back", &"move_right"]


## "[key] what it does", the key as the player has bound it (InputLabel).
static func keyed(action: StringName, text_key: String) -> String:
	var key: String = InputLabel.for_action(action)
	return ("[%s]  " % key if key != "" else "") + TranslationServer.translate(text_key)


## The game's play hints on the left (PlayHintsPanel), under [param layer], offered by [param owner] while it
## lives: shown in the intro whatever Settings > General says, and never learnt away (a memory of its own, its
## clock stopped). On foot ([param on_foot]), the keys of the game, the cabin's own (a screen, the seat) first,
## then those that do nothing aboard yet but will on the ground; seated ([param seated]), standing up.
static func offer_hints(owner: Object, layer: CanvasLayer, on_foot: Callable, seated: Callable) -> void:
	var memory := PlayHintsMemory.new(HINTS_MEMORY)
	memory.now = func() -> float: return INF
	var panel := PlayHintsPanel.new()
	panel.enabled_rule = func() -> bool: return true
	panel.memory = memory
	layer.add_child(panel)
	PlayHints.provide(owner, &"intro_on_foot", [
		PlayHints.row(MOVE, "%%HELP_MOVE"), PlayHints.row(&"sprint"),
		PlayHints.row([&"walk_speed_up", &"walk_speed_down"], "%%HINT_WALK_PACE"),
		PlayHints.row(&"perforate", "%%INTRO_USE_SCREEN"), PlayHints.row(&"action"), PlayHints.row(&"jump"),
		PlayHints.row(&"crouch"), PlayHints.row(&"toggle_flashlight"), PlayHints.row(&"star_map"),
		PlayHints.row(&"controls_help"),
	], on_foot)
	PlayHints.provide(owner, &"intro_seated", [PlayHints.row(&"exit")], seated)
