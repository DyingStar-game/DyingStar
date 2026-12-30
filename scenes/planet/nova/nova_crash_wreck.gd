extends RefCounted
## The metal of a ship that comes down (NovaCrash): it crumples, folds, tears and breaks in two as what it hits makes it, worked out by
## Charpy (CharpyReelNative, C#) on worker threads while the ship is still far off, then only shown: nothing is worked out while it
## crashes. The same blows give the same wreck: whoever plays the same crash sees the same one.
## Loaded by path (no class_name).

const NATIVE_PATH := "res://scenes/common/charpy/CharpyReelNative.cs"
const NATIVE_METHODS: Array[String] = ["Body", "Hit", "Part", "Sheet", "Start", "IsDone", "Mesh", "Still", "Times", "Said", "Lifted",
		"Origin", "Size", "Moved", "Release"]
const HULL_SHADER := "res://scenes/planet/nova/nova_crash_hull.gdshader"
## Distance between two points of its lattice (m), its mass with what it carries (kg), the force under which a whole section of the
## hull crumples (N) and how many times its length its metal is pulled before it tears, were it all of steel: a thin hull, stiff and
## brittle. What each part is really made of (CharpyMaterial) makes it weaker or stronger.
const CELL_M := 1.0
const MASS_KG := 110000.0
const CRUSH_N := 5.5e6
const TEARS_AT := 1.3
## How many times bigger than a car's its folds are.
const GRAIN := 4.0
## Where the engines break away (m, the ship's frame).
const CUT_Z := 17.0
## Meshes that fold (by the start of their names), and how much coarser than a car's their metal is cut: what is inside is hardly
## seen. The others only follow the hull (seats, lamps, glass).
const FOLDS := {"hull_": 1.4, "decals": 1.4, "door_": 1.4, "interior": 2.8, "bulkhead": 2.8}

var _native: RefCounted = null
var _left: Array[Array] = []  # meshes still to be read: [mesh instance, its frame to the ship's, on the engines or not]
var _sheets: Array[Array] = []  # those given to the workers: [mesh instance, on the engines or not]
var _metal: Array[Array] = []  # as CharpyCrash.sheet
var _shown := false
## When the front, and the engines, have each of their shapes.
var _times: Array[PackedFloat64Array] = [PackedFloat64Array(), PackedFloat64Array()]
var _lifted := PackedFloat32Array()
var _at: Array[float] = [-1.0, -1.0]  # the shapes shown now: how far among _times
var _look: Array[ShaderMaterial] = []
var _last := 0  # the meshes already left as they are for good


## The ship's meshes, under [param ship], and the engines', under [param engines], [param middle] of which is there in the ship's frame.
func _init(ship: Node3D, engines: Node3D, middle: Vector3) -> void:
	var script := NativeScript.load_usable(NATIVE_PATH, NATIVE_METHODS)
	if script == null:
		return
	_native = script.new()
	for root: Node3D in [ship, engines]:
		var from := Transform3D(Basis.IDENTITY, middle if root == engines else Vector3.ZERO)
		for node in root.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi.visible:
				_left.append([mi, from * LocalFrame.of(mi, root), root == engines])


## Reads one mesh of the ship: true once all are.
func read_one() -> bool:
	if _native == null or _left.is_empty():
		return true
	var one: Array = _left.pop_back()
	var mi: MeshInstance3D = one[0]
	if not mi.mesh is ArrayMesh:
		var plain := ArrayMesh.new()
		plain.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, (mi.mesh as PrimitiveMesh).get_mesh_arrays())
		plain.surface_set_material(0, mi.get_active_material(0))
		mi.mesh = plain
	var read := CharpyDents.read(mi.mesh as ArrayMesh)
	var panes := PackedInt32Array()
	var stretches := PackedFloat32Array()
	for i in mi.mesh.get_surface_count():
		var material := mi.get_active_material(i)
		var made := CharpyCrash.sheet(read.arrays[i], material, one[1])
		panes.append(int(CharpyDents.is_pane(material)))
		stretches.append(made[2][3])
		if mi.name.begins_with("hull_") or mi.name == "interior":
			_metal.append(made)
	_native.call("Sheet", read.surfaces, read.arrays, panes, stretches, one[1], _coarser(mi), one[2])
	_sheets.append([mi, one[2]])
	return _left.is_empty()


## Works its [param blows] out, off the main thread: {when (s, the crash's clock), loose (the engines'), velocity (m/s, the ship's frame),
## way (from the ship to what it hits, and across), map, count, corner, step (its depths along the way, m), mass (kg), yields (Pa)}.
## [param parts] (s): when the engines break away.
func start(blows: Array[Dictionary], parts: float) -> void:
	if _native == null:
		return
	_native.call("Body", _metal, CELL_M, MASS_KG, CRUSH_N, TEARS_AT, CUT_Z)
	_metal.clear()
	for b in blows:
		_native.call("Hit", b.when, b.loose, b.velocity, b.way, b.map, b.count, b.corner, b.step, b.mass, b.yields)
	_native.call("Part", parts)
	_native.call("Start", GRAIN)


## The metal as it is [param t] s on the crash's clock. Every frame.
func show(t: float) -> void:
	if _native == null or not (_shown or _native.call("IsDone")):
		return
	if not _shown:
		_put_on()
	for loose in 2:
		var times := _times[loose]
		var k := times.bsearch(t, false) - 1
		var at := float(k)
		if k >= 0 and k < times.size() - 1:
			at += (t - times[k]) / maxf(times[k + 1] - times[k], 1e-4)
		if at == _at[loose]:
			continue
		var was := int(floorf(_at[loose]))
		_at[loose] = at
		for sheet in _sheets:
			if int(sheet[1]) == loose and is_instance_valid(sheet[0]):
				_weigh(sheet[0], was, at)
		_look[loose].set_shader_parameter("clock", (at + 1.0) / times.size())
	if _last < _sheets.size() and _at[0] >= _times[0].size() - 1 and _at[1] >= _times[1].size() - 1:
		_leave(_last)
		_last += 1
		if _last == _sheets.size():
			_native.call("Release")


## Mesh [param i] will not move any more: only its last shape is kept.
func _leave(i: int) -> void:
	var still: ArrayMesh = _native.call("Still", i)
	var mi: MeshInstance3D = _sheets[i][0]
	if still == null or not is_instance_valid(mi):
		return
	for k in still.get_surface_count():
		still.surface_set_material(k, mi.mesh.surface_get_material(k))
	mi.mesh = still


func _coarser(mi: MeshInstance3D) -> float:
	for start: String in FOLDS:
		if mi.name.begins_with(start):
			return FOLDS[start]
	return 0.0


## How much lower (m) the ship lies [param t] s on the crash's clock, its underside crushed.
func lifted(t: float) -> float:
	var times := _times[0]
	var k := times.bsearch(t, false) - 1
	if not _shown or k < 0:
		return 0.0
	if k >= times.size() - 1:
		return _lifted[-1]
	return lerpf(_lifted[k], _lifted[k + 1], (t - times[k]) / maxf(times[k + 1] - times[k], 1e-4))


## The shape the front is left in, null when it is as new.
func shape() -> CharpyFrame:
	if not _shown:
		return null
	return CharpyFrame.new(_native.call("Origin"), CELL_M, _native.call("Size")).bent(_native.call("Moved"))


## What the hull's look needs to know of its crash ([param values]: uniform -> value).
func tell(values: Dictionary) -> void:
	for m in _look:
		for k: StringName in values:
			m.set_shader_parameter(k, values[k])


func _weigh(mi: MeshInstance3D, was: int, at: float) -> void:
	if mi.get_blend_shape_count() == 0:
		return  # nothing came near it
	var k := int(floorf(at))
	for i in [was, was + 1]:
		if i >= 0 and i < mi.get_blend_shape_count() and i != k and i != k + 1:
			mi.set_blend_shape_value(i, 0.0)
	if k >= 0:
		mi.set_blend_shape_value(k, 1.0 - (at - k))
	if k + 1 < mi.get_blend_shape_count():
		mi.set_blend_shape_value(k + 1, at - k)


## The meshes that will bend take the place of the ship's, not bent yet.
func _put_on() -> void:
	_shown = true
	for loose in 2:
		_times[loose] = _native.call("Times", loose == 1)
		var m := ShaderMaterial.new()
		m.shader = load(HULL_SHADER)
		m.set_shader_parameter("shapes", float(_times[loose].size()))
		_look.append(m)
	_lifted = _native.call("Lifted", false)
	var dressed := {}  # a material of the ship, on its front or its engines -> the same with the look of a wreck
	for i in _sheets.size():
		var mesh: ArrayMesh = _native.call("Mesh", i)
		var mi: MeshInstance3D = _sheets[i][0]
		if mesh == null or not is_instance_valid(mi):
			continue
		for k in mesh.get_surface_count():
			var own := mi.get_active_material(k)
			if own != null and _coarser(mi) > 0.0 and not CharpyDents.is_pane(own):
				var key := [own, _sheets[i][1]]
				if not dressed.has(key):
					dressed[key] = own.duplicate()
					dressed[key].next_pass = _look[int(_sheets[i][1])]
				own = dressed[key]
			mesh.surface_set_material(k, own)
			mi.set_surface_override_material(k, null)
		mi.mesh = mesh
		mi.extra_cull_margin = 12.0
	if OS.is_debug_build():
		for line: String in _native.call("Said"):
			print("[Charpy] ship, ", line)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _native != null:
		_native.call("Release")
