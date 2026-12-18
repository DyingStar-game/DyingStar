extends GutTest
## The Asset TurnTable's link to the asset reviews kept in Discord (addons/dyingstar/turntable/review_service.gd):
## the service's history turned into the review bar's record, the body of a decision or a comment, the account
## read from its token, the steps of a sign-in by code (to the tools realm, revoked at the sign-out), and the
## authors read from the credit files.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_review_service.gd -gexit

const Service := preload("res://addons/dyingstar/turntable/review_service.gd")

const CRATE := "res://assets/x/crate.glb"
const FINGERPRINT := "0123456789abcdef0123456789abcdef"


func _token(claims: Dictionary) -> String:
	var payload := Marshalls.utf8_to_base64(JSON.stringify(claims)).replace("+", "-").replace("/", "_").replace("=", "")
	return "header.%s.signature" % payload


func test_the_history_becomes_the_record_of_the_bar() -> void:
	var record := Service.record_of(CRATE, {"enabled": true, "asset": CRATE, "status": "TO_FIX", "post_id": "1",
			"url": "https://discord.com/channels/9/1", "entries": [
				{"date": "2026-12-03T10:00:00Z", "author": "Cornichon", "status": "VALIDATED", "text": "",
						"fingerprint": "old", "from_tool": true},
				{"date": "2026-12-03T11:00:00Z", "author": "Cornichon", "status": "TO_FIX", "text": "LOD2 = LOD3",
						"fingerprint": FINGERPRINT, "from_tool": true},
				{"date": "2026-12-03T12:00:00Z", "author": "Mapper", "status": null, "text": "On it",
						"from_tool": false},
			]})
	assert_true(record["online"])
	assert_true(record["reviewed"])
	assert_eq(record["status"], "TO_FIX", "the post's tag, not the last message")
	assert_eq(record["url"], "https://discord.com/channels/9/1")
	assert_eq((record["history"] as Array).size(), 2, "the decisions")
	assert_eq(record["fingerprint"], FINGERPRINT, "the file the last decision was made on")
	assert_eq(record["updated"], "2026-12-03T11:00:00Z")
	assert_eq(record["comments"][0]["author"], "Mapper (Discord)", "a message of the team says where it was written")


func test_an_asset_never_reviewed_is_pending() -> void:
	var record := Service.record_of(CRATE, {"enabled": true, "asset": CRATE, "status": null, "post_id": null,
			"url": null, "entries": []})
	assert_false(record["reviewed"])
	assert_eq(record["status"], "PENDING")
	assert_eq(record["url"], "")
	assert_eq(record["fingerprint"], "", "nothing to be changed since")


func test_an_offline_record_says_why() -> void:
	var record := Service.offline_record(CRATE, "UNREACHABLE")
	assert_false(record["online"])
	assert_eq(record["error"], "UNREACHABLE")


func test_the_body_of_a_decision_and_of_a_comment() -> void:
	var issue := {"code": "lods_missing", "severity": &"warning", "description": "x".repeat(400), "provisional": false}
	var decision := Service.write_body(CRATE, &"TO_FIX", "  Add the LODs  ", [issue], FINGERPRINT, "be34b230",
			PackedStringArray(["a", "b", "c", "d", "e"]), PackedStringArray(["123456789012345678"]))
	assert_eq(decision["status"], "TO_FIX")
	assert_eq(decision["comment"], "Add the LODs")
	assert_eq(decision["issues"][0]["severity"], "warning", "a StringName goes as text")
	assert_eq(String(decision["issues"][0]["description"]).length(), Service.ISSUE_DESCRIPTION_MAX, "cut to fit")
	assert_false(decision["issues"][0].has("provisional"), "only what the service takes")
	assert_eq((decision["captures"] as Array).size(), Service.CAPTURES_MAX, "the first ones; the rest wait")
	assert_eq(decision["authors"], ["123456789012345678"])
	var comment := Service.write_body(CRATE, &"", "Looks fine", [], "", "", PackedStringArray(), PackedStringArray())
	assert_eq(comment, {"asset": CRATE, "comment": "Looks fine"}, "no status: a comment alone")


func test_the_account_is_read_from_its_token() -> void:
	var reviewer := Service.claims_of(_token({"preferred_username": "nioche",
			"realm_access": {"roles": ["player", "asset-reviewer"]}}))
	assert_eq(Service.account_name(reviewer), "nioche")
	assert_true(Service.is_reviewer(reviewer))
	assert_false(Service.is_reviewer(Service.claims_of(_token({"realm_access": {"roles": ["player"]}}))))
	assert_eq(Service.claims_of("not a token"), {})
	assert_true(Service.is_reader(reviewer), "a reviewer reads the history")
	assert_true(Service.is_reader(Service.claims_of(_token({"realm_access": {"roles": ["asset-viewer"]}}))))
	assert_false(Service.is_reader(Service.claims_of(_token({"realm_access": {"roles": ["player"]}}))))


func test_without_the_history_the_list_still_says_where_an_asset_stands() -> void:
	var answer := {"enabled": true, "reviews": [
			{"asset": "res://assets/x/other.glb", "status": "REFUSED", "url": "https://discord/1"},
			{"asset": CRATE, "status": "TO_FIX", "post_id": "6001", "url": "https://discord/6001"}]}
	var record := Service.listed_record(CRATE, answer, "Sign in")
	assert_true(record["online"])
	assert_true(record["reviewed"])
	assert_eq(record["status"], "TO_FIX")
	assert_eq(record["url"], "https://discord/6001")
	assert_eq(record["history_hidden"], "Sign in", "the bar says why the history is not shown")
	assert_eq(record["history"], [])
	var never := Service.listed_record("res://assets/x/new.glb", answer, "Sign in")
	assert_false(never["reviewed"])
	assert_eq(never["status"], String(Service.Store.PENDING))
	assert_eq(Service.record_of(CRATE, {"status": "TO_FIX"})["history_hidden"], "", "a history read shows it all")


func test_the_steps_of_a_sign_in_by_code() -> void:
	assert_eq(Service.poll_outcome(400, {"error": "authorization_pending"}), &"pending", "not confirmed yet")
	assert_eq(Service.poll_outcome(400, {"error": "slow_down"}), &"slow_down")
	assert_eq(Service.poll_outcome(400, {"error": "expired_token"}), &"failed")
	assert_eq(Service.poll_outcome(400, {"error": "access_denied"}), &"failed")
	assert_eq(Service.poll_outcome(200, {"access_token": "t", "refresh_token": "r"}), &"done")
	assert_eq(Service.poll_outcome(0, null), &"failed", "nobody answered")
	assert_string_contains(Service.poll_body("a b"), "device_code=a%20b", "the code is escaped in the form")
	assert_string_contains(Service.poll_body("x"), "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Adevice_code")
	assert_eq(Service.device_url("https://auth/realms/ds/"), "https://auth/realms/ds/protocol/openid-connect/auth/device")


func test_the_sign_in_is_to_the_tools_realm_and_ends_there_too() -> void:
	assert_false(Service.DEFAULT_REALM_URL.ends_with("/realms/dyingstar"), "never the players' accounts")
	assert_string_contains(Service.DEFAULT_REALM_URL, "/realms/dyingstar-tools")
	assert_eq(Service.revoke_url("https://auth/realms/ds/"), "https://auth/realms/ds/protocol/openid-connect/revoke")
	assert_eq(Service.revoke_body("a+b"), "token=a%2Bb&token_type_hint=refresh_token&client_id=dyingstar-editor",
			"the refresh token is escaped, and named as one")


func test_the_history_url_escapes_the_asset() -> void:
	assert_eq(Service.history_url("https://svc/social/", "res://assets/My Lib/crate.glb"),
			"https://svc/social/api/asset-reviews/history?asset=res%3A%2F%2Fassets%2FMy%20Lib%2Fcrate.glb")


func test_authors_are_the_community_members_of_the_credit() -> void:
	var credit := "Discord - Pierro - 852633379459039302\nFreesound - X - https://f/s/1 - CC BY 4.0\n" \
			+ "Discord - KiFouine / Bar - 111043432687874048 \nDiscord - Pierro - 852633379459039302\n"
	assert_eq(Service.discord_ids(credit), PackedStringArray(["852633379459039302", "111043432687874048"]),
			"members only, once each")


func test_a_scene_is_authored_by_its_models() -> void:
	var scene := "[ext_resource type=\"PackedScene\" uid=\"uid://a\" path=\"res://assets/x/crate.glb\" id=\"1\"]\n" \
			+ "[ext_resource type=\"Script\" path=\"res://scripts/crate.gd\" id=\"2\"]\n" \
			+ "[ext_resource type=\"PackedScene\" path=\"res://assets/x/crate.glb\" id=\"3\"]\n"
	assert_eq(Service.models_of_scene(scene), PackedStringArray(["res://assets/x/crate.glb"]))


func test_captures_wait_outside_the_repository() -> void:
	assert_eq(Service.captures_dir(CRATE), "user://turntable_captures/assets/x/crate.glb")
