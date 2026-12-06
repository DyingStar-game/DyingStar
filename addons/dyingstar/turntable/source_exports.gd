@tool
extends RefCounted

## The models of the team's Nextcloud not in the game yet, and their export: the TurnTable list's "To import" kind.
##
## The models' Blender sources live in 3D-Assets on the Nextcloud, which mirrors res://assets/:
## 3D-Assets/x/crate.blend is the source of res://assets/x/crate.glb. A source whose model is not in the game yet is
## listed, but for the drafts (under _wip/), the third-party packs (under _third_party/) and the kits (a file whose
## name ends with _kit holds several models worked on together; each of them is saved in a file of its own to be
## exported). One click exports it: Blender runs without a window on the source
## (tools/blender_scripts/export_model_for_game.py, the add-on's own export), never saving it, writes the .glb at its
## mirrored place and the credit beside it, and leaves what happened in a small JSON file.
##
## Pure but for the folder walk and the files: unit-tested without the Nextcloud or Blender.

## The drafts' folder at the top of the sources: nothing under it has a place in the game.
const DRAFTS := "_wip"
## The third-party packs' folder at the top of the sources (the animation library's own .blend files): kept as
## they came, never imported as models.
const THIRD_PARTY := "_third_party"
## The folders at the top of the sources that are never walked nor listed.
const NOT_WALKED: PackedStringArray = [DRAFTS, THIRD_PARTY]
## How a kit's file name ends.
const KIT_SUFFIX := "_kit"
## Folders of the sources that hold tools, not models of the game: listed with a warning, never imported. The
## reference body the garments are fitted on (technical-docs, creativeConcept/garments.md, names this folder).
const NOT_MODELS: PackedStringArray = ["_universe/characters/humanoids/model/"]
## The game's models, mirrored by the sources' folder.
const ASSETS := "res://assets/"
## What Blender runs.
const SCRIPT := "res://tools/blender_scripts/export_model_for_game.py"
## Where Blender leaves what happened, and the credit lines given in the credit window for a model the source says
## nothing about. Under .godot/, never committed.
const RESULT_FILE := "res://.godot/dyingstar/source_export_result.json"
const CREDIT_FILE := "res://.godot/dyingstar/source_export_credit.txt"

## A file name of the art guide: lowercase words and numbers joined by underscores, a dot only inside a number
## (habitat_12x2.6). No space, no capital, no hyphen, no version suffix (crate.002). The add-on's model_export._TIDY_NAME.
static var _tidy := RegEx.create_from_string("^[a-z0-9]+(?:(?:_|(?<=\\d)\\.(?=\\d))[a-z0-9]+)*$")


## Whether [param name] (a file name without its extension) is one the game names its models by.
static func is_tidy(name: String) -> bool:
	return _tidy.search(name) != null


## The sources' models not in the game yet, sorted by path. [param relative_blends]: the .blend files of the sources'
## folder, as paths relative to it with forward slashes; [param exists] tells whether a res:// file exists. Each entry:
## {"source": the relative path, "path": the res:// .glb it gives, "name": the file name, "problem": why it cannot be
## exported as it is, "" when it can}.
static func pending(relative_blends: PackedStringArray, exists: Callable) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	for relative in relative_blends:
		var parts := relative.split("/")
		var stem := relative.get_file().get_basename()
		if parts[0] in NOT_WALKED or stem.to_lower().ends_with(KIT_SUFFIX) or relative.get_extension().to_lower() != "blend":
			continue
		var target := ASSETS + relative.get_basename() + ".glb"
		if exists.call(target):
			continue
		var problem := ""
		for part in parts.slice(0, parts.size() - 1):
			if not is_tidy(part) and not part.begins_with("_"):
				problem = "folder \"%s\" is not a name of the game (lowercase, underscores): rename it on the Nextcloud" % part
		if not is_tidy(stem):
			problem = "\"%s\" is not a name of the game (lowercase, underscores, no version suffix): rename the file on " \
					% stem + "the Nextcloud"
		if Array(NOT_MODELS).any(func(folder: String) -> bool: return relative.begins_with(folder)):
			problem = "a tool, not a model of the game (the garments' reference body): it stays on the Nextcloud"
		found.append({"source": relative, "path": target, "name": relative.get_file(), "problem": problem})
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a["source"]) < String(b["source"]))
	return found


## The .blend files under [param folder] (a path on the disk), relative to it with forward slashes. NOT_WALKED
## and the hidden folders (.sync, .trash…) are not walked.
static func blends_under(folder: String, relative := "") -> PackedStringArray:
	var found: PackedStringArray = []
	var here := folder.path_join(relative) if relative != "" else folder
	for file in DirAccess.get_files_at(here):
		if file.get_extension().to_lower() == "blend":
			found.append(relative.path_join(file) if relative != "" else file)
	for sub in DirAccess.get_directories_at(here):
		if sub.begins_with(".") or (relative == "" and sub in NOT_WALKED):
			continue
		found.append_array(blends_under(folder, relative.path_join(sub) if relative != "" else sub))
	return found


## What Blender is started with to export [param source] (relative to [param sources], a path on the disk) into the
## project at [param project] (a path on the disk); with [param with_credit], the credit lines of CREDIT_FILE are given.
static func arguments(project: String, sources: String, source: String, with_credit: bool) -> PackedStringArray:
	var given: PackedStringArray = ["-b", "--factory-startup", sources.path_join(source),
			"--python", _disk(project, SCRIPT), "--", project, sources, _disk(project, RESULT_FILE)]
	if with_credit:
		given.append(_disk(project, CREDIT_FILE))
	return given


## What Blender left in [param text] (RESULT_FILE's): {"ok", "needs_credit", "path", "message"}, {} when unreadable.
static func read_result(text: String) -> Dictionary:
	var json := JSON.new()  # parse() says a malformed text by its result; JSON.parse_string() logs an error
	if json.parse(text) != OK or not json.data is Dictionary:
		return {}
	var said: Dictionary = json.data
	return {"ok": bool(said.get("ok", false)), "needs_credit": bool(said.get("needs_credit", false)),
			"path": String(said.get("path", "")), "message": String(said.get("message", ""))}


static func _disk(project: String, res_path: String) -> String:
	return project.path_join(res_path.trim_prefix("res://"))
