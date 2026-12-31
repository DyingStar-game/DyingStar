extends RefCounted
## The rivers' water round the eye, simulated on the graphics card (river_flow_step.glsl): two square planes on the ground's
## tangent plane, one inside the other. Each starts from the river's own level and current (RiverNetNative.Bed, worked out on a
## worker thread for the cells it moves onto) and follows what the bed and the stones do to them. RiverWater owns it and hands its
## maps to the water's material. Client side and for the eye alone: what the game reads of a river (level, current, bed) is
## RiverNetNative.At, the same on the server and for every player.
##
## Without a RenderingDevice (Compatibility), or with client.ini debug_no_river_flow, the river's own current is all there is.

const CLIFFS := preload("res://scenes/planet/rivers/river_cliffs.gd")
const SHADER := "res://scenes/planet/rivers/river_flow_step.glsl"
## Cells a side of both planes, their size (m) and step (s), finest first.
const CELLS := 512
const CELL_M: Array[float] = [0.25, 1.0]
const STEP_S: Array[float] = [1.0 / 80.0, 1.0 / 25.0]
## Steps a frame at most: a slow frame slows the water down rather than the game.
const MOST_STEPS := 3
## A plane moves by blocks of this many cells, once the eye is this far (share of its side) from its middle.
const BLOCK := 32
const LEASH := 0.10
## Time run at once when a plane is laid anew (s), so many steps a frame.
const WARM_S: Array[float] = [10.0, 40.0]
const WARM_STEPS := 24
## Higher than this over the water (m, per plane) nobody sees it: it does not run.
const CEILING_M: Array[float] = [90.0, 420.0]
## Faster than this (m/s, per plane) the eye leaves a plane behind before its water has settled: it does not run.
const FASTEST: Array[float] = [30.0, 60.0]
## The relief without rivers is asked every so many metres and drawn between.
const BARE_CUTS := 24
## Farther than this from where the axes were laid (m), they are laid again.
const ANCHOR_M := 6000.0


class Plane2:
	var k := 0
	var cell := 1.0
	var centre := Vector2i.ZERO    ## in cells, on the axes
	var placed := false
	var fresh := true
	var stale := false             ## its stones have changed
	var shift := Vector2i.ZERO
	var warm := 0
	var due := 0.0
	var state: Array[RID] = []
	var bed: Array[RID] = []       ## shown, and being filled
	var sets: Array[RID] = []
	var shown: Array[Texture2DRD] = []
	var job := -1
	var job_centre := Vector2i.ZERO
	var job_out: Array = []

	func span() -> float:
		return cell * CELLS


var data: PlanetData
## The axes, in the planet's frame: where they touch the sphere, and along the plane. The heights are over ground0.
var up := Vector3.ZERO
var e1 := Vector3.ZERO
var e2 := Vector3.ZERO
var ground0 := 0.0
var planes: Array[Plane2] = []
## The great stones round the eye, five numbers each: where they stand (planet frame, m), radius, top (m from the planet's middle).
## Replaced, never edited: the workers read it.
var stones := PackedFloat64Array():
	set(v):
		if v != stones:
			stones = v
			for p in planes:
				p.stale = true

var _rd: RenderingDevice
var _shader: RID
var _pipe: RID
var _sampler: RID
var _none: RID
var _owned: Array[RID] = []
var _broken := false
var _time := 0.0
var _was := Vector3.ZERO
var _speed := 0.0


func available() -> bool:
	return not _broken


## One frame: [param eye] in the planet's frame, [param over] metres over the water.
func follow(eye: Vector3, over: float, delta: float) -> void:
	if _broken or not _setup():
		return
	_time += minf(delta, 0.1)
	if delta > 0.0:
		_speed = lerpf(_speed, minf(eye.distance_to(_was) / delta, 1000.0), 1.0 - exp(-4.0 * delta)) if _was != Vector3.ZERO else 0.0
	_was = eye
	var dir := eye.normalized()
	if up == Vector3.ZERO or dir.distance_to(up) * data.radius > ANCHOR_M:
		if planes.any(func(p: Plane2) -> bool: return p.job >= 0):
			_collect()
			return
		_lay_axes(dir)
	var at := eye - up * eye.dot(up)
	var here := Vector2(at.dot(e1), at.dot(e2))
	_collect()
	for k in range(planes.size() - 1, -1, -1):
		var p := planes[k]
		if over > CEILING_M[k] or over < -200.0 or _speed > FASTEST[k]:
			p.placed = false
			p.fresh = true
			continue
		_place(p, here)
		if not p.placed or (k + 1 < planes.size() and (not planes[k + 1].placed or planes[k + 1].warm > 0)):
			continue
		var steps := 0
		if p.warm > 0:
			steps = mini(WARM_STEPS, p.warm)
			p.warm -= steps
		else:
			p.due = minf(p.due + delta, STEP_S[k] * MOST_STEPS)
			steps = int(p.due / STEP_S[k])
			p.due -= steps * STEP_S[k]
		_run(p, steps)


## Is what a plane shows settled?
func ready(k: int) -> bool:
	return k < planes.size() and planes[k].placed and planes[k].warm <= 0


func texture(k: int) -> Texture2DRD:
	return planes[k].shown[0]


## The middle of plane [param k], metres on the axes.
func centre_m(k: int) -> Vector2:
	return Vector2(planes[k].centre) * planes[k].cell


## The axes' origin in the planet's frame.
func origin() -> Vector3:
	return up * (data.radius + ground0)


func _lay_axes(dir: Vector3) -> void:
	up = dir
	e1 = (Vector3.UP.cross(up) if absf(up.y) < 0.99 else Vector3.RIGHT.cross(up)).normalized()
	e2 = up.cross(e1)
	var at: PackedFloat64Array = data._river_native.At(dir)
	ground0 = at[2] if not at.is_empty() else data.sample_height_for_direction(dir)
	for p in planes:
		p.placed = false
		p.fresh = true
		p.centre = Vector2i.ZERO


func _place(p: Plane2, here: Vector2) -> void:
	if p.job >= 0:
		return
	var want := Vector2i((here / (p.cell * BLOCK)).round()) * BLOCK
	if p.placed and not p.stale and maxf(absf(here.x / p.cell - p.centre.x), absf(here.y / p.cell - p.centre.y)) < LEASH * CELLS:
		return
	if p.placed and not p.stale and want == p.centre:
		return
	p.job_centre = want
	p.job_out = [PackedByteArray()]
	p.stale = false
	p.job = PerfTasks.add_task("river_flow", _map.bind(p.job_out, want, p.cell, stones), false, "river bed")


## A worker's: the bed, the level and the current under a plane whose middle is [param centre] (cells).
func _map(out: Array, centre: Vector2i, cell: float, rocks: PackedFloat64Array) -> void:
	var land := CLIFFS.bare_relief(data)
	var bare := PackedFloat32Array()
	var side := cell * CELLS
	for j in BARE_CUTS + 1:
		for i in BARE_CUTS + 1:
			var x := centre.x * cell + (float(i) / BARE_CUTS - 0.5) * side
			var y := centre.y * cell + (float(j) / BARE_CUTS - 0.5) * side
			var d := (up + (e1 * x + e2 * y) / data.radius).normalized()
			bare.append(land.call(d))
	# The stones on the plane.
	var there := PackedFloat64Array()
	for q in range(0, rocks.size(), 5):
		var at := Vector3(rocks[q], rocks[q + 1], rocks[q + 2])
		var x := at.dot(e1)
		var y := at.dot(e2)
		if maxf(absf(x - centre.x * cell), absf(y - centre.y * cell)) < side * 0.5 + rocks[q + 3]:
			there.append_array([x, y, rocks[q + 3], rocks[q + 4] - data.radius])
	@warning_ignore("integer_division")
	var from := centre - Vector2i(CELLS / 2, CELLS / 2)
	out[0] = data._river_native.Bed(up, e1, e2, cell, from.x, from.y, CELLS, CELLS, ground0, bare, BARE_CUTS + 1, there, 3)


func _collect() -> void:
	for p in planes:
		if p.job < 0 or not WorkerThreadPool.is_task_completed(p.job):
			continue
		PerfTasks.wait(p.job, "river_flow")
		p.job = -1
		var bytes: PackedByteArray = p.job_out[0]
		if bytes.size() != CELLS * CELLS * 16:
			continue
		_rd.texture_update(p.bed[0], 0, bytes)
		var moved := p.job_centre - p.centre
		if not p.placed or maxi(absi(moved.x), absi(moved.y)) >= CELLS:
			p.fresh = true
			p.shift = Vector2i.ZERO
			p.warm = ceili(WARM_S[p.k] / STEP_S[p.k]) if not p.placed else 0
		else:
			p.shift += moved
		p.centre = p.job_centre
		p.placed = true
		# The ground has moved under it: one step at once, so that what is shown and where it stands go together.
		_run(p, 1)


func _run(p: Plane2, steps: int) -> void:
	if steps <= 0:
		return
	var outer: Plane2 = planes[p.k + 1] if p.k + 1 < planes.size() and planes[p.k + 1].placed else null
	var list := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(list, _pipe)
	for s in steps:
		for half in 2:
			var push := StreamPeerBuffer.new()
			for v: float in [p.centre.x * p.cell, p.centre.y * p.cell, outer.centre.x * outer.cell if outer != null else 0.0,
					outer.centre.y * outer.cell if outer != null else 0.0, p.cell, STEP_S[p.k], outer.span() if outer != null else 0.0,
					fmod(_time + s * STEP_S[p.k], 3600.0)]:
				push.put_float(v)
			for v: int in [p.shift.x, p.shift.y, half, 1 if p.fresh else 0]:
				push.put_32(v)
			_rd.compute_list_bind_uniform_set(list, p.sets[half], 0)
			_rd.compute_list_set_push_constant(list, push.data_array, push.data_array.size())
			@warning_ignore("integer_division")
			_rd.compute_list_dispatch(list, CELLS / 8, CELLS / 8, 1)
			_rd.compute_list_add_barrier(list)
		p.shift = Vector2i.ZERO
		p.fresh = false
	_rd.compute_list_end()


func _setup() -> bool:
	if not planes.is_empty():
		return true
	_rd = RenderingServer.get_rendering_device()
	if _rd == null or ClientConfig.get_bool("debug_no_river_flow", false):
		_broken = true
		return false
	var file := load(SHADER) as RDShaderFile
	var spirv := file.get_spirv() if file != null else null
	if spirv == null or spirv.compile_error_compute != "":
		push_warning("[rivers] the water's simulation does not compile: %s" % (spirv.compile_error_compute if spirv != null else SHADER))
		_broken = true
		return false
	_shader = _keep(_rd.shader_create_from_spirv(spirv))
	_pipe = _keep(_rd.compute_pipeline_create(_shader))
	var how := RDSamplerState.new()
	how.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	how.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_sampler = _keep(_rd.sampler_create(how))
	_none = _image(4)
	for k in CELL_M.size():
		var p := Plane2.new()
		p.k = k
		p.cell = CELL_M[k]
		p.state = [_image(CELLS), _image(CELLS)]
		p.bed = [_image(CELLS)]
		for i in 1:
			var t := Texture2DRD.new()
			t.texture_rd_rid = p.state[0]
			p.shown.append(t)
		var b := Texture2DRD.new()
		b.texture_rd_rid = p.bed[0]
		p.shown.append(b)
		planes.append(p)
	for k in planes.size():
		var p := planes[k]
		var outer: Plane2 = planes[k + 1] if k + 1 < planes.size() else null
		for half in 2:
			var u: Array[RDUniform] = []
			for e: Array in [[0, p.state[half]], [2, p.bed[0]], [3, outer.state[0] if outer != null else _none],
					[4, outer.bed[0] if outer != null else _none]]:
				var r := RDUniform.new()
				r.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
				r.binding = e[0]
				r.add_id(_sampler)
				r.add_id(e[1])
				u.append(r)
			var w := RDUniform.new()
			w.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
			w.binding = 1
			w.add_id(p.state[1 - half])
			u.append(w)
			p.sets.append(_keep(_rd.uniform_set_create(u, _shader, 0)))
	return true


func _image(side: int) -> RID:
	var f := RDTextureFormat.new()
	f.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
	f.width = side
	f.height = side
	f.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT \
			| RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	var zero := PackedByteArray()
	zero.resize(side * side * 16)
	return _keep(_rd.texture_create(f, RDTextureView.new(), [zero]))


func _keep(rid: RID) -> RID:
	_owned.append(rid)
	return rid


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_release(_rd, _owned, planes)


static func _release(rd: RenderingDevice, owned: Array[RID], layers: Array[Plane2]) -> void:
	for p in layers:
		if p.job >= 0:
			PerfTasks.wait(p.job, "river_flow")
		for t in p.shown:
			t.texture_rd_rid = RID()
	layers.clear()
	for i in range(owned.size() - 1, -1, -1):
		if owned[i].is_valid():
			rd.free_rid(owned[i])
	owned.clear()
