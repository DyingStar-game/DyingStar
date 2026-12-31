class_name CharpyWatch
extends Node
## Charpy, layer 1 (measure): the one place where the blows bodies take are measured, where the physics
## runs -- the game server, or a body off the network simulating itself on a bench.
##
## A body that should feel its blows calls watch(); every physics tick, CharpyContacts (C# when built)
## reads the contacts of the bodies whose velocity jumped, and a contact closing faster than V0_MS opens
## an IMPACT for that PAIR of bodies: whichever side sees it, a blow is measured once. It gathers the
## next WINDOW_S, then its energy is what the pair really lost, sum of 1/2 * m * (v_before^2 - v_after^2)
## over its moving bodies (an immovable one counts 0). On the crash-test bench that is the only measure
## right in every case: against a wall the closing-speed formula agrees (-2 to +14 %), but a parked truck,
## held by its hand brake, takes a blow almost like a wall and the formula's reduced mass halves it; and
## Jolt's estimated impulse is off by up to +180 % (test/charpy/, R&D notes of 2026-12-07). A moving body
## not watched (no velocity before the blow) falls back to the formula, CharpyImpact.energy_from_speed.
##
## Each watched body of the pair gets the impact seen from its side, by its charpy_impact(impact) method
## when it has one, and through impact_measured for whoever listens (a future injury module). The energy
## is SHARED in inverse proportion to the bodies' stiffness (charpy_stiffness(), N, when they have one;
## DEFAULT_STIFFNESS_N otherwise; infinite for what does not move): the softer takes more, two alike half
## each, a wall nothing. Only one of them, the watched body of lowest instance id, is "audible" (plays the
## sound of the blow, which is one blow). Fields: "energy_j" (what the pair lost), "share_j" (this body's
## part), "audible", "closing_ms", "point" (global), "normal" (global, from the other body towards this
## one), "shape" (this body's shape index: which col_* zone took it, -1 = unknown), "other" (Object or
## null), "kind" ("static", "rigid" or "vehicle": what the other is), "bodies" (the pair), "measured"
## (false = the formula), "patch" (how wide the contact was: {"major": m, "minor": m, "axis": global unit
## vector of the major extent}, from the spread of the contact points across the normal: a pole touches
## along a line, a wall over the whole face) and "slide" (global, m/s: the other body's velocity relative
## to this one along the surface, before the blow: a scrape rather than a head-on hit) and "local" (the
## point in this body's own frame when it was hit: a body that crumples goes on moving through the blow).
##
## A body that crumples (CharpyCrash) is told at the FIRST tick of the blow, by its charpy_struck(blow) method:
## "other", "velocity" and "drift" (its own and the other's before it, m/s), "point", "normal", "points". It says
## with charpy_velocity() what it will leave with, since it may still be going through the blow when the window
## closes, and with charpy_is_crashing() that a contact met on the way is the same blow.
##
## A slow SQUEEZE (a lift coming down on a truck) loses no speed and opens no impact: CharpyCrush measures it
## (the work of the body's crush force) and it is delivered the same way, "kind" "static", "crush" true.

## One measured impact, when its window closes.
signal impact_measured(impact: Dictionary)

## Closing speed (m/s) under which a contact is no blow: 4 km/h, the crush a car body springs back from.
const V0_MS := 4.0 / 3.6
## A body's contacts are read on a tick whose velocity jumped by this much (m/s, gravity taken out).
const GATE_DV_MS := 0.5
## How long (s) an impact gathers the ticks after its first.
const WINDOW_S := 0.1
## Contacts a watched body reports per tick: the crash-test bench peaked at 20 (a truck sandwiched
## against a wall), and Godot keeps the deepest ones, not the most violent, past the limit.
const MAX_CONTACTS := 32
const META := &"charpy_watch"
## Stiffness (N) of a moving body that does not tell its own (charpy_stiffness): the truck's crush force.
const DEFAULT_STIFFNESS_N := 260000.0
## Contact points an impact keeps to measure how wide the contact was.
const MAX_PATCH_POINTS := 32

var _contacts: RefCounted = null  # CharpyContacts, or its C# twin behind CharpyContacts.NativeAdapter
var _index_of: Dictionary = {}  # body instance id -> its index in _contacts
var _body_at: Dictionary = {}  # index -> RigidBody3D
var _open: Dictionary = {}  # pair key (_pair_key) -> impact
var _clock: float = 0.0
var _crush := CharpyCrush.new()


## The scene tree's watch, made (and added to the root) on first use.
static func of(tree: SceneTree) -> CharpyWatch:
	var root := tree.root
	var found: Variant = root.get_meta(META) if root.has_meta(META) else null
	if found is CharpyWatch and is_instance_valid(found):
		return found
	var made := CharpyWatch.new()
	made.name = "CharpyWatch"
	root.set_meta(META, made)
	root.add_child.call_deferred(made)
	return made


func _init() -> void:
	_contacts = CharpyContacts.make()


## Watch [param body]'s blows: its contact reporting is turned on. Watching it twice changes nothing.
func watch(body: RigidBody3D) -> void:
	var id := body.get_instance_id()
	if _index_of.has(id):
		return
	body.contact_monitor = true
	body.max_contacts_reported = maxi(body.max_contacts_reported, MAX_CONTACTS)
	var index: int = _contacts.call("watch", body.get_rid())
	_index_of[id] = index
	_body_at[index] = body


## Stop watching [param body] (it leaves the tree, or the physics no longer runs here).
func unwatch(body: RigidBody3D) -> void:
	_forget(body.get_instance_id())


func _forget(id: int) -> void:
	if not _index_of.has(id):
		return
	var index: int = _index_of[id]
	_contacts.call("unwatch", index)
	_index_of.erase(id)
	_body_at.erase(index)
	_crush.forget_id(id)


## The bodies freed without being unwatched (a scene torn down at once, a test): forgotten before anything
## reads them, a freed instance being an error the moment a typed variable holds it.
func _forget_freed() -> void:
	for id: int in _index_of.keys():
		if not is_instance_id_valid(id):
			_forget(id)


## Whether [param body] is watched.
func is_watching(body: Object) -> bool:
	return body != null and _index_of.has(body.get_instance_id())


func _physics_process(delta: float) -> void:
	_clock += delta
	_forget_freed()
	if _index_of.is_empty():
		return
	var rows: PackedFloat64Array = _contacts.call("gather", delta, GATE_DV_MS, V0_MS)
	for r in range(0, rows.size(), CharpyContacts.ROW):
		_take_row(int(rows[r]), int(rows[r + 1]), rows[r + 2])
	_close_due()
	_scan_squeezes(delta)


## The slow squeezes (CharpyCrush): looked for on every awake watched body touching two things or more,
## delivered as impacts when their window is over.
func _scan_squeezes(delta: float) -> void:
	for body: RigidBody3D in _body_at.values():
		if not is_instance_valid(body) or body.sleeping:
			continue
		var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
		if state != null:
			_crush.scan(body, state, _stiffness(body), delta, _clock)
	for squeeze in _crush.due(_clock):
		var body: RigidBody3D = squeeze.body
		var impact := {"t": squeeze.t, "bodies": [body, squeeze.other], "before": [Vector3.ZERO, Vector3.ZERO],
				"measured": true, "closing_ms": squeeze.press_ms, "point": squeeze.point, "normal": squeeze.normal,
				"seen_by": body, "shapes": {body.get_instance_id(): [0.0, squeeze.shape]}, "points": squeeze.points,
				"crush": true}
		_deliver(impact, body, squeeze.energy_j, squeeze.energy_j, true)


## A contact of watched body [param index] closing at [param closing] m/s: open its pair's impact, or
## raise its peak.
func _take_row(index: int, contact: int, closing: float) -> void:
	var body: RigidBody3D = _body_at.get(index)
	if body == null or not is_instance_valid(body):
		return
	var state := PhysicsServer3D.body_get_direct_state(body.get_rid())
	if state == null or contact >= state.get_contact_count():
		return
	var other := state.get_contact_collider_object(contact)
	var other_id := other.get_instance_id() if other != null else 0
	var key := _pair_key(body.get_instance_id(), other_id)
	var impact: Dictionary = _open.get(key, {})
	var first := impact.is_empty()
	if first:
		if body.has_method(&"charpy_is_crashing") and body.call(&"charpy_is_crashing"):
			return  # still in the blow that opened before
		impact = _open_impact(body, other)
		_open[key] = impact
	# Each side's own shape where it closed fastest: the receiver's zone, whichever side saw the peak.
	var points: PackedVector3Array = impact.points
	if points.size() < MAX_PATCH_POINTS:
		points.append(state.get_contact_local_position(contact))  # global, despite the name
		impact.points = points
	var seen: Array = impact.shapes.get(body.get_instance_id(), [-INF, -1])
	if closing > float(seen[0]):
		impact.shapes[body.get_instance_id()] = [closing, state.get_contact_local_shape(contact)]
	if closing <= impact.closing_ms:
		return
	impact.closing_ms = closing
	impact.point = state.get_contact_local_position(contact)
	impact.normal = state.get_contact_local_normal(contact)
	impact.seen_by = body
	for b: Object in impact.bodies:
		if b is Node3D:
			impact.locals[b.get_instance_id()] = (b as Node3D).to_local(impact.point as Vector3)
	if first:
		_tell_struck(impact, state)


## The first tick of [param impact], read from [param state] (its body's): told to those of the pair that crumple.
func _tell_struck(impact: Dictionary, state: PhysicsDirectBodyState3D) -> void:
	var bodies: Array = impact.bodies
	var before: Array = impact.before
	var points := PackedVector3Array()
	for i in state.get_contact_count():
		if bodies.size() == 1 or state.get_contact_collider_object(i) == bodies[1]:
			points.append(state.get_contact_local_position(i))  # global, despite the name
	for i in bodies.size():
		var struck: Object = bodies[i]
		if struck is RigidBody3D and struck.has_method(&"charpy_struck") and is_watching(struck):
			var normal: Vector3 = impact.normal
			struck.call(&"charpy_struck", {"other": bodies[1 - i] if bodies.size() > 1 else null, "velocity": before[i],
					"drift": before[1 - i] if bodies.size() > 1 else Vector3.ZERO, "point": impact.point,
					"normal": normal if i == 0 else -normal, "points": points})


## A new impact between [param body] and [param other]: who they are, and their velocities before it.
func _open_impact(body: RigidBody3D, other: Object) -> Dictionary:
	var bodies: Array = [body] if other == null else [body, other]
	var before: Array[Vector3] = []
	var measured := true
	for b: Object in bodies:
		if not _moves(b):
			before.append(Vector3.ZERO)
		elif is_watching(b):
			before.append(_contacts.call("previous_velocity", _index_of[b.get_instance_id()]))
		else:
			before.append(Vector3.ZERO)
			measured = false  # no velocity from before the blow: the formula will say
	return {"t": _clock, "until": _clock + WINDOW_S, "bodies": bodies, "before": before, "measured": measured,
			"other": other, "kind": _kind_of(other), "closing_ms": 0.0, "point": Vector3.ZERO, "normal": Vector3.ZERO,
			"seen_by": body, "shapes": {}, "points": PackedVector3Array(), "locals": {}}


## Finish the impacts whose window is over: energy, receiver, report.
func _close_due() -> void:
	for key: String in _open.keys():
		var impact: Dictionary = _open[key]
		if _clock < impact.until:
			continue
		_open.erase(key)
		var bodies: Array = impact.bodies
		var alive := true
		for b: Variant in bodies:
			alive = alive and is_instance_valid(b)
		if not alive:
			continue
		var energy := _energy(impact)
		var audible := _receiver(bodies)
		if audible == null:
			continue
		var softness := 0.0  # sum of 1 / stiffness over the pair
		for b: Object in bodies:
			softness += 1.0 / _stiffness(b)
		for b: Object in bodies:
			if is_watching(b) or _is_static_taker(b):
				var share := energy * (1.0 / _stiffness(b)) / softness if softness > 0.0 else 0.0
				_deliver(impact, b as Node3D, energy, share, b == audible)


## Whether [param body] does not move yet takes its share of the blows it is hit by: a structure with a
## CharpyBody (a container, a building's panel). It is never watched: the moving body that hits it is.
static func _is_static_taker(body: Object) -> bool:
	return not _moves(body) and body is Node and CharpyBody.of(body as Node) != null


## Hand [param body] the impact seen from its side, with its [param share] (J) of [param energy].
func _deliver(impact: Dictionary, body: Node3D, energy: float, share: float, audible: bool) -> void:
	var bodies: Array = impact.bodies
	var other: Object = null
	for b: Object in bodies:
		if b != body:
			other = b
	var normal: Vector3 = impact.normal
	var seen: Object = impact.seen_by
	var out := {"energy_j": energy, "share_j": share, "audible": audible, "closing_ms": impact.closing_ms,
			"point": impact.point, "normal": normal if seen == body else -normal,
			"shape": int((impact.shapes.get(body.get_instance_id(), [0.0, -1]) as Array)[1]),
			"body": body, "other": other, "kind": _kind_of(other), "bodies": bodies, "measured": impact.measured, "t": impact.t,
			"patch": patch_of(impact.points, normal), "slide": _slide(impact, body, normal),
			"crush": impact.get("crush", false),
			"local": (impact.get("locals", {}) as Dictionary).get(body.get_instance_id(), body.to_local(impact.point as Vector3))}
	if OS.is_debug_build():
		print("[Charpy] %s <- %s (%s%s): %.1f km/h, %.0f J, its share %.0f J%s, shape %d%s" % [body.name,
				str(other.name) if other is Node else "?", out.kind, ", crushed" if out.crush else "", out.closing_ms * 3.6,
				energy, share,
				"" if out.measured else " (formula)", out.shape, " (sound)" if audible else ""])
	var taker := receiver(body)
	if taker != null and taker.has_method(&"charpy_impact"):
		taker.call(&"charpy_impact", out)
	impact_measured.emit(out)


## Who takes [param body]'s blows: the body itself when it has charpy_impact (a Vehicle), else its
## CharpyBody component (any prop), else null.
static func receiver(body: Object) -> Object:
	if body == null:
		return null
	if body.has_method(&"charpy_impact"):
		return body
	return CharpyBody.of(body as Node) if body is Node else null


## How wide a contact was, from its [param points] (global) across [param normal]: the longest span
## between two of them ("major", along "axis") and the widest across it ("minor"); zeros for one point.
static func patch_of(points: PackedVector3Array, normal: Vector3) -> Dictionary:
	var n := normal.normalized() if normal.length_squared() > 1e-8 else Vector3.UP
	var flat := PackedVector3Array()
	for p in points:
		flat.append(p - n * p.dot(n))
	var major := 0.0
	var axis := Vector3.ZERO
	for i in flat.size():
		for j in range(i + 1, flat.size()):
			var span := flat[j] - flat[i]
			if span.length() > major:
				major = span.length()
				axis = span / major
	var minor := 0.0
	if major > 0.0:
		var across := n.cross(axis)
		var low := INF
		var high := -INF
		for p in flat:
			low = minf(low, p.dot(across))
			high = maxf(high, p.dot(across))
		minor = high - low
	return {"major": major, "minor": minor, "axis": axis}


## The other body's velocity relative to [param body] along the surface (across [param normal]), before
## the blow (m/s, global).
static func _slide(impact: Dictionary, body: Object, normal: Vector3) -> Vector3:
	var bodies: Array = impact.bodies
	var before: Array = impact.before
	var mine := Vector3.ZERO
	var theirs := Vector3.ZERO
	for i in bodies.size():
		if bodies[i] == body:
			mine = before[i]
		else:
			theirs = before[i]
	var relative := theirs - mine
	var n := normal.normalized() if normal.length_squared() > 1e-8 else Vector3.ZERO
	return relative - n * relative.dot(n)


## How stiff [param body] is (N): its own charpy_stiffness() when it has one -- a structure that does not
## move but crumples (a container, _is_static_taker) included --, infinite for anything else that does not
## move (a wall, the ground: it takes no share), DEFAULT_STIFFNESS_N otherwise.
static func _stiffness(body: Object) -> float:
	if body == null or (not _moves(body) and not _is_static_taker(body)):
		return INF
	var taker := receiver(body)
	if taker != null and taker.has_method(&"charpy_stiffness"):
		return maxf(float(taker.call(&"charpy_stiffness")), 1.0)
	return DEFAULT_STIFFNESS_N


## What the pair lost (J): measured from the velocities before and after, or the closing-speed formula.
func _energy(impact: Dictionary) -> float:
	var bodies: Array = impact.bodies
	if impact.measured:
		var lost := 0.0
		for i in bodies.size():
			var b: Object = bodies[i]
			if not _moves(b):
				continue
			var after: Vector3 = b.call(&"charpy_velocity") if b.has_method(&"charpy_velocity") else (b as RigidBody3D).linear_velocity
			lost += 0.5 * (b as RigidBody3D).mass * ((impact.before[i] as Vector3).length_squared()
					- after.length_squared())
		return maxf(lost, 0.0)
	var inv := 0.0
	for b: Object in bodies:
		if _moves(b):
			inv += 1.0 / maxf((b as RigidBody3D).mass, 0.001)
	return CharpyImpact.energy_from_speed(CharpyImpact.pair_mass(inv, 0.0), impact.closing_ms, V0_MS)


## The watched body of the pair with the lowest instance id: the one that plays the blow's sound.
func _receiver(bodies: Array) -> RigidBody3D:
	var best: RigidBody3D = null
	for b: Object in bodies:
		if is_watching(b) and (best == null or b.get_instance_id() < best.get_instance_id()):
			best = b as RigidBody3D
	return best


## The key of the pair of instance ids [param a] and [param b], whatever their order (ids are 64-bit:
## no Vector2i).
static func _pair_key(a: int, b: int) -> String:
	return "%d:%d" % [mini(a, b), maxi(a, b)]


## What [param other] is to the body it hit: "vehicle", "rigid" (anything else that moves) or "static".
static func _kind_of(other: Object) -> String:
	if other is VehicleBody3D:
		return "vehicle"
	if _moves(other):
		return "rigid"
	return "static"


## Whether [param body] moves under the blow (a rigid body neither frozen nor asleep for good).
static func _moves(body: Object) -> bool:
	return body is RigidBody3D and not (body as RigidBody3D).freeze
