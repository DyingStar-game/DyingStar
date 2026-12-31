extends RefCounted
## The plants of a chunk that leaves the screen, kept drawn until the chunks that took its place have laid theirs
## (PlanetTerrain). The same plants stand at the same places on both: without this the forest was taken off with the coarser
## chunk and came back, laid again on the finer ones, half a second later -- whole squares of bare ground in front of a ship
## (2026-12-23). A layer goes once it is laid on all of the area and the new plants, that come pixel by pixel, are whole.
## Loaded by path.

const FoliageBlock := preload("res://scenes/planet/nova/foliage/foliage_block.gd")
const FoliageField := preload("res://scenes/planet/nova/foliage/foliage_field.gd")

## Never longer than this (ms): what takes its place may never lay the layer (ground that changed, a chunk refused).
const LONGEST_MS := 12000
## How many are looked at in a frame.
const LOOKS := 12

const KarstTower := preload("res://scenes/planet/nova/karst_tower.gd")

var _kept: Array[Dictionary] = []
var _next := 0


## Keeps the plants of [param nodes] (a chunk's nova_nodes, key -> node), about to be freed with chunk ([param nside],
## [param ipix]).
func keep(nodes: Dictionary, nside: int, ipix: int) -> void:
	var by_layer := {}
	for key: Array in nodes.keys():
		var node: Variant = nodes[key]
		if key[0] != null and (key[0] as Mesh).has_meta(KarstTower.TOWER_META) and is_instance_valid(node):
			var stays := KarstTower.outlive(node)
			if stays != null:
				nodes.erase(key)  # no longer the chunk's to free
				_kept.append({"nside": nside, "ipix": ipix, "layer": int(key[3]), "field": stays, "since": Time.get_ticks_msec(),
						"ids": PackedInt64Array()})
			continue
		if not (is_instance_valid(node) and node is FoliageBlock):
			continue
		var field: Node3D = (node as FoliageBlock).outlive()
		if field == null:
			continue
		var layer := int(key[3])
		if not by_layer.has(layer):
			by_layer[layer] = {"nside": nside, "ipix": ipix, "layer": layer, "field": field, "since": Time.get_ticks_msec(),
					"ids": PackedInt64Array()}
		var ids: PackedInt64Array = by_layer[layer].ids
		ids.append((node as Node).get_instance_id())
		by_layer[layer].ids = ids
	for entry: Dictionary in by_layer.values():
		_kept.append(entry)


## Takes off those whose place is taken. [param laid]: (nside, ipix, layer) -> bool, is the layer laid all over that pixel?
func look(laid: Callable, now := Time.get_ticks_msec()) -> void:
	for i in mini(LOOKS, _kept.size()):
		if _next >= _kept.size():
			_next = 0
		var entry := _kept[_next]
		if not entry.has("laid") and laid.call(int(entry.nside), int(entry.ipix), int(entry.layer)):
			entry["laid"] = now
		if now - int(entry.since) > LONGEST_MS or now - int(entry.get("laid", now)) >= FoliageField.FADE_MS:
			_take_off(entry, true)
			_kept[_next] = _kept[_kept.size() - 1]
			_kept.pop_back()
			if _kept.is_empty():
				return
		else:
			_next += 1


func clear() -> void:
	for entry in _kept:
		_take_off(entry)
	_kept.clear()


func size() -> int:
	return _kept.size()


static func _take_off(entry: Dictionary, softly := false) -> void:
	if is_instance_valid(entry.field) and (entry.ids as PackedInt64Array).is_empty():  # a tower
		(entry.field as Node).queue_free()
	elif is_instance_valid(entry.field):
		for id: int in entry.ids:
			if softly:
				entry.field.let_go(id)
			else:
				entry.field.remove_block(id)
