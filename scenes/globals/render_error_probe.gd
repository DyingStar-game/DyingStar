extends Node
## Names what the renderer's anonymous errors come from (client.ini `debug_render_errors=true`, or `--render-errors`).
##
## The prod client of 2026-12-19 printed ~160 000 `Parameter "uniform_set" is null` (draw_list_draw: a draw bound to
## a uniform set already freed), in bursts that followed the view, and a few `Parameter "material" is null` and
## `Parameter "scenario" is null` (_render_reflection_probe_step): none says which object. This probe does:
##   - every error of those kinds is counted, per frame, by a Logger (nothing printed from its callback);
##   - "uniform_set": while they fall, the 3D instances on screen are hidden half by half (RenderingServer instance
##     visibility: the nodes and their children are left alone) until the one that brings them is found; it is
##     printed with its scene, mesh and materials, and checked: hidden alone, the errors must drop, or it was a false
##     lead (the view moved during the search: a moon rising, the camera turning). A culprit is then drawn without
##     its shadow, then with the reflection probes hidden, to tell in which pass its errors fall. The search goes on
##     for the next, up to MAX_CULPRITS. Every instance is shown again at the end. Stand still while it runs.
##   - "material" / "scenario": the 3D instances added and removed over the last frames are printed at the first one.
##
## A diagnostic: it hides things and walks the whole tree. Off unless asked for.

## Lines are prefixed with this.
const TAG := "[RErr]"
## Seconds between two summary lines, while errors fall.
const REPORT_EVERY_S: float = 5.0
## Frames in a row with "uniform_set" errors before a search starts.
const START_AFTER_FRAMES: int = 3
## Frames left to the renderer after a visibility change, before counting (the change reaches the next draw).
const SETTLE_FRAMES: int = 2
## Frames counted for each step of the search.
const MEASURE_FRAMES: int = 4
## Culprits looked for before the search stops.
const MAX_CULPRITS: int = 6
## False leads in a row (hidden alone, the errors did not drop) before a search gives up.
const MAX_FALSE_LEADS: int = 3
## Seconds without a search once one is over (the culprits shown again bring their errors back at once).
const REST_S: float = 60.0
## 3D instances added / removed remembered, for the "material" and "scenario" errors.
const RECENT_MAX: int = 400
## How old (frames) a remembered change may be to be printed.
const RECENT_FRAMES: int = 30
## Lines printed for one dump of the recent changes.
const RECENT_PRINTED: int = 60
## Seconds before the same kind dumps the recent changes again.
const DUMP_COOLDOWN_S: float = 20.0


## The engine's errors, counted: called from any thread, so behind a mutex.
class Catcher extends Logger:
	var counts: PackedInt64Array = [0, 0, 0]
	var mutex := Mutex.new()

	func _log_error(function: String, _file: String, _line: int, code: String, rationale: String,
			_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		var kind: int = RenderErrorProbeKinds.classify(function, code, rationale)
		if kind < 0:
			return
		mutex.lock()
		counts[kind] += 1
		mutex.unlock()

	## The counts since the last call, reset.
	func take() -> PackedInt64Array:
		mutex.lock()
		var out: PackedInt64Array = counts.duplicate()
		counts = [0, 0, 0]
		mutex.unlock()
		return out


enum Phase { WATCH, SETTLE, MEASURE }

var _catcher: Catcher = null
var _frame: int = 0
var _totals: PackedInt64Array = [0, 0, 0]
var _report_at: float = 0.0
var _streak: int = 0
## No search before this time (s).
var _rest_until: float = 0.0
var _last_dump: Array[float] = [-1e9, -1e9, -1e9]
## [frame, "+" or "-", path, class, instance id] of the 3D instances added / removed lately.
var _recent: Array = []

# Search state.
var _searching: bool = false
var _phase: int = Phase.WATCH
var _wait: int = 0
var _measured: int = 0
## Instance ids still suspected.
var _suspects: Array[int] = []
## Instance ids hidden for the current step.
var _hidden: Array[int] = []
## Culprits found, kept hidden while the search goes on.
var _culprits: Array[int] = []
## Every culprit found this run (instance ids), for a test or a debugger.
var found: Array[int] = []
## Errors per frame with nothing hidden but the culprits, measured at the start of a search.
var _baseline: float = 0.0
## What the current step measures: "all" (everything hidden), "baseline", "half", "alone" (the suspect alone hidden),
## "no_shadow" (it drawn, casting no shadow), "no_probes" (it drawn, the reflection probes hidden).
var _step: String = ""
## The suspect being checked, and the errors a frame with it hidden alone.
var _suspect: int = 0
var _alone_rate: float = 0.0
var _no_shadow_rate: float = 0.0
var _false_leads: int = 0


func _ready() -> void:
	name = "RenderErrorProbe"
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 1_000_000  # after the game's _process: counts the frame drawn just before
	_catcher = Catcher.new()
	OS.add_logger(_catcher)
	get_tree().node_added.connect(_on_node_added)
	get_tree().node_removed.connect(_on_node_removed)
	print("%s on: renderer errors counted, their objects searched for (client.ini debug_render_errors)" % TAG)


func _exit_tree() -> void:
	_restore_all()
	if _catcher != null:
		OS.remove_logger(_catcher)
		_catcher = null


func _process(_delta: float) -> void:
	_frame += 1
	var counts: PackedInt64Array = _catcher.take()
	for kind in counts.size():
		_totals[kind] += counts[kind]
	for kind: int in [RenderErrorProbeKinds.MATERIAL, RenderErrorProbeKinds.SCENARIO]:
		if counts[kind] > 0:
			_dump_recent(kind, counts[kind])
	var now: float = Time.get_ticks_msec() / 1000.0
	if now >= _report_at:
		_report_at = now + REPORT_EVERY_S
		if _totals[0] + _totals[1] + _totals[2] > 0:
			print("%s %.0f s: %s" % [TAG, REPORT_EVERY_S, RenderErrorProbeKinds.summary(_totals)])
			_totals = [0, 0, 0]
	var uniform_sets: int = counts[RenderErrorProbeKinds.UNIFORM_SET]
	if _searching:
		_search_frame(uniform_sets)
		return
	_streak = _streak + 1 if uniform_sets > 0 else 0
	if _streak >= START_AFTER_FRAMES and now >= _rest_until:
		_start_search()


# --- "uniform_set": the search -------------------------------------------------------------------------------

func _start_search() -> void:
	_suspects = _visible_instances()
	if _suspects.is_empty():
		return
	_searching = true
	print("%s 'uniform_set' errors: searching among %d visible 3D instances -- stand still" % [TAG, _suspects.size()])
	# First: is it a 3D instance at all? Everything hidden.
	_try(_suspects.duplicate(), "all")


## The 3D instances drawn now (by instance id), the culprits already found left out.
func _visible_instances() -> Array[int]:
	var found: Array[int] = []
	for node: Node in get_tree().root.find_children("*", "VisualInstance3D", true, false):
		var vi := node as VisualInstance3D
		if vi.is_visible_in_tree() and not _culprits.has(vi.get_instance_id()):
			found.append(vi.get_instance_id())
	return found


## Hides [param ids] and counts the errors once the change is drawn.
func _try(ids: Array[int], step: String) -> void:
	_show(_hidden)
	_hidden = ids
	_hide(_hidden)
	_step = step
	_phase = Phase.SETTLE
	_wait = SETTLE_FRAMES
	_measured = 0


func _search_frame(errors: int) -> void:
	if _phase == Phase.SETTLE:
		_wait -= 1
		if _wait <= 0:
			_phase = Phase.MEASURE
			_wait = MEASURE_FRAMES
			_measured = 0
		return
	_measured += errors
	_wait -= 1
	if _wait > 0:
		return
	var rate: float = float(_measured) / MEASURE_FRAMES
	match _step:
		"all":
			if rate > 0.0:
				print("%s %.1f errors a frame with every 3D instance hidden: not a 3D instance of the tree " % [TAG, rate]
						+ "(2D / UI, sky, an environment effect, fog, a compositor effect?)")
				_end_search()
				return
			_try([], "baseline")
		"baseline":
			_baseline = rate
			if rate <= 0.0:
				print("%s the errors stopped by themselves (the view moved?): search abandoned" % TAG)
				_end_search()
				return
			_split()
		"half":
			# Hidden half silent the errors -> the culprit is in it; else it is (also) in the other half.
			_suspects = RenderErrorProbeKinds.narrow(_suspects, _hidden, rate <= 0.0)
			if _suspects.is_empty():
				print("%s lost the trail (the view moved?): search abandoned" % TAG)
				_end_search()
				return
			_split()
		"alone":
			print("%s   hidden alone: %.1f -> %.1f errors a frame" % [TAG, _baseline, rate])
			if not RenderErrorProbeKinds.dropped(_baseline, rate):
				_false_leads += 1
				print("%s   false lead (the view moved during the search?)" % TAG)
				if _false_leads >= MAX_FALSE_LEADS:
					_end_search()
					return
				_suspects = _visible_instances()
				_try([], "baseline")
				return
			_false_leads = 0
			_alone_rate = rate
			_set_shadow(_suspect, false)
			_try([], "no_shadow")
		"no_shadow":
			_set_shadow(_suspect, true)
			_no_shadow_rate = rate
			_try(_reflection_probes(), "no_probes")
		"no_probes":
			print("%s   drawn without its shadow: %.1f; drawn with the reflection probes hidden: %.1f -> %s" % [TAG,
					_no_shadow_rate, rate, RenderErrorProbeKinds.pass_of(_baseline, _alone_rate, _no_shadow_rate, rate)])
			_show(_hidden)
			_hidden = []
			_culprits.append(_suspect)
			found.append(_suspect)
			_hide([_suspect])  # stays hidden, as a culprit, while the search goes on
			if _alone_rate > 0.0 and _culprits.size() < MAX_CULPRITS:
				_suspects = _visible_instances()  # others: searched for again, this one kept hidden
				_try([], "baseline")
			else:
				_end_search()


## Hides the first half of the suspects, or, when one is left, names it.
func _split() -> void:
	if _suspects.size() == 1:
		_suspect = _suspects[0]
		print("%s suspect: %s" % [TAG, describe(instance_from_id(_suspect))])
		_try([_suspect], "alone")
		return
	_try(RenderErrorProbeKinds.first_half(_suspects), "half")


func _end_search() -> void:
	_searching = false
	_streak = 0
	_restore_all()
	if not _culprits.is_empty():
		print("%s search over: %d culprit(s) found, every instance shown again" % [TAG, _culprits.size()])
	_culprits.clear()
	_suspects.clear()
	_false_leads = 0
	_rest_until = Time.get_ticks_msec() / 1000.0 + REST_S


func _restore_all() -> void:
	_show(_hidden)
	_hidden = []
	_show(_culprits)


## The reflection probes drawn now (instance ids): their passes draw the scene too.
func _reflection_probes() -> Array[int]:
	var out: Array[int] = []
	for node: Node in get_tree().root.find_children("*", "ReflectionProbe", true, false):
		if (node as ReflectionProbe).is_visible_in_tree():
			out.append(node.get_instance_id())
	return out


## The shadow of [param id] off ([param on] false), or back to its own setting.
func _set_shadow(id: int, on: bool) -> void:
	var gi := instance_from_id(id) as GeometryInstance3D
	if gi == null or not is_instance_valid(gi):
		return
	var setting: int = gi.cast_shadow if on else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	RenderingServer.instance_geometry_set_cast_shadows_setting(gi.get_instance(),
			setting as RenderingServer.ShadowCastingSetting)


func _hide(ids: Array[int]) -> void:
	for id in ids:
		var vi := instance_from_id(id) as VisualInstance3D
		if vi != null and is_instance_valid(vi):
			RenderingServer.instance_set_visible(vi.get_instance(), false)


func _show(ids: Array[int]) -> void:
	for id in ids:
		var vi := instance_from_id(id) as VisualInstance3D
		if vi != null and is_instance_valid(vi):
			RenderingServer.instance_set_visible(vi.get_instance(), vi.is_visible_in_tree())


# --- "material" / "scenario": what changed lately -----------------------------------------------------------

func _on_node_added(node: Node) -> void:
	if node is VisualInstance3D:
		_remember(node, "+")


func _on_node_removed(node: Node) -> void:
	if node is VisualInstance3D:
		_remember(node, "-")


func _remember(node: Node, how: String) -> void:
	_recent.append([_frame, how, str(node.get_path()), node.get_class(), node.get_instance_id()])
	if _recent.size() > RECENT_MAX:
		_recent = _recent.slice(_recent.size() - RECENT_MAX)


func _dump_recent(kind: int, count: int) -> void:
	var now: float = Time.get_ticks_msec() / 1000.0
	if now - _last_dump[kind] < DUMP_COOLDOWN_S:
		return
	_last_dump[kind] = now
	var lines: Array = []
	for entry: Array in _recent:
		if _frame - int(entry[0]) <= RECENT_FRAMES:
			lines.append(entry)
	print("%s %d '%s' error(s) this frame; 3D instances added (+) / removed (-) over the last %d frames: %d" % [
			TAG, count, RenderErrorProbeKinds.NAMES[kind], RECENT_FRAMES, lines.size()])
	for entry: Array in lines.slice(maxi(0, lines.size() - RECENT_PRINTED)):
		var node: Object = instance_from_id(int(entry[4]))
		var detail: String = describe(node) if entry[1] == "+" and node != null and is_instance_valid(node) \
				else "%s %s" % [entry[3], entry[2]]
		print("%s   %s f-%d %s" % [TAG, entry[1], _frame - int(entry[0]), detail])


# --- Describing an instance ---------------------------------------------------------------------------------

## Path, class, scene, mesh and materials of [param node]: what to look for in the project.
static func describe(node: Object) -> String:
	if node == null or not is_instance_valid(node):
		return "(freed)"
	var vi := node as Node
	var parts: PackedStringArray = ["%s %s" % [vi.get_class(), vi.get_path()]]
	var scene: Node = vi
	while scene != null and scene.scene_file_path == "":
		scene = scene.owner if scene.owner != null else scene.get_parent()
	if scene != null:
		parts.append("scene=%s" % scene.scene_file_path)
	var script: Script = vi.get_script() as Script
	if script != null:
		parts.append("script=%s" % script.resource_path)
	if vi is VisualInstance3D:
		parts.append("layers=0x%x" % (vi as VisualInstance3D).layers)
	if vi is GeometryInstance3D:
		var gi := vi as GeometryInstance3D
		parts.append("shadow=%d range=%.0f..%.0f m gi=%d transparency=%.2f cull_margin=%.0f lod_bias=%.1f" % [
				gi.cast_shadow, gi.visibility_range_begin, gi.visibility_range_end, gi.gi_mode, gi.transparency,
				gi.extra_cull_margin, gi.lod_bias])
		if gi.material_override != null:
			parts.append("override=%s" % _res(gi.material_override))
		if gi.material_overlay != null:
			parts.append("overlay=%s" % _res(gi.material_overlay))
	if vi is MeshInstance3D:
		var mi := vi as MeshInstance3D
		parts.append("mesh=%s" % _res(mi.mesh))
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				parts.append("s%d=%s" % [s, _res(mi.get_active_material(s))])
	elif vi is MultiMeshInstance3D:
		var mm := (vi as MultiMeshInstance3D).multimesh
		parts.append("multimesh=%s mesh=%s" % [_res(mm), _res(mm.mesh) if mm != null else "-"])
	elif vi is GPUParticles3D:
		var p := vi as GPUParticles3D
		parts.append("process=%s emitting=%s amount=%d" % [_res(p.process_material), p.emitting, p.amount])
		for d in p.draw_passes:
			var pass_mesh: Mesh = p.get_draw_pass_mesh(d)
			parts.append("pass%d=%s" % [d, _res(pass_mesh)])
			if pass_mesh != null and pass_mesh.get_surface_count() > 0:
				parts.append("pass%d_mat=%s" % [d, _res(pass_mesh.surface_get_material(0))])
	return " ".join(parts)


static func _res(res: Resource) -> String:
	if res == null:
		return "-"
	var shader_path: String = ""
	if res is ShaderMaterial and (res as ShaderMaterial).shader != null:
		shader_path = " shader=%s" % (res as ShaderMaterial).shader.resource_path
	var where: String = res.resource_path if res.resource_path != "" else "(built: %s)" % res.resource_name
	return "%s %s%s" % [res.get_class(), where, shader_path]
