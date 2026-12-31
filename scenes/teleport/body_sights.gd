class_name BodySights
extends RefCounted

## The beautiful places of a body, picked by hand: ONE list per body, read by the teleporter
## ([TeleportCatalog]) and by Nova's "Go to…" (NovaPlaces).
##
## A list of { name, note, name_en, note_en, lon, lat, heading_deg (0 north, 90 east), above_m (over the
## ground), pitch_rad (up > 0), hour (local, the best light), land: { lon, lat, heading_deg } }.
## lon / lat / above_m is where the place is LOOKED AT from, often high in the air. `land` is where one
## STANDS to see it: solid ground, dry, clear of trunks and rocks, checked on the game's server. Without
## it the place is stood in at its own lon / lat. When what one sees from there is not what the air shows
## ("from above"), `land` has its own name, note, name_en and note_en.

const FILE_FMT: String = "res://nova/bodies/%s/places.json"
## The body's exported map: its "data_version" is the map the places were picked on.
const MAP_FMT: String = "res://assets/qgis/export/%s_chunks/manifest.json"


## The places of [param body], in the file's order; empty for a body without the file.
static func of(body: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var list: Variant = _parsed(FILE_FMT % body)
	if list is Array:
		for sight: Variant in list:
			if sight is Dictionary:
				out.append(sight)
	return out


## Where one stands to see [param sight]: a Dictionary with its lon, lat and heading_deg.
static func landing(sight: Dictionary) -> Dictionary:
	return sight.get("land", sight)


## The "name" or "note" ([param key]) of [param sight] seen from where one stands, for a player reading
## [param locale]: French as written, the English one (<key>_en) for everybody else when there is one.
static func text(sight: Dictionary, key: String, locale: String) -> String:
	var said: Dictionary = landing(sight) if landing(sight).has(key) else sight
	var written: String = str(said.get(key, ""))
	return written if locale.begins_with("fr") else str(said.get(key + "_en", written))


## Were the places of [param body] picked on the map this process is served? On an older one the relief is
## another and they mean nothing. True while the served map is not known.
static func fit_map(body: String) -> bool:
	var served: String = StreamChannel.version_of(body)
	var map: Variant = _parsed(MAP_FMT % body)
	return served == "" or not map is Dictionary or served == str((map as Dictionary).get("data_version", served))


static func _parsed(path: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
