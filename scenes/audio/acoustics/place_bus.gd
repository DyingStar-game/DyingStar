class_name PlaceBus
extends Node
## The place the own player stands in, heard on the sounds made right there: their steps ring in a cave and in
## a hangar. CLIENT, one per own player, child of the body.
##
## One bus shared by all of those sounds and one look at the place every INTERVAL_S, only while something
## plays into it: a bus per sound would cost a reverberation each. For a sound made somewhere else, ask
## AcousticProbe.probe and give it an AcousticBus of its own.

const BUS: StringName = &"SfxPlace"
const INTERVAL_S: float = 0.4
## The place is no longer looked at this long (s) after the last sound.
const IDLE_S: float = 3.0
## Height (m) above the feet the place is looked at from.
const EYE_M: float = 1.5

var _acoustics: AcousticBus = null
var _age_s: float = INTERVAL_S
var _idle_s: float = 0.0


func _init() -> void:
	_acoustics = AcousticBus.new(BUS, Sfx3D.SFX_BUS)


## The bus to play a sound made here on.
func take() -> StringName:
	_idle_s = 0.0
	return _acoustics.name


func _physics_process(delta: float) -> void:
	_idle_s += delta
	_age_s += delta
	if _idle_s > IDLE_S or _age_s < INTERVAL_S:
		return
	_age_s = 0.0
	var body := get_parent() as CollisionObject3D
	if body != null:
		_acoustics.follow(AcousticProbe.place(body, body.global_position + body.global_basis.y * EYE_M, [body.get_rid()]))


func _process(delta: float) -> void:
	_acoustics.advance(delta)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _acoustics != null:
		_acoustics.release()
