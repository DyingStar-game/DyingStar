class_name VoiceAcoustics
extends RefCounted
## What is a voice's own in the way it reaches us: the height of the mouth, the way the speaker faces, what
## the two hold in their arms. The world between them is AcousticProbe's. With no air to carry it a voice
## comes through the suits' radio (VoiceSpeaker). CLIENT only.

## The mouth is this far (m) under the top of the head, and this high for someone lying down.
const MOUTH_UNDER_TOP_M: float = 0.2
const MOUTH_LYING_M: float = 0.3
## What a speaker who turns their back loses (dB).
const BACK_DB: float = -5.0


## How [param speaker] (a player's body, its mouth at [param mouth]) is heard by [param own], from
## [param ear]. [param was_on_air]: they were heard through air until now. Physics frame only.
static func probe(speaker: Node3D, mouth: Vector3, own: Node3D, ear: Vector3, was_on_air: bool = false) -> SoundPath:
	var skip: Array[RID] = carried_bodies(speaker)
	skip.append_array(carried_bodies(own))
	var out: SoundPath = AcousticProbe.probe(speaker, mouth, own, ear, skip, was_on_air, is_seated(speaker))
	var distance_m: float = ear.distance_to(mouth)
	if out.carried and distance_m > 0.1:
		out.gain_db += facing_db((-speaker.global_basis.z).normalized().dot((ear - mouth) / distance_m))
	return out


## What the head takes off (dB): none facing us ([param facing] 1), BACK_DB from behind (-1).
static func facing_db(facing: float) -> float:
	return BACK_DB * smoothstep(0.3, -1.0, facing)


static func is_seated(body: Node) -> bool:
	return body != null and not str(body.get(&"seated_role")) in ["", "<null>"]


## What [param body] holds, which keeps its collision while carried: a crate in one's arms is no wall.
static func carried_bodies(body: Node) -> Array[RID]:
	var out: Array[RID] = []
	if body == null:
		return out
	for child: Node in body.get_children():
		if child is CollisionObject3D:
			out.append((child as CollisionObject3D).get_rid())
	return out


## How high (m) above its feet the mouth of [param body] is: standing, crouched, lying down.
static func mouth_height(body: Node) -> float:
	if body == null or not body.has_method(&"stance_height"):
		return VoiceSpeaker.MOUTH_HEIGHT_M
	if is_instance_valid(body.get(&"lying_on")):
		return MOUTH_LYING_M
	return maxf(float(body.call(&"stance_height")) - MOUTH_UNDER_TOP_M, MOUTH_LYING_M)
