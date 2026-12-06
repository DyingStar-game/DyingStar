@tool
extends RefCounted

## An asset's credit, as the TurnTable shows and edits it: the .txt of the asset's name beside it, one line per
## author (CLAUDE.md, tools/generate_credits.py, which builds the main menu's Credits from them):
##     Discord - <pseudo> - <numeric Discord id>          a community member (under the project's asset licence)
##     <Site> - <author> - <URL> - <licence>              a third-party source
##     Unknown                                            a work whose author is lost
## A material's manifest or a library's licence file credits too (asset_catalog.credit_source); the TurnTable shows
## them and leaves them alone.
##
## Pure but for read() and write(), so the grammar is unit-tested.

const Catalog := preload("res://addons/dyingstar/asset_library/asset_catalog.gd")

## Where an asset stands.
const NOT_ASKED := &"not_asked"   ## a scene, or a file outside res://assets/: its credits are its models'
const MISSING := &"missing"       ## a file that needs a credit and has none
const CREDITED := &"credited"     ## a credit file of its own, every line well formed
const MALFORMED := &"malformed"   ## a credit file of its own with a line in none of the forms
const ELSEWHERE := &"elsewhere"   ## credited by a material's manifest or a library's licence

const UNKNOWN := "Unknown"

static var _member := RegEx.create_from_string("^Discord - (.+?) - (\\S+)$")
static var _third_party := RegEx.create_from_string("^(.+?) - (.+?) - (https?://\\S+) - (.+)$")


## Where [param asset] stands: {state, file (the credit's res:// path, "" with none), authors (names),
## problem (the first malformed line, "" without)}. [param files_in] lists a folder (Catalog.credit_source);
## [param read_text] reads a file's text.
static func status_of(asset: String, files_in: Callable, read_text: Callable) -> Dictionary:
	var out := {"state": NOT_ASKED, "file": "", "authors": PackedStringArray(), "problem": ""}
	# A library material is credited by its manifest, though the credits check asks nothing of a .tres.
	var manifest := _manifest_beside(asset, files_in)
	if manifest == "" and not Catalog.needs_credit(asset):
		return out
	var file := manifest if manifest != "" else Catalog.credit_source(asset, files_in)
	out["file"] = file
	if file == "":
		out["state"] = MISSING
	elif file.get_file() == Catalog.MATERIAL_MANIFEST:
		# The author of a library material, written by the Blender add-on as a credit line; an older manifest
		# holds a bare name, shown as it is.
		out["state"] = ELSEWHERE
		var line := manifest_author(read_text.call(file))
		out["authors"] = authors_of(line)
		if (out["authors"] as PackedStringArray).is_empty() and line != "":
			out["authors"] = PackedStringArray([line])
		out["problem"] = check_line(line)
	elif file.get_extension().to_lower() != "txt" or file.get_file().to_lower() in Catalog.LIBRARY_LICENCES:
		out["state"] = ELSEWHERE
	else:
		var text: String = read_text.call(file)
		out["authors"] = authors_of(text)
		out["problem"] = first_problem(text)
		out["state"] = MALFORMED if out["problem"] != "" else CREDITED
	return out


## The credit mark of a library material, from its [param status] (status_of): &"ok" (an author in a credit form),
## &"fix" (a name in none, from an older manifest), &"missing" (no author), &"" for a material outside the library,
## which nothing credits and the credits check asks nothing of.
static func material_mark(status: Dictionary) -> StringName:
	if String(status.get("file", "")).get_file() != Catalog.MATERIAL_MANIFEST:
		return &""
	if (status.get("authors", PackedStringArray()) as PackedStringArray).is_empty():
		return &"missing"
	return &"fix" if String(status.get("problem", "")) != "" else &"ok"


## The author of a library material's manifest ([param text], its JSON), "" when it names none.
static func manifest_author(text: String) -> String:
	var manifest: Variant = JSON.parse_string(text) if text != "" else null
	if not manifest is Dictionary:
		return ""
	return String((manifest as Dictionary).get("author", "")).strip_edges()


## The manifest of the library material [param asset] (a material file in a folder holding a material.json), "" for
## anything else.
static func _manifest_beside(asset: String, files_in: Callable) -> String:
	if asset.get_extension().to_lower() not in ["tres", "res", "material"]:
		return ""
	var folder := asset.get_base_dir()
	var names: PackedStringArray = files_in.call(folder)
	return folder.path_join(Catalog.MATERIAL_MANIFEST) if Catalog.MATERIAL_MANIFEST in names else ""


## Why [param line] is not a credit line, "" when it is one (an empty line says nothing and is fine).
static func check_line(line: String) -> String:
	var text := line.strip_edges().trim_prefix("﻿")
	if text == "" or text == UNKNOWN:
		return ""
	var member := _member.search(text)
	if member != null:
		return "" if member.get_string(2).is_valid_int() else \
				"the Discord id is the long number (Discord: Developer Mode, right click the name, Copy User ID), not \"%s\"" \
				% member.get_string(2)
	if _third_party.search(text) != null:
		return ""
	return "not in a credit form: \"Discord - pseudo - id\", \"Site - author - URL - licence\" or \"Unknown\""


## The first malformed line of [param text] as "line N: why", "" when every line is a credit line.
static func first_problem(text: String) -> String:
	var lines := text.split("\n")
	for index in lines.size():
		var why := check_line(lines[index])
		if why != "":
			return "line %d: %s" % [index + 1, why]
	return ""


## The authors' names in [param text]: the pseudo of a member, the author of a source, "Unknown".
static func authors_of(text: String) -> PackedStringArray:
	var names: PackedStringArray = []
	for line in text.split("\n"):
		var text_line := line.strip_edges().trim_prefix("﻿")
		var member := _member.search(text_line)
		var source := _third_party.search(text_line) if member == null else null
		var name := member.get_string(1) if member != null else (source.get_string(2) if source != null \
				else (UNKNOWN if text_line == UNKNOWN else ""))
		if name != "" and not name in names:
			names.append(name)
	return names


## The kinds of a credit line, as the credit window offers them.
const MEMBER := &"member"
const SOURCE := &"source"
const LOST := &"lost"
const OTHER := &"other"  ## a line in none of the forms, kept as it is to be fixed
## Sites and licences the credit window offers (any other may be typed).
const SITES: PackedStringArray = ["Sketchfab", "Freesound", "Poly Haven", "ambientCG", "OpenGameArt", "itch.io",
		"Kenney", "Mixamo"]
const LICENCES: PackedStringArray = ["CC0 1.0", "CC BY 4.0", "CC BY-SA 4.0", "CC BY-NC 4.0", "CC BY-NC-SA 4.0",
		"MIT", "Royalty-free (see the page)"]


## Every credit of the project, rebuilt from the credit files by tools/generate_credits.py: the authors already
## known, offered while a credit is written.
const CREDITS_LIST := "res://assets/credits.json"


## The authors already credited in [param credits_text] (CREDITS_LIST's text): {members: [{pseudo, id}] one per
## Discord id, sources: [{site, author, licence}] one per site and author, sites, licences} (SITES and LICENCES
## first), each sorted by name. Empty lists when the text is not a credits list.
static func known_authors(credits_text: String) -> Dictionary:
	var members := {}
	var sources := {}
	var sites: PackedStringArray = SITES.duplicate()
	var licences: PackedStringArray = LICENCES.duplicate()
	var data: Variant = JSON.parse_string(credits_text) if credits_text != "" else null
	if data is Dictionary:
		for list: Variant in (data as Dictionary).values():
			for credit: Variant in (list if list is Array else []):
				if not credit is Dictionary:
					continue
				var source := String(credit.get("source", ""))
				var author := String(credit.get("author", ""))
				if source == "Discord" and String(credit.get("id", "")).is_valid_int():
					if not members.has(credit["id"]):
						members[credit["id"]] = {"pseudo": author, "id": String(credit["id"])}
				elif source != "" and source != UNKNOWN and author != "":
					var licence := String(credit.get("license", ""))
					sources["%s|%s" % [source, author]] = {"site": source, "author": author, "licence": licence}
					if not source in sites:
						sites.append(source)
					if licence != "" and not licence in licences:
						licences.append(licence)
	var by_name := func(key: String) -> Callable:
		return func(a: Dictionary, b: Dictionary) -> bool: return String(a[key]).nocasecmp_to(String(b[key])) < 0
	var member_list := members.values()
	member_list.sort_custom(by_name.call("pseudo"))
	var source_list := sources.values()
	source_list.sort_custom(by_name.call("author"))
	return {"members": member_list, "sources": source_list, "sites": sites, "licences": licences}


## [param line] split into its kind and fields: {kind, pseudo, id} for a member, {kind, site, author, url, licence}
## for a source, {kind} for Unknown, {kind: OTHER, text} for anything else; {} for an empty line.
static func parse_line(line: String) -> Dictionary:
	var text := line.strip_edges().trim_prefix("﻿")
	if text == "":
		return {}
	if text == UNKNOWN:
		return {"kind": LOST}
	var member := _member.search(text)
	if member != null:
		return {"kind": MEMBER, "pseudo": member.get_string(1), "id": member.get_string(2)}
	var source := _third_party.search(text)
	if source != null:
		return {"kind": SOURCE, "site": source.get_string(1), "author": source.get_string(2),
				"url": source.get_string(3), "licence": source.get_string(4)}
	return {"kind": OTHER, "text": text}


## The line of [param fields] (parse_line's form).
static func line_of(fields: Dictionary) -> String:
	match fields.get("kind"):
		MEMBER:
			return member_line(fields.get("pseudo", ""), fields.get("id", ""))
		SOURCE:
			return source_line(fields.get("site", ""), fields.get("author", ""), fields.get("url", ""),
					fields.get("licence", ""))
		LOST:
			return UNKNOWN
	return String(fields.get("text", "")).strip_edges()


## A community member's line.
static func member_line(pseudo: String, discord_id: String) -> String:
	return "Discord - %s - %s" % [pseudo.strip_edges(), discord_id.strip_edges()]


## A third-party source's line.
static func source_line(site: String, author: String, url: String, licence: String) -> String:
	return "%s - %s - %s - %s" % [site.strip_edges(), author.strip_edges(), url.strip_edges(), licence.strip_edges()]


## The credit file to edit for [param status] (status_of) of [param asset]: its own .txt when it has one (that of
## a set of files <prefix>_* included), else <name>.txt beside it.
static func file_to_edit(asset: String, status: Dictionary) -> String:
	return String(status["file"]) if status["state"] in [CREDITED, MALFORMED] else asset.get_basename() + ".txt"


## The text of the credit file [param file], "" when there is none.
static func read(file: String) -> String:
	return FileAccess.get_file_as_string(file) if FileAccess.file_exists(file) else ""


## Write [param text] to the credit file [param file]: its lines trimmed, empty ones dropped, one line feed after
## each. OK or the error.
static func write(file_path: String, text: String) -> Error:
	var lines: PackedStringArray = []
	for line in text.split("\n"):
		if line.strip_edges() != "":
			lines.append(line.strip_edges())
	var file := FileAccess.open(file_path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string("\n".join(lines) + "\n")
	file.close()
	return OK
