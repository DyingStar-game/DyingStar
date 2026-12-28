class_name CharpyImpactSounds
extends SurfaceSounds
## The sound of a blow (Charpy): what a body sounds like when it is hit, by the FAMILY of its own material,
## the way the footsteps sound like what is walked on (SurfaceSounds, SurfaceProbe). One set serves every
## damageable body of the game, vehicles and props alike (SHARED_PATH); a body may name its own.
##
## A family's samples are listed from the SOFTEST to the HARDEST: a light blow plays one from the start of the
## list, a hard one from its end. A family with no samples plays default_samples (the shared set: metal, what
## most of the game and every material not yet named mat_<family>_... is made of); silent when that is empty
## too: a blow is not worth the missing-sound marker.

## The set every damageable body plays unless it names its own.
const SHARED_PATH := "res://scenes/common/charpy/charpy_impacts.tres"
## Meta on the body: index of the last sample it played, never the same twice in a row.
const LAST_META := &"charpy_impact_last"

## Loudness in decibels of the lightest blow that is heard at all.
@export_range(-40.0, 12.0, 0.5) var soft_db: float = -6.0
## Loudness in decibels of a full-strength blow.
@export_range(-40.0, 12.0, 0.5) var hard_db: float = 10.0
## Reference distance (m) at which a blow has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var falloff_m: float = 8.0
## Distance (m) past which a blow is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var distance_m: float = 120.0
## How the loudness fades with distance.
@export var attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC

static var _shared: CharpyImpactSounds = null


## The set every body plays unless it names its own.
static func shared() -> CharpyImpactSounds:
	if _shared == null:
		_shared = load(SHARED_PATH) as CharpyImpactSounds
	return _shared


## The samples of [param family], softest first; default_samples when it has none; empty = silent.
func samples_of(family: StringName) -> Array:
	var list: Variant = by_family.get(family)
	if list is Array and not (list as Array).is_empty():
		return list
	return default_samples


## CLIENT: [param host] (made of [param family]) took a blow of [param strength] (0..1) at [param local] (m, its
## frame): its sound, a sample matching the strength, not the one it played last. Silent for a family with none.
func play(host: Node3D, family: StringName, strength: float, local: Vector3) -> void:
	var list := samples_of(family)
	if list.is_empty() or host == null or Sfx3D.muted():
		return
	var index: int = VehicleSuspensionShocks.pick_sample(strength, list.size(), int(host.get_meta(LAST_META, -1)), randf())
	host.set_meta(LAST_META, index)
	Sfx3D.play_pitched(host, list[index] as AudioStream, lerpf(soft_db, hard_db, strength), falloff_m, distance_m,
			attenuation, random_pitch(), local, true)
