extends Node3D
## SERVER: how a heap of mine blocks put to sleep by the settle-culler comes back when a player walks up (GameServer,
## PropRest), what that has replicated, and who wakes when one of them is pushed, taken away or cut. Run:
##   godot --headless --path . res://test/perf/rock_pile_wake_probe.tscn

const ROCKS := 60
const G := 9.8

var _hulls: Array[PackedVector3Array] = []
var _rest: Array[Transform3D] = []
var _world: Planet
var _srv: _Server
var _sent := 0


class _Server extends GameServer:
	func _ground_missing_under(_body: Node3D) -> bool:
		return false


func _ready() -> void:
	GameOrchestrator.current_network_role = GameOrchestrator.NetworkRole.SERVER
	_srv = _Server.new()  # never enters the tree: no _ready, no network
	seed(5)
	_make_hulls()
	await _build([])
	await _steps(1500)
	for body in _bodies():
		_rest.append(body.transform)
	print("PROBE settled: %d of %d asleep after 25 s" % [_asleep(), ROCKS])
	for motion: Variant in [[0.0, 0.0, 0.0], [], null]:  # all awake, as before PropRest; at rest; saved before the field
		await _come_back(motion)
		await _watch("come back, motion %s" % [motion], 600)
	for what: String in ["push one", "take one away", "cut one"]:
		await _come_back([])
		await _steps(30)
		var low := _low_one()
		match what:
			"push one":
				low.apply_central_impulse(Vector3(1.5, 0, 0) * low.mass)
			"take one away":
				low.free()
			"cut one":
				PropRest.wake_neighbours(low)
				_halve(low)
		await _watch(what, 600)
	# Falling when it was put to sleep.
	await _build([])
	await _steps(20)
	await _sleep_and_wake()
	await _watch("falling", 600)
	_world.free()
	_srv.free()
	get_tree().quit()


## The heap, put to sleep with [param motion] saved, and a player walks up.
func _come_back(motion: Variant) -> void:
	await _build(_rest)
	for body in _bodies():
		PropSync.of(body).server_motion = motion
	await _sleep_and_wake()


func _sleep_and_wake() -> void:
	for body in _bodies():
		_srv._freeze_culled_body(body)
	await _steps(30)
	for body in _bodies():
		_srv._unfreeze_culled_body(body)
		PropSync.of(body).server_last_position = snapped(body.position, Vector3.ONE * 0.005)  # not the resend it asks
	_sent = 0


## A low one near the middle: under the heap.
func _low_one() -> RigidBody3D:
	var bodies := _bodies()
	bodies.sort_custom(func(a: RigidBody3D, b: RigidBody3D) -> bool: return a.position.y < b.position.y)
	bodies = bodies.slice(0, 25)
	bodies.sort_custom(func(a: RigidBody3D, b: RigidBody3D) -> bool:
		return Vector2(a.position.x, a.position.z).length() < Vector2(b.position.x, b.position.z).length())
	return bodies[0]


func _halve(body: RigidBody3D) -> void:
	var node := body.get_child(0) as CollisionShape3D
	var half := PackedVector3Array()
	for p in (node.shape as ConvexPolygonShape3D).points:
		half.append(Vector3(p.x, minf(p.y, 0.0), p.z))
	var hull := ConvexPolygonShape3D.new()
	hull.points = half
	node.shape = hull


func _make_hulls() -> void:
	var mine := MineSite.new()
	mine.seed = 4242
	mine._layout = MineLayout.generate(mine.seed, mine.layout_settings(), MineLayout.STYLE_STRAIGHT)
	mine._dug = MineLayout.dug(mine._layout, mine.faces, mine.gallery_max_m)
	for step in 3:
		var from := float(mine._dug[0]) + step * mine.layer_m
		for block: Dictionary in MineFracture.build(MineFracture.plan(mine, 0, step, from, from + mine.layer_m, 0.02)):
			if not MineFracture.is_dust(block):
				_hulls.append(MineFracture.hull_points(block))
	mine.free()


func _build(poses: Array[Transform3D]) -> void:
	if _world != null:
		_world.free()
	_world = Planet.new()  # no planet_data: only the frame the blocks lie in
	_world.uuid = "planet"
	add_child(_world)
	var pull := Area3D.new()
	pull.gravity_space_override = Area3D.SPACE_OVERRIDE_REPLACE
	pull.gravity = G
	pull.gravity_direction = Vector3.DOWN
	_box(pull, Vector3(200, 200, 200), Vector3.ZERO)
	_world.add_child(pull)
	var ground := StaticBody3D.new()
	_box(ground, Vector3(40, 1, 40), Vector3(0, -0.5, 0))
	for side: Vector3 in [Vector3(3.5, 3, 0), Vector3(-3.5, 3, 0)]:
		_box(ground, Vector3(1, 6, 12), side)
	_world.add_child(ground)
	for i in ROCKS:
		var body := RigidBody3D.new()
		body.mass = 400.0
		var node := CollisionShape3D.new()
		var hull := ConvexPolygonShape3D.new()
		hull.points = _hulls[i % _hulls.size()]
		node.shape = hull
		body.add_child(node)
		var sync := PropSync.new()
		sync.name = "PropSync"
		body.add_child(sync)
		body.transform = poses[i] if not poses.is_empty() else Transform3D(Basis.from_euler(Vector3(randf(), randf(), randf()) * TAU),
				Vector3(randf_range(-1.5, 1.5), 1.5 + i * 0.5, randf_range(-3, 3)))
		_world.add_child(body)
		sync.uuid = "rock-%d" % i
		sync.server_last_parent_id = "planet"
		sync.server_last_position = snapped(body.position, Vector3.ONE * 0.005)
		sync.server_last_rotation = snapped(body.rotation, Vector3.ONE * PropNet.rotation_quantum(body))
		sync.hs_server_prop_update.connect(func(_uuid: String, _data: Dictionary, _type: String, _has: bool) -> void:
			_sent += 1)
	await get_tree().physics_frame


func _box(body: CollisionObject3D, size: Vector3, at: Vector3) -> void:
	var node := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	node.shape = box
	node.position = at
	body.add_child(node)


func _bodies() -> Array[RigidBody3D]:
	var out: Array[RigidBody3D] = []
	for child in _world.get_children():
		if child is RigidBody3D:
			out.append(child)
	return out


func _steps(count: int) -> void:
	for i in count:
		_srv._release_ground_holds()
		await get_tree().physics_frame


func _asleep() -> int:
	return _bodies().filter(func(body: RigidBody3D) -> bool: return body.sleeping).size()


## [param steps] physics steps: who is awake, what is replicated, how far the blocks go.
func _watch(label: String, steps: int) -> void:
	_sent = 0
	var from := {}
	var woke := {}
	for body in _bodies():
		from[body] = body.position
	var most := 0
	var quiet_at := 0
	for i in steps:
		await _steps(1)
		var awake := 0
		for body in _bodies():
			if body.sleeping or body.freeze:
				continue
			awake += 1
			woke[body] = true
		most = maxi(most, awake)
		if awake > 0:
			quiet_at = i + 1
	var moved := 0
	var furthest := 0.0
	for body in _bodies():
		var d := body.position.distance_to(from[body])
		furthest = maxf(furthest, d)
		moved += 1 if d > 0.05 else 0
	print("PROBE %-32s woke %2d (at once %2d), %5d updates sent, awake until %.1f s, %2d moved > 5 cm (furthest %.2f m)" % [
			label, woke.size(), most, _sent, quiet_at / 60.0, moved, furthest])
