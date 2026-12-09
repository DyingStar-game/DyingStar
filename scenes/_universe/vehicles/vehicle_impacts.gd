class_name VehicleImpacts
extends VehicleNetPart
## The blows the vehicle takes (Charpy, CharpyWatch), measured where the physics runs and heard and seen by
## everyone around: a crash into a wall, another truck, a rock.
##
## Replicated as an EVENT, like the suspension knocks (VehicleSuspensionShocks): the last blow and a shot
## counter, [count, strength %, x, y, z (cm, in the vehicle's frame), kind]. A client that sees the counter
## move plays it; the first value it receives (a player coming into range, a restart) is the starting
## point, never replayed. Two blows between two sends are one: the strongest is kept.
##
## Strength is a log scale of the energy the blow dissipated (J): 0 at min_energy_j, 1 at full_energy_j.
## The ear judges loudness by ratios, and the energies span three decades (1 kJ for a nudge at 8 km/h,
## ~130 kJ for the truck into a wall at 50 km/h, crash-test bench of 2026-12-07).

const KEY := "impacts"

## What the vehicle hit: the sound and the sparks depend on it.
enum Kind { STATIC, RIGID, VEHICLE }

## Energy (J) of the lightest blow that is heard at all.
var min_energy_j: float = 1000.0
## Energy (J) of a full-strength blow.
var full_energy_j: float = 150000.0

## [count, strength %, x cm, y cm, z cm, kind]: what goes on the wire. The server writes it; a client
## keeps what it last received, to tell a new blow from the same one sent again.
var _last: Array = [0, 0, 0, 0, 0, 0]
var _sent: Variant = null  # nothing sent yet: the first call sends the counter
var _received: bool = false
var _pending_pct: int = -1  # SERVER: strength of the blow not sent yet (-1 = none), to keep the strongest
var _heard: Array[Dictionary] = []  # CLIENT: {strength, position, kind} received, not yet played


## How hard (0..1) a blow dissipating [param energy_j] J is: a log scale between [param min_j] and
## [param full_j]. Static and pure: tested without a vehicle.
static func strength(energy_j: float, min_j: float, full_j: float) -> float:
	if energy_j < min_j or min_j <= 0.0:
		return 0.0
	return clampf(log(energy_j / min_j) / log(maxf(full_j / min_j, 1.0001)), 0.0, 1.0)


## The kind of what was hit, from a CharpyWatch impact's "kind".
static func kind_of(watch_kind: String) -> Kind:
	match watch_kind:
		"vehicle":
			return Kind.VEHICLE
		"rigid":
			return Kind.RIGID
	return Kind.STATIC


## SERVER: a blow of [param energy_j] J at [param local] (m, the vehicle's frame) against [param kind].
## Returns its strength (0..1); 0 = too light to be heard, nothing recorded.
func record(energy_j: float, local: Vector3, kind: Kind) -> float:
	var hit := strength(energy_j, min_energy_j, full_energy_j)
	var pct := roundi(hit * 100.0)
	if pct <= 0:
		return 0.0
	if pct < _pending_pct:
		return hit  # a stronger blow is already waiting to be sent: that one is heard
	var count: int = int(_last[0]) if _pending_pct >= 0 else int(_last[0]) + 1
	_last = [count, pct, roundi(local.x * 100.0), roundi(local.y * 100.0), roundi(local.z * 100.0), int(kind)]
	_pending_pct = pct
	return hit


## CLIENT: the blows received since the last call, {strength (0..1), position (m, vehicle frame), kind},
## to be played once.
func take_heard() -> Array[Dictionary]:
	var out: Array[Dictionary] = _heard
	_heard = []
	return out


func write_changes(data: Dictionary) -> void:
	_pending_pct = -1
	if _sent != null and _sent == _last:
		return
	data[KEY] = _last.duplicate()
	_sent = _last.duplicate()


func forget_sent() -> void:
	_sent = null


## Both sides: a client hears a counter that moved; the server, rebuilt from the database at boot, carries
## on counting from the stored value (a counter that went BACK would be heard as a blow).
func read(data: Dictionary) -> void:
	if not data.has(KEY) or not (data[KEY] is Array) or (data[KEY] as Array).size() < 6:
		return
	# Ints come back as floats from the JSON (Godot writes them that way, Horizon keeps them).
	var got: Array = []
	for value: Variant in data[KEY]:
		got.append(int(value))
	got.resize(6)
	if _received and got[0] != _last[0]:
		_heard.append({"strength": float(got[1]) / 100.0,
				"position": Vector3(got[2], got[3], got[4]) / 100.0, "kind": got[5]})
	_received = true
	_last = got
	_sent = got.duplicate()
