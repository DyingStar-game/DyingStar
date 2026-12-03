@tool
extends Node

## The TurnTable's link to the asset reviews (review_service.gd): reads an asset's review from service-social,
## writes a decision or a comment with the reviewer's account, and signs the reviewer in to the tools realm
## (review_service.gd, never the players' accounts) by a code confirmed in the browser. The sign-in is kept between
## editor sessions in the editor's own data for this project (.godot/, never in the repository): only the refresh
## token, with the realm it was given by (a token is never sent to another), never a password.
##
## One HTTPRequest, made here and polled by the editor (one made inside a coroutine is not), shared by every call
## in turn (HttpClient).

const Service := preload("res://addons/dyingstar/turntable/review_service.gd")

## The review of [param asset] was read (review_service.record_of), or could not be (an offline record).
signal record_ready(asset: String, record: Dictionary)
## Signed in or out, or the account's role became known.
signal account_changed
## Something to tell the user; [param warning] when it went wrong.
signal message(text: String, warning: bool)

## Where the sign-in is kept: the editor's metadata of this project.
const METADATA_SECTION := "dyingstar_turntable"
const METADATA_REFRESH := "refresh_token"
## The realm that gave the refresh token kept: one kept for another (a local stack, a former realm) is never sent.
const METADATA_REALM := "refresh_realm"
## Seconds an access token is taken as expired before its end, so a request never leaves with a dying one.
const EXPIRY_MARGIN_S := 30.0

var _client: HttpClient
var _access := ""
var _access_until := 0.0
var _claims: Dictionary = {}
## A sign-in by code is going on (cleared to cancel it).
var _signing_in := false


func _init() -> void:
	name = "ReviewClient"
	var http := HTTPRequest.new()
	http.timeout = 30.0
	add_child(http)
	_client = HttpClient.new(http)


## Whether a reviewer is signed in.
func is_signed_in() -> bool:
	return not _claims.is_empty()


## Whether the account signed in may write a decision.
func is_reviewer() -> bool:
	return Service.is_reviewer(_claims)


func account_name() -> String:
	return Service.account_name(_claims)


## Whether a sign-in by code is waiting for its confirmation in the browser.
func is_signing_in() -> bool:
	return _signing_in


## Take back the sign-in of a previous session, if any, without asking anything.
func restore() -> void:
	if _saved_refresh() != "":
		await _fresh_token()
		account_changed.emit()


## Whether the account signed in may read an asset's history.
func is_reader() -> bool:
	return Service.is_reader(_claims)


## Read the review of [param asset]; record_ready tells when it is there. Its history (the decisions, comments and
## the team's messages) with an account that may read it; otherwise where it stands only, from the public list.
func load_record(asset: String) -> void:
	var token := await _fresh_token()
	var hidden := ""
	if token == "":
		hidden = "Sign in to see what was said of this asset (decisions, comments, the team's messages)."
	elif not is_reader():
		hidden = "Your account has neither the %s nor the %s role: ask an admin for one to see the history." % [
				Service.VIEWER_ROLE, Service.REVIEWER_ROLE]
	else:
		var result: Dictionary = await _client.request(HTTPClient.METHOD_GET,
				Service.history_url(_service_url(), asset),
				["Accept: application/json", "Authorization: Bearer " + token])
		if result["ok"] and result["data"] is Dictionary:
			record_ready.emit(asset, Service.record_of(asset, result["data"]))
			return
		if not int(result["status"]) in [401, 403, 503]:
			record_ready.emit(asset, Service.offline_record(asset, HttpClient.describe_error(result)))
			return
		hidden = "The history may not be read: %s" % HttpClient.describe_error(result)
	var listed: Dictionary = await _client.request(HTTPClient.METHOD_GET, Service.list_url(_service_url()),
			["Accept: application/json"])
	if listed["ok"] and listed["data"] is Dictionary:
		record_ready.emit(asset, Service.listed_record(asset, listed["data"], hidden))
	else:
		record_ready.emit(asset, Service.offline_record(asset, HttpClient.describe_error(listed)))


## Write [param body] (review_service.write_body) with the reviewer's account. Returns whether it was written;
## says why not otherwise. The review of the asset is read again after.
func write(body: Dictionary) -> bool:
	var token := await _fresh_token()
	if token == "":
		message.emit("Sign in first (the account button of the review bar).", true)
		return false
	var result: Dictionary = await _client.request(HTTPClient.METHOD_POST, Service.list_url(_service_url()),
			["Authorization: Bearer " + token, "Accept: application/json"], body)
	if not result["ok"]:
		message.emit("Not written: %s" % _why(result), true)
		return false
	var data: Variant = result["data"]
	var status := String((data as Dictionary).get("status", "")) if data is Dictionary else ""
	message.emit("Written in the forum%s." % ((": " + Service.Store.status_style(StringName(status))[0])
			if status != "" else ""), false)
	load_record(String(body["asset"]))
	return true


## Sign in by a code: the browser opens on the accounts' page, where the code shown here is confirmed.
func sign_in() -> void:
	if _signing_in:
		return
	var realm := _realm_url()
	var asked: Dictionary = await _client.request(HTTPClient.METHOD_POST, Service.device_url(realm), _form_headers(),
			Service.device_body())
	if not asked["ok"] or not asked["data"] is Dictionary:
		message.emit("Sign-in not started: %s" % _why(asked), true)
		return
	var device: Dictionary = asked["data"]
	var link := String(device.get("verification_uri_complete", device.get("verification_uri", "")))
	var code := String(device.get("user_code", ""))
	var interval := maxf(float(device.get("interval", 5)), 1.0)
	var deadline := Time.get_unix_time_from_system() + float(device.get("expires_in", 600))
	_signing_in = true
	account_changed.emit()
	OS.shell_open(link)
	message.emit("Confirm the code %s in your browser (opened on %s)." % [code, link], false)
	while _signing_in and Time.get_unix_time_from_system() < deadline:
		await get_tree().create_timer(interval).timeout
		if not _signing_in:
			break
		var polled: Dictionary = await _client.request(HTTPClient.METHOD_POST, Service.token_url(realm),
				_form_headers(), Service.poll_body(String(device.get("device_code", ""))))
		match Service.poll_outcome(int(polled["status"]), polled["data"]):
			&"done":
				_take_tokens(polled["data"])
				_signing_in = false
				message.emit("Signed in as %s%s." % [account_name(),
						"" if is_reviewer() else " (without the %s role: reading only)" % Service.REVIEWER_ROLE],
						not is_reviewer())
				account_changed.emit()
				return
			&"slow_down":
				interval += 5.0
			&"failed":
				_signing_in = false
				message.emit("Sign-in refused or expired: %s" % _why(polled), true)
				account_changed.emit()
				return
	if _signing_in:
		message.emit("The code expired: sign in again.", true)
	_signing_in = false
	account_changed.emit()


## Sign out, here and at the accounts (the refresh token kept is revoked: a copy of it opens nothing any more), or
## stop a sign-in waiting for its code.
func sign_out() -> void:
	var refresh := _saved_refresh()
	var realm := _realm_url()
	_forget()
	if refresh != "":
		var revoked: Dictionary = await _client.request(HTTPClient.METHOD_POST, Service.revoke_url(realm),
				_form_headers(), Service.revoke_body(refresh))
		if not revoked["ok"]:
			message.emit("Signed out here, but the accounts did not end the sign-in: %s" % _why(revoked), true)


## Forget the sign-in here: tokens, account, the refresh token kept.
func _forget() -> void:
	_signing_in = false
	_access = ""
	_access_until = 0.0
	_claims = {}
	_save_refresh("")
	account_changed.emit()


## A valid access token, refreshed when needed; "" when signed out (a refused refresh signs out).
func _fresh_token() -> String:
	if _access != "" and Time.get_unix_time_from_system() < _access_until:
		return _access
	var refresh := _saved_refresh()
	if refresh == "":
		return ""
	var result: Dictionary = await _client.request(HTTPClient.METHOD_POST, Service.token_url(_realm_url()),
			_form_headers(), Service.refresh_body(refresh))
	if result["ok"] and Service.poll_outcome(int(result["status"]), result["data"]) == &"done":
		_take_tokens(result["data"])
		return _access
	if int(result["status"]) in [400, 401]:  # the sign-in ended (expired, revoked): ask again
		_forget()
	return ""


func _take_tokens(data: Dictionary) -> void:
	_access = String(data["access_token"])
	_access_until = Time.get_unix_time_from_system() + float(data.get("expires_in", 300)) - EXPIRY_MARGIN_S
	_claims = Service.claims_of(_access)
	if String(data.get("refresh_token", "")) != "":
		_save_refresh(String(data["refresh_token"]))


## Why a request failed, in the words of who answered: the service's message, or the accounts' OAuth
## error_description (an unknown client, an expired code), else the HTTP status.
static func _why(result: Dictionary) -> String:
	var data: Variant = result.get("data")
	if data is Dictionary and String((data as Dictionary).get("error_description", "")) != "":
		return "%s — %s" % [(data as Dictionary).get("error", ""), (data as Dictionary)["error_description"]]
	return HttpClient.describe_error(result)


func _form_headers() -> PackedStringArray:
	return ["Content-Type: application/x-www-form-urlencoded", "Accept: application/json"]


## The refresh token kept, "" when none or when it was given by another realm than the one signed in to now.
func _saved_refresh() -> String:
	if not Engine.is_editor_hint():
		return ""
	var settings := EditorInterface.get_editor_settings()
	if String(settings.get_project_metadata(METADATA_SECTION, METADATA_REALM, "")) != _realm_url():
		return ""
	return String(settings.get_project_metadata(METADATA_SECTION, METADATA_REFRESH, ""))


func _save_refresh(token: String) -> void:
	if Engine.is_editor_hint():
		var settings := EditorInterface.get_editor_settings()
		settings.set_project_metadata(METADATA_SECTION, METADATA_REFRESH, token)
		settings.set_project_metadata(METADATA_SECTION, METADATA_REALM, _realm_url() if token != "" else "")


func _service_url() -> String:
	return _setting(Service.SERVICE_URL_SETTING, Service.DEFAULT_SERVICE_URL)


func _realm_url() -> String:
	return _setting(Service.REALM_URL_SETTING, Service.DEFAULT_REALM_URL)


## An editor setting, [param fallback] when unset or empty.
func _setting(key: String, fallback: String) -> String:
	if not Engine.is_editor_hint():
		return fallback
	var settings := EditorInterface.get_editor_settings()
	var value := String(settings.get_setting(key)) if settings.has_setting(key) else ""
	return value if value.strip_edges() != "" else fallback
