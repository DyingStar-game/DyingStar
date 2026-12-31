class_name TrafficSwitch
extends RefCounted

## Whether the background vehicles exist in the game (off: set aside on 2026-12-26, a truck a player cannot use breaks the game's promise,
## see docs/CROWD_VEHICLES.md). Off: nothing of them is read, drawn nor given a body.
## The server and the clients must agree (a truck with a body nobody draws is an invisible wall): the constant is the
## same build's on both, and the variable of the environment, for a test, has to be set on both sides.

## The parked trucks of the villages (VillageParking, ParkedBodies).
const PARKED := false
## `DS_PARKED_TRUCKS=1` (or 0) in the environment goes before [constant PARKED].
const ENV_PARKED := "DS_PARKED_TRUCKS"

static var _parked := -1


static func parked() -> bool:
	if _parked < 0:
		var env := SettingsManager.env_flag(OS.get_environment(ENV_PARKED))
		_parked = env if env >= 0 else int(PARKED)
	return _parked == 1
