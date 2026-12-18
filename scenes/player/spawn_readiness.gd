class_name SpawnReadiness
extends RefCounted
## What the loading splash waits for before it lifts, in the order the player reads it: one list of steps,
## each asked every frame whether it still holds. PlayerClient fills it at spawn and polls it; the splash
## shows the first step still holding (current_text, with its figures: current_detail) and lifts once none does, after a short minimum, or
## after MAX_S whatever is left (a slow tile service must not lock a player out). How long each step held is
## kept for the log line written when the splash lifts (held_report).

## The splash stays at least this long (s): the frames behind it draw what has just arrived.
const MIN_S := 2.5
## And at most this long (s): past it the splash lifts with what is left, and says so.
const MAX_S := 60.0

## [name, translation key, Callable() -> bool "still holding", Callable() -> String its figures or an empty
## Callable], in the order they are shown.
var _steps: Array = []
## Until when (s) each step held, by name.
var _held: Dictionary = {}
var _waited: float = 0.0
## The steps still holding at the last poll, in order (indices into _steps).
var _pending: Array[int] = []


## Add a step: [param step_name] for the log, [param text_key] shown while it holds, [param holding] a
## Callable() -> bool, true while it still holds the splash, [param detail] an optional Callable() -> String,
## its figures ("412 / 1550") for the key's %s. Returns self, to chain.
func add(step_name: StringName, text_key: String, holding: Callable, detail: Callable = Callable()) -> SpawnReadiness:
	_steps.append([step_name, text_key, holding, detail])
	return self


## Ask every step once, after [param delta] s more of waiting. Call once a frame.
func poll(delta: float) -> void:
	_waited += delta
	_pending.clear()
	for i in _steps.size():
		if (_steps[i][2] as Callable).call():
			_held[_steps[i][0]] = _waited
			_pending.append(i)


## The steps still holding, in order (as last asked by poll).
func pending() -> Array[StringName]:
	var out: Array[StringName] = []
	for i: int in _pending:
		out.append(_steps[i][0])
	return out


## The translation key of the first step still holding, "" when none.
func current_text() -> String:
	return _steps[_pending[0]][1] if not _pending.is_empty() else ""


## The figures of the first step still holding ("412 / 1550"), "" when none or it has none.
func current_detail() -> String:
	if _pending.is_empty():
		return ""
	var detail: Callable = _steps[_pending[0]][3]
	return str(detail.call()) if detail.is_valid() else ""


## How many of the steps are done (0..1).
func fraction() -> float:
	return 1.0 if _steps.is_empty() else 1.0 - float(_pending.size()) / float(_steps.size())


func waited() -> float:
	return _waited


## Whether the splash may lift: the minimum is over and nothing holds, or the maximum is over.
func ready_to_lift() -> bool:
	return (_waited >= MIN_S and _pending.is_empty()) or timed_out()


## Whether the splash waited MAX_S: it lifts with what is left.
func timed_out() -> bool:
	return _waited >= MAX_S


## Whether the light has settled for the splash (PlayerSunLight): the day/night AND the body's orientation
## ([param settled]), or the day/night alone ([param up_settled]) for a body held by a bed or a seat
## ([param body_held]). Such a body is placed by what holds it, never aligned with the vertical: woken up lying
## down, the splash waited for its whole timeout on an alignment that could not come. Pure.
static func light_settled(settled: bool, up_settled: bool, body_held: bool) -> bool:
	return up_settled if body_held else settled


## For the log: "terrain 12.3 s, textures 4.0 s", each step that ever held and until when; "the minimum" when
## none did.
func held_report() -> String:
	var parts := PackedStringArray()
	for step: Array in _steps:
		if _held.has(step[0]):
			parts.append("%s %.1f s" % [step[0], _held[step[0]]])
	return ", ".join(parts) if not parts.is_empty() else "the minimum"
