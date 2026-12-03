@tool
extends RefCounted

## What the TurnTable knows of an asset's validation, wherever it is kept: the statuses (PENDING / VALIDATED /
## TO_FIX / REFUSED) with their label and colour, the fingerprint of the asset's file, and whether the file
## changed since its last decision. The decisions themselves live in the Discord forum of asset reviews, read
## and written through service-social (review_service.gd, review_client.gd): nothing is written into the
## repository for them, and nothing is ever written into the model file.
##
## The repository keeps only the team's settings of the automatic checks, in ROOT/rules.json.
##
## Pure: unit-tested without the forum.

const ROOT := "res://asset_reviews"

const PENDING := &"PENDING"
const VALIDATED := &"VALIDATED"
const TO_FIX := &"TO_FIX"
const REFUSED := &"REFUSED"
## Status, label, colour (the review bar's badge), the forum tags' colours.
const STATUSES := [
	[PENDING, "Pending", Color(0.36, 0.6, 0.95)],
	[VALIDATED, "Validated", Color(0.37, 0.77, 0.47)],
	[TO_FIX, "To fix", Color(0.95, 0.65, 0.2)],
	[REFUSED, "Refused", Color(0.9, 0.35, 0.33)],
]
## What the folder says to a reader who opens it on GitHub.
const README := """# Asset reviews

The validation of the game's 3D assets (Pending, Validated, To fix, Refused) is decided in the Asset
TurnTable (the DyingStar plugin's TurnTable tab in the Godot editor) and kept in the Discord forum of
asset reviews, one post per asset. A pull request that changes a Validated asset is refused
(`.github/workflows/asset-reviews.yml`).

This folder only holds `rules.json`, the team's settings for the automatic checks (thresholds,
severities): a rule marked provisional in the tool has no written standard yet and never makes an
asset fail. Godot does not import this folder and builds do not ship it.
"""


## Whether the model changed since its last decision: [param record]'s fingerprint (the file the decision was
## made on) differs from [param fingerprint]. A record with no decision has nothing to differ from.
static func changed_since_decision(record: Dictionary, fingerprint: String) -> bool:
	return String(record.get("fingerprint", "")) != "" and String(record["fingerprint"]) != fingerprint


## The label and colour of [param status].
static func status_style(status: StringName) -> Array:
	for entry: Array in STATUSES:
		if entry[0] == status:
			return [entry[1], entry[2]]
	return [String(status), Color.WHITE]


## The fingerprint of the file at [param path] (its MD5), "" when it cannot be read.
static func fingerprint_of(path: String) -> String:
	return FileAccess.get_md5(path) if FileAccess.file_exists(path) else ""


## Make the folder with its README and its .gdignore: call before writing rules.json in it.
static func ensure_root(root: String = ROOT) -> void:
	DirAccess.make_dir_recursive_absolute(root)
	for item: Array in [[".gdignore", ""], ["README.md", README]]:
		var path: String = root.path_join(item[0])
		if not FileAccess.file_exists(path):
			var file := FileAccess.open(path, FileAccess.WRITE)
			if file != null:
				file.store_string(item[1])
				file.close()
