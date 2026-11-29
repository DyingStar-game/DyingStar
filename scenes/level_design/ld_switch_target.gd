class_name LdSwitchTarget
extends Interactable
## The touch area of a wall switch of the level designers' sandbox (LdItems.SWITCH): anyone aims at it
## and presses the action key. The CLIENT only names the switch (its volume's uuid); the SERVER checks
## the player reaches it and turns its circuit on or off for the whole plan (LdActions.switch).

## Farthest distance (m) from the player's eye to the switch for the server to accept a press.
const USE_RANGE_M := 2.5


## CLIENT: the action key was pressed on it — ask the server, naming only the switch.
func interact(interactor: Node = null):
	super(interactor)
	if not (interactor is Player) or GameOrchestrator.is_server():
		return
	var volume := get_parent() as LdVolume
	if volume == null:
		return
	interactor.client_send_action_to_server({"action": "ld_switch", "target": volume.uuid})


## Usable with empty hands: carrying, the action key puts the load down.
func usable_by(player: Node) -> bool:
	return player is Player and not (player as Player).is_carrying()
