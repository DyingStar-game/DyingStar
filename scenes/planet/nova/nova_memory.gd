extends RefCounted
## CLIENT: one body's scatter in memory at a time. A model read is kept with its materials and its pictures (NovaScatter.load_mesh), so
## that a planet lays its rocks at once from one scene to the next; but the rocks of tarsis_3 and the forests of tarsis_4 together filled
## a card of 6 GB (2027-01-01). The camera on a body ([method arrived]), what the others lay goes; it is read again when it comes back.
## Main thread. Loaded by path: no class_name.

## The meta of the chunks' node that holds the field of its plants (FoliageField.FIELD_META).
const PLANTS_FIELD := &"nova_foliage_field"

## The bodies whose scatter is in memory: [the body (WeakRef: a PlanetData may go with its own), its models (NovaScatter.models_of)].
static var _held: Array[Array] = []


## [param body] has read what it lays.
static func holds(body: NovaBody, descs: Array) -> void:
	_held = _held.filter(func(held: Array) -> bool: return (held[0] as WeakRef).get_ref() != body)
	_held.append([weakref(body), NovaScatter.models_of(descs)])


## [param terrain] draws [param body] and is about to ask for its scatter: it lets go of it when the body does.
static func follow(terrain: PlanetTerrain, body: NovaBody) -> void:
	body.scatter_gone = false
	body.drawn_by = weakref(terrain)


## The camera is on the body of [param terrain] or near it (every terrain update): one at a time is near enough to lay its scatter.
static func arrived(terrain: PlanetTerrain) -> void:
	var body := terrain.planet_data.nova
	if body == null:
		return
	if body.scatter_gone:
		body.scatter_gone = false
		terrain._nova_read_descs(terrain.planet_data)
	elif not terrain._nova_descs.is_empty():
		let_go_others(body)


## Lets go of what the bodies other than [param here] lay, their models with their materials and pictures, once its own is read. One
## being read is left alone until it is. Whether any was let go.
static func let_go_others(here: NovaBody) -> bool:
	if here._scatter_descs == null:
		return false
	var stay: Array[Array] = []
	var left := {}
	for held: Array in _held:
		var body: NovaBody = (held[0] as WeakRef).get_ref()
		if body == here or (body != null and body._scatter_thread != null):
			stay.append(held)
			continue
		left.merge(held[1])
		if body != null:
			body._scatter_descs = null
			body.scatter_gone = true
			_left(body.drawn_by.get_ref() if body.drawn_by != null else null)
	if stay.size() == _held.size():
		return false
	_held = stay
	for held: Array in stay:
		for path: String in held[1]:
			left.erase(path)
	if not left.is_empty():  # empty would mean every model
		NovaScatter.forget_models(left)
	return true


## The scatter of the body [param terrain] draws was let go: nothing there holds on to a model of it. Null: nobody draws it.
static func _left(terrain: PlanetTerrain) -> void:
	if terrain == null:
		return
	terrain._nova_scatter_gen += 1  # what is being laid is dropped
	terrain._nova_descs = []
	terrain._nova_farthest_m = 0.0
	for info: Dictionary in terrain._active_chunks.values():
		var mi: Variant = info.get("mesh_instance")
		if is_instance_valid(mi) and mi is MeshInstance3D:
			terrain._nova_clear_scatter(mi)
	terrain._plants_kept.clear()
	terrain._nova_scatter_waiting.clear()
	terrain._nova_pick_order.clear()
	terrain._nova_owed.clear()
	terrain._nova_owed_order.clear()
	terrain._nova_relay.clear()
	terrain._nova_laid_from = Vector3.INF
	# The field of the plants holds them, and lists on the card for each: another is made with the first plant to come.
	var chunks := terrain._chunks_node
	var field: Variant = chunks.get_meta(PLANTS_FIELD) if chunks != null and chunks.has_meta(PLANTS_FIELD) else null
	if is_instance_valid(field):
		chunks.remove_meta(PLANTS_FIELD)
		(field as Node).queue_free()
