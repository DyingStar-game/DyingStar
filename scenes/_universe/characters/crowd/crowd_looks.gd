class_name CrowdLooks
extends RefCounted

## Who a citizen looks like. The village has a few VARIANTS looks (CharacterAppearance.random, one per variant, drawn from
## the village's seed) and each citizen wears one of them, a little taller or shorter than the others. Every machine draws
## the same people, nothing is sent (the draws are CrowdPlan's). Few looks because each is a baked body (HumanMeshCache,
## 3 to 5 MB): a crowd of 900 cannot have 900. Pure.

## Looks per village.
const VARIANTS := 24
## A citizen's height, against the look's: between 1 - this and 1 + this.
const HEIGHT_SPREAD := 0.05
## The draws of a citizen's look (CrowdPlan.unit salts), apart from those of their day (1 to 10).
const _SALT_VARIANT := 20
const _SALT_HEIGHT := 21
const _SALT_PHASE := 22
const _SALT_LOOK := 0x5A17


## Which of the village's looks citizen [param citizen] wears.
static func variant_of(crowd_seed: int, citizen: int) -> int:
	return mini(int(CrowdPlan.unit(crowd_seed, citizen, _SALT_VARIANT) * VARIANTS), VARIANTS - 1)


## The seed of one look of the village (what CharacterAppearance.random takes).
static func look_seed(crowd_seed: int, variant: int) -> int:
	return CrowdPlan.mix(CrowdPlan.mix(crowd_seed, _SALT_LOOK), variant + 1)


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
	return 1.0 + HEIGHT_SPREAD * (2.0 * CrowdPlan.unit(crowd_seed, citizen, _SALT_HEIGHT) - 1.0)


## A number 0..1 specific to a citizen, for what must not be in step (the walk's phase).
static func phase_of(crowd_seed: int, citizen: int) -> float:
	return CrowdPlan.unit(crowd_seed, citizen, _SALT_PHASE)
