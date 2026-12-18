@tool
extends RefCounted

## The rules the TurnTable checks an asset against, each with where it comes from. Two kinds, never mixed up:
##   - documented: written in the team's guides (technical-docs) or plainly broken (a map switched on with no
##     texture). Its source says where.
##   - provisional: no standard is written down yet (triangle budgets, texture sizes per asset size, material
##     counts, pivot rules). Its threshold is a first guess for the team to set; it never raises an error and
##     never makes an asset fail.
##
## The team tunes them without code in RULES_FILE (asset_reviews/rules.json): per rule, "enabled", "severity"
## and the rule's own parameters. Pure: no editor (unit-tested).

const INFO := &"info"
const WARNING := &"warning"
const ERROR := &"error"
const SEVERITIES: Array[StringName] = [INFO, WARNING, ERROR]

## Where the team keeps its own settings for these rules (beside the review records, ignored by Godot).
const RULES_FILE := "res://asset_reviews/rules.json"
const DOCS := "technical-docs/docs/creativeConcept/"

## Every rule: id -> {title, severity, provisional, source, explanation, fix, params}.
const DEFAULTS := {
	"missing_texture": {
		"title": "Map switched on with no texture",
		"severity": WARNING, "provisional": false,
		"source": "Godot: the material asks for a map it does not have",
		"explanation": "A normal, AO, height or detail map is enabled in the material but no texture is set: the "
				+ "feature does nothing and costs a shader variant.",
		"fix": "Set the texture, or switch the map off in the material (Blender: unlink the empty node).",
		"params": {},
	},
	"missing_material": {
		"title": "Surface without a material",
		"severity": WARNING, "provisional": false,
		"source": DOCS + "3d_models.md (Principled BSDF on every object)",
		"explanation": "A surface has no material: Godot draws it plain white, whatever the lighting.",
		"fix": "Give the surface a material in Blender (or a shared library one) and re-export.",
		"params": {},
	},
	"unapplied_scale": {
		"title": "Scale not applied",
		"severity": WARNING, "provisional": false,
		"source": DOCS + "3d_models.md, export checklist: \"Apply all transforms\"",
		"explanation": "Nodes keep a scale other than 1: physics shapes, normals and the next edits all inherit it.",
		"fix": "In Blender: Object > Apply > All Transforms, then re-export.",
		"params": {},
	},
	"texture_not_multiple_of_4": {
		"title": "Texture size not a multiple of 4",
		"severity": WARNING, "provisional": false,
		"source": DOCS + "materials.md, validation table: sides a multiple of 4",
		"explanation": "GPU block compression works on 4 x 4 pixel blocks: other sizes are padded or refused.",
		"fix": "Resize the texture to a multiple of 4 on both sides (a power of two is not required).",
		"params": {},
	},
	"lods_missing": {
		"title": "No named levels of detail",
		"severity": WARNING, "provisional": false,
		"source": DOCS + "3d_models.md: 4 LODs named _LOD0 to _LOD3",
		"explanation": "The art guide asks for four levels of detail made in Blender; this model names none.",
		"fix": "Make LOD1 to LOD3 (decimate 0.5 / 0.15-0.2 / 0.05) and name the meshes _LOD0 to _LOD3.",
		"params": {"min_triangles": 500},
	},
	"lods_incomplete": {
		"title": "Levels of detail incomplete",
		"severity": WARNING, "provisional": false,
		"source": DOCS + "3d_models.md: 4 LODs named _LOD0 to _LOD3",
		"explanation": "Some levels of detail are named but not all four.",
		"fix": "Add the missing _LODn meshes.",
		"params": {"levels": 4},
	},
	"lod_ratio": {
		"title": "Level of detail not reduced as the guide says",
		"severity": INFO, "provisional": true,
		"source": DOCS + "3d_models.md: LOD1 ~50 %, LOD2 ~15-20 %, LOD3 ~5 % of LOD0 (tolerance not written down)",
		"explanation": "A level keeps far more triangles than the guide's ratio: it costs without being seen.",
		"fix": "Decimate that level further in Blender.",
		"params": {"ratios": [1.0, 0.5, 0.2, 0.05], "tolerance": 1.5},
	},
	"generate_lods_checked": {
		"title": "Godot generates LODs on import",
		"severity": INFO, "provisional": false,
		"source": DOCS + "3d_models.md: \"uncheck Generate LODs\" (156 of 185 imports have it checked: team to confirm)",
		"explanation": "The guide asks to untick Generate LODs and use the hand-made levels instead.",
		"fix": "Import dock: Meshes > Generate LODs off, then Reimport.",
		"params": {},
	},
	"credit_missing": {
		"title": "No credit file",
		"severity": WARNING, "provisional": false,
		"source": DOCS + "credits.md and CLAUDE.md: a .txt credit beside every asset someone made",
		"explanation": "The model has no credit: the credits check fails on a pull request that adds it.",
		"fix": "Add <name>.txt beside it: \"Discord - <pseudo> - <id>\" or \"<Site> - <author> - <URL> - <licence>\".",
		"params": {},
	},
	"triangles_high": {
		"title": "Many triangles",
		"severity": WARNING, "provisional": true,
		"source": "No triangle budget is written down yet (only garments: about 6 000)",
		"explanation": "The asset's triangle count is above the provisional budget.",
		"fix": "Check that the detail is needed at this size; move small relief into the normal map.",
		"params": {"max_triangles": 150000},
	},
	"texture_oversized": {
		"title": "Textures large for the asset's size",
		"severity": WARNING, "provisional": true,
		"source": "No texture size per asset size is written down (target texel density 1024 px/m for library materials)",
		"explanation": "The largest texture is bigger than the provisional limit for an asset this size: memory and "
				+ "download for detail nobody sees.",
		"fix": "Export the texture smaller (1024 px per metre is the library's density).",
		"params": {"limits": [[1.0, 2048], [10.0, 4096]], "default_limit": 8192},
	},
	"materials_many": {
		"title": "Many materials",
		"severity": INFO, "provisional": true,
		"source": "No material count is written down yet",
		"explanation": "Each material is at least one draw call.",
		"fix": "Merge materials that share a shader into one with a texture atlas, or use shared library materials.",
		"params": {"max_materials": 10},
	},
	"pivot_off_base": {
		"title": "Origin not at the base",
		"severity": INFO, "provisional": true,
		"source": DOCS + "3d_models.md: \"Check origin points\" (no rule says where)",
		"explanation": "The asset's origin is away from the middle of its base: placed on the ground, it floats or "
				+ "sinks, and it turns around an odd point.",
		"fix": "Blender: set the origin at the base centre (or where the guide of its family says: hinge, axle…).",
		"params": {"share_of_size": 0.05, "min_metres": 0.02},
	},
	"size_unusual": {
		"title": "Unusual size",
		"severity": WARNING, "provisional": true,
		"source": "1 unit = 1 m is implied by the docs, not written down",
		"explanation": "The asset is tiny or huge for the game: often a model exported in centimetres or with a "
				+ "scale left over.",
		"fix": "Check the units in Blender (metric, scale 1) and the export scale.",
		"params": {"min_metres": 0.005, "max_metres": 2000.0},
	},
}


## The rules with the team's settings from [param path] laid over the defaults: id -> rule (Dictionary).
## A missing or unreadable file leaves the defaults; an unknown severity is ignored.
static func load_rules(path: String = RULES_FILE) -> Dictionary:
	var overrides: Dictionary = {}
	if FileAccess.file_exists(path):
		var json := JSON.new()  # parse() reports a broken file by its result, without an error in the output
		if json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary:
			overrides = (json.data as Dictionary).get("rules", json.data)
	return merge(overrides)


## The defaults with [param overrides] (id -> {enabled, severity, <params>}) laid over them.
static func merge(overrides: Dictionary) -> Dictionary:
	var rules: Dictionary = {}
	for id: String in DEFAULTS:
		var rule: Dictionary = (DEFAULTS[id] as Dictionary).duplicate(true)
		rule["id"] = id
		rule["enabled"] = true
		var own: Variant = overrides.get(id)
		if own is Dictionary:
			if (own as Dictionary).has("enabled"):
				rule["enabled"] = bool(own["enabled"])
			if StringName(String(own.get("severity", ""))) in SEVERITIES:
				rule["severity"] = StringName(String(own["severity"]))
			for key: String in (rule["params"] as Dictionary):
				if (own as Dictionary).has(key):
					rule["params"][key] = own[key]
		# A provisional rule never fails an asset: at most a warning, whatever the file says.
		if rule["provisional"] and rule["severity"] == ERROR:
			rule["severity"] = WARNING
		rules[id] = rule
	return rules


## The settings file a team starts from: every rule, enabled, at its default severity and parameters.
static func template() -> String:
	var out: Dictionary = {}
	for id: String in DEFAULTS:
		var entry: Dictionary = {"enabled": true, "severity": String(DEFAULTS[id]["severity"])}
		entry.merge(DEFAULTS[id]["params"])
		out[id] = entry
	return JSON.stringify({"rules": out}, "\t")
