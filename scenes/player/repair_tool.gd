class_name RepairTool
extends Node3D
## CLIENT: the repair wrench (key 4), once the player owns one (taken from the ground, a ToolProp of kind
## "repair"). Aimed at a damageable body (a vehicle, a prop with a CharpyBody) within VehicleRepair.REACH_M,
## holding the left button strikes a stroke every VehicleRepair.STROKE_S: the server takes the nearest dent in
## and gives the zone some health back, up to VehicleRepair.FIELD_CEILING. Under the crosshair, what the stroke
## would do (VehicleRepair.readout).
##
## Flow: key 4 -> {"action": "repair_tool_hold", "out"} (the server learns the wrench is out: E with nothing
## aimed then puts it down) -> held click -> {"action": "repair_stroke", uuid, "p" in the body's frame}
## -> PlayerServer checks ownership, reach and pace, then VehicleRepair.mend_target.

## Where the readout's top sits under the screen's centre (px).
const BELOW_CROSSHAIR := 34.0
## How far the aim ray looks (m): longer than the reach, the third-person camera sits behind the player.
const RAY_M := 8.0

var _camera: Camera3D = null
var _player: Node = null
var _ray: RayCast3D = null
var _label: Label = null
var _active := false
var _holding := false
var _next_stroke_ms := 0
var _target: Node3D = null
var _point := Vector3.ZERO


## Wire the tool to the local player's camera and build its readout (after add_child, like CharpyHammerTool).
func setup(camera: Camera3D, player: Node) -> void:
	_camera = camera
	_player = player
	_ray = Globals.make_camera_ray(_camera, RAY_M, Globals.MASK_OBSTACLE)
	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	_label.anchor_top = 0.5
	_label.anchor_bottom = 0.5
	_label.offset_top = BELOW_CROSSHAIR
	_label.offset_bottom = BELOW_CROSSHAIR
	_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_font_size_override("font_size", 18)
	_label.add_theme_color_override("font_outline_color", Color.BLACK)
	_label.add_theme_constant_override("outline_size", 6)
	_label.visible = false
	layer.add_child(_label)


## Whether the wrench is out.
func is_active() -> bool:
	return _active


## Take the wrench out or put it away; out, the other tools go away (one tool in hand at a time). The server
## hears it, so that E with nothing aimed puts the wrench down.
func set_active(on: bool) -> void:
	if on and (_player == null or not bool(_player.get("owns_repair_tool"))):
		on = false
	if _active == on:
		return
	_active = on
	_holding = false
	_target = null
	if _label != null:
		_label.visible = false
	if _player != null and _player.get("repair_held") != null:
		_player.repair_held.show_held(on)
	if on:
		if _player.has_method("stow_mining_tool"):
			_player.stow_mining_tool()
		if _player.get("admin_cleanup_tool") != null:
			_player.admin_cleanup_tool.set_active(false)
		if _player.get("charpy_hammer") != null:
			_player.charpy_hammer.set_active(false)
	if _player != null and _player.has_method("client_send_action_to_server"):
		_player.client_send_action_to_server({"action": "repair_tool_hold", "out": on})


func _unhandled_input(event: InputEvent) -> void:
	if not _active or not (event is InputEventMouseButton):
		return
	if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_holding = event.pressed
		if _holding:
			_next_stroke_ms = 0  # the first stroke right away
		get_viewport().set_input_as_handled()


func _physics_process(_delta: float) -> void:
	if not _active or _camera == null:
		return
	if bool(_player.get("_owner_carrying")):
		set_active(false)  # hands full (a loose wheel taken up): the wrench goes away
		return
	_update_target()
	if _holding and _target != null and Time.get_ticks_msec() >= _next_stroke_ms:
		_next_stroke_ms = Time.get_ticks_msec() + int(VehicleRepair.STROKE_S * 1000.0)
		var p := _target.to_local(_point)
		_player.client_send_action_to_server({"action": "repair_stroke", "uuid": CharpyBody.uuid_of(_target),
				"p": {"x": p.x, "y": p.y, "z": p.z}})


## The damageable body under the crosshair within reach of the player's body, and what a stroke would do there.
## None while seated: the ray would only find the cab the player sits in.
func _update_target() -> void:
	_target = null
	_ray.force_raycast_update()
	if not is_seated(_player) and _ray.is_colliding() and _player is Node3D \
			and _ray.get_collision_point().distance_to((_player as Node3D).global_position) <= VehicleRepair.REACH_M:
		var node := CharpyBody.target_of(_ray.get_collider() as Node)
		if node != null and CharpyBody.uuid_of(node) != "":
			_target = node
			_point = _ray.get_collision_point()
	_label.visible = _target != null
	if _target != null:
		_label.text = readout_text(_target, _target.to_local(_point))


## Whether [param player] sits in a vehicle's seat (the wrench aims at nothing then).
static func is_seated(player: Node) -> bool:
	return player != null and is_instance_valid(player.get("_seat_node"))


## The readout's line for [param target] at [param local] (its frame): the health of the part aimed at and how
## far a field repair goes, or what is missing; on a vehicle, how many parts are still to repair.
static func readout_text(target: Node3D, local: Vector3) -> String:
	if not (target is Vehicle):
		var charpy := CharpyBody.of(target)
		return part_text(charpy.damage.health(charpy.zone) if charpy != null else 1.0)
	var vehicle := target as Vehicle
	var line: String
	match VehicleRepair.readout(vehicle, local):
		"wheel":
			line = TranslationServer.translate("%%REPAIR_WHEEL_MISSING")
		"mount":
			line = TranslationServer.translate("%%REPAIR_MOUNT_BROKEN")
		_:
			line = part_text(vehicle.damage.health(vehicle.charpy_zone(-1, local)))
	var left := CharpyHealth.zones_to_mend(vehicle.damage, vehicle.failures.parts)
	if left > 0:
		line += "\n" + TranslationServer.translate("%%REPAIR_ZONES_LEFT") % left
	return line


## The readout's line for a part at [param health] (0..1): repaired as far as the field goes, or how far it is.
static func part_text(health: float) -> String:
	var ceiling := roundi(VehicleRepair.FIELD_CEILING * 100.0)
	if health >= CharpyHealth.REPAIRED_AT:
		return TranslationServer.translate("%%REPAIR_FIELD_DONE") % ceiling
	return TranslationServer.translate("%%REPAIR_HEALTH") % [roundi(health * 100.0), ceiling]
