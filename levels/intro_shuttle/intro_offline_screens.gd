extends Node3D
## The seat-back screens of the empty seats: switched off but powered, the ARES logo over OFFLINE on black,
## as a vehicle's chart screen shows it switched off (RearCamera). One picture drawn once and shared by
## every such screen: a quad each, in a dark frame, no hum. Played on this machine only.

## The face (m, the seat backs' screens: IntroBadgeScreen's), the picture's pixels.
const SIZE_M := Vector2(0.3, 0.19)
const PX := Vector2i(480, 304)
const SUBSIDIARY := AresBrand.Subsidiary.CORP
const LOGO_SHARE := 0.32
const TEXT_SHARE := 0.11
const TEXT_COLOUR := Color(0.55, 0.57, 0.6)

var _material: StandardMaterial3D = null
var _frame_material: StandardMaterial3D = null
var _viewport: SubViewport = null


func _init() -> void:
	name = "OfflineScreens"


## A switched-off screen at [param at] (this node's frame, facing its +Z).
func add_at(at: Transform3D) -> void:
	_build_picture()
	var screen := Node3D.new()
	screen.transform = at
	add_child(screen)
	var face := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = SIZE_M
	face.mesh = quad
	face.material_override = _material
	face.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	screen.add_child(face)
	var frame := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(SIZE_M.x + WallScreen.FRAME_M * 2.0, SIZE_M.y + WallScreen.FRAME_M * 2.0, WallScreen.DEPTH_M)
	frame.mesh = box
	frame.material_override = _frame_material
	frame.position.z = -WallScreen.DEPTH_M * 0.5 - 0.002
	frame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	screen.add_child(frame)


## The shared picture: the logo over OFFLINE, drawn once (on the frame after its layout).
func _build_picture() -> void:
	if _viewport != null:
		return
	_viewport = SubViewport.new()
	_viewport.name = "OfflineViewport"
	_viewport.size = PX
	_viewport.disable_3d = true
	_viewport.gui_disable_input = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)
	var back := ColorRect.new()
	back.color = Color.BLACK
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_viewport.add_child(back)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	back.add_child(centre)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", int(PX.y * 0.06))
	centre.add_child(column)
	var logo: Control = AresBrand.logo_control(SUBSIDIARY, PX.y * LOGO_SHARE)
	logo.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(logo)
	var label := AresBrand.screen_label("%%HUD_CAB_SCREEN_OFFLINE", int(PX.y * TEXT_SHARE), TEXT_COLOUR)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(label)
	_material = StandardMaterial3D.new()
	_material.albedo_texture = _viewport.get_texture()
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_frame_material = StandardMaterial3D.new()
	_frame_material.albedo_color = WallScreen.FRAME
	_frame_material.metallic = 0.4
	_frame_material.roughness = 0.6
	_draw_once.call_deferred()


func _draw_once() -> void:
	await get_tree().process_frame  # laid out first
	if is_instance_valid(_viewport):
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
