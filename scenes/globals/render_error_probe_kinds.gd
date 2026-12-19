class_name RenderErrorProbeKinds
extends RefCounted
## The pure part of RenderErrorProbe (render_error_probe.gd): which engine errors it counts, and how its search
## narrows the suspects down. Tested on its own (test/unit/test_render_error_probe.gd).

## Index of each kind in the counters, and its name in the lines printed.
const UNIFORM_SET := 0
const MATERIAL := 1
const SCENARIO := 2
const NAMES: PackedStringArray = ["uniform_set", "material", "scenario"]


## The kind of an engine error ([param function] where it was raised, [param code] its condition, [param rationale]
## its message), -1 when not watched. `Parameter "uniform_set" is null` from a draw (draw_list_draw /
## draw_list_bind_uniform_set; a debug build may say "Uniforms supplied for set (N, which was just freed)" first),
## `"material" is null` from the material storage, `"scenario" is null` from a reflection probe's update.
static func classify(function: String, code: String, rationale: String = "") -> int:
	if function.begins_with("draw_list") and rationale.contains("which was just freed"):
		return UNIFORM_SET
	if not code.begins_with("Parameter \""):
		return -1
	if code.contains("\"uniform_set\" is null") and function.begins_with("draw_list"):
		return UNIFORM_SET
	if code.contains("\"material\" is null") and function.begins_with("material_"):
		return MATERIAL
	if code.contains("\"scenario\" is null") and function.contains("reflection_probe"):
		return SCENARIO
	return -1


## "uniform_set 1203 · material 36": the kinds with a count, for a summary line.
static func summary(counts: PackedInt64Array) -> String:
	var parts: PackedStringArray = []
	for kind in mini(counts.size(), NAMES.size()):
		if counts[kind] > 0:
			parts.append("%s %d" % [NAMES[kind], counts[kind]])
	return " · ".join(parts)


## The first half of [param suspects] (the larger half when odd, never all of them unless there is one).
static func first_half(suspects: Array[int]) -> Array[int]:
	var out: Array[int] = []
	out.assign(suspects.slice(0, (suspects.size() + 1) / 2))
	return out


## The suspects left once [param hidden] (a part of [param suspects]) was hidden: that part when hiding it
## [param silenced] the errors, the rest otherwise.
static func narrow(suspects: Array[int], hidden: Array[int], silenced: bool) -> Array[int]:
	var out: Array[int] = []
	if silenced:
		out.assign(hidden)
		return out
	var gone: Dictionary = {}
	for id in hidden:
		gone[id] = true
	for id in suspects:
		if not gone.has(id):
			out.append(id)
	return out


## Whether hiding a suspect made the errors drop ([param baseline] -> [param rate], errors a frame): by at least one
## a frame. A fall smaller than that is the view moving, not the suspect.
static func dropped(baseline: float, rate: float) -> bool:
	return rate <= baseline - 0.75


## In which pass a culprit's errors fall, from the errors a frame: [param baseline] with it drawn, [param alone]
## with it hidden, [param no_shadow] with it drawn casting no shadow, [param no_probes] with it drawn and the
## reflection probes hidden. A variant that comes down to [param alone] removed its errors.
static func pass_of(baseline: float, alone: float, no_shadow: float, no_probes: float) -> String:
	var gone: float = baseline - alone
	if gone <= 0.0:
		return "undecided"
	var parts: PackedStringArray = []
	if no_shadow <= alone + gone * 0.25:
		parts.append("SHADOW pass (its shadow casting)")
	if no_probes <= alone + gone * 0.25:
		parts.append("REFLECTION PROBE pass")
	return " + ".join(parts) if not parts.is_empty() else "MAIN pass (its own draw, not its shadow nor a probe)"
