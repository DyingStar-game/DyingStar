class_name CrowdLooks
extends RefCounted

## Who a citizen looks like. The village has a few VARIANTS looks (CharacterAppearance.random, one per variant, drawn from
## the village's seed) and each citizen wears one of them, a little taller or shorter than the others. Every machine draws
## the same people, nothing is sent (the draws are CrowdPlan's). Few looks because each is a baked body (HumanMeshCache,
## 3 to 5 MB): a crowd of 900 cannot have 900. Pure.

## The outfit with bare legs.
const SHORTS := "mh_female_casualsuit02"
## Looks per village.
const VARIANTS := 24
## A citizen's height, against the look's: between 1 - this and 1 + this.
const HEIGHT_SPREAD := 0.05
## Their girth, the same way.
const WIDTH_SPREAD := 0.06
## The colours a citizen has of their own over their look's body, which nothing has to be baked for: the dye of their clothes
## (GarmentTint), the shade of their hair (steps of its two pigments from the look's) and of their skin.
const HAIRS: Array[Vector2] = [Vector2.ZERO, Vector2(-0.35, 0.05), Vector2(-0.18, 0.2), Vector2(0.15, 0.0),
		Vector2(0.3, 0.0), Vector2(-0.1, 0.5)]
const SKINS: Array[float] = [-0.1, -0.03, 0.04, 0.11]
## The draws of a citizen's look (CrowdPlan.unit salts): never one the plan of their day uses
## (1 to 19, 40 and up; 20 and 21 were once both, and everyone in a group wore the same look).
## The dye of the guards' uniform, which nobody else wears (GarmentTint.DYES + 1: charcoal), and what those who draw it get.
const UNIFORM := 5
const _NOT_UNIFORM := 4
const _SALT_VARIANT := 20
const _SALT_HEIGHT := 21
const _SALT_PHASE := 22
const _SALT_IDLE := 23
const _SALT_GESTURE := 70
const _SALT_SHIELD := 71
const _SALT_TINT := 24
const _SALT_HAIR := 25
const _SALT_SKIN := 26
const _SALT_WIDTH := 27
const _SALT_LOOK := 0x5A17


## Which of the village's looks citizen [param citizen] wears.
## The place's, whoever holds it (CrowdRules.PLACES): a transfer changes neither the bodies to bake nor the sex, only the rest.
static func variant_of(crowd_seed: int, citizen: int) -> int:
	return mini(int(CrowdPlan.unit(crowd_seed, CrowdRules.place_of(citizen), _SALT_VARIANT) * VARIANTS), VARIANTS - 1)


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


static func width_of(crowd_seed: int, citizen: int) -> float:
	return 1.0 + WIDTH_SPREAD * (2.0 * CrowdPlan.unit(crowd_seed, citizen, _SALT_WIDTH) - 1.0)


## The colours of a citizen, as one number the light bodies' instances carry: dye + 16 * hair + 256 * skin.
## [param guard]: they wear the uniform.
static func colours_of(crowd_seed: int, citizen: int, guard := false) -> int:
	var dye := int(CrowdPlan.unit(crowd_seed, citizen, _SALT_TINT) * (GarmentTint.DYES.size() + 1))
	return ((UNIFORM if guard else (_NOT_UNIFORM if dye == UNIFORM else dye))
			+ 16 * int(CrowdPlan.unit(crowd_seed, citizen, _SALT_HAIR) * HAIRS.size())
			+ 256 * int(CrowdPlan.unit(crowd_seed, citizen, _SALT_SKIN) * SKINS.size()))


## [param look] in the colours [param colours] (colours_of): the same body (shape_hash), so nothing to bake.
static func coloured(look: CharacterAppearance, colours: int) -> CharacterAppearance:
	var out := look.duplicate_appearance()
	for g: Array in out.garments:
		g[1] = GarmentTint.WORN_BY_EACH  # dye_of
	out.skin_tone = clampf(look.skin_tone + SKINS[colours >> 8], 0.0, 1.0)
	# Dark hair goes with dark skin; white hair stays white.
	var step := HAIRS[(colours >> 4) & 15] * (1.0 - 0.8 * smoothstep(0.35, 0.65, look.skin_tone))
	out.hair_eumelanin = clampf(look.hair_eumelanin + step.x, 0.0, 1.0)
	out.hair_pheomelanin = clampf(look.hair_pheomelanin + step.y, 0.0, 1.0)
	return out


## The dye of a citizen's clothes (HumanAppearance.dye).
static func dye_of(crowd_seed: int, citizen: int, guard := false) -> Vector3:
	return GarmentTint.vector(colours_of(crowd_seed, citizen, guard) & 15)


static var _worn: Dictionary = {}  # [look seed, colours] -> CharacterAppearance


## What citizen [param citizen] looks like, whole: for the real people close by (CrowdNear).
static func citizen_look(crowd_seed: int, citizen: int) -> CharacterAppearance:
	var variant := variant_of(crowd_seed, citizen)
	var key := [look_seed(crowd_seed, variant), colours_of(crowd_seed, citizen)]
	if not _worn.has(key):
		if _worn.size() > 400:
			_worn.clear()
		_worn[key] = coloured(appearance(crowd_seed, variant), key[1])
	return _worn[key]


## Whether citizen [param citizen] is dressed for a mine: shoes on, legs covered.
static func fit_for_mine(crowd_seed: int, citizen: int) -> bool:
	var shod := false
	for worn: Array in appearance(crowd_seed, variant_of(crowd_seed, citizen)).garments:
		var garment: Dictionary = CharacterAppearance.catalogue()["garments"][worn[0]]
		if garment["id"] == SHORTS:
			return false
		shod = shod or (garment["zones"] as Array).has("9")
	return shod


## A number 0..1 specific to a citizen, for what must not be in step (the walk's phase).
static func phase_of(crowd_seed: int, citizen: int) -> float:
	return CrowdPlan.unit(crowd_seed, citizen, _SALT_PHASE)


## Which movement citizen [param citizen] makes (an index of CrowdBody.CLIPS): [param walks] 1 walking, 2 running, 0 standing as
## [param activity] has them. [param gust]: how hard the wind blows ahead of the storm (0..1): they shield their faces.
static func clip_of(crowd_seed: int, citizen: int, activity: int, walks: int, gust: float) -> int:
	if walks == 1:
		return 0
	if activity < CrowdPlan.Activity.ALARMED and walks == 0:
		return idle_of(crowd_seed, citizen, activity)
	var draw := CrowdPlan.unit(crowd_seed, citizen, _SALT_GESTURE)
	if activity == CrowdPlan.Activity.FALLEN:
		return 9 if draw < 0.5 else 10
	if activity == CrowdPlan.Activity.HELPING:
		return 11
	var shields := CrowdPlan.unit(crowd_seed, citizen, _SALT_SHIELD) < gust * 0.55
	if walks == 2:
		return 8 if shields else 6
	match activity:
		CrowdPlan.Activity.STARTLED:
			return 2
		CrowdPlan.Activity.FROZEN:
			return 1 if draw < 0.45 else (15 if draw < 0.75 else 14)
		CrowdPlan.Activity.URGING:
			return 12 if draw < 0.55 else 4
	if shields:
		return 7
	if activity == CrowdPlan.Activity.WAITING:
		return 1 if draw < 0.3 else (15 if draw < 0.5 else (13 if draw < 0.75 else (2 if draw < 0.87 else 5)))
	return 15 if draw < 0.3 else (1 if draw < 0.6 else (2 if draw < 0.85 else 5))


## How citizen [param citizen] stands when they do not walk: an index of CrowdBody.CLIPS (1 and up), their own, among
## those that suit what they are doing (CrowdPlan.Activity).
static func idle_of(crowd_seed: int, citizen: int, activity: int) -> int:
	var draw := CrowdPlan.unit(crowd_seed, citizen, _SALT_IDLE)
	if activity == CrowdPlan.Activity.WORKING:
		return 1 if draw < 0.4 else (2 if draw < 0.7 else (3 if draw < 0.85 else 5))
	return 4 if draw < 0.45 else (1 if draw < 0.65 else (2 if draw < 0.82 else 3))
