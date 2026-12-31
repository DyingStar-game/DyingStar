extends RefCounted
## The name of a citizen of a village's crowd: the one they give when asked, drawn from the village's seed and their number.
## The NPC client draws the same one (services/npc, client/citizen.rs), so the lists, their order and the draw must stay
## the same on both sides: test_citizen_name.gd and the Rust test hold the same names. Used by path (no class_name).

const FEMALE: PackedStringArray = [
	"Aïcha", "Maria", "Lena", "Priya", "Yuki", "Amara", "Sofia", "Nadia", "Ingrid", "Chen", "Fatou", "Elena", "Mei",
	"Zoé", "Ruth", "Camila", "Anya", "Leila", "Hana", "Ines", "Tamar", "Noor", "Greta", "Ximena",
]
const MALE: PackedStringArray = [
	"Karim", "Tomás", "Jonas", "Ravi", "Kenji", "Moussa", "Luca", "Omar", "Bjorn", "Wei", "Idris", "Mateo", "Hiro",
	"Yann", "Samuel", "Diego", "Ivan", "Tariq", "Jin", "Noé", "Ezra", "Amir", "Lars", "Emeka",
]
const FAMILY: PackedStringArray = [
	"Okafor", "Silva", "Novak", "Sharma", "Tanaka", "Diallo", "Rossi", "Haddad", "Larsen", "Zhou", "Traoré", "Moreno",
	"Sato", "Dupont", "Cohen", "Reyes", "Volkov", "Nasser", "Park", "Lemaire", "Mizrahi", "Ahmadi", "Berg", "Mbeki",
]


static func of(village_seed: int, citizen: int, female: bool) -> String:
	var given := FEMALE if female else MALE
	return "%s %s" % [given[_pick(village_seed, citizen, "first", given.size())],
			FAMILY[_pick(village_seed, citizen, "family", FAMILY.size())]]


## The high bits of FNV-1a (64 bits, wrapping as GDScript's integers do) over the parts, each followed by a 0 byte.
static func _pick(village_seed: int, citizen: int, salt: String, among: int) -> int:
	var h := -3750763034362895579  # 0xcbf29ce484222325
	for part: String in ["citizen", str(village_seed), str(citizen), salt]:
		var bytes := part.to_utf8_buffer()
		bytes.append(0)
		for b in bytes:
			h = (h ^ b) * 0x100000001b3
	return ((h >> 32) & 0xffffffff) % among
