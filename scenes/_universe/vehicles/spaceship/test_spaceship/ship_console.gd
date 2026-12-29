class_name Interactable
extends Area3D

signal interacted()

## Prompt shown when the player aims at this interactable, after the action key ("[E] <label>").
## Translated, so a translation key (e.g. %%HUD_PILOT_SHIP) works.
@export var label = "Interact"

func _ready() -> void:
	add_to_group("interactable")
	# Passive look-at target on `interactable`, detected by the player's InteractRay (collide_with_areas).
	collision_layer = 1 << (Globals.LAYER_INTERACTABLE - 1)  # interactable
	collision_mask = 0
	monitoring = false
	monitorable = true

func interact(interactor: Node = null):
	emit_signal("interacted", interactor)

## May [param _player] use it now? Its prompt is shown, and the action key goes to it, only then: a
## target that says no lets the key do what it would do elsewhere (put a load down).
func usable_by(_player: Node) -> bool:
	return true

## Does a hand go to it as it is used (BodyHands), a button or a handle? Not for what the whole body uses, a bed.
func worked_by_hand() -> bool:
	return true

## Why [param _player] may not use it, shown in red in place of its prompt (a translation key), or ""
## when nothing forbids it.
func refusal(_player: Node) -> String:
	return ""
