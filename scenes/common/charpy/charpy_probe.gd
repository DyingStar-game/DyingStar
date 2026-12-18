class_name CharpyProbe
extends Node
## Charpy, step 0: watches the contacts of its parent RigidBody3D and measures each impact. No game effect.
##
## Put it under a RigidBody3D (a VehicleBody3D included): it turns the body's contact reporting on and,
## every physics tick, reads the contacts the last step found. Contacts with one other body are gathered
## into an IMPACT: it opens on the first tick the two close faster than v0 and gathers the ticks of the
## next window_s, so a blow is one impact however many ticks and contact points it lasts.
##
## Each impact is measured four ways, to compare them on the crash-test bench (test/charpy/):
## - e_speed_j: CharpyImpact.energy_from_speed with the plain reduced mass of the pair;
## - e_speed_eff_j: the same with the masses each body offers at the contact point (rotation included);
## - e_impulse_j: CharpyImpact.energy_from_impulse with Jolt's estimated normal impulse;
## - ke_lost_j / real_impulse: what the body really lost, its kinetic energy and m * dv (gravity taken
##   out) over the window -- exact, but for the body as a whole, whatever touched it.
##
## The state is read through PhysicsServer3D.body_get_direct_state, so the parent keeps its own
## _integrate_forces. Contacts read in _physics_process are those of the step before it.

## One measured impact (see the class doc for the fields), when its window closes.
signal impact_measured(impact: Dictionary)

## Contacts the body may report per tick. Godot keeps the DEEPEST ones when there are more, not the most
## violent: size it for the worst case (see peak_contacts / saturated_ticks).
@export var max_contacts: int = 32
## Closing speed (km/h) under which a contact is no impact (it springs back: nothing dissipated).
@export var v0_kmh: float = 4.0
## How long (s) an impact gathers the ticks after its first: longer merges a rebound into the same blow.
@export var window_s: float = 0.1
## Read the contacts only on a tick whose velocity jumped by this much (m/s, gravity taken out) or while an
## impact is open; 0 = every tick. The jump and the contacts come from the same physics step, so no blow
## is missed: a body resting, rolling or jittering in a pile costs one subtraction per tick.
@export var gate_dv_ms: float = 0.5
## Print one [Charpy] line per impact.
@export var log_impacts: bool = true

## Most contacts reported in one tick since the start, and ticks the list was full (some were dropped).
var peak_contacts: int = 0
var saturated_ticks: int = 0
## Ticks read, and the microseconds this probe spent reading them (its own cost, not Jolt's).
var ticks: int = 0
var usec_total: int = 0

var _body: RigidBody3D = null
var _clock: float = 0.0
var _last_v := Vector3.INF
var _last_ke: float = 0.0
var _prev_v := Vector3.ZERO  # the velocity before the step this tick reads: an impact's "before"
## Open impacts: collider instance id -> Dictionary being gathered.
var _open: Dictionary = {}


func _ready() -> void:
	_body = get_parent() as RigidBody3D
	if _body == null:
		push_error("CharpyProbe: the parent must be a RigidBody3D")
		set_physics_process(false)
		return
	_body.contact_monitor = true
	_body.max_contacts_reported = max_contacts


func _physics_process(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_clock += delta
	var state := PhysicsServer3D.body_get_direct_state(_body.get_rid())
	if state == null:
		return
	var ke := _kinetic_energy(state)
	var dv := Vector3.ZERO if _last_v == Vector3.INF else state.linear_velocity - _last_v - state.total_gravity * delta
	var ke_before := _last_ke
	_prev_v = _last_v_or_zero()
	_last_v = state.linear_velocity
	_last_ke = ke
	if gate_dv_ms <= 0.0 or not _open.is_empty() or dv.length() >= gate_dv_ms:
		var count := state.get_contact_count()
		peak_contacts = maxi(peak_contacts, count)
		if count >= max_contacts:
			saturated_ticks += 1
		_read_contacts(state, count, ke_before)
	for impact: Dictionary in _open.values():
		impact.real_impulse_v += dv * _body.mass
	_close_due(ke)
	ticks += 1
	usec_total += Time.get_ticks_usec() - t0


## Gather this tick's contacts per collider; open an impact on a collider closing faster than v0.
func _read_contacts(state: PhysicsDirectBodyState3D, count: int, ke_before: float) -> void:
	var v0 := v0_kmh / 3.6
	var com := state.transform.origin + state.center_of_mass
	var per: Dictionary = {}  # collider id -> {closing, i, jn, points}
	for i in count:
		var id := state.get_contact_collider_id(i)
		var n := state.get_contact_local_normal(i)
		var closing := CharpyImpact.closing_speed(state.get_contact_local_velocity_at_position(i),
				state.get_contact_collider_velocity_at_position(i), n)
		var jn := maxf(state.get_contact_impulse(i).dot(n), 0.0)
		var g: Dictionary = per.get(id, {})
		if g.is_empty():
			g = {"closing": closing, "i": i, "jn": 0.0, "points": 0}
			per[id] = g
		g.jn += jn
		g.points += 1
		if closing > g.closing:
			g.closing = closing
			g.i = i
	for id: int in per:
		var g: Dictionary = per[id]
		var impact: Dictionary = _open.get(id, {})
		if impact.is_empty():
			if g.closing <= v0:
				continue
			impact = _open_impact(state, g.i, ke_before)
			_open[id] = impact
		impact.points = maxi(impact.points, g.points)
		if g.closing > impact.closing_ms:
			_measure_peak(impact, state, com, g, v0)


## A new impact with the collider of contact [param i]: who, what kind, and the body's state before it.
func _open_impact(state: PhysicsDirectBodyState3D, i: int, ke_before: float) -> Dictionary:
	var other := state.get_contact_collider_object(i)
	var kind := "static"
	if other is RigidBody3D:
		kind = "frozen" if (other as RigidBody3D).freeze else "rigid"
	elif other is AnimatableBody3D or other is CharacterBody3D:
		kind = "kinematic"
	return {
		"t": _clock, "until": _clock + window_s, "collider": str(other.name) if other is Node else "?",
		"kind": kind, "closing_ms": 0.0, "points": 0, "shape": -1, "at": Vector3.ZERO,
		"e_speed_j": 0.0, "e_speed_eff_j": 0.0, "e_impulse_j": 0.0, "jn": 0.0,
		"ke_before_j": ke_before, "real_impulse_v": Vector3.ZERO, "v_before": _prev_v,
	}


## The tick of the highest closing speed so far: measure the energy there.
func _measure_peak(impact: Dictionary, state: PhysicsDirectBodyState3D, com: Vector3, g: Dictionary,
		v0: float) -> void:
	var i: int = g.i
	var n := state.get_contact_local_normal(i)
	var p := state.get_contact_local_position(i)
	impact.closing_ms = g.closing
	impact.shape = state.get_contact_local_shape(i)
	impact.at = _body.global_transform.affine_inverse() * p  # body frame
	impact.jn = g.jn
	var inv_self := state.inverse_mass
	var eff_self := CharpyImpact.effective_inverse_mass(inv_self, state.inverse_inertia_tensor, p - com, n)
	var inv_other := 0.0
	var eff_other := 0.0
	var other := state.get_contact_collider_object(i)
	if other is RigidBody3D and not (other as RigidBody3D).freeze:
		var os := PhysicsServer3D.body_get_direct_state((other as RigidBody3D).get_rid())
		if os != null:
			inv_other = os.inverse_mass
			var other_com := os.transform.origin + os.center_of_mass
			eff_other = CharpyImpact.effective_inverse_mass(inv_other, os.inverse_inertia_tensor,
					state.get_contact_collider_position(i) - other_com, n)
	impact.e_speed_j = CharpyImpact.energy_from_speed(CharpyImpact.pair_mass(inv_self, inv_other), g.closing, v0)
	impact.e_speed_eff_j = CharpyImpact.energy_from_speed(CharpyImpact.pair_mass(eff_self, eff_other), g.closing, v0)
	impact.e_impulse_j = CharpyImpact.energy_from_impulse(g.jn, g.closing, v0)


## Close the impacts whose window is over: finish the real measures and report them.
func _close_due(ke_now: float) -> void:
	for id: int in _open.keys():
		var impact: Dictionary = _open[id]
		if _clock < impact.until:
			continue
		_open.erase(id)
		impact.ke_lost_j = impact.ke_before_j - ke_now
		impact.real_impulse = (impact.real_impulse_v as Vector3).length()
		impact.dv_ms = (_last_v_or_zero() - (impact.v_before as Vector3)).length()
		if log_impacts:
			print(describe(impact))
		impact_measured.emit(impact)


## One line for the log: the four measures side by side.
static func describe(impact: Dictionary) -> String:
	return ("[Charpy] t=%.2f s %s (%s): closing %.2f m/s (%.1f km/h), %d pts, shape %d at %s | E speed %.0f J,"
			+ " E speed eff %.0f J, E impulse %.0f J | KE lost %.0f J, dv %.2f m/s, m*dv %.0f N.s, J_n est %.0f N.s") % [
		impact.t, impact.collider, impact.kind, impact.closing_ms, impact.closing_ms * 3.6, impact.points,
		impact.shape, str((impact.at as Vector3).snappedf(0.01)), impact.e_speed_j, impact.e_speed_eff_j,
		impact.e_impulse_j, impact.get("ke_lost_j", 0.0), impact.get("dv_ms", 0.0), impact.get("real_impulse", 0.0),
		impact.jn]


## Translational + rotational kinetic energy of the body (J).
func _kinetic_energy(state: PhysicsDirectBodyState3D) -> float:
	var v := state.linear_velocity
	var w := state.angular_velocity
	var inv_i := state.inverse_inertia_tensor
	var rot := 0.0
	if inv_i.determinant() > 0.0:
		rot = 0.5 * w.dot(inv_i.inverse() * w)
	return 0.5 * _body.mass * v.length_squared() + rot


func _last_v_or_zero() -> Vector3:
	return Vector3.ZERO if _last_v == Vector3.INF else _last_v
