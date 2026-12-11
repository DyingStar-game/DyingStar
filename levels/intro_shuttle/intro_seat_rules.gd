extends Node
## The passenger's seat in the intro, and the crew's rules about it. The player starts seated
## (ShuttleCabin.PLAYER_SEAT): "exit" stands them up into the aisle, "action" by the seat sits them down
## again. Before the atmospheric entry the crew calls everyone back to their seats: the
## passengers on their feet walk back to theirs (PassengerToSeat), and the seat belt holds the player in
## theirs until the hottest of the way is over; the crew's screens (front and middle) show the call while the
## belt holds, sound the alarm and chime as the belt locks and unlocks (IntroAnnounceScreen).
## Played on this machine only, like the rest of the intro.

const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")
const PromptsScript := preload("res://levels/intro_shuttle/intro_prompts.gd")
const FurnishingScript := preload("res://levels/intro_shuttle/intro_cabin_furnishing.gd")
const PassengerToSeatScript := preload("res://levels/intro_shuttle/passenger_to_seat.gd")

## How near the seat (m, on the floor) and how much towards it (cosine of the angle off the look) the
## passenger must be for "action" to sit them down.
const SIT_REACH_M := 1.4
const SIT_FACING := 0.3
## The crew's call back to the seats (part of the way: before the entry's caption); the seat belt holds from
## it until the heat has fallen under SEAT_BELT_OFF_HEAT past its peak.
const SEATS_CALL_PART := 0.46
const SEAT_BELT_OFF_HEAT := 0.1
## Seconds from the call (and between two passengers) before a standing passenger sets off to their seat.
const SEATS_RISE_S := 1.5

## The player's passenger (IntroWalker) and the shuttle they ride.
var walker: CharacterBody3D = null
var shuttle: Node3D = null
## The part of the way done (0..1) and the heat of the air on the hull (0..1, ShuttleSound.heat).
var way_part: Callable = func() -> float: return 0.0
var heat: Callable = func() -> float: return 0.0
## Whether the player has their hand on the passenger (the opening shot over, not the end).
var in_control: Callable = func() -> bool: return false

var _called: bool = false
var _belt: bool = false
var _heat_peak: float = 0.0


func _init() -> void:
	name = "SeatRules"


## The passenger down in their own seat.
func sit() -> void:
	var seat: Array = CabinScript.PLAYER_SEAT
	walker.sit(CabinScript.seat_transform(seat), CabinScript.row_z(int(seat[0])))


## What the seat asks of the player now ("" for nothing).
func prompt() -> String:
	if not bool(in_control.call()):
		return ""
	if walker.is_seated():
		return tr("%%INTRO_SEAT_BELT") if _belt else PromptsScript.keyed(&"exit", "%%ACT_EXIT")
	if _near_seat():
		return PromptsScript.keyed(&"action", "%%EMOTE_SIT")
	if _belt:
		return tr("%%INTRO_RETURN_TO_SEAT") % CabinScript.seat_name(CabinScript.PLAYER_SEAT)
	return ""


func _process(_delta: float) -> void:
	if walker == null or shuttle == null:
		return
	if not _called and float(way_part.call()) >= SEATS_CALL_PART:
		_called = true
		_set_belt(true)
		send_passengers_to_seats(shuttle)
	if _belt:
		var now: float = float(heat.call())
		_heat_peak = maxf(_heat_peak, now)
		if _heat_peak > SEAT_BELT_OFF_HEAT * 2.0 and now < SEAT_BELT_OFF_HEAT:
			_set_belt(false)


func _unhandled_input(event: InputEvent) -> void:
	if walker == null or not bool(in_control.call()):
		return
	if event.is_action_pressed("exit") and walker.is_seated() and not _belt:
		walker.stand(CabinScript.aisle_beside(CabinScript.PLAYER_SEAT))
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("action") and not walker.is_seated() and _near_seat():
		sit()
		get_viewport().set_input_as_handled()


## The belt locked or unlocked: the crew's screen shows the call while it holds, and chimes.
func _set_belt(on: bool) -> void:
	_belt = on
	for screen: Node in FurnishingScript.announce_screens_of(shuttle):
		screen.set_call(on)
		screen.chime()


## The passenger on their feet in the aisle by their own seat, looking its way.
func _near_seat() -> bool:
	var seat: Vector3 = CabinScript.seat_transform(CabinScript.PLAYER_SEAT).origin
	var aisle: Vector3 = CabinScript.aisle_beside(CabinScript.PLAYER_SEAT)
	var feet: Vector3 = walker.position
	if Vector2(aisle.x - feet.x, aisle.z - feet.z).length() > SIT_REACH_M:
		return false
	var eye: Transform3D = shuttle.global_transform.affine_inverse() * walker.camera.global_transform
	return (-eye.basis.z).dot((seat + Vector3(0.0, 0.8, 0.0) - eye.origin).normalized()) > SIT_FACING


## [param on_shuttle]'s passengers on their feet (ShuttleCabin.STANDING) obey the call: each walks back to their
## seat, one after the other.
static func send_passengers_to_seats(on_shuttle: Node3D) -> void:
	var group: Node = on_shuttle.get_node_or_null(^"Passengers")
	if group == null:
		return
	var delay: float = SEATS_RISE_S
	for figure: Node in group.get_children():
		if not figure.has_meta(CabinScript.META_RETURN_SEAT):
			continue
		var going: Node = PassengerToSeatScript.new()
		going.delay_s = delay
		figure.add_child(going)
		delay += SEATS_RISE_S
