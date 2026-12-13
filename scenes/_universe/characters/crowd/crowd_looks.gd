class_name CrowdLooks
extends RefCounted

## Who a citizen looks like. The village has a few VARIANTS looks (CharacterAppearance.random, one per variant, drawn from
## the village's seed) and each citizen wears one of them, a little taller or shorter than the others. Every machine draws
## the same people, nothing is sent. Few looks because each is a baked body (HumanMeshCache, 3 to 5 MB): a crowd of 900
## cannot have 900. Pure (integer maths only).

## Looks per village.
const VARIANTS := 24
## A citizen's height, against the look's: between 1 - this and 1 + this.
const HEIGHT_SPREAD := 0.05
const _MASK := 0x7FFFFFFF


## A well mixed integer of [param a] and [param b] (31 bits).
static func mix(a: int, b: int) -> int:
	var h: int = (a * 0x45D9F3B + b * 0x119DE1F3 + 0x3C6EF372) & _MASK
	h = ((h ^ (h >> 15)) * 0x2C1B3C6D) & _MASK
	h = ((h ^ (h >> 12)) * 0x297A2D39) & _MASK
	return h ^ (h >> 15)


## Which of the village's looks citizen [param citizen] wears.
static func variant_of(crowd_seed: int, citizen: int) -> int:
	return mix(crowd_seed, citizen) % VARIANTS


## The seed of one look of the village (what CharacterAppearance.random takes).
static func look_seed(crowd_seed: int, variant: int) -> int:
	return mix(crowd_seed ^ 0x5A17, variant + 1)


static var _made: Dictionary = {}  # look seed -> CharacterAppearance


## The look of one variant, within the creator's limits (as the puppets wear it, so that the far bodies and the puppets
## share one baked body). Made once.
static func appearance(crowd_seed: int, variant: int) -> CharacterAppearance:
	var key := look_seed(crowd_seed, variant)
	if not _made.has(key):
		_made[key] = CreatorLimits.limit(CharacterAppearance.random(key))
	return _made[key]


## Citizen [param citizen]'s height against their look's (about 0.95 .. 1.05).
static func height_of(crowd_seed: int, citizen: int) -> float:
	var u := float(mix(crowd_seed ^ 0x77, citizen) & 0xFFFF) / 65535.0
	return 1.0 + HEIGHT_SPREAD * (2.0 * u - 1.0)


## A number 0..1 specific to a citizen, for what must not be in step (the walk's phase).
static func phase_of(crowd_seed: int, citizen: int) -> float:
	return float(mix(crowd_seed ^ 0x1D3, citizen) & 0xFFFF) / 65535.0
