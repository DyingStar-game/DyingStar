@tool
extends RefCounted

## The asset reviews as service-social keeps them, in the Discord forum of asset reviews (one post per asset, its
## status the post's tag): the addresses, the bodies the TurnTable sends, the answers turned into the record the
## review bar shows, and the reviewer's sign-in by a code confirmed in the browser (OAuth 2.0 device authorization
## grant: the editor keeps no secret).
##
## The sign-in is to the tools realm (DEFAULT_REALM_URL: the contributors' Keycloak, Discord login), never to the
## players' accounts: the refresh token the editor keeps on disk opens nothing of the game, every game service
## refuses its issuer, and service-social takes it on the asset reviews' writing only.
##
## Where every asset stands (the list) is open to anyone. What was said of one (the history: the decisions, the
## comments, the team's messages in Discord) takes an account of that realm with VIEWER_ROLE or REVIEWER_ROLE;
## writing takes REVIEWER_ROLE. The network itself is
## review_client.gd's: everything here is pure, so it is unit-tested without the service.

const Store := preload("res://addons/dyingstar/turntable/review_store.gd")
const Catalog := preload("res://addons/dyingstar/asset_library/asset_catalog.gd")

## Editor settings that point the TurnTable elsewhere (a local stack); preprod when left empty.
const SERVICE_URL_SETTING := "dyingstar/turntable/review_service_url"
const DEFAULT_SERVICE_URL := "https://services-preprod.dyingstar-game.space/social"
const REALM_URL_SETTING := "dyingstar/turntable/accounts_realm_url"
const DEFAULT_REALM_URL := "https://auth.dev.dyingstar-game.space/realms/dyingstar-tools"
## The tools realm's client of the editor: public, sign-in by code.
const CLIENT_ID := "dyingstar-editor"
## The account role that may write a decision (and read the history).
const REVIEWER_ROLE := "asset-reviewer"
## The account role that may read an asset's history without writing.
const VIEWER_ROLE := "asset-viewer"
## What the service takes in one message.
const CAPTURES_MAX := 4
const AUTHORS_MAX := 5
const COMMENT_MAX := 1500
const ISSUES_MAX := 30
const ISSUE_CODE_MAX := 60
const ISSUE_DESCRIPTION_MAX := 300
## The model files a scene's authors are read from.
const MODEL_EXTENSIONS: PackedStringArray = ["glb", "gltf", "fbx", "obj", "blend"]

const DEVICE_GRANT := "urn:ietf:params:oauth:grant-type:device_code"


static func list_url(base: String) -> String:
	return base.trim_suffix("/") + "/api/asset-reviews"


static func history_url(base: String, asset: String) -> String:
	return list_url(base) + "/history?asset=" + asset.uri_encode()


static func device_url(realm: String) -> String:
	return realm.trim_suffix("/") + "/protocol/openid-connect/auth/device"


static func token_url(realm: String) -> String:
	return realm.trim_suffix("/") + "/protocol/openid-connect/token"


static func revoke_url(realm: String) -> String:
	return realm.trim_suffix("/") + "/protocol/openid-connect/revoke"


## The form that asks the accounts for a code to confirm in the browser.
static func device_body() -> String:
	return "client_id=%s&scope=openid" % CLIENT_ID


## The form that asks whether the code of [param device_code] was confirmed.
static func poll_body(device_code: String) -> String:
	return "grant_type=%s&device_code=%s&client_id=%s" % [DEVICE_GRANT.uri_encode(), device_code.uri_encode(), CLIENT_ID]


## The form that trades [param refresh_token] for a fresh access token.
static func refresh_body(refresh_token: String) -> String:
	return "grant_type=refresh_token&refresh_token=%s&client_id=%s" % [refresh_token.uri_encode(), CLIENT_ID]


## The form that ends the sign-in of [param refresh_token] at the accounts (its session), not only here.
static func revoke_body(refresh_token: String) -> String:
	return "token=%s&token_type_hint=refresh_token&client_id=%s" % [refresh_token.uri_encode(), CLIENT_ID]


## Where a sign-in by code stands after a poll answered [param status] with [param data]: &"done" (tokens in
## data), &"pending" (not confirmed yet), &"slow_down" (poll less often), &"failed" (refused, expired, broken).
static func poll_outcome(status: int, data: Variant) -> StringName:
	if status == 200 and data is Dictionary and String((data as Dictionary).get("access_token", "")) != "":
		return &"done"
	var error := String((data as Dictionary).get("error", "")) if data is Dictionary else ""
	if error == "authorization_pending":
		return &"pending"
	if error == "slow_down":
		return &"slow_down"
	return &"failed"


## What an access token says of its account (the JWT's payload), {} when it is not one.
static func claims_of(token: String) -> Dictionary:
	var parts := token.split(".")
	if parts.size() != 3:
		return {}
	var payload := parts[1].replace("-", "+").replace("_", "/")
	while payload.length() % 4 != 0:
		payload += "="
	var claims: Variant = JSON.parse_string(Marshalls.base64_to_utf8(payload))
	return claims if claims is Dictionary else {}


## Whether the account of [param claims] may write a decision.
static func is_reviewer(claims: Dictionary) -> bool:
	var access: Variant = claims.get("realm_access", {})
	return access is Dictionary and REVIEWER_ROLE in ((access as Dictionary).get("roles", []) as Array)


## Whether the account of [param claims] may read an asset's history.
static func is_reader(claims: Dictionary) -> bool:
	var access: Variant = claims.get("realm_access", {})
	if not access is Dictionary:
		return false
	var roles: Array = (access as Dictionary).get("roles", [])
	return REVIEWER_ROLE in roles or VIEWER_ROLE in roles


## The account's name as the team knows it.
static func account_name(claims: Dictionary) -> String:
	return String(claims.get("preferred_username", claims.get("name", "")))


## The record the review bar shows, from the service's history of [param asset] ([param answer]):
## its status (Pending when never reviewed), its last decision (date, reviewer, the fingerprint of the file it was
## made on), the decisions and the comments (the team's messages in Discord among them), and its post.
static func record_of(asset: String, answer: Dictionary) -> Dictionary:
	var record := offline_record(asset, "")
	record["online"] = true
	record["enabled"] = bool(answer.get("enabled", false))
	var status: Variant = answer.get("status")
	record["reviewed"] = status is String and status != ""
	record["status"] = String(status) if record["reviewed"] else String(Store.PENDING)
	record["url"] = String(answer.get("url", "")) if answer.get("url") is String else ""
	for entry: Variant in answer.get("entries", []):
		if not entry is Dictionary:
			continue
		var author := String(entry.get("author", ""))
		if not bool(entry.get("from_tool", false)):
			author += " (Discord)"
		if entry.get("status") is String:
			(record["history"] as Array).append({"date": entry.get("date", ""), "author": author,
					"status": entry["status"], "comment": entry.get("text", "")})
			record["updated"] = entry.get("date", "")
			record["author"] = author
			record["fingerprint"] = String(entry.get("fingerprint", "")) if entry.get("fingerprint") is String else ""
		else:
			(record["comments"] as Array).append({"date": entry.get("date", ""), "author": author,
					"text": entry.get("text", "")})
	return record


## The record of [param asset] from the public list of the service ([param answer]: where every asset stands),
## when its history may not be read ([param hidden], why): its status and its post, no decision nor comment.
static func listed_record(asset: String, answer: Dictionary, hidden: String) -> Dictionary:
	var record := offline_record(asset, "")
	record["online"] = true
	record["enabled"] = bool(answer.get("enabled", false))
	record["history_hidden"] = hidden
	for review: Variant in answer.get("reviews", []):
		if review is Dictionary and String((review as Dictionary).get("asset", "")) == asset:
			var status: Variant = review.get("status")
			record["reviewed"] = status is String and status != ""
			record["status"] = String(status) if record["reviewed"] else String(Store.PENDING)
			record["url"] = String(review.get("url", "")) if review.get("url") is String else ""
			break
	return record


## The record of [param asset] when the service could not be read ([param why]): Pending, nothing to show.
static func offline_record(asset: String, why: String) -> Dictionary:
	return {"asset": asset, "online": false, "enabled": false, "error": why, "reviewed": false,
			"status": String(Store.PENDING), "updated": "", "author": "", "fingerprint": "", "url": "",
			"history": [], "comments": [], "shots": [], "history_hidden": ""}


## What the TurnTable sends for a decision ([param status]) or, with an empty status, a comment: the quality
## check's [param issues] as the service takes them, the file's [param fingerprint] and [param commit], the
## [param captures] (base64) and the Discord ids of the asset's [param authors], each list cut to what fits.
static func write_body(asset: String, status: StringName, comment: String, issues: Array, fingerprint: String,
		commit: String, captures: PackedStringArray, authors: PackedStringArray) -> Dictionary:
	var body := {"asset": asset}
	if status != &"":
		body["status"] = String(status)
	if comment.strip_edges() != "":
		body["comment"] = comment.strip_edges().left(COMMENT_MAX)
	var sent: Array = []
	for issue: Dictionary in issues.slice(0, ISSUES_MAX):
		sent.append({"code": String(issue.get("code", "")).left(ISSUE_CODE_MAX),
				"severity": String(issue.get("severity", "")),
				"description": String(issue.get("description", "")).left(ISSUE_DESCRIPTION_MAX)})
	if not sent.is_empty():
		body["issues"] = sent
	if fingerprint != "":
		body["fingerprint"] = fingerprint
	if commit != "":
		body["commit"] = commit
	if not captures.is_empty():
		body["captures"] = Array(captures.slice(0, CAPTURES_MAX))
	if not authors.is_empty():
		body["authors"] = Array(authors.slice(0, AUTHORS_MAX))
	return body


## The Discord ids of a credit file's community members ("Discord - <pseudo> - <id>" lines).
static func discord_ids(credit_text: String) -> PackedStringArray:
	var ids: PackedStringArray = []
	var line_rule := RegEx.create_from_string("^Discord - .+ - (\\d{15,22})\\s*$")
	for line in credit_text.split("\n"):
		var found := line_rule.search(line.strip_edges(false, true))
		if found != null and not found.get_string(1) in ids:
			ids.append(found.get_string(1))
	return ids


## The models a scene's text ([param scene_text], a .tscn) uses, by their res:// path.
static func models_of_scene(scene_text: String) -> PackedStringArray:
	var models: PackedStringArray = []
	var path_rule := RegEx.create_from_string("\\[ext_resource [^\\]]*path=\"(res://[^\"]+)\"")
	for found in path_rule.search_all(scene_text):
		var path := found.get_string(1)
		if path.get_extension().to_lower() in MODEL_EXTENSIONS and not path in models:
			models.append(path)
	return models


## The Discord ids of [param asset]'s authors: its credit file's, or for a scene those of the models it uses
## (AUTHORS_MAX at most).
static func authors_of(asset: String) -> PackedStringArray:
	var models: PackedStringArray = [asset]
	if asset.get_extension().to_lower() in ["tscn", "scn"]:
		models = models_of_scene(FileAccess.get_file_as_string(asset)) if asset.ends_with(".tscn") else []
	var ids: PackedStringArray = []
	for model in models:
		var credit := Catalog.credit_source(model, func(folder: String) -> PackedStringArray:
				return DirAccess.get_files_at(folder))
		if credit.get_extension() != "txt":
			continue
		for id in discord_ids(FileAccess.get_file_as_string(credit)):
			if not id in ids and ids.size() < AUTHORS_MAX:
				ids.append(id)
	return ids


## Where the captures waiting to go with the next message of [param asset] are kept: in the editor's own data,
## never in the repository.
static func captures_dir(asset: String) -> String:
	return "user://turntable_captures".path_join(asset.trim_prefix("res://"))
