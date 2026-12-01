@tool
extends RefCounted

## The validation records of the assets, kept in the repository so the whole team shares them and a decision is
## read in a pull request: one JSON file per asset under ROOT, at the asset's own path
## (res://assets/x/crate.glb -> res://asset_reviews/assets/x/crate.glb.json), its captures beside it in
## <name>.shots/. Godot does not import that folder (.gdignore) and no build ships it (export_presets.cfg).
## Nothing is ever written into the model file.
##
## A record: the asset, its status (PENDING / VALIDATED / TO_FIX / REFUSED), when and by whom it last changed,
## comments, captures, and the history of every decision with the issues seen then and the file's fingerprint;
## a model re-exported after its decision shows as changed since. Lists are written one entry a line, so two
## people adding to the same record merge in git instead of clashing.
##
## Pure: dates, authors and folders are handed in or defaulted, so it is unit-tested in a temporary folder.

const ROOT := "res://asset_reviews"
const RECORD_EXTENSION := ".json"
const SHOTS_SUFFIX := ".shots"
const FORMAT := 1

const PENDING := &"PENDING"
const VALIDATED := &"VALIDATED"
const TO_FIX := &"TO_FIX"
const REFUSED := &"REFUSED"
## Status, label, colour (the review bar's badge).
const STATUSES := [
	[PENDING, "Pending", Color(0.62, 0.64, 0.68)],
	[VALIDATED, "Validated", Color(0.37, 0.77, 0.47)],
	[TO_FIX, "To fix", Color(0.95, 0.65, 0.2)],
	[REFUSED, "Refused", Color(0.9, 0.35, 0.33)],
]
## What the review folder says to a reader who opens it on GitHub.
const README := """# Asset reviews

Validation records of the game's 3D assets, written by the Asset TurnTable (the DyingStar plugin's
TurnTable tab in the Godot editor). One JSON file per asset at the asset's own path, its captures in
`<name>.shots/`. Godot does not import this folder and builds do not ship it.

`rules.json` holds the team's settings for the automatic checks (thresholds, severities): a rule marked
provisional in the tool has no written standard yet and never makes an asset fail.
"""


## Where the record of the asset at [param asset_path] lives.
static func record_path(asset_path: String, root: String = ROOT) -> String:
	return "%s/%s%s" % [root, asset_path.trim_prefix("res://"), RECORD_EXTENSION]


## Where the captures of the asset at [param asset_path] go.
static func shots_dir(asset_path: String, root: String = ROOT) -> String:
	return "%s/%s%s" % [root, asset_path.trim_prefix("res://"), SHOTS_SUFFIX]


## The record of the asset at [param asset_path], or a fresh PENDING one when it has none.
static func load_record(asset_path: String, root: String = ROOT) -> Dictionary:
	var path := record_path(asset_path, root)
	if FileAccess.file_exists(path):
		var json := JSON.new()  # a damaged record reads as a fresh one, without an error in the output
		if json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary:
			return _normalised(json.data, asset_path)
	return _normalised({}, asset_path)


## Record a decision: [param status] by [param author] with [param comment], the [param issues] seen (the quality
## check's list) and the model's [param fingerprint]. Returns the updated record (not yet saved).
static func decide(record: Dictionary, status: StringName, author: String, comment: String, issues: Array,
		fingerprint: String, when: String = "") -> Dictionary:
	var date := when if when != "" else now()
	record["status"] = String(status)
	record["updated"] = date
	record["author"] = author
	record["fingerprint"] = fingerprint
	record["issues"] = issues.map(func(issue: Dictionary) -> Dictionary: return {
			"code": issue["code"], "severity": String(issue["severity"]), "provisional": issue["provisional"],
			"description": issue["description"]})
	(record["history"] as Array).append({"date": date, "author": author, "status": String(status), "comment": comment,
			"fingerprint": fingerprint, "issues": (record["issues"] as Array).map(
					func(issue: Dictionary) -> String: return issue["code"])})
	if comment.strip_edges() != "":
		(record["comments"] as Array).append({"date": date, "author": author, "text": comment.strip_edges()})
	return record


## Add a comment without changing the status.
static func comment(record: Dictionary, author: String, text: String, when: String = "") -> Dictionary:
	if text.strip_edges() != "":
		(record["comments"] as Array).append({"date": when if when != "" else now(), "author": author,
				"text": text.strip_edges()})
	return record


## Note a capture (a file in shots_dir) on the record.
static func add_shot(record: Dictionary, file_name: String, author: String, note: String = "",
		when: String = "") -> Dictionary:
	(record["shots"] as Array).append({"file": file_name, "date": when if when != "" else now(), "author": author,
			"note": note})
	return record


## Whether the model changed since its last decision (its fingerprint differs from the one recorded then).
static func changed_since_decision(record: Dictionary, fingerprint: String) -> bool:
	return String(record.get("fingerprint", "")) != "" and String(record["fingerprint"]) != fingerprint


## Write [param record] to its file (folders made as needed, the folder's README and .gdignore too). OK or the error.
static func save(record: Dictionary, root: String = ROOT) -> Error:
	var path := record_path(String(record["asset"]), root)
	ensure_root(root)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(to_text(record))
	file.close()
	return OK


## The record as text: one key a line, and in every list one entry a line (git merges added lines).
static func to_text(record: Dictionary) -> String:
	var lines: PackedStringArray = ["{"]
	var keys := record.keys()
	for index in keys.size():
		var key: String = keys[index]
		var value: Variant = record[key]
		var comma := "," if index < keys.size() - 1 else ""
		if value is Array and not (value as Array).is_empty():
			lines.append("\t%s: [" % JSON.stringify(key))
			var entries: Array = value
			for entry_index in entries.size():
				lines.append("\t\t%s%s" % [JSON.stringify(entries[entry_index]), "," if entry_index < entries.size() - 1 else ""])
			lines.append("\t]%s" % comma)
		else:
			lines.append("\t%s: %s%s" % [JSON.stringify(key), JSON.stringify(value), comma])
	lines.append("}")
	return "\n".join(lines) + "\n"


## The label and colour of [param status].
static func status_style(status: StringName) -> Array:
	for entry: Array in STATUSES:
		if entry[0] == status:
			return [entry[1], entry[2]]
	return [String(status), Color.WHITE]


## Now, as records write dates (local time, to the second).
static func now() -> String:
	return Time.get_datetime_string_from_system(false, true)


## The fingerprint of the file at [param path] (its MD5), "" when it cannot be read.
static func fingerprint_of(path: String) -> String:
	return FileAccess.get_md5(path) if FileAccess.file_exists(path) else ""


static func _normalised(record: Dictionary, asset_path: String) -> Dictionary:
	var out := {
		"format": FORMAT,
		"asset": asset_path,
		"name": asset_path.get_file().get_basename(),
		"status": String(PENDING),
		"updated": "",
		"author": "",
		"fingerprint": "",
		"issues": [],
		"comments": [],
		"shots": [],
		"history": [],
	}
	for key: String in out:
		if record.has(key) and typeof(record[key]) == typeof(out[key]):
			out[key] = record[key]
	out["asset"] = asset_path
	return out


## Make the review folder with its README and its .gdignore: call before writing anything in it (a capture
## written first would be imported by Godot as a texture).
static func ensure_root(root: String = ROOT) -> void:
	DirAccess.make_dir_recursive_absolute(root)
	for item: Array in [[".gdignore", ""], ["README.md", README]]:
		var path: String = root.path_join(item[0])
		if not FileAccess.file_exists(path):
			var file := FileAccess.open(path, FileAccess.WRITE)
			if file != null:
				file.store_string(item[1])
				file.close()
