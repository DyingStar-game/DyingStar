extends RefCounted
## The tiles of an Earth-like massif (DmFineField) take one another's place without a jump. Each knows the shape it has in the
## coarser tile that holds it (DmMassifNative.Coarser, in its mesh's CUSTOM1 and CUSTOM2; dm_earth.gdshader): four tiles replace a
## coarser one with its shape, all at once, then take their own in MORPH_S; the other way they go back to it first, and the coarser
## one replaces them then. Main thread. Loaded by path.
##
## A tile here is DmFineField's: {"node": MeshInstance3D or null while it is built, "join": its strips to coarser tiles, ...}.

## Seconds a tile takes from one shape to the other.
const MORPH_S := 0.8
## The shader's word for it: 1 the coarser tile's shape, 0 its own.
const SHAPE := &"dm_coarser"

## A tile drawn and no longer wanted -> the wanted ones that replace it, together, once all are built.
var _splits := {}
## A wanted tile -> those drawn that it replaces, once built.
var _merges := {}
## The wanted tiles named above: hidden until their turn.
var _waiting := {}
## The tiles not in their own shape: key -> SHAPE.
var _shapes := {}
## The strips of the tiles replaced since the last joins: they close the edges until the next.
var _strays: Array[Node] = []


## Whether the tile [param key], just built, is drawn at once.
func shows(key: String, wanted: Dictionary) -> bool:
	return wanted.has(key) and not _waiting.has(key)


## Who replaces whom, for a new [param wanted] (DmFineField._wanted) over the [param tiles] there are.
func plan(tiles: Dictionary, wanted: Dictionary) -> void:
	_splits.clear()
	_merges.clear()
	_waiting.clear()
	var olds := {}
	for key: String in tiles:
		if not wanted.has(key) and _drawn(tiles[key]):
			olds[key] = true
	for key: String in olds:
		var over := _holder(key, wanted)
		if over != "":
			(_merges.get_or_add(over, []) as Array).append(key)
			_waiting[over] = true
	for key: String in wanted:
		if tiles.has(key) and _drawn(tiles[key]):
			continue
		var old := "" if olds.is_empty() else _holder(key, olds)
		if old != "":
			(_splits.get_or_add(old, []) as Array).append(key)
			_waiting[key] = true
		elif not _waiting.has(key) and tiles.has(key) and tiles[key].node != null:
			(tiles[key].node as Node3D).visible = true


## A frame of [param delta] seconds: the tiles that are ready take their place. True when no tile waits for its turn.
func step(tiles: Dictionary, delta: float) -> bool:
	for old: String in _splits.keys():
		var news: Array = _splits[old]
		if news.all(func(key: String) -> bool: return tiles.has(key) and tiles[key].node != null):
			for key: String in news:
				_shapes[key] = 1.0
				tell(tiles[key].node, key)
				_draw(tiles[key], key)
			_drop(tiles, old)
			_splits.erase(old)
	var going := {}
	for over: String in _merges.keys():
		if not tiles.has(over) or tiles[over].node == null:
			continue
		var there := true
		for key: String in _merges[over]:
			going[key] = true
			there = there and (not tiles.has(key) or float(_shapes.get(key, 0.0)) >= 1.0)
		if there:
			for key: String in _merges[over]:
				_drop(tiles, key)
			_draw(tiles[over], over)
			_merges.erase(over)
	for key: String in going:
		if tiles.has(key):
			_shapes.get_or_add(key, 0.0)
	for key: String in _shapes.keys():
		if not tiles.has(key):
			_shapes.erase(key)
			continue
		_shapes[key] = move_toward(_shapes[key], 1.0 if going.has(key) else 0.0, delta / MORPH_S)
		tell(tiles[key].node, key)
		if tiles[key].has("join"):
			tell(tiles[key].join, key)
		if _shapes[key] == 0.0:
			_shapes.erase(key)
	return _splits.is_empty() and _merges.is_empty()


## The strips have been laid anew: those kept of the tiles replaced go.
func joined() -> void:
	for join in _strays:
		if is_instance_valid(join):
			join.queue_free()
	_strays.clear()


## Gives [param mi], the tile [param key] or its strips, the shape that tile has now.
func tell(mi: GeometryInstance3D, key: String) -> void:
	mi.set_instance_shader_parameter(SHAPE, smoothstep(0.0, 1.0, float(_shapes.get(key, 0.0))))


static func _drawn(tile: Dictionary) -> bool:
	return tile.node != null and (tile.node as Node3D).visible


func _draw(tile: Dictionary, key: String) -> void:
	(tile.node as Node3D).visible = true
	_waiting.erase(key)


## The tile [param key] goes; its strips stay until the next joins.
func _drop(tiles: Dictionary, key: String) -> void:
	if not tiles.has(key):
		return
	var tile: Dictionary = tiles[key]
	var mi: MeshInstance3D = tile.node
	if tile.has("join"):
		var join: Node3D = tile.join
		mi.remove_child(join)
		join.position = mi.position
		mi.get_parent().add_child(join)
		_strays.append(join)
	mi.visible = false
	mi.queue_free()
	tile.dead = true
	tiles.erase(key)


## The tile among [param some] that holds the tile [param key] ("level_ix_iy"), "" when none does.
static func _holder(key: String, some: Dictionary) -> String:
	var at := key.split("_")
	var ix := int(at[1])
	var iy := int(at[2])
	for level in range(int(at[0]) - 1, -1, -1):
		ix >>= 1
		iy >>= 1
		var over := "%d_%d_%d" % [level, ix, iy]
		if some.has(over):
			return over
	return ""
