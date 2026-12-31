class_name CharpyRepairSound
extends RefCounted
## CLIENT: the clank of the repair wrench, heard by every player near a body it mends (a Vehicle, the host of a
## CharpyBody). Nothing extra crosses the network: a stroke is read from the replicated damage itself, a zone's
## health back up short of new or a dent less deep (VehicleDamage.mend), and played where that dent is. A
## workshop or an admin's repair (everything as new) is not a stroke, and is silent.

## The sample of one stroke.
const STREAM := preload("res://assets/_universe/audio/sfx/props/repair-wrench-strike.mp3")
## Its volume (dB): the sample peaks 13 dB under full scale, the crates' about 0.
const VOLUME_DB := 10.0
## Distance (m) it is heard at its volume, then fades (Sfx3D.Attenuation.REALISTIC).
const FALLOFF_M := 4.0
## Distance (m) past which it is not heard at all.
const DISTANCE_M := 40.0
## Random spread of the playback speed (±), so that a held click does not sound like one sample repeated.
const PITCH_SPREAD := 0.06


## What a stroke is told from: the health of every zone and the depth of every dent of [param damage]. Pure.
static func snapshot(damage: VehicleDamage) -> Dictionary:
	var health: Dictionary = {}
	for zone in damage.zones():
		health[zone] = damage.health(zone)
	return {"health": health, "dents": damage.dents()}


## Where (m, the body's frame) the wrench struck between [param before] (snapshot) and [param damage] now: the
## dent it took in, else the body's origin; null when the change was no stroke (a blow, a repair as new). Pure.
static func stroke_at(before: Dictionary, damage: VehicleDamage) -> Variant:
	var mended := false
	var was: Dictionary = before.get("health", {})
	for zone in damage.zones():
		var now := damage.health(zone)
		if was.has(zone) and now > float(was[zone]) and now < 1.0:
			mended = true
	var old: Array = before.get("dents", [])
	var dents := damage.dents()
	if dents.size() == old.size():  # the same dents: one taken in is the stroke's place
		for i in dents.size():
			if float(dents[i].depth) < float(old[i].depth) and float(dents[i].scar) >= float(old[i].scar):
				return dents[i].position
	return Vector3.ZERO if mended else null


## CLIENT: [param host] took the replicated damage [param damage], which was [param before] (snapshot): the
## wrench's clank if it was a stroke.
static func play_if_struck(host: Node3D, before: Dictionary, damage: VehicleDamage) -> void:
	if Sfx3D.muted() or GameOrchestrator.is_server():
		return
	var at: Variant = stroke_at(before, damage)
	if at is Vector3:
		Sfx3D.play_pitched(host, STREAM, VOLUME_DB, FALLOFF_M, DISTANCE_M, Sfx3D.Attenuation.REALISTIC,
				randf_range(1.0 - PITCH_SPREAD, 1.0 + PITCH_SPREAD), at, true)
