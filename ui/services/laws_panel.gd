extends ServicePanel

## App « Lois » : the laws of the village the player stands in, and what they did against the laws. Covers
## GET /api/laws and GET /api/me/offences of the law service. Read only: a fine is taken by itself.

## PoiVillages.GROUP, spelt out: a tablet page does not load the villages' script.
const VILLAGE_GROUP := &"poi_villages"

var _laws: ItemList
var _offences: ItemList
var _page_offences: ServicePage


func _build() -> void:
	add_chrome(_app_bar(tr("%%SVC_APP_LAWS"), ServiceAppIcon.Kind.REPORTS))
	var pages := _segments_pages(PackedStringArray([tr("%%SVC_TAB_LAWS_HERE"), tr("%%SVC_TAB_MY_OFFENCES")]))
	_laws = _list(280.0)
	pages[0].add_child(_titled(tr("%%SVC_TAB_LAWS_HERE"), _laws, true))
	_page_offences = ServicePage.new()
	_page_offences.load_requested.connect(_load_offences)
	_offences = _paged_list(pages[1], tr("%%SVC_TAB_MY_OFFENCES"), _page_offences, 280.0)
	add_chrome(_status_line())


func refresh() -> void:
	if not _begin_refresh():
		return
	await _load_laws()
	await _load_offences()
	_end_refresh()


func _load_laws() -> void:
	var player := PlayerLocation.local_player()
	var village := "" if player == null else village_at(get_tree().get_nodes_in_group(VILLAGE_GROUP), player.global_position)
	if village == "":
		_fill_list(_laws, PackedStringArray([tr("%%SVC_MSG_NO_VILLAGE")]))
		return
	var result: Dictionary = await PlayerServices.village_laws(village)
	if not is_instance_valid(_laws):
		return
	if not bool(result.get("ok", false)):
		_fill_list(_laws, PackedStringArray([tr("%%SVC_MSG_ERROR_PREFIX") + " " + str(result.get("error", ""))]))
		return
	var lines := PackedStringArray()
	var laws: Variant = (result.get("data") as Dictionary).get("items", []) if result.get("data") is Dictionary else []
	for law: Dictionary in laws:
		lines.append(ServiceTypes.law_line(law))
	_fill_list(_laws, lines if not lines.is_empty() else PackedStringArray([tr("%%SVC_MSG_NO_LAWS")]))
	for i: int in lines.size():
		_laws.set_item_tooltip(i, ServiceTypes.dash(laws[i].get("description")))


## The uuid of the village among [param villages] whose bounds hold [param at], "" for none. Pure.
static func village_at(villages: Array, at: Vector3) -> String:
	for node: Node in villages:
		var sync := PropSync.of(node)
		if sync != null and node is Node3D and at.distance_to((node as Node3D).global_position) <= float(node.get("radius_m")):
			return sync.uuid
	return ""


func _load_offences() -> void:
	var at: int = _page_offences.offset
	var result: Dictionary = await PlayerServices.my_offences(_page_offences.limit, at)
	if not _land(_page_offences, at, result):
		return
	if not bool(result.get("ok", false)):
		_fill_list(_offences, PackedStringArray([tr("%%SVC_MSG_ERROR_PREFIX") + " " + str(result.get("error", ""))]))
		return
	var lines := PackedStringArray()
	for offence: Dictionary in _page_offences.rows(result):
		lines.append(ServiceTypes.offence_line(offence))
	_fill_list(_offences, lines if not lines.is_empty() else PackedStringArray([tr("%%SVC_MSG_NO_OFFENCES")]))
