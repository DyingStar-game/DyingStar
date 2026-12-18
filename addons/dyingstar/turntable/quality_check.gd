@tool
extends RefCounted

## The TurnTable's automatic check: an asset's report (asset_report.gd) read against the rules
## (quality_rules.gd), giving its issues. Each issue says how serious it is, what is wrong, why it matters, how to
## fix it, which rule found it and whether that rule is only provisional.
##
## The verdict counts documented rules only: a provisional rule (no standard written down yet) informs, it never
## makes an asset fail. Pure: the facts the editor knows about the file (credit, import settings) are handed in.

const Rules := preload("res://addons/dyingstar/turntable/quality_rules.gd")


## The issues of the asset described by [param report], against [param rules] (Rules.load_rules()).
## [param facts]: what the report cannot know — {"needs_credit": bool, "credit": String,
## "generate_lods": bool (null when not an imported model)}.
static func check(report: Dictionary, rules: Dictionary, facts: Dictionary = {}) -> Array:
	var issues: Array = []
	if report.is_empty():
		return issues
	var geometry: Dictionary = report["geometry"]
	var size: Vector3 = geometry["size"]
	var largest := maxf(size.x, maxf(size.y, size.z))
	_textures(report, rules, largest, issues)
	_materials(report, rules, issues)
	_transforms(report, rules, issues)
	_levels(report, rules, facts, issues)
	_budgets(report, rules, largest, issues)
	if facts.get("needs_credit", false) and String(facts.get("credit", "")) == "":
		_add(issues, rules, "credit_missing", "The model has no credit file beside it.")
	issues.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return Rules.SEVERITIES.find(a["severity"]) > Rules.SEVERITIES.find(b["severity"]))
	return issues


## Counts for a line of summary: documented errors and warnings (they make the verdict), provisional notes.
static func summary(issues: Array) -> Dictionary:
	var out := {"errors": 0, "warnings": 0, "infos": 0, "provisional": 0}
	for issue: Dictionary in issues:
		if issue["provisional"]:
			out["provisional"] += 1
		elif issue["severity"] == Rules.ERROR:
			out["errors"] += 1
		elif issue["severity"] == Rules.WARNING:
			out["warnings"] += 1
		else:
			out["infos"] += 1
	return out


static func _textures(report: Dictionary, rules: Dictionary, largest: float, issues: Array) -> void:
	var missing: PackedStringArray = []
	var odd: PackedStringArray = []
	var biggest := 0
	var biggest_name := ""
	for texture: Dictionary in report["textures"]:
		if texture["missing"]:
			missing.append(", ".join(PackedStringArray(texture["uses"])))
			continue
		var size: Vector2i = texture["size"]
		if size.x % 4 != 0 or size.y % 4 != 0:
			odd.append("%s (%d × %d)" % [texture["name"], size.x, size.y])
		if maxi(size.x, size.y) > biggest:
			biggest = maxi(size.x, size.y)
			biggest_name = texture["name"]
	if not missing.is_empty():
		_add(issues, rules, "missing_texture", "Empty: %s." % "; ".join(missing))
	if not odd.is_empty():
		_add(issues, rules, "texture_not_multiple_of_4", "%s." % ", ".join(odd))
	var rule: Dictionary = rules.get("texture_oversized", {})
	if biggest > 0 and not rule.is_empty():
		var limit := int(rule["params"]["default_limit"])
		for step: Array in rule["params"]["limits"]:
			if largest < float(step[0]):
				limit = int(step[1])
				break
		if biggest > limit:
			_add(issues, rules, "texture_oversized", "%s is %d px for an asset %.2f m across (limit %d px)." % [
					biggest_name, biggest, largest, limit])


static func _materials(report: Dictionary, rules: Dictionary, issues: Array) -> void:
	var bare := 0
	for mesh: Dictionary in report["meshes"]:
		for used: String in mesh.get("materials", []):
			if used == "":
				bare += 1
	if bare > 0:
		_add(issues, rules, "missing_material", "%d surface(s) without a material." % bare)
	var count: int = (report["materials"] as Array).size()
	var rule: Dictionary = rules.get("materials_many", {})
	if not rule.is_empty() and count > int(rule["params"]["max_materials"]):
		_add(issues, rules, "materials_many", "%d materials (provisional limit %d)." % [count,
				int(rule["params"]["max_materials"])])


static func _transforms(report: Dictionary, rules: Dictionary, issues: Array) -> void:
	var geometry: Dictionary = report["geometry"]
	var odd: Array = geometry["odd_scales"]
	var root_scale: Vector3 = geometry["root_scale"]
	if not odd.is_empty() or not root_scale.is_equal_approx(Vector3.ONE):
		var names := PackedStringArray(odd.map(func(entry: Dictionary) -> String: return entry["node"]))
		_add(issues, rules, "unapplied_scale", "%d node(s) not at scale 1%s." % [odd.size() + int(
				not root_scale.is_equal_approx(Vector3.ONE)), (": " + ", ".join(names.slice(0, 5))) if not names.is_empty() else ""])
	var rule: Dictionary = rules.get("pivot_off_base", {})
	var size: Vector3 = geometry["size"]
	var offset: Vector3 = geometry["pivot_offset"]
	if not rule.is_empty():
		var allowed := maxf(size.length() * float(rule["params"]["share_of_size"]), float(rule["params"]["min_metres"]))
		if offset.length() > allowed:
			_add(issues, rules, "pivot_off_base", "Origin %.3f m from the base centre (%.3f, %.3f, %.3f)." % [
					offset.length(), offset.x, offset.y, offset.z])
	var size_rule: Dictionary = rules.get("size_unusual", {})
	var largest := maxf(size.x, maxf(size.y, size.z))
	if not size_rule.is_empty() and (largest < float(size_rule["params"]["min_metres"])
			or largest > float(size_rule["params"]["max_metres"])):
		_add(issues, rules, "size_unusual", "%s m across." % String.num(largest, 4))


static func _levels(report: Dictionary, rules: Dictionary, facts: Dictionary, issues: Array) -> void:
	var lods: Dictionary = report["lods"]
	var triangles := int(report["geometry"]["triangles"])
	var missing_rule: Dictionary = rules.get("lods_missing", {})
	if lods.is_empty():
		if not missing_rule.is_empty() and triangles >= int(missing_rule["params"]["min_triangles"]):
			_add(issues, rules, "lods_missing", "%d triangles and no _LOD0…_LOD3 mesh." % triangles)
	else:
		var wanted := int(rules.get("lods_incomplete", {}).get("params", {}).get("levels", 4))
		var absent: PackedStringArray = []
		for level in wanted:
			if not lods.has(level):
				absent.append("_LOD%d" % level)
		if not absent.is_empty():
			_add(issues, rules, "lods_incomplete", "Missing: %s." % ", ".join(absent))
		var ratio_rule: Dictionary = rules.get("lod_ratio", {})
		if not ratio_rule.is_empty() and lods.has(0) and int(lods[0]) > 0:
			var ratios: Array = ratio_rule["params"]["ratios"]
			var heavy: PackedStringArray = []
			for level: int in lods.keys():
				if level <= 0 or level >= ratios.size():
					continue
				var share := float(lods[level]) / float(lods[0])
				if share > float(ratios[level]) * float(ratio_rule["params"]["tolerance"]):
					heavy.append("LOD%d keeps %d %% (guide ~%d %%)" % [level, roundi(share * 100.0),
							roundi(float(ratios[level]) * 100.0)])
			if not heavy.is_empty():
				_add(issues, rules, "lod_ratio", "%s." % "; ".join(heavy))
	if facts.get("generate_lods") == true:
		_add(issues, rules, "generate_lods_checked", "Meshes > Generate LODs is on in this model's import settings.")


static func _budgets(report: Dictionary, rules: Dictionary, _largest: float, issues: Array) -> void:
	var rule: Dictionary = rules.get("triangles_high", {})
	var triangles := int(report["geometry"]["triangles"])
	if not rule.is_empty() and triangles > int(rule["params"]["max_triangles"]):
		_add(issues, rules, "triangles_high", "%d triangles (provisional budget %d)." % [triangles,
				int(rule["params"]["max_triangles"])])


static func _add(issues: Array, rules: Dictionary, id: String, description: String) -> void:
	var rule: Dictionary = rules.get(id, {})
	if rule.is_empty() or not rule["enabled"]:
		return
	issues.append({
		"code": id,
		"severity": rule["severity"],
		"provisional": rule["provisional"],
		"title": rule["title"],
		"description": description,
		"explanation": rule["explanation"],
		"fix": rule["fix"],
		"source": rule["source"],
	})
