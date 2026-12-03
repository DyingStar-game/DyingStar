@tool
extends Node3D

## The guides drawn over the TurnTable's asset: a grey floor that takes its shadow, a ground grid and the X/Y/Z
## axes at the origin (they stay),
## the asset's bounding box, its pivot and its three dimensions (they turn with the asset, under the
## stage's turntable). Lines only, unshaded, sized to the asset: from a bolt to a building.
##
## The floor and the grid sit under the asset's base, so it always stands on them; the axes stay at the asset's
## origin, so an origin that is not at the base shows as axes off the floor (the inspector gives the offset).
## Each guide can be hidden on its own; hide_all() clears them for a clean capture and show_again() brings back
## what was shown.

const Units := preload("res://addons/dyingstar/turntable/turntable_units.gd")
const ScaleFigure := preload("res://addons/dyingstar/turntable/scale_figure.gd")

## Guide names, for the toolbar's switches.
const GRID := &"grid"
const AXES := &"axes"
const BOUNDS := &"bounds"
const PIVOT := &"pivot"
const DIMENSIONS := &"dimensions"
## A plain grey floor at height 0 that takes the asset's shadow: how it sits on the ground under the light.
const GROUND := &"ground"
## A person of 1.80 m standing beside the asset (scale_figure.gd): its size at a glance.
const HUMAN := &"human"
const ALL: Array[StringName] = [GRID, AXES, BOUNDS, PIVOT, DIMENSIONS, GROUND, HUMAN]
## The floor's colour: a mid grey, so it neither tints nor outshines the asset.
const GROUND_COLOR := Color(0.32, 0.32, 0.32)

## Grid lines on each side of the origin, at the chosen spacing.
const GRID_LINES := 10
const GRID_COLOR := Color(1.0, 1.0, 1.0, 0.18)
const GRID_MAJOR_COLOR := Color(1.0, 1.0, 1.0, 0.35)
const AXIS_COLORS := [Color(0.96, 0.28, 0.32), Color(0.45, 0.85, 0.3), Color(0.3, 0.55, 1.0)]
## The DyingStar amber (the editor's accent once in the game's colours): the asset's own guides.
const BOUNDS_COLOR := Color(1.0, 0.73, 0.03, 0.9)
## Label size on screen, pixels.
const LABEL_SIZE := 22

var _shown := {GRID: true, AXES: true, BOUNDS: true, PIVOT: false, DIMENSIONS: true, GROUND: true, HUMAN: false}
var _hidden_for_capture := false
## Height of the asset's base in the stage, where the floor and the grid are drawn.
var _floor_y := 0.0
var _fixed: MeshInstance3D
var _ground: MeshInstance3D
var _turning: Node3D
var _box: MeshInstance3D
var _pivot: MeshInstance3D
var _labels: Array[Label3D] = []
var _figure: ScaleFigure
## The asset's box, for the person to stand beside.
var _bounds := AABB()


func _init() -> void:
	name = "Guides"
	_fixed = _mesh_node("GridAndAxes", false)
	add_child(_fixed)
	_ground = MeshInstance3D.new()
	_ground.name = "Ground"
	_ground.mesh = PlaneMesh.new()
	var floor_material := StandardMaterial3D.new()
	floor_material.albedo_color = GROUND_COLOR
	floor_material.roughness = 1.0
	_ground.material_override = floor_material
	_ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ground)
	_turning = Node3D.new()
	_turning.name = "AssetGuides"
	_box = _mesh_node("Bounds", true)
	_turning.add_child(_box)
	_pivot = _mesh_node("Pivot", true)
	_turning.add_child(_pivot)
	for axis in 3:
		var label := Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.fixed_size = true
		label.pixel_size = 0.0012
		label.font_size = LABEL_SIZE
		label.outline_size = 6
		label.no_depth_test = true
		label.modulate = AXIS_COLORS[axis].lightened(0.35)
		_turning.add_child(label)
		_labels.append(label)
	_figure = ScaleFigure.new()
	_figure.visible = false
	_turning.add_child(_figure)


## Hang the guides that turn with the asset under [param table] (the stage's turntable).
func attach_to(table: Node3D) -> void:
	if _turning.get_parent() != null:
		_turning.get_parent().remove_child(_turning)
	table.add_child(_turning)


## Redraw every guide for an asset filling [param bounds] (the turntable at rest).
func fit(bounds: AABB) -> void:
	var spacing := Units.grid_spacing(bounds)
	_floor_y = bounds.position.y
	_bounds = bounds
	_draw_grid_and_axes(spacing, maxf(bounds.size.length() * 0.6, spacing * 2.0))
	# The floor spans the grid, just under it so the lines stay on top.
	(_ground.mesh as PlaneMesh).size = Vector2.ONE * spacing * GRID_LINES * 2.0
	_ground.position = Vector3(0.0, _floor_y - spacing * 0.002, 0.0)
	_draw_box(bounds)
	_draw_pivot(maxf(bounds.size.length() * 0.08, spacing * 0.5))
	_place_labels(bounds)
	_apply()


## Show or hide the guide [param guide] (one of [constant ALL]).
func set_shown(guide: StringName, on: bool) -> void:
	_shown[guide] = on
	_apply()


func is_shown(guide: StringName) -> bool:
	return bool(_shown.get(guide, false))


## Hide every guide (a clean capture); show_again() brings back those that were shown.
func hide_all() -> void:
	_hidden_for_capture = true
	_apply()


func show_again() -> void:
	_hidden_for_capture = false
	_apply()


func _apply() -> void:
	var on := not _hidden_for_capture
	_fixed.visible = on and (is_shown(GRID) or is_shown(AXES))
	# The floor stays in a clean capture: it is part of the picture (the shadow), not a guide drawn over it.
	_ground.visible = is_shown(GROUND)
	_box.visible = on and is_shown(BOUNDS)
	_pivot.visible = on and is_shown(PIVOT)
	for label in _labels:
		label.visible = on and is_shown(DIMENSIONS)
	# The person stays in a clean capture too: the picture shows the asset's size, as the floor shows its shadow.
	_figure.visible = is_shown(HUMAN) and _figure.place(_bounds, _floor_y)
	# Grid and axes share a mesh: redraw it when only one of the two is wanted.
	if _fixed.mesh != null and _fixed.get_meta(&"drawn", Vector2i(-1, -1)) != Vector2i(int(is_shown(GRID)), int(is_shown(AXES))):
		_draw_grid_and_axes(_fixed.get_meta(&"spacing", 1.0), _fixed.get_meta(&"reach", 1.0))


func _draw_grid_and_axes(spacing: float, reach: float) -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	if is_shown(GRID):
		var extent := spacing * GRID_LINES
		for i in range(-GRID_LINES, GRID_LINES + 1):
			var color := GRID_MAJOR_COLOR if i % 5 == 0 else GRID_COLOR
			var offset := i * spacing
			_line(mesh, Vector3(offset, _floor_y, -extent), Vector3(offset, _floor_y, extent), color)
			_line(mesh, Vector3(-extent, _floor_y, offset), Vector3(extent, _floor_y, offset), color)
	if is_shown(AXES):
		var ends := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
		for axis in 3:
			_line(mesh, Vector3.ZERO, ends[axis] * reach, AXIS_COLORS[axis])
	mesh.surface_end()
	_fixed.mesh = mesh if mesh.get_surface_count() > 0 else null
	_fixed.set_meta(&"spacing", spacing)
	_fixed.set_meta(&"reach", reach)
	_fixed.set_meta(&"drawn", Vector2i(int(is_shown(GRID)), int(is_shown(AXES))))


func _draw_box(bounds: AABB) -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for edge in 12:
		var ends := _box_edge(bounds, edge)
		_line(mesh, ends[0], ends[1], BOUNDS_COLOR)
	mesh.surface_end()
	_box.mesh = mesh


## The asset's origin: a small cross of the three axes, where the asset's own 0 is.
func _draw_pivot(size: float) -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var ends := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	for axis in 3:
		_line(mesh, -ends[axis] * size, ends[axis] * size, AXIS_COLORS[axis].lightened(0.4))
	mesh.surface_end()
	_pivot.mesh = mesh


## Each dimension's label at the middle of an edge of the box along it.
func _place_labels(bounds: AABB) -> void:
	var low := bounds.position
	var high := bounds.end
	var middle := bounds.get_center()
	_labels[0].position = Vector3(middle.x, low.y, high.z)
	_labels[1].position = Vector3(high.x, middle.y, high.z)
	_labels[2].position = Vector3(high.x, low.y, middle.z)
	var names := ["W", "H", "D"]
	for axis in 3:
		_labels[axis].text = "%s %s" % [names[axis], Units.length_text(bounds.size[axis])]


static func _box_edge(bounds: AABB, edge: int) -> Array:
	var a := bounds.position
	var b := bounds.end
	var corners := [Vector3(a.x, a.y, a.z), Vector3(b.x, a.y, a.z), Vector3(b.x, a.y, b.z), Vector3(a.x, a.y, b.z),
			Vector3(a.x, b.y, a.z), Vector3(b.x, b.y, a.z), Vector3(b.x, b.y, b.z), Vector3(a.x, b.y, b.z)]
	var pairs := [[0, 1], [1, 2], [2, 3], [3, 0], [4, 5], [5, 6], [6, 7], [7, 4], [0, 4], [1, 5], [2, 6], [3, 7]]
	return [corners[pairs[edge][0]], corners[pairs[edge][1]]]


static func _line(mesh: ImmediateMesh, from: Vector3, to: Vector3, color: Color) -> void:
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(from)
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(to)


## A node for lines in their own colours, unlit; [param on_top] draws through the asset.
static func _mesh_node(node_name: String, on_top: bool) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = node_name
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.no_depth_test = on_top
	node.material_override = material
	return node
