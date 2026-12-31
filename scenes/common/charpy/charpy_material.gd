class_name CharpyMaterial
extends RefCounted
## Charpy, layer 2 (materials): what a shared-library material does under a blow, in six numbers.
##
## - density_kg_m3: to estimate the mass of a part from its volume;
## - strength_mpa: the yield strength of a ductile material (past it, it stays bent), the tensile strength at
##   rupture of a brittle one;
## - young_gpa: its stiffness. With the strength it gives the energy a volume gives back without a mark,
##   U = strength^2 / (2 * E) (resilience);
## - fracture_mj_m3: the energy a volume takes between the first dent and the tear (toughness). Left out of
##   a brittle material, it is its elastic energy: glass and concrete break at the first serious blow;
## - brittle: breaks clean (glass, concrete, ceramics) rather than bending (metals, most plastics);
## - mohs: scratch hardness, what scratches what (quartz sand, 7, scratches glass, steel and plastics).
##
## Every material gets them from its FAMILY, the <family> of its id mat_<family>_<what> (FAMILY_PRESET), so
## the whole library works with no data written. A material.json may refine its own with an optional
## "physical" block: {"like": "aluminium"} for another preset, and / or any of the six fields.
## (The block is read here already; the material schema and the Blender exporter will carry it once the
## library's pending pull requests are merged.)
##
## The crash solver (CharpyCrash) reads them: what a body is made of (beside_steel) and what it hits (crush_pa, hollow_pa).
##
## Sources, from the Charpy R&D report (2026-12-07): densities, strengths and hardnesses of steel A36,
## aluminium 6061-T6, annealed glass, concrete, polycarbonate and rubber from Wikipedia (Ultimate tensile
## strength, Polycarbonate, Mohs scale), Young's moduli from Engineering Toolbox. Every toughness is an order
## of magnitude (mean of yield and ultimate strength times elongation at rupture), and the presets marked
## "reference" are textbook values not checked against a source in that report: to calibrate on the bench.

## The six fields, in the order above.
const FIELDS: Array[String] = ["density_kg_m3", "strength_mpa", "young_gpa", "fracture_mj_m3", "brittle", "mohs"]
## Where the shared library lives (one folder per material, its material.json inside).
const LIBRARY_DIR := "res://assets/_universe/_shared/materials"
## The block of a material.json read here.
const BLOCK_KEY := "physical"

## The presets. fracture_mj_m3 -1 = the elastic energy (brittle). "source": "report" (values of the R&D
## report) or "reference" (textbook values, unchecked).
const PRESETS := {
	"steel": {"density_kg_m3": 7800.0, "strength_mpa": 250.0, "young_gpa": 200.0, "fracture_mj_m3": 65.0,
			"brittle": false, "mohs": 4.25, "source": "report"},
	"aluminium": {"density_kg_m3": 2700.0, "strength_mpa": 241.0, "young_gpa": 69.0, "fracture_mj_m3": 30.0,
			"brittle": false, "mohs": 2.75, "source": "report"},  # its hardness: reference
	"glass": {"density_kg_m3": 2530.0, "strength_mpa": 41.0, "young_gpa": 70.0, "fracture_mj_m3": -1.0,
			"brittle": true, "mohs": 5.5, "source": "report"},
	"concrete": {"density_kg_m3": 2700.0, "strength_mpa": 3.5, "young_gpa": 17.0, "fracture_mj_m3": -1.0,
			"brittle": true, "mohs": 5.5, "source": "report"},  # its hardness: reference
	"polycarbonate": {"density_kg_m3": 1210.0, "strength_mpa": 65.0, "young_gpa": 2.2, "fracture_mj_m3": 60.0,
			"brittle": false, "mohs": 2.25, "source": "report"},
	"rubber": {"density_kg_m3": 1100.0, "strength_mpa": 16.0, "young_gpa": 0.05, "fracture_mj_m3": 20.0,
			"brittle": false, "mohs": 1.0, "source": "report"},  # density, toughness, hardness: reference
	"granite": {"density_kg_m3": 2700.0, "strength_mpa": 10.0, "young_gpa": 60.0, "fracture_mj_m3": -1.0,
			"brittle": true, "mohs": 6.0, "source": "reference"},
	"basalt": {"density_kg_m3": 2900.0, "strength_mpa": 14.0, "young_gpa": 70.0, "fracture_mj_m3": -1.0,
			"brittle": true, "mohs": 6.0, "source": "reference"},
	"marble": {"density_kg_m3": 2700.0, "strength_mpa": 8.0, "young_gpa": 50.0, "fracture_mj_m3": -1.0,
			"brittle": true, "mohs": 3.0, "source": "reference"},
	"corundum": {"density_kg_m3": 4000.0, "strength_mpa": 300.0, "young_gpa": 370.0, "fracture_mj_m3": -1.0,
			"brittle": true, "mohs": 9.0, "source": "reference"},
	"pine": {"density_kg_m3": 500.0, "strength_mpa": 40.0, "young_gpa": 9.0, "fracture_mj_m3": 1.0,
			"brittle": false, "mohs": 1.0, "source": "reference"},
	"fiberglass": {"density_kg_m3": 1900.0, "strength_mpa": 200.0, "young_gpa": 25.0, "fracture_mj_m3": 4.0,
			"brittle": false, "mohs": 3.0, "source": "reference"},
	"soft_organic": {"density_kg_m3": 1000.0, "strength_mpa": 0.5, "young_gpa": 0.01, "fracture_mj_m3": -1.0,
			"brittle": true, "mohs": 1.0, "source": "reference"},
	"soil": {"density_kg_m3": 1600.0, "strength_mpa": 0.4, "young_gpa": 0.05, "fracture_mj_m3": 0.02,
			"brittle": false, "mohs": 7.0, "source": "reference"},  # firm loose ground: its strength is what it bears
}

## The preset of each family of the library. "energy" (lamp lenses, level-design gizmos) are polycarbonate
## like a headlight lens; "fabric" is the aluminium mesh; "composite" the blockout placeholders; "ground",
## "gravel", "rock" what a vehicle hits on a planet (terrain is never damaged, but its hardness and
## stiffness share the blow); "sand" and "mud", loose; "lava" its crust, the heat being the environment step's business.
const FAMILY_PRESET := {
	"metal": "steel", "glass": "glass", "concrete": "concrete", "plastic": "polycarbonate", "rubber": "rubber",
	"energy": "polycarbonate", "fabric": "aluminium", "composite": "fiberglass", "rock": "granite",
	"ground": "granite", "gravel": "granite", "lava": "basalt", "stone": "marble", "mineral": "corundum",
	"vegetation": "pine", "organic": "soft_organic", "sand": "soil", "mud": "soil",
}
## The preset of a material whose family is unknown (warned once).
const FALLBACK_PRESET := "steel"
## A brittle material breaks when pulled far sooner than when pressed: about ten times (concrete, rock, glass).
const PRESSED_OVER_PULLED := 10.0
## A hollow body gives way under this share of its material's strength, times how full it is to the power 3/2 (a crushed foam's law,
## Gibson and Ashby). It finds the truck's own crush force: 1.4 t of steel over 20 m3 and a 4 m2 face, 256 kN.
const HOLLOW_SHARE := 0.3
## What the crash solver takes at most of how far a material springs back, and at least of how far it stretches (steel is 1).
const MOST_SPRING := 4.0
const LEAST_STRETCH := 0.07

var id: String = ""
## The preset the values started from, and whether the material.json changed any of them.
var preset: String = ""
var refined: bool = false
var density_kg_m3: float = 0.0
var strength_mpa: float = 0.0
var young_gpa: float = 0.0
var fracture_mj_m3: float = 0.0
var brittle: bool = false
var mohs: float = 0.0

static var _cache: Dictionary = {}  # material id -> CharpyMaterial
static var _warned: Dictionary = {}  # unknown family -> true


## The family of [param material_id]: "metal" for "mat_metal_clamp_dark", "" when it is not mat_<family>_...
static func family_of(material_id: String) -> String:
	var parts := material_id.split("_")
	if parts.size() < 3 or parts[0] != "mat":
		return ""
	return parts[1]


## The values of what [param material] shows: a library material's, plain steel's when it is not one.
static func of(material: Material) -> CharpyMaterial:
	var material_id := SurfaceProbe.id_of_material(material)
	return for_id(material_id) if FAMILY_PRESET.has(family_of(material_id)) else of_family(&"metal")


## The values of a plain material of [param family]; steel's when nothing says the family.
static func of_family(family: StringName) -> CharpyMaterial:
	return for_id("mat_%s_plain" % (family if FAMILY_PRESET.has(String(family)) else &"metal"))


## The values of library material [param material_id]: its family's preset, refined by the "physical" block
## of its material.json when it has one. Cached: read once per material and session.
static func for_id(material_id: String) -> CharpyMaterial:
	var hit: CharpyMaterial = _cache.get(material_id)
	if hit != null:
		return hit
	var block: Dictionary = {}
	var path := "%s/%s/material.json" % [LIBRARY_DIR, material_id]
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if parsed is Dictionary:
			block = (parsed as Dictionary).get(BLOCK_KEY, {}) as Dictionary
	var problems := validate_block(block)
	if not problems.is_empty():
		push_warning("Charpy: %s's \"%s\" block ignored: %s" % [material_id, BLOCK_KEY, "; ".join(problems)])
		block = {}
	var made := from_block(material_id, block)
	_cache[material_id] = made
	return made


## The values of [param material_id] from [param block] (a "physical" block, already valid: see
## validate_block; empty = the family's preset).
static func from_block(material_id: String, block: Dictionary) -> CharpyMaterial:
	var made := CharpyMaterial.new()
	made.id = material_id
	var family := family_of(material_id)
	made.preset = str(block.get("like", FAMILY_PRESET.get(family, "")))
	if made.preset == "":
		made.preset = FALLBACK_PRESET
		if not _warned.has(family):
			_warned[family] = true
			push_warning("Charpy: no preset for the material family \"%s\" (%s): %s" % [family, material_id,
					FALLBACK_PRESET])
	var values: Dictionary = (PRESETS[made.preset] as Dictionary).duplicate()
	for field: String in FIELDS:
		if block.has(field):
			values[field] = block[field]
			made.refined = true
	made.refined = made.refined or block.has("like")
	made.density_kg_m3 = float(values.density_kg_m3)
	made.strength_mpa = float(values.strength_mpa)
	made.young_gpa = float(values.young_gpa)
	made.brittle = bool(values.brittle)
	made.mohs = float(values.mohs)
	made.fracture_mj_m3 = float(values.fracture_mj_m3)
	if made.fracture_mj_m3 < 0.0:
		made.fracture_mj_m3 = made.elastic_mj_m3()
	return made


## What is wrong with a "physical" [param block]: an unknown key (a typo would silently fall back to the
## preset), an unknown preset, a field of the wrong type or a value that is not positive. Empty = valid.
static func validate_block(block: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	for key: Variant in block:
		if key != "like" and not FIELDS.has(str(key)):
			problems.append("unknown key \"%s\"" % key)
	if block.has("like") and not PRESETS.has(str(block.like)):
		problems.append("unknown preset \"%s\" (%s)" % [block.like, ", ".join(PRESETS.keys())])
	for field: String in FIELDS:
		if not block.has(field):
			continue
		var value: Variant = block[field]
		if field == "brittle":
			if typeof(value) != TYPE_BOOL:
				problems.append("brittle must be true or false")
		elif typeof(value) != TYPE_FLOAT and typeof(value) != TYPE_INT:
			problems.append("%s must be a number" % field)
		elif float(value) <= 0.0:
			problems.append("%s must be positive" % field)
	return problems


## The energy a cubic metre gives back without keeping a mark, MJ/m3: strength^2 / (2 * E).
func elastic_mj_m3() -> float:
	return strength_mpa * strength_mpa / (2.0 * young_gpa * 1000.0)


## Toughness over elastic energy: ~400 for mild steel (it dents long before it tears), ~1 for glass.
func toughness_ratio() -> float:
	var elastic := elastic_mj_m3()
	return 0.0 if elastic <= 0.0 else fracture_mj_m3 / elastic


## How far it bends and still springs back, and how far it is pulled before it tears (shares of its length).
func spring() -> float:
	return strength_mpa / (young_gpa * 1000.0)


func stretch() -> float:
	return fracture_mj_m3 / strength_mpa


## What the crash solver needs of a sheet made of it (CharpyFrameSim.Stuff), beside the same one of steel (1): density, strength,
## how far it springs back, how far it stretches; then 1 when it breaks clean.
func beside_steel() -> PackedFloat32Array:
	var steel := of_family(&"metal")
	return PackedFloat32Array([density_kg_m3 / steel.density_kg_m3, strength_mpa / steel.strength_mpa,
			minf(spring() / steel.spring(), MOST_SPRING), maxf(stretch() / steel.stretch(), LEAST_STRETCH), float(brittle)])


## The pressure (Pa) under which a full block of it gives way.
func crush_pa() -> float:
	return strength_mpa * 1.0e6 * (PRESSED_OVER_PULLED if brittle else 1.0)


## The same for a hollow body of it, [param mass] kg in a box of [param volume] m3.
func hollow_pa(mass: float, volume: float) -> float:
	var full := clampf(mass / maxf(volume * density_kg_m3, 1e-6), 0.0, 1.0)
	return crush_pa() * HOLLOW_SHARE * pow(full, 1.5)


## Whether this material scratches [param other] (the harder scratches the softer).
func scratches(other: CharpyMaterial) -> bool:
	return mohs > other.mohs
