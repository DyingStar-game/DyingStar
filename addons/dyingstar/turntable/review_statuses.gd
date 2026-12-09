@tool
extends Node

## Where every asset stands in the reviews, for the asset library and the TurnTable's list to mark the Validated
## ones (the name in green; the green tick when its credit is complete too). Read from the service's public list
## (GET <service>/api/asset-reviews, no account needed), once for every panel: the statuses are kept in a static
## dictionary, read again at most every REFRESH_AFTER seconds. Without the service, nothing is marked.

## The statuses were read: the panels redraw their marks.
signal changed

const Service := preload("res://addons/dyingstar/turntable/review_service.gd")
const Store := preload("res://addons/dyingstar/turntable/review_store.gd")

## Seconds a reading stays good before the next refresh() asks the service again.
const REFRESH_AFTER := 60.0

## res:// path -> status (Store.VALIDATED…), of every asset with a decision.
static var _statuses: Dictionary = {}
## When the list was last read (Time.get_ticks_msec() / 1000), -1 never.
static var _read_at := -1.0

var _client: HttpClient
var _busy := false


func _init() -> void:
	name = "ReviewStatuses"
	var http := HTTPRequest.new()
	http.timeout = 15.0
	add_child(http)
	_client = HttpClient.new(http)


## The status of [param path] (a res:// path): Store.VALIDATED, Store.TO_FIX…, &"" when it has no decision or the
## list was never read.
static func status_of(path: String) -> StringName:
	return _statuses.get(path, &"")


static func is_validated(path: String) -> bool:
	return status_of(path) == Store.VALIDATED


## The statuses the service's [param answer] holds ({"reviews": [{"asset", "status"}…]}): res:// path -> status.
static func statuses_of(answer: Variant) -> Dictionary:
	var found := {}
	if not answer is Dictionary:
		return found
	for review: Variant in (answer as Dictionary).get("reviews", []):
		if review is Dictionary and review.get("asset") is String and review.get("status") is String \
				and String(review["status"]) != "":
			found[String(review["asset"])] = StringName(String(review["status"]))
	return found


## Read the list again, unless it was read less than REFRESH_AFTER seconds ago ([param force] reads it anyway);
## changed is emitted once it is there.
func refresh(force := false) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if _busy or (not force and _read_at >= 0.0 and now - _read_at < REFRESH_AFTER):
		return
	_busy = true
	var result: Dictionary = await _client.request(HTTPClient.METHOD_GET, Service.list_url(_service_url()),
			["Accept: application/json"])
	_busy = false
	if not result["ok"]:
		return
	_statuses = statuses_of(result["data"])
	_read_at = Time.get_ticks_msec() / 1000.0
	changed.emit()


## The service's address: the TurnTable's editor setting (a local stack), preprod when unset.
func _service_url() -> String:
	if Engine.is_editor_hint():
		var settings := EditorInterface.get_editor_settings()
		if settings.has_setting(Service.SERVICE_URL_SETTING):
			var value := String(settings.get_setting(Service.SERVICE_URL_SETTING))
			if value.strip_edges() != "":
				return value
	return Service.DEFAULT_SERVICE_URL
