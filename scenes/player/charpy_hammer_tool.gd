class_name CharpyHammerTool
extends Node3D
## CLIENT, admin: Charpy's hammer (key 3, or the Admin category of the spawn wheel). A beam from the hand
## to where the player looks; a left click on a vehicle asks the server for a blow there -- the shape and
## the speed chosen here (CharpyHammer), as if the vehicle had run into it. The wheel sets the speed, Shift
## + the wheel the shape; the strip at the bottom of the screen says which, and the energy it makes.
##
## Flow: aimed vehicle -> {"action": "admin_charpy_hit", uuid, shape, kmh, point and normal in the
## vehicle's frame} -> PlayerServer checks the admin role, builds the blow (CharpyHammer.impact_of) and
## hands it to Vehicle.charpy_impact.

## Max aim distance (m).
const REACH := 300.0
## Where the beam starts, on the player's body (the cleanup tool's hand).
const HAND_OFFSET := Vector3(0.4, 1.0, -0.4)

## The shape and the speed the next blow takes (CharpyHammer.SHAPES key, km/h).
var shape: String = "pole"
var kmh: int = 50

var _camera: Camera3D = null
var _player: Node = null
var _ray: RayCast3D = null
var _line: MeshInstance3D = null
var _line_mesh: ImmediateMesh = null
var _line_mat: StandardMaterial3D = null
var _strip: Label = null
var _active := false
var _target: Vehicle = null


## Wire the tool to the local player's camera and build its beam and strip (after add_child, like
## AdminCleanupTool.setup).
func setup(camera: Camera3D, player: Node) -> void:
	_camera = camera
	_player = player
	_ray = Globals.make_camera_ray(_camera, REACH, Globals.MASK_OBSTACLE)
	_line_mat = StandardMaterial3D.new()
	_line_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_line_mat.vertex_color_use_as_albedo = true
	_line_mesh = ImmediateMesh.new()
	_line = MeshInstance3D.new()
	_line.mesh = _line_mesh
	_line.material_override = _line_mat
	_line.top_level = true
	_line.visible = false
	add_child(_line)
	var layer := CanvasLayer.new()
	add_child(layer)
	_strip = Label.new()
	_strip.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_strip.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_strip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_strip.offset_bottom = -90.0
	_strip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_strip.add_theme_color_override("font_outline_color", Color.BLACK)
	_strip.add_theme_constant_override("outline_size", 6)
	_strip.visible = false
	layer.add_child(_strip)


## Whether the hammer is out (PlayerClient leaves the wheel to it then).
func is_active() -> bool:
	return _active


## Take the hammer out or put it away. Only for a player whose token holds an admin role (the server checks
## again); out, it puts the perforator away.
func set_active(on: bool) -> void:
	if on and not AdminRoles.grants_admin(PlayerServices.token_roles()):
		on = false
	if _active == on:
		return
	_active = on
	if _line != null:
		_line.visible = on
		_line_mesh.clear_surfaces()
	if _strip != null:
		_strip.visible = on
	_target = null
	if on:
		if _player != null and _player.has_method("stow_mining_tool"):
			_player.stow_mining_tool()  # one tool in hand at a time
		if _player != null and _player.get("admin_cleanup_tool") != null:
			_player.admin_cleanup_tool.set_active(false)
		_say()


func _unhandled_input(event: InputEvent) -> void:
	if _camera == null:
		return
	if event.is_action_pressed(&"charpy_hammer") and not event.is_echo():
		set_active(not _active)
		get_viewport().set_input_as_handled()
		return
	if not _active or not (event is InputEventMouseButton) or not event.pressed:
		return
	var button := (event as InputEventMouseButton).button_index
	if button == MOUSE_BUTTON_WHEEL_UP or button == MOUSE_BUTTON_WHEEL_DOWN:
		var notch := 1 if button == MOUSE_BUTTON_WHEEL_UP else -1
		if (event as InputEventMouseButton).shift_pressed:
			shape = CharpyHammer.next_shape(shape, notch)
		else:
			kmh = CharpyHammer.next_kmh(kmh, notch)
		_say()
		get_viewport().set_input_as_handled()
	elif button == MOUSE_BUTTON_LEFT:
		_strike()
		get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	if not _active or _camera == null:
		return
	_update_target()
	_draw_line()


func _update_target() -> void:
	var before := _target
	_target = null
	_ray.force_raycast_update()
	if _ray.is_colliding():
		var node: Node = _ray.get_collider()
		while node != null and not (node is Vehicle):
			node = node.get_parent()
		if node != null and (node as Vehicle).uuid != "":
			_target = node
	if _target != before:
		_say()


## The strip: the shape, the speed, and the energy it makes on the aimed vehicle (or a 1.4 t truck).
func _say() -> void:
	if _strip == null:
		return
	var mass := _target.mass if _target != null else 1425.0
	_strip.text = tr("%%CHARPY_HAMMER_STRIP") % [tr(str(CharpyHammer.SHAPES[shape].label)), kmh,
			roundi(CharpyHammer.energy_j(shape, kmh, mass) / 1000.0)]


## Orange beam; white when it is on a vehicle the click would hit.
func _draw_line() -> void:
	_line_mesh.clear_surfaces()
	var col := Color(1.0, 1.0, 1.0) if _target != null else Color(1.0, 0.5, 0.1)
	var start: Vector3 = (_player as Node3D).to_global(HAND_OFFSET) if _player is Node3D else _camera.global_position
	var end := _ray.get_collision_point() if _ray.is_colliding() \
			else _camera.global_position - _camera.global_transform.basis.z * REACH
	_line_mesh.surface_begin(Mesh.PRIMITIVE_LINES, _line_mat)
	_line_mesh.surface_set_color(col)
	_line_mesh.surface_add_vertex(start)
	_line_mesh.surface_set_color(col)
	_line_mesh.surface_add_vertex(end)
	_line_mesh.surface_end()


## Ask the server for the blow where the beam meets the aimed vehicle: point, outward normal and look, in
## the vehicle's own frame (stable, wherever it is in the system).
func _strike() -> void:
	if _target == null or not _ray.is_colliding() or _player == null:
		return
	var to_mine := _target.global_transform.affine_inverse()
	var p := to_mine * _ray.get_collision_point()
	var n := to_mine.basis * _ray.get_collision_normal()
	var d := to_mine.basis * -_camera.global_transform.basis.z
	_player.client_send_action_to_server({"action": "admin_charpy_hit", "uuid": _target.uuid, "shape": shape,
			"kmh": kmh, "p": {"x": p.x, "y": p.y, "z": p.z}, "n": {"x": n.x, "y": n.y, "z": n.z},
			"d": {"x": d.x, "y": d.y, "z": d.z}})
	print("[Charpy] hammer: %s at %d km/h on %s" % [shape, kmh, _target.name])
