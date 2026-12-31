class_name HttpClient
extends RefCounted

## Shared async HTTP helper for the player-facing REST services (mission / social / economie).
##
## Owns nothing of the network stack itself: it is handed ONE [HTTPRequest] node (created and
## parented by PlayerServices, which lives in the tree and is therefore polled by the engine).
## A fresh HTTPRequest built inside a coroutine is never polled and times out — the trap
## documented in addons/dyingstar/dyingstar.gd.
##
## ONE request at a time: an HTTPRequest cannot start a second request before the first completes.
## [method request] serialises callers through a tiny lock so a burst from the interface (a refresh
## firing several reads) can never hit ERR_BUSY and silently drop a call.

## Emitted when a busy request finishes, waking the coroutines parked on the lock.
signal slot_free

const DEFAULT_TIMEOUT_S: float = 20.0

## The services the player's client calls, for the `service` label of the latency metric: a fixed list, never the URL.
const KNOWN_SERVICES: Array[String] = ["social", "mission", "economie", "market", "inventory", "resourcesdynamic", "universesimulator",
		"persistence", "npc", "law"]

var _http: HTTPRequest
var _busy: bool = false

func _init(http: HTTPRequest) -> void:
	_http = http

## Perform one request and return a uniform result:
##   { ok: bool, status: int, data: Variant, error: String, result: int }
## [param body] is serialised to JSON when non-null (not for GET/DELETE, which carry no body); a String is sent
## as it is, under the Content-Type the caller puts in [param headers] (a form for an OAuth token endpoint).
## Never throws and always releases the lock.
func request(method: int, url: String, headers: PackedStringArray, body: Variant = null) -> Dictionary:
	await _acquire()
	var out: Dictionary = await _do(method, url, headers, body)
	_release()
	return out

func _do(method: int, url: String, headers: PackedStringArray, body: Variant) -> Dictionary:
	var payload: String = ""
	var send_headers: PackedStringArray = headers.duplicate()
	if body != null and method != HTTPClient.METHOD_GET and method != HTTPClient.METHOD_DELETE:
		payload = body if body is String else JSON.stringify(body)
		var has_ct: bool = false
		for h: String in send_headers:
			if h.to_lower().begins_with("content-type"):
				has_ct = true
				break
		if not has_ct:
			send_headers.append("Content-Type: application/json")
	# Telemetry (nothing when it is off): a span for the call, the W3C header that lets Traefik and Keycloak hang their own spans under it,
	# and how long the call took as the player sees it.
	var service: String = service_of(url)
	var trace: String = Obs.start_trace("client.service_call", {"service": service}) if traced() else ""
	var started_us: int = Time.get_ticks_usec()
	var traceparent: String = Obs.traceparent(trace) if traced() else ""
	if traceparent != "":
		send_headers.append("traceparent: " + traceparent)
	var err: int = _http.request(url, send_headers, method, payload)
	if err != OK:
		var refused: Dictionary = _failure(0, HTTPRequest.RESULT_CANT_CONNECT, "REQUEST_FAILED_%d" % err)
		_finish_call(trace, started_us, service, refused)
		return refused
	var r: Array = await _http.request_completed
	var out: Dictionary = _from_completed(r)
	_finish_call(trace, started_us, service, out)
	return out

## Which of the player's services a URL belongs to ("other" when none): the label of the latency metric, so a fixed list.
static func service_of(url: String) -> String:
	var lower: String = url.to_lower()
	for name: String in KNOWN_SERVICES:
		if lower.contains("/" + name):
			return name
	return "other"

## Whether a call is measured (Obs). Not in the editor (the Asset TurnTable's reviews): the Obs autoload is
## not a tool script there, so none of its methods exists, and the first call killed the request -- its
## caller got an empty answer back and every review call failed, sign-in first (2026-12-23).
static func traced() -> bool:
	return not Engine.is_editor_hint()

func _finish_call(trace: String, started_us: int, service: String, result: Dictionary) -> void:
	if not traced():
		return
	var outcome: String = "ok" if bool(result.get("ok", false)) else "failed"
	Obs.add_tags_to_trace(trace, {"result": outcome, "http_status": int(result.get("status", 0))})
	Obs.stop_trace(trace)
	Obs.add_to_record("dyingstar.client.service_seconds", float(Time.get_ticks_usec() - started_us) / 1000000.0,
			{"service": service, "result": outcome})

func _from_completed(r: Array) -> Dictionary:
	if r.size() < 4:
		return _failure(0, HTTPRequest.RESULT_CANT_CONNECT, "NO_RESPONSE")
	var result_code: int = int(r[0])
	var status: int = int(r[1])
	var raw: Variant = r[3]
	var text: String = ""
	if raw is PackedByteArray:
		text = (raw as PackedByteArray).get_string_from_utf8()
	elif raw != null:
		text = str(raw)
	var data: Variant = null
	if text.strip_edges() != "":
		data = JSON.parse_string(text)
		if data == null:
			data = text  # not JSON: hand the raw body back so the console can show it
	var ok: bool = result_code == HTTPRequest.RESULT_SUCCESS and status >= 200 and status < 300
	if ok:
		return {"ok": true, "status": status, "data": data, "error": "", "result": result_code}
	return _failure(status, result_code, _error_code(data, status, result_code), data)

func _failure(status: int, result_code: int, error: String, data: Variant = null) -> Dictionary:
	return {"ok": false, "status": status, "data": data, "error": error, "result": result_code}

## The machine-readable error code the services answer with ({ error, message, status }), or a
## transport-level fallback when the request never reached them.
static func _error_code(data: Variant, status: int, result_code: int) -> String:
	if data is Dictionary and (data as Dictionary).has("error"):
		return str((data as Dictionary)["error"])
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return "UNREACHABLE"
	return "HTTP_%d" % status

## Human-readable detail for a failed result, drawn from the service's own message when present.
static func describe_error(result: Dictionary) -> String:
	var data: Variant = result.get("data")
	if data is Dictionary and (data as Dictionary).has("message"):
		return "%s — %s" % [result.get("error", "ERROR"), str((data as Dictionary)["message"])]
	return str(result.get("error", "ERROR"))

func _acquire() -> void:
	while _busy:
		await slot_free
	_busy = true

func _release() -> void:
	_busy = false
	slot_free.emit()
