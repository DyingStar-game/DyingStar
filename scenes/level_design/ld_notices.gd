class_name LdNotices
extends RefCounted
## CLIENT: the text of a refused level-design request. The server says why in an "ld:<reason>:<n>" event
## (PlayerServer.ld_refuse); this turns the reason into the localisation key the notice shows.

## Reason -> localisation key (tools/localization/localisation.csv).
const KEYS: Dictionary = {
	"seated": "%%LD_REFUSED_SEATED",
	"unreachable": "%%LD_REFUSED_UNREACHABLE",
	"no_return": "%%LD_REFUSED_NO_RETURN",
	"not_allowed": "%%LD_REFUSED_NOT_ALLOWED",
	"locked": "%%LD_REFUSED_LOCKED",
	"too_many": "%%LD_REFUSED_TOO_MANY",
	"out_of_bounds": "%%LD_REFUSED_OUT_OF_BOUNDS",
	"out_of_plan": "%%LD_REFUSED_OUT_OF_PLAN",
	"too_far": "%%LD_REFUSED_TOO_FAR",
	"not_found": "%%LD_REFUSED_NOT_FOUND",
	"nothing_to_undo": "%%LD_REFUSED_NOTHING_TO_UNDO",
	"not_empty": "%%LD_REFUSED_NOT_EMPTY",
}
## The key of a reason nobody listed (a newer server): still a sentence, never a raw code.
const UNKNOWN_KEY := "%%LD_REFUSED"


## The localisation key for event [param action] ("ld:<reason>:<n>").
static func key_of(action: String) -> String:
	var parts: PackedStringArray = action.split(":")
	return str(KEYS.get(parts[1], UNKNOWN_KEY)) if parts.size() >= 2 else UNKNOWN_KEY
