class_name ForestScars
extends Node
## SERVER: the ways ships open through the forests (NovaClearing), shared with every machine as ForestScar props: created as soon as the
## first tree breaks, told again while they grow, and deleted once their trees have grown again, when they do (NovaClearing.keep_s).

const Clearing := preload("res://scenes/planet/nova/nova_clearing.gd")
const Scars := preload("res://scenes/planet/nova/nova_scars.gd")
## A way that grows is told again so often at most (ms).
const TELL_MS := 100
const SWEEP_MS := 5000

## Hooks into the server, bound by server.gd (tests pass their own).
## func(data: Dictionary): create a prop (see NetworkOrchestrator.spawn_prop_authoritative).
var spawn_prop: Callable
## func(uuid: String, props: Dictionary, type: String): change a prop's fields, replicated and persisted.
var update_prop: Callable
## func(uuid: String, type: String): delete a prop.
var delete_prop: Callable
var now_ms: Callable = func() -> int: return Time.get_ticks_msec()

var _open := {}  # scar id -> {planet, scar, done, changed, next_ms (0: not created yet)}
var _next_sweep := 0


func _ready() -> void:
	Clearing.of(get_tree()).grown.connect(_on_grown)


func _on_grown(planet: Planet, scar: Dictionary, done: bool, _body: RigidBody3D) -> void:
	var way: Dictionary = _open.get_or_add(int(scar.id), {"next_ms": 0})
	way.merge({"planet": planet, "scar": scar, "done": done, "changed": true}, true)


func _process(_delta: float) -> void:
	var now := int(now_ms.call())
	for id: int in _open.keys():
		var way: Dictionary = _open[id]
		if way.changed and (way.done or now >= int(way.next_ms)) and is_instance_valid(way.planet):
			_publish(id, way)
			way.changed = false
			way.next_ms = now + TELL_MS
		if way.done or not is_instance_valid(way.planet):
			_open.erase(id)
	if now >= _next_sweep:
		_next_sweep = now + SWEEP_MS
		_sweep()


func _publish(id: int, way: Dictionary) -> void:
	var uuid := ForestScar.uuid_for(id)
	var data := Scars.to_data(way.scar)
	if int(way.next_ms) > 0:
		update_prop.call(uuid, {"from": data.from, "way": data.way}, ForestScar.TYPE)
		return
	data.merge({"type": ForestScar.TYPE, "uuid": uuid, "scenename": ForestScar.SCENE, "parent_id": (way.planet as Planet).uuid,
			"position": {"x": data.from[0], "y": data.from[1], "z": data.from[2]}, "rotation": {"x": 0.0, "y": 0.0, "z": 0.0}})
	spawn_prop.call(data)


## Deletes the scars whose trees have grown again.
func _sweep() -> void:
	for node in get_tree().get_nodes_in_group(ForestScar.GROUP):
		var scar: Dictionary = (node as ForestScar).scar
		if not scar.is_empty() and float(scar.keep_s) > 0.0 and Scars.age(scar) > float(scar.keep_s) + float(scar.regrow_s):
			delete_prop.call(ForestScar.uuid_for(int(scar.id)), ForestScar.TYPE)
