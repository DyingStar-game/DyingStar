@tool
extends "res://addons/dyingstar/asset_library/asset_stage.gd"

## The TurnTable's 3D view: the asset library's stage (its own world, a framed camera, the asset's scripts
## taken off) with what an inspection needs on top: the asset turning on a turntable, a camera that can be
## put back on it or on a named view, a background of one's choice and room for the guides.
##
## The asset is never touched: it hangs under a turntable node and only that node turns. Everything a
## view mode or a lighting does goes on instance properties of this copy (material_override, the
## viewport's debug_draw) or in this stage's own world, never into a resource on disk.

## The asset turned on the turntable while the camera stays: emitted when an asset is put on the stage,
## with the box it fills in the stage's space (before any turn).
signal asset_shown(node: Node3D, bounds: AABB)
## The stage is empty again.
signal asset_cleared

## The game's reference field of view (vertical degrees, ADR 0032): an asset is looked at here through the
## lens a player sees it through, not the library's long one.
const GAME_FIELD_OF_VIEW: float = preload("res://scenes/globals/settings_manager.gd").DEFAULT_FOV
## Named views: yaw and pitch of the camera, in radians.
const VIEWS := {
	&"front": Vector2(0.0, 0.0),
	&"back": Vector2(PI, 0.0),
	&"left": Vector2(-PI * 0.5, 0.0),
	&"right": Vector2(PI * 0.5, 0.0),
	&"top": Vector2(0.0, 1.39),
	&"three_quarter": Vector2(0.6, 0.35),
}
## The turntable's speed, degrees per second, as it starts.
const DEFAULT_SPIN_DEG := 30.0

## Turning by itself.
var spinning := false
## Degrees per second, negative to turn the other way.
var spin_speed_deg := DEFAULT_SPIN_DEG

## What the asset hangs from: the only node that turns.
var _table: Node3D
## The asset's box in the stage's space, the table at rest.
var _bounds := AABB()
## The table's angle, radians.
var _angle := 0.0


func _init() -> void:
	super()  # the library stage's world, light and camera: not built unless asked for explicitly
	# The library's stage draws only when told to (its thumbnails); this one is looked at.
	render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	transparent_bg = false
	set_field_of_view(GAME_FIELD_OF_VIEW)
	_table = Node3D.new()
	_table.name = "Table"
	add_child(_table)


func _process(delta: float) -> void:
	if spinning and has_content():
		set_angle(_angle + deg_to_rad(spin_speed_deg) * delta)


## Put [param node] on the turntable, in place of what was there, and frame it.
func show_node(node: Node3D) -> void:
	clear()
	_content = node
	_angle = 0.0
	_table.transform = Transform3D.IDENTITY
	_table.add_child(node)
	_draw_probes_every_frame(node)
	_bounds = _bounds_of(node)
	frame()
	asset_shown.emit(node, _bounds)


## Have the reflection probes of [param node] drawn every frame, on this copy only. A probe is drawn once, then
## again each time it moves, and it lights nothing while it is being drawn: on a table that turns, the asset
## blinked between its look with the probe and its look without (the crusher's metal). Drawn every frame, a
## probe keeps its last picture meanwhile. Measured on the crusher: +0.7 ms a frame.
func _draw_probes_every_frame(node: Node3D) -> void:
	var probes := node.find_children("*", "ReflectionProbe", true, false)
	if node is ReflectionProbe:
		probes.append(node)
	for probe: ReflectionProbe in probes:
		probe.update_mode = ReflectionProbe.UPDATE_ALWAYS


func clear() -> void:
	var had := has_content()
	if had:
		_table.remove_child(_content)
		_content.queue_free()
	_content = null
	_bounds = AABB()
	if had:
		asset_cleared.emit()


## The asset on the stage, or null.
func content() -> Node3D:
	return _content if has_content() else null


## The box the asset fills, the turntable at rest.
func bounds() -> AABB:
	return _bounds


## The node the asset hangs from (the guides that turn with the asset go under it too).
func table() -> Node3D:
	return _table


## The turntable's angle, in radians, around the vertical through the asset's centre.
func angle() -> float:
	return _angle


func set_angle(radians: float) -> void:
	_angle = wrapf(radians, 0.0, TAU)
	var axis := Vector3(_bounds.get_center().x, 0.0, _bounds.get_center().z)
	var turn := Basis(Vector3.UP, _angle)
	_table.transform = Transform3D(turn, axis - turn * axis)


## Back to the whole asset in view, from where the camera looks now.
func frame() -> void:
	_centre = _bounds.get_center() if has_content() else Vector3.ZERO
	_radius = maxf(_bounds.size.length() * 0.5, 0.01) if has_content() else 1.0
	_zoom = 1.0
	_place_camera()


## Look from one of [constant VIEWS], the whole asset in frame.
func look_from(view: StringName) -> void:
	var angles: Vector2 = VIEWS.get(view, VIEWS[&"three_quarter"])
	_yaw = angles.x
	_pitch = clampf(angles.y, -MAX_PITCH, MAX_PITCH)
	frame()


## The camera, for what has to read it (the guides' labels, a capture).
func camera() -> Camera3D:
	return _camera


## How far the camera is from what it looks at, metres.
func view_distance() -> float:
	return _distance()
