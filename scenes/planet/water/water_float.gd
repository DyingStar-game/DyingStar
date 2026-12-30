class_name WaterFloat
extends RefCounted
## What makes a body float, drift, slam into the water, fill and sink (FloatSim, docs/WATER.md). One of these per body, kept where its
## physics runs (the server, or a body off the network): update from its physics frame, push from its _integrate_forces.

const NATIVE_PATH := "res://scenes/planet/water/FloatNative.cs"
const NATIVE_METHODS: Array[String] = ["Known", "Make", "Take", "Hole", "Open", "Leak", "Water", "Step", "Told", "Blow", "Over", "Hull"]
## Seconds between two looks at the water: near it or in it, and far from any.
const EVERY_S := 0.2
const FAR_EVERY_S := 1.5
## Water further under a body than this (m) is far.
const NEAR_M := 60.0
const NO_WAVES: PackedFloat32Array = []

## The model's name, that bodies alike share a hull by, the hull's cells (m), and the share of the inside that no water can take.
var model := ""
var cell_m := 0.25
var solid := 0.1
## The holes every body of this kind has, as leak takes them: under each room, and between two of them (m2).
var leaks := Vector2.ZERO
## In the water at the last step.
var wet := false
## The water here, null when there is none.
var place: PlanetWater.Place = null

var _water: PlanetWater = null
var _native: RefCounted = null
var _made := false
var _left_s := 0.0

static var _script: Script = null


func _init(model_name: String, cell: float, solid_share: float) -> void:
	model = model_name
	cell_m = cell
	solid = solid_share
	if _script == null:
		_script = NativeScript.load_usable(NATIVE_PATH, NATIVE_METHODS)
	if _script != null:
		_native = _script.new()


## Brings the water under [param body] up to date.
func update(body: Node3D, delta: float) -> void:
	_left_s -= delta
	if _left_s > 0.0 or _native == null:
		return
	_water = PlanetWater.of(body)
	place = null
	_left_s = FAR_EVERY_S
	if _water == null:
		return
	var at := _water.frame.to_local(body.global_position)
	var here := _water.look(at)
	if here == null or at.length() - here.level > NEAR_M:
		return
	place = here
	_left_s = EVERY_S
	if not _made:
		_made = _get_ready(body)
		if _made and leaks != Vector2.ZERO:
			leak(leaks.x, leaks.y)
	if _made:
		_native.call("Water", here.level, here.current, here.fall, here.keep)


## Gives [param state] what the water does to it this tick.
func push(state: PhysicsDirectBodyState3D) -> void:
	wet = false
	if place == null or not _made:
		return
	PlanetWater.bring(place.sea)
	wet = _native.call("Step", state, _water.frame.global_transform, place.sea.swell if place.sea != null else null, PlanetWater.now())


## Lets the water into every room of the hull by [param area] m2 at its lowest point, [param doors] m2 between two rooms that touch: a
## body with no hole of its own said.
func leak(area: float, doors := 0.0) -> void:
	if _made:
		_native.call("Leak", area, doors)


## A way in for the water, at [param at] (the body's frame), of [param area] m2: its number, for open; -1 when no room is near.
func hole(at: Vector3, area: float) -> int:
	return int(_native.call("Hole", at, area)) if _made else -1


func open(index: int, area: float) -> void:
	_native.call("Open", index, area)


func is_made() -> bool:
	return _made


## [the share of it under water, the water aboard (m3), the hardest pressure on its skin (Pa), the force of the water against it (N)].
func told() -> Vector4:
	return _native.call("Told") if _made else Vector4.ZERO


## [volume (m3), cells, panels, rooms] of its hull.
func hull() -> Vector4:
	return _native.call("Hull") if _made else Vector4.ZERO


func _get_ready(body: Node3D) -> bool:
	if not _native.call("Known", model):
		var faces: Array[PackedVector3Array] = []
		var to: Array[Transform3D] = []
		for node in body.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			if mi.mesh == null or not _shown(mi, body) or mi.is_in_group(&"not_in_water"):
				continue
			faces.append(mi.mesh.get_faces())
			to.append(LocalFrame.of(mi, body))
		if faces.is_empty():
			return false
		_native.call("Make", model, faces, to, cell_m, solid)
	return _native.call("Take", model)


static func _shown(mi: Node3D, body: Node) -> bool:
	var n: Node = mi
	while n != null and n != body:
		if n is Node3D and not (n as Node3D).visible:
			return false
		n = n.get_parent()
	return true
