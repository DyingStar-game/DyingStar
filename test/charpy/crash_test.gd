extends Node3D
## Charpy, step 0: the crash-test bench. The real truck, the real Jolt, a CharpyProbe on every body that
## takes a blow, and a report of what each impact measured. No game effect: nothing here reaches the game.
##
## Scenarios, run one after the other in a fresh set each time:
## - wall: the truck into a concrete wall (two bodies, one immovable): the energy is known,
##   1/2 * m * (v^2 - v0^2), so it checks the measure itself;
## - truck: the truck into a parked truck (two moving bodies: half the mass meets the blow);
## - sandwich: the truck into a parked truck nosed up to the wall (three bodies at once: the case where
##   Jolt's estimated impulse is known to be wrong);
## - drop: the truck dropped on its wheels, then on its side;
## - cost: N boxes kept awake in a pit, without contact reporting, with it, and with a probe on each:
##   what watching the contacts costs per physics tick.
##
## Run (windowed, to watch it):
##   godot --path . res://test/charpy/crash_test.tscn
## or without a window, faster:
##   godot --headless --fixed-fps 60 --path . res://test/charpy/crash_test.tscn
## Options after `--`: --charpy-scenarios=wall,truck,sandwich,drop,cost  --charpy-speeds=8,15,30,50 (km/h)
##   --charpy-cost=1,10,100 (boxes)  --charpy-gravity=7.77 (m/s2)  --charpy-origin=x,y,z (m: the whole bench moved there, to try it
##   far from the origin as in the game)  --charpy-shots (windowed only: a picture of each run 0.3 s after
##   the release and at its end, user://charpy/shots/).
## Report: user://charpy/crash_test_<date>.txt (and the same lines on the standard output).

const TRUCK_SCENE := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
## Tarsis 3's surface gravity (m/s2, scenes/systems/tarsis/tarsis_3.tscn), where the trucks drive: the
## suspensions are tuned for it, under 9.81 they sit on their stops.
const GRAVITY := 7.77
## Time (s) a fresh truck is left to settle on its wheels before it is launched.
const SETTLE_S := 1.5
## Time (s) a run goes on after the bullet is released (the impact window and the rebound).
const AFTER_S := 2.5
## Longest a run may last (s), in case the truck never reaches its target.
const RUN_MAX_S := 20.0
## Gap (m) between the bullet's nose and its target when the bench stops holding its speed.
const RELEASE_GAP_M := 0.3
const WALL_Z := -30.0
const COST_WARMUP_TICKS := 60
const COST_TICKS := 600
const NATIVE_PATH := "res://scenes/common/charpy/CharpyContactsNative.cs"

var _scenarios := PackedStringArray(["wall", "truck", "sandwich", "drop", "cost"])
var _speeds := PackedFloat32Array([8.0, 15.0, 30.0, 50.0])
var _cost_counts := PackedInt32Array([1, 10, 100])
var _origin := Vector3.ZERO
var _gravity := GRAVITY
var _shots := false
var _stamp := ""
var _out: FileAccess = null
var _set: Node3D = null  # the current scenario's bodies
var _impacts: Array[Dictionary] = []  # this run's: {body, impact}
var _camera: Camera3D = null
var _probes: Array[CharpyProbe] = []  # this run's, on the trucks


func _ready() -> void:
	_read_args()
	var space := get_world_3d().space
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY, _gravity)
	PhysicsServer3D.area_set_param(space, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, Vector3.DOWN)
	_build_view()
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute("user://charpy")
	_stamp = Time.get_datetime_string_from_system().replace(":", "-")
	_out = FileAccess.open("user://charpy/crash_test_%s.txt" % _stamp, FileAccess.WRITE)
	_say("CHARPY crash test %s, Godot %s, physics %s at %d Hz, gravity %.2f m/s2, origin %s" % [_stamp,
			Engine.get_version_info().string, ProjectSettings.get_setting("physics/3d/physics_engine"),
			Engine.physics_ticks_per_second, _gravity, str(_origin)])
	_say("Expected against the wall: E = 1/2 * m * (v^2 - v0^2), v0 = 4 km/h, v = the closing speed.")
	for scenario in _scenarios:
		match scenario:
			"wall", "truck", "sandwich":
				for kmh in _speeds:
					await _crash(scenario, kmh)
			"drop":
				await _drop(false, 3.0)
				await _drop(true, 2.0)
			"cost":
				for n in _cost_counts:
					for mode in ["off", "monitor", "probe", "gated", "csharp", "csharp_gated"]:
						await _cost(n, mode)
			_:
				_say("unknown scenario %s" % scenario)
	_say("CHARPY done: %s" % ProjectSettings.globalize_path(_out.get_path()))
	_out.close()
	get_tree().quit()


## The bullet truck driven at [param kmh] into the scenario's target, then let go just before the blow.
func _crash(scenario: String, kmh: float) -> void:
	_new_set()
	_floor()
	var target: RigidBody3D = null
	var target_face_z := WALL_Z + 0.5
	if scenario == "wall" or scenario == "sandwich":
		_wall()
	var bullet := _truck("Bullet", 0.0)
	if scenario != "wall":
		# Parked, its nose 5 cm from the wall (sandwich) or 12 m short of it (truck).
		var front := -_extent(bullet).position.z
		var back := _extent(bullet).end.z
		var z := target_face_z + front + (0.05 if scenario == "sandwich" else 12.0)
		target = _truck("Target", z)
		target_face_z = z + back
	await _settle()
	_say_stance(bullet)
	_follow(bullet)
	await _shoot("%s_%02.0fkmh_stance" % [scenario, kmh])
	bullet.call("set_handbrake", false)  # vehicles spawn parked: the hand brake would hold it back
	var front_gap := -_extent(bullet).position.z + RELEASE_GAP_M
	var speed := kmh / 3.6
	var t := 0.0
	var released := false
	var after := 0.0
	var shot := false
	var label := "%s_%02.0fkmh" % [scenario, kmh]
	while t < RUN_MAX_S and after < AFTER_S:
		if not released:
			if _set.to_local(bullet.global_position).z - front_gap <= target_face_z:
				released = true
				_say("  release: nose %.2f m from the target, %.1f km/h, extent %s" % [
						_set.to_local(bullet.global_position).z + _extent(bullet).position.z - target_face_z,
						bullet.linear_velocity.length() * 3.6, str(_extent(bullet))])
			else:
				bullet.linear_velocity = (_set.global_basis * Vector3.FORWARD) * speed
		else:
			after += get_physics_process_delta_time()
			if not shot and after >= 0.3:
				shot = true
				await _shoot(label + "_impact")
		_follow(bullet)
		await get_tree().physics_frame
		t += get_physics_process_delta_time()
	await _shoot(label + "_end")
	_report_run("%s %.0f km/h" % [scenario, kmh], bullet.mass, released)


## The truck released from [param height] m above the floor, on its wheels or on its side.
func _drop(on_side: bool, height: float) -> void:
	_new_set()
	_floor()
	var truck := _truck("Dropped", 0.0, height + 0.5)
	if on_side:
		truck.rotate_object_local(Vector3.FORWARD, PI * 0.5)
	truck.call("set_handbrake", false)  # a parked truck's drift cancel would hold it up in the air
	var t := 0.0
	while t < 4.0:
		_follow(truck)
		await get_tree().physics_frame
		t += get_physics_process_delta_time()
	await _shoot("drop_%.0fm%s" % [height, "_side" if on_side else ""])
	_say("  landed: origin %.2f m above the floor, %s" % [_set.to_local(truck.global_position).y,
			"asleep" if truck.sleeping else "awake"])
	_report_run("drop %.0f m%s" % [height, " on its side" if on_side else ""], truck.mass, true)


## [param n] boxes kept awake in a pit: mean / 95th percentile / max physics tick (ms), contact reporting
## [param mode] "off", "monitor" (Jolt's side of the cost), "probe" (plus a CharpyProbe reading every tick)
## or "gated" (a CharpyProbe reading only on a velocity jump, its default); "csharp" / "csharp_gated": the
## same reading by CharpyContactsNative, every box in one call per tick (skipped without the assembly).
@warning_ignore("integer_division")
func _cost(n: int, mode: String) -> void:
	_new_set()
	_floor()
	var side := int(ceil(sqrt(float(n))))
	var pit := float(side) * 1.1 + 0.4
	for wall_x in [-1.0, 1.0]:
		_box_static(Vector3(wall_x * (pit * 0.5 + 0.5), 1.5, 0.0), Vector3(1.0, 3.0, pit + 2.0))
		_box_static(Vector3(0.0, 1.5, wall_x * (pit * 0.5 + 0.5)), Vector3(pit + 2.0, 3.0, 1.0))
	var native: RefCounted = null
	if mode.begins_with("csharp"):
		var script := NativeScript.load_usable(NATIVE_PATH, ["Watch", "Gather"])
		if script == null:
			_say("COST %3d boxes %-12s: skipped, no C# assembly (Build in the editor)" % [n, mode])
			return
		native = script.new()
	var probes: Array[CharpyProbe] = []
	for i in n:
		var box := RigidBody3D.new()
		box.name = "Box%d" % i
		box.mass = 200.0
		box.can_sleep = false
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3.ONE
		cs.shape = shape
		box.add_child(cs)
		box.position = Vector3((i % side - side * 0.5) * 1.1 + 0.55, 0.6 + float(i / (side * side)) * 1.1,
				(i / side % side - side * 0.5) * 1.1 + 0.55)
		box.rotation = Vector3(0.05 * i, 0.1 * i, 0.0)
		if mode != "off":
			box.contact_monitor = true
			box.max_contacts_reported = 8
		_set.add_child(box)
		if native != null:
			native.call("Watch", box.get_rid())
		if mode == "probe" or mode == "gated":
			var probe := CharpyProbe.new()
			probe.max_contacts = 8
			probe.gate_dv_ms = 0.0 if mode == "probe" else probe.gate_dv_ms
			probe.log_impacts = false
			box.add_child(probe)
			probes.append(probe)
	# Wall time between two physics ticks: with --headless --fixed-fps nothing waits between frames, so it
	# is the work of one tick (Jolt's step, the scripts, the frame around them). Godot's own monitor
	# (TIME_PHYSICS_PROCESS) is refreshed once a second: useless at this scale.
	var samples := PackedFloat64Array()
	var last := 0
	var native_us := 0
	var native_rows := 0
	var gate := 0.5 if mode == "csharp_gated" else 0.0
	for tick in COST_WARMUP_TICKS + COST_TICKS:
		await get_tree().physics_frame
		if native != null:
			var t0 := Time.get_ticks_usec()
			var rows: PackedFloat64Array = native.call("Gather", get_physics_process_delta_time(), gate, 4.0 / 3.6)
			native_us += Time.get_ticks_usec() - t0
			native_rows += rows.size() / CharpyContacts.ROW
		var now := Time.get_ticks_usec()
		if tick >= COST_WARMUP_TICKS:
			samples.append(float(now - last) / 1000.0)
		last = now
	samples.sort()
	var mean := 0.0
	for s in samples:
		mean += s
	mean /= samples.size()
	var probe_us := 0.0
	var peak := 0
	var candidates := 0
	for p in probes:
		probe_us += float(p.usec_total) / maxf(float(p.ticks), 1.0)
		peak = maxi(peak, p.peak_contacts)
	if native != null:
		probe_us = float(native_us) / float(COST_WARMUP_TICKS + COST_TICKS)
		peak = native.get("PeakContacts")
		candidates = native_rows
	_say("COST %3d boxes %-12s: tick median %.3f ms, mean %.3f ms, p95 %.3f ms%s" % [n, mode,
			samples[samples.size() / 2], mean, samples[int(samples.size() * 0.95)],
			"" if probes.is_empty() and native == null else ", reading %.3f ms/tick, peak %d contacts/box%s" % [
				probe_us / 1000.0, peak, "" if native == null else ", %d colliders over v0" % candidates]])


## One line per impact of the run, and the expected wall energy beside it.
func _report_run(label: String, mass: float, released: bool) -> void:
	_say("RUN %s (truck %.0f kg)%s: %d impact(s)" % [label, mass, "" if released else " NEVER RELEASED", _impacts.size()])
	for truck in _set.find_children("*", "Vehicle", false, false):
		var damage: VehicleDamage = truck.get("damage")
		var zones := PackedStringArray()
		for zone in damage.zones():
			zones.append("%s %d %%" % [zone, roundi(damage.health(zone) * 100.0)])
		var dents := PackedStringArray()
		for dent in damage.dents():
			dents.append("%s %.0f cm r %.0f cm" % [dent.zone, float(dent.depth) * 100.0, float(dent.radius) * 100.0])
		_say("  damage %-8s zones: %s | dents: %s" % [truck.name, ", ".join(zones) if not zones.is_empty() else "none",
				", ".join(dents) if not dents.is_empty() else "none"])
	for rec in _impacts:
		var impact: Dictionary = rec.impact
		var v: float = impact.closing_ms
		var v0 := 4.0 / 3.6
		var expected := 0.5 * mass * maxf(v * v - v0 * v0, 0.0)
		_say("  %-8s %s | if all of it were a wall: %.0f J" % [rec.body, CharpyProbe.describe(impact), expected])
	for probe in _probes:
		_say("  %-8s contacts: peak %d / %d, %d tick(s) full, probe %.1f us/tick" % [probe.get_parent().name,
				probe.peak_contacts, probe.max_contacts, probe.saturated_ticks,
				float(probe.usec_total) / maxf(float(probe.ticks), 1.0)])


## How the truck stands after settling: height of its origin above the floor, each wheel's contact.
func _say_stance(truck: RigidBody3D) -> void:
	var wheels := PackedStringArray()
	for w in truck.find_children("*", "VehicleWheel3D", true, false):
		var wheel := w as VehicleWheel3D
		var mount: Transform3D = wheel.get_meta(&"wheel_mount", wheel.transform)
		var low := INF
		for m in wheel.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			var box := mi.global_transform * mi.get_aabb()
			low = minf(low, _set.to_local(box.position).y)
		wheels.append("mesh bottom %.3f" % low)
		wheels.append("%s %s rest %.2f r %.2f travel %.2f mount %.3f centre %.3f contact %.3f" % [wheel.name,
				"on" if wheel.is_in_contact() else "OFF", wheel.wheel_rest_length, wheel.wheel_radius,
				wheel.suspension_travel, _set.to_local(truck.to_global(mount.origin)).y,
				_set.to_local(wheel.global_position).y,
				_set.to_local(wheel.get_contact_point()).y])
	var bounds := _extent(truck)
	_say("  stance: origin %.3f m above the floor, collision bottom %.3f, %s" % [
			_set.to_local(truck.global_position).y, _set.to_local(truck.to_global(bounds.position)).y,
			", ".join(wheels)])


func _new_set() -> void:
	if _set != null:
		_set.free()
	_impacts.clear()
	_probes.clear()
	_set = Node3D.new()
	_set.name = "Set"
	add_child(_set)
	_set.global_position = _origin


func _settle() -> void:
	for i in int(SETTLE_S * Engine.physics_ticks_per_second):
		await get_tree().physics_frame


## A truck with a probe, at [param z] along the lane, facing the wall (its cab looks down -Z).
func _truck(label: String, z: float, y: float = 0.5) -> RigidBody3D:
	var truck := (load(TRUCK_SCENE) as PackedScene).instantiate() as RigidBody3D
	truck.name = label
	truck.position = Vector3(0.0, y, z)
	_set.add_child(truck)
	if DisplayServer.get_name() != "headless":
		truck.call("_on_damage_debug_changed", true)  # the shots show the dents and the zones' health
	var probe := CharpyProbe.new()
	probe.name = "CharpyProbe"
	truck.add_child(probe)
	_probes.append(probe)
	probe.impact_measured.connect(func(impact: Dictionary) -> void: _impacts.append({"body": label, "impact": impact}))
	return truck


## The local bounds (body frame) of a body's own collision shapes.
func _extent(body: CollisionObject3D) -> AABB:
	var bounds := AABB()
	var first := true
	for c in body.get_children():
		var cs := c as CollisionShape3D
		if cs == null or cs.shape == null or cs.disabled:
			continue
		var b := cs.transform * cs.shape.get_debug_mesh().get_aabb()
		bounds = b if first else bounds.merge(b)
		first = false
	return bounds


func _floor() -> void:
	_box_static(Vector3(0.0, -0.5, -20.0), Vector3(60.0, 1.0, 120.0))


func _wall() -> void:
	_box_static(Vector3(0.0, 2.0, WALL_Z), Vector3(12.0, 4.0, 1.0))


func _box_static(at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = at
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	cs.shape = shape
	body.add_child(cs)
	if DisplayServer.get_name() != "headless":
		var mi := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = size
		mi.mesh = mesh
		body.add_child(mi)
	_set.add_child(body)


func _build_view() -> void:
	if DisplayServer.get_name() == "headless":
		return
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 30.0, 0.0)
	add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.35, 0.4, 0.45)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.6)
	add_child(env)
	_camera = Camera3D.new()
	add_child(_camera)
	_camera.global_position = _origin + Vector3(14.0, 5.0, -10.0)


## Keep the camera on [param body], from the side.
func _follow(body: Node3D) -> void:
	if _camera == null:
		return
	_camera.global_position = body.global_position + Vector3(7.0, 0.6, 2.0)
	_camera.look_at(body.global_position)


## With --charpy-shots in a window: save what the camera sees now as user://charpy/shots/<date>_<name>.png.
func _shoot(shot_name: String) -> void:
	if not _shots or _camera == null:
		return
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute("user://charpy/shots")
	var path := "user://charpy/shots/%s_%s.png" % [_stamp, shot_name]
	get_viewport().get_texture().get_image().save_png(path)
	_say("SHOT %s" % ProjectSettings.globalize_path(path))


func _say(line: String) -> void:
	print(line)
	if _out != null:
		_out.store_line(line)
		_out.flush()


func _read_args() -> void:
	for arg in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if arg == "--charpy-shots":
			_shots = true
		var kv := arg.split("=", true, 1)
		if kv.size() != 2:
			continue
		match kv[0]:
			"--charpy-scenarios":
				_scenarios = kv[1].split(",", false)
			"--charpy-speeds":
				_speeds = PackedFloat32Array(Array(kv[1].split(",", false)).map(func(s: String) -> float: return float(s)))
			"--charpy-cost":
				_cost_counts = PackedInt32Array(Array(kv[1].split(",", false)).map(func(s: String) -> int: return int(s)))
			"--charpy-gravity":
				_gravity = float(kv[1])
			"--charpy-origin":
				var p := kv[1].split(",")
				if p.size() == 3:
					_origin = Vector3(float(p[0]), float(p[1]), float(p[2]))
