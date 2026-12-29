extends Node3D
## Cost of the physics queries the game makes every frame or tick, in the allocating form (Dictionary /
## Array results) and in the Godot 4.8 `_into` form (a result object made once and reused): the
## first-person eye kept out of walls (cast_motion of a sphere), a ray, and the weather masks' wide
## intersect_shape scan. A wall in the way or not, near the world origin or as far from it as the
## client's planet is (Jolt's broadphase is float32 there).
## Run headless:
##   godot --headless --path . res://test/perf/eye_sweep_bench.tscn -- [origin=8e10] [terrain=N] [cells=64] [bodies=100]
## The wall is a 4 x 3 m concave trimesh of cells x cells quads (a building's collision), terrain=N adds
## N x N terrain-like 64 m concave chunks around it on `world`, bodies=N scatters N small static boxes
## for the shape scan to find. Prints one `PROBE` line per ray / sweep case and one `PROBE_SHAPE` line:
## microseconds per call.
const CALLS := 500
const SHAPE_CALLS := 200

var _origin := 0.0
var _terrain := 0
var _cells := 64
var _bodies := 100
var _done := false


func _ready() -> void:
	for arg: String in OS.get_cmdline_user_args():
		var kv := arg.split("=")
		if kv.size() == 2 and kv[0] == "origin":
			_origin = float(kv[1])
		elif kv.size() == 2 and kv[0] == "terrain":
			_terrain = int(kv[1])
		elif kv.size() == 2 and kv[0] == "cells":
			_cells = int(kv[1])
		elif kv.size() == 2 and kv[0] == "bodies":
			_bodies = int(kv[1])
	position = Vector3(_origin, 0.0, 0.0)
	# The wall: its face at z = -0.5, the eye's axis at the origin, looking down -Z.
	_add_static(_grid_wall(4.0, 3.0, _cells), Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -0.5)))
	for i in _terrain:
		for j in _terrain:
			var at := Vector3((i - _terrain / 2.0) * 64.0, -0.01, (j - _terrain / 2.0) * 64.0)
			_add_static(_grid_floor(64.0, 32), Transform3D(Basis.IDENTITY, at))
	# Buildings and props around the player, for the shape scan: a ring of small boxes within 150 m.
	var box := BoxShape3D.new()
	box.size = Vector3(2.0, 2.0, 2.0)
	for n in _bodies:
		var angle := TAU * n / maxi(_bodies, 1)
		var radius := 10.0 + 140.0 * float(n % 10) / 10.0
		_add_static(box, Transform3D(Basis.IDENTITY, Vector3(cos(angle) * radius, 1.0, sin(angle) * radius)))


func _physics_process(_delta: float) -> void:
	if _done or Engine.get_physics_frames() < 3:
		return
	_done = true
	var space := get_world_3d().direct_space_state
	var sphere := SphereShape3D.new()
	sphere.radius = 0.15
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = sphere
	q.collision_mask = Globals.MASK_OBSTACLE
	var from := to_global(Vector3(0.0, 1.6, 0.0))
	var cast_result := PhysicsCastMotionResult3D.new()
	var ray_result := PhysicsIntersectRayResult3D.new()
	for case: Array in [["hit", Vector3(0.0, 0.0, -0.5)], ["miss", Vector3(0.0, 0.0, 0.3)]]:
		var motion: Vector3 = case[1]
		q.transform = Transform3D(Basis.IDENTITY, from)
		q.motion = motion
		var t0 := Time.get_ticks_usec()
		var fractions = null
		for k in CALLS:
			fractions = space.cast_motion(q)
		var cast_us := float(Time.get_ticks_usec() - t0) / CALLS
		t0 = Time.get_ticks_usec()
		for k in CALLS:
			space.cast_motion_into(q, cast_result)
		var cast_into_us := float(Time.get_ticks_usec() - t0) / CALLS
		var to := from + motion.normalized() * (motion.length() + 0.15)
		var ray := PhysicsRayQueryParameters3D.create(from, to, Globals.MASK_OBSTACLE)
		t0 = Time.get_ticks_usec()
		var hit := {}
		for k in CALLS:
			hit = space.intersect_ray(ray)
		var ray_us := float(Time.get_ticks_usec() - t0) / CALLS
		t0 = Time.get_ticks_usec()
		var hit_into := false
		for k in CALLS:
			hit_into = space.intersect_ray_into(ray, ray_result)
		var ray_into_us := float(Time.get_ticks_usec() - t0) / CALLS
		# What most game sites do today: new parameters at every call, then the query.
		t0 = Time.get_ticks_usec()
		for k in CALLS:
			space.intersect_ray_into(PhysicsRayQueryParameters3D.create(from, to, Globals.MASK_OBSTACLE), ray_result)
		var ray_into_new_params_us := float(Time.get_ticks_usec() - t0) / CALLS
		print(("PROBE case=%s origin=%s terrain=%d cells=%d cast_motion_us=%.2f cast_motion_into_us=%.2f"
				+ " fractions=%s into_safe=%.3f ray_us=%.2f ray_into_us=%.2f ray_into_new_params_us=%.2f"
				+ " ray_hit=%s ray_into_hit=%s") % [case[0], str(_origin), _terrain, _cells, cast_us, cast_into_us,
				str(fractions), cast_result.safe_fraction, ray_us, ray_into_us, ray_into_new_params_us,
				str(not hit.is_empty()), str(hit_into)])
	_bench_shape_scan(space)
	get_tree().quit()


## The weather masks' scan (WeatherMasks._scan): a 160 m sphere, up to 256 results, every collider read.
func _bench_shape_scan(space: PhysicsDirectSpaceState3D) -> void:
	var big := SphereShape3D.new()
	big.radius = 160.0
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = big
	params.transform = global_transform
	params.collide_with_areas = false
	var found := 0
	var t0 := Time.get_ticks_usec()
	for k in SHAPE_CALLS:
		found = 0
		for hit: Dictionary in space.intersect_shape(params, 256):
			if hit.get("collider") != null:
				found += 1
	var shape_us := float(Time.get_ticks_usec() - t0) / SHAPE_CALLS
	var result := PhysicsIntersectShapeResult3D.new()
	result.max_intersections = 256
	var found_into := 0
	t0 = Time.get_ticks_usec()
	for k in SHAPE_CALLS:
		found_into = 0
		if space.intersect_shape_into(params, result):
			for i in result.get_intersection_count():
				if result.get_collider(i) != null:
					found_into += 1
	var shape_into_us := float(Time.get_ticks_usec() - t0) / SHAPE_CALLS
	print("PROBE_SHAPE origin=%s bodies=%d hits=%d hits_into=%d shape_us=%.2f shape_into_us=%.2f"
			% [str(_origin), _bodies, found, found_into, shape_us, shape_into_us])


func _add_static(shape: Shape3D, xf: Transform3D) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	body.transform = xf
	add_child(body)


## A vertical w x h trimesh in the XY plane, n x n quads.
static func _grid_wall(w: float, h: float, n: int) -> ConcavePolygonShape3D:
	var faces := PackedVector3Array()
	for i in n:
		for j in n:
			var x0 := -w * 0.5 + w * i / n
			var x1 := -w * 0.5 + w * (i + 1) / n
			var y0 := h * j / n
			var y1 := h * (j + 1) / n
			faces.append_array([Vector3(x0, y0, 0), Vector3(x1, y1, 0), Vector3(x1, y0, 0),
					Vector3(x0, y0, 0), Vector3(x0, y1, 0), Vector3(x1, y1, 0)])  # clockwise from +Z: faces the eye
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	return shape


## A horizontal s x s trimesh in the XZ plane, n x n quads.
static func _grid_floor(s: float, n: int) -> ConcavePolygonShape3D:
	var faces := PackedVector3Array()
	for i in n:
		for j in n:
			var x0 := s * i / n
			var x1 := s * (i + 1) / n
			var z0 := s * j / n
			var z1 := s * (j + 1) / n
			faces.append_array([Vector3(x0, 0, z0), Vector3(x1, 0, z1), Vector3(x1, 0, z0),
					Vector3(x0, 0, z0), Vector3(x0, 0, z1), Vector3(x1, 0, z1)])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	return shape
