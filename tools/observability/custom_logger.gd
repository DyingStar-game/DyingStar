class_name CustomLogger
extends Logger
## Hands what the engine prints to the OpenTelemetry bridge, while Obs has it plugged in.
##
## Two tiers (Settings > Debug > Telemetry, then "Detailed telemetry"):
##   - BASIC (default once the export is on): only what went WRONG -- stderr lines and the engine's
##     errors and warnings (with file, line and function) -- capped at MAX_PER_SECOND, the rest counted
##     and reported as one line. A client that prints 500 lines a second then costs ~nothing on the wire.
##   - DETAILED ([member verbose]): every printed line as well, for one precise diagnostic session.

## Every printed line is forwarded, not only the errors.
var verbose: bool = false

## Errors and warnings forwarded per second, in basic mode; the excess is summed and sent as one line.
const MAX_PER_SECOND: int = 20

# Re-entrancy guard. Obs.logs_*() can itself emit an engine error — e.g. the
# OpenTelemetry C# bridge throws FileNotFoundException when its assemblies are
# missing, and Godot prints that exception as a new error. Without this guard
# that error re-enters _log_message -> Obs.logs_error -> throws -> ... until the
# stack overflows and the editor crashes (silent SIGSEGV, typically on save).
# The "OBS" check below only filters our own print_rich echo, not exception text.
var _in_log := false
var _second: int = 0
var _sent_this_second: int = 0
var _suppressed: int = 0


func _log_message(message: String, error: bool) -> void:
	if _in_log:
		return
	if message.contains("OBS"):
		return
	if not verbose and not error:
		return
	if not _admit():
		return
	_in_log = true
	Obs.forward(message, error)
	_in_log = false


## An engine error or warning, which never goes through _log_message: where it happened is the point.
func _log_error(function: String, file: String, line: int, code: String, rationale: String,
		_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
	if _in_log:
		return
	if not _admit():
		return
	_in_log = true
	var text: String = rationale if rationale != "" else code
	Obs.forward_error(text, error_type == Logger.ERROR_TYPE_WARNING,
			{"file": file, "line": line, "function": function})
	_in_log = false


## The rate cap of basic mode (detailed mode forwards everything, as before).
func _admit() -> bool:
	if verbose:
		return true
	var now: int = int(Time.get_ticks_msec() / 1000)
	if now != _second:
		if _suppressed > 0:
			var lost: int = _suppressed
			_suppressed = 0
			_in_log = true
			Obs.forward_event("telemetry.suppressed", "%d error/warning lines over the cap of %d/s" % [lost, MAX_PER_SECOND],
					{"suppressed": lost})
			_in_log = false
		_second = now
		_sent_this_second = 0
	if _sent_this_second >= MAX_PER_SECOND:
		_suppressed += 1
		return false
	_sent_this_second += 1
	return true
