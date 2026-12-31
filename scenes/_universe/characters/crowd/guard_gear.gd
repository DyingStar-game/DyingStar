extends RefCounted

## CLIENT: what tells one of ARES's guards from the crowd: a dark helmet with the power's orange band. Plain
## shapes on the head of whoever wears the crowd's look (CrowdNear's puppets, CitizenStandIn), made once. Used by path
## (no class_name).

const HELMET := ^"GuardHelmet"
const SHELL := Color(0.05, 0.055, 0.065)
const ORANGE := Color(0.95, 0.33, 0.06)
## The helmet's middle from the head's bone (m), and its half sizes: across, up, front to back.
const HELMET_AT := Vector3(0.0, 0.118, 0.012)
const HELMET_SIZE := Vector3(0.106, 0.118, 0.132)

static var _shared: Dictionary = {}


## [param looks]' body wears it ([param on]), or takes it off.
static func wear(looks: HumanAppearance, on: bool) -> void:
	looks.hatted = on
	var worn := looks.get_parent().find_child(String(HELMET), true, false) as Node3D
	if worn == null and on:
		worn = _helmet(looks.get_parent())
	if worn != null:
		worn.visible = on


static func _helmet(puppet: Node) -> Node3D:
	var skeletons := puppet.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		return null
	var out := BoneAttachment3D.new()
	out.name = String(HELMET)
	(skeletons[0] as Skeleton3D).add_child(out)
	out.bone_name = &"Head"
	var shell := SphereMesh.new()
	shell.radius = 1.0
	shell.height = 1.0
	shell.is_hemisphere = true
	shell.radial_segments = 24
	shell.rings = 8
	out.add_child(_part(&"shell", shell, HELMET_AT, HELMET_SIZE, SHELL))
	out.add_child(_part(&"rim", _disc(), HELMET_AT + Vector3(0.0, -0.004, 0.012), Vector3(0.11, 0.008, 0.15), SHELL))
	out.add_child(_part(&"band", _disc(), HELMET_AT + Vector3(0.0, 0.018, 0.0), Vector3(0.1065, 0.018, 0.1325), ORANGE))
	return out


static func _disc() -> CylinderMesh:
	var out := CylinderMesh.new()
	out.top_radius = 1.0
	out.bottom_radius = 1.0
	out.height = 1.0
	out.radial_segments = 24
	out.rings = 0
	return out


static func _part(key: StringName, mesh: Mesh, at: Vector3, size: Vector3, colour: Color) -> MeshInstance3D:
	if not _shared.has(key):
		var material := StandardMaterial3D.new()
		material.albedo_color = colour
		material.roughness = 0.55
		(mesh as PrimitiveMesh).material = material
		_shared[key] = mesh
	var out := MeshInstance3D.new()
	out.mesh = _shared[key]
	out.position = at
	out.scale = size
	# The shadow is the light body's (CrowdFar).
	out.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return out
