class_name MineLiftRiders
extends RefCounted

## The miners who take a mine's lift (MineCrowd), as rules only: who waits, gets on, rides, gets off. The lift is the
## players': nobody here calls it, stops it or holds it back. They get on once it has stood still a while, the players off
## first; they keep to one side of the deck, get off at the next level, and leave the deck to a vehicle.
##
## Places are those of the deck: x across, y along towards the station, its edge at DECK_EDGE_M.

const DECK_EDGE_M := 7.85
## Seconds the lift has stood before they get off, and before others get on.
const OFF_AFTER_S := 2.0
const ON_AFTER_S := 5.0
const WALK_M_S := 1.3
## On deck: along the side away from the screen, clear of a truck in the middle. In the station: off its way out.
const ABOARD: Array[Vector2] = [Vector2(3.6, 1.6), Vector2(3.5, 3.0), Vector2(3.7, 4.4)]
const WAITING: Array[Vector2] = [Vector2(4.0, 13.0), Vector2(4.9, 13.8), Vector2(4.2, 15.0)]
## A player this near (m) to their place aboard has it.
const TAKEN_M := 1.0


class Rider:
	var slot := 0
	## The level (index) whose floor they are on, or got on at.
	var level := 0
	var at := Vector2.ZERO
	var to := Vector2.ZERO
	## The halt of the lift at which they last got off.
	var got_off := -1

	func on_deck() -> bool:
		return at.y < DECK_EDGE_M

	func walks() -> bool:
		return not at.is_equal_approx(to)


var riders: Array[Rider] = []
var _stop := -1
var _halts := 0
var _still_s := 0.0


## The level where the platform stands [param depth_m] down, among the depths [param levels]; -1 between two.
static func level_at(levels: PackedFloat32Array, depth_m: float) -> int:
	for i in levels.size():
		if absf(levels[i] - depth_m) < 1.0:
			return i
	return -1


## Someone more waits at [param level].
func wait_at(slot: int, level: int) -> Rider:
	var r := Rider.new()
	r.slot = slot
	r.level = level
	r.at = WAITING[slot]
	r.to = r.at
	riders.append(r)
	return r


## [param stop]: the level the lift stands at, -1 while it runs or stands elsewhere; [param vehicle]: one is on the deck;
## [param players]: where the players on the deck stand.
func step(delta: float, moving: bool, stop: int, vehicle: bool, players: PackedVector2Array) -> void:
	if moving or stop != _stop:
		_still_s = 0.0
		if not moving and stop >= 0:
			_halts += 1
		_stop = -1 if moving else stop
	_still_s += delta
	for r in riders:
		if moving:
			r.to = ABOARD[r.slot] if r.on_deck() else WAITING[r.slot]
		elif stop >= 0 and r.on_deck() and (vehicle or (r.level != stop and _still_s > OFF_AFTER_S)):
			r.level = stop
			r.got_off = _halts
			r.to = WAITING[r.slot]
		elif stop >= 0 and r.level == stop and not r.on_deck():
			var boards := not vehicle and r.got_off != _halts and _still_s > ON_AFTER_S and not _taken(r.slot, players)
			r.to = ABOARD[r.slot] if boards else WAITING[r.slot]
		r.at = r.at.move_toward(r.to, WALK_M_S * delta)


static func _taken(slot: int, players: PackedVector2Array) -> bool:
	for p in players:
		if p.distance_to(ABOARD[slot]) < TAKEN_M:
			return true
	return false
