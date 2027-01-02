class_name ForestScar
extends Node3D
## The way a ship opened through a forest, as a networked prop (Horizon type "forest_scar", items_def/forest_scar_def.json).
##
## The game server that flies the ship creates it (server/forest_scars.gd) and tells it again as the way grows; it carries the scar alone
## (NovaScars.to_data, about a kilobyte). Every machine that receives it, a server as a client, now or a day later, works out from it the
## same fallen trees and the same stumps: nothing else is sent. It goes once its trees have grown again, if they do.

## Horizon type and scene of the prop.
const TYPE := "forest_scar"
const SCENE := "scenes/planet/nova/forest_scar.tscn"
const GROUP := &"forest_scars"
const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
const Rocks := preload("res://scenes/planet/nova/nova_rock_collision.gd")
const Flying := preload("res://scenes/planet/nova/forest_debris.gd")
## Most points accepted from the network.
const MAX_POINTS := 4096

## The scar, {} until it came whole.
var scar := {}

var _data := {}  # every field received so far: an update only carries what changed
var _standing := false  # its trees stand again
var _flying: Node3D = null  # what flies off its trees, where that is drawn
var _down := {}  # a body of trunks -> what was down of it (Rocks.felled) when the scar was last told


## The prop's uuid for the scar [param id]: the same on every machine.
static func uuid_for(id: int) -> String:
	return PropSpawn.stable_uuid("forest_scar:%d" % id)


## The scar that the prop data [param data] carries, {} while incomplete or malformed.
static func scar_from(data: Dictionary) -> Dictionary:
	var way: Variant = data.get("way")
	var from: Variant = data.get("from")
	if not way is Array or not from is Array or (from as Array).size() != 3:
		return {}
	if (way as Array).size() < 10 or (way as Array).size() > 5 * MAX_POINTS:
		return {}
	var all: Array = way + from
	for key: String in ["id", "half_m", "start", "keep_s", "regrow_s", "number", "burn", "burn_from"]:
		all.append(data.get(key))
	for n: Variant in all:
		if typeof(n) not in [TYPE_INT, TYPE_FLOAT] or not is_finite(float(n)):
			return {}
	var told := {"body": str(data.get("body", "")), "from": from, "way": way, "id": int(data.id)}
	for key: String in ["half_m", "start", "keep_s", "regrow_s", "number", "burn", "burn_from"]:
		told[key] = float(data[key])
	return Scars.measured(Scars.from_data(told))


## PropSync: the replicated fields of this scar.
func apply_prop_data(data: Dictionary) -> void:
	_data.merge(data, true)
	if is_inside_tree() and (data.has("way") or scar.is_empty()):
		_lay()


func _enter_tree() -> void:
	add_to_group(GROUP)
	_lay()


func _exit_tree() -> void:
	if not scar.is_empty():
		Scars.remove(int(scar.id))
		Rocks.settle(get_tree(), scar)


## Once its time is up, the colliders of its trees are back: those drawn grow again from then on (foliage_cull.glsl).
func _process(_delta: float) -> void:
	if not _standing and not scar.is_empty() and float(scar.keep_s) > 0.0 and Scars.age(scar) > float(scar.keep_s):
		_standing = true
		Rocks.settle(get_tree(), scar)


func _lay() -> void:
	var told := scar_from(_data)
	if told.is_empty():
		return
	scar = told
	Scars.add(scar)
	Rocks.follow(get_tree(), scar, _fell)
	if Flying.seen() and Scars.age(scar) < Flying.LATE_S:
		if not is_instance_valid(_flying):
			_flying = Flying.under(self, scar)
		_flying.mow(scar)


## Rocks.follow: what is [param down] of [param piece] now.
func _fell(piece: StaticBody3D, down: PackedByteArray) -> void:
	if is_instance_valid(_flying) and piece.is_inside_tree():
		var before: PackedByteArray = _down.get(piece, PackedByteArray())
		before.resize(down.size())
		for i in down.size():
			if down[i] != 0 and before[i] == 0:
				var owner_id := piece.get_shape_owners()[i]
				var place := piece.shape_owner_get_transform(owner_id)
				var trunk := piece.shape_owner_get_shape(owner_id, 0)
				var wide := place.basis.x.length()
				var foot := (get_parent() as Node3D).to_local(piece.to_global(place.origin))
				_flying.broke(scar, foot, Rocks.half_wide(trunk) * wide, Rocks.high_of(trunk) * wide)
		_down[piece] = down.duplicate()
	Rocks.fell_more(piece, down)
