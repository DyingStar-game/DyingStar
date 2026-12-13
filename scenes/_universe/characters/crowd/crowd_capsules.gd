class_name CrowdCapsules
extends MultiMeshInstance3D

## CLIENT: the crowd as capsules, a colour per activity (sleeping dark, walking yellow, working blue, at leisure green): the
## measuring body, and the stand-in of the citizens whose real body (CrowdFar, CrowdNear) is not baked yet.
##
## Smoothing, on the graphics card: each instance is drawn at where it was at the previous look and its custom data holds
## the way to where it is now; `progress` (0..1, given once per frame) slides it along. The crowd is therefore shown one
## look late (0.25 s at 4 Hz) but moves every frame with no CPU cost per citizen.

const ACTIVITY_COLORS: Array[Color] = [
	Color(0.25, 0.25, 0.35),
	Color(0.95, 0.8, 0.2),
	Color(0.25, 0.5, 0.95),
	Color(0.3, 0.85, 0.4),
]
## A citizen's body: the capsule the server gives them (CrowdBodies), so what is seen is what is bumped into.
const BODY_HEIGHT_M := CrowdBodies.BODY_HEIGHT_M
const BODY_RADIUS_M := CrowdBodies.BODY_RADIUS_M

const SHADER_CODE := """
shader_type spatial;
render_mode cull_back;
uniform float progress = 1.0;
void vertex() {
	VERTEX += INSTANCE_CUSTOM.xyz * progress;
}
void fragment() {
	ALBEDO = COLOR.rgb;
}
"""

var _material := ShaderMaterial.new()


func _ready() -> void:
	var mesh := CapsuleMesh.new()
	mesh.height = BODY_HEIGHT_M
	mesh.radius = BODY_RADIUS_M
	var shader := Shader.new()
	shader.code = SHADER_CODE
	_material.shader = shader
	mesh.material = _material
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.use_custom_data = true
	multimesh.mesh = mesh
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## [param count] capsules, bounded by a flat box of [param reach_m] around the village's centre (the instances move every
## look and the renderer's own bounds may lag a frame behind: nothing drawn until they catch up).
func setup(count: int, reach_m: float) -> void:
	if multimesh.instance_count != count:
		multimesh.instance_count = count
	custom_aabb = AABB(Vector3(-reach_m, -50.0, -reach_m), Vector3(2.0 * reach_m, 150.0, 2.0 * reach_m))


func count() -> int:
	return multimesh.instance_count


## One look of the plan: each citizen from where they were ([param before]) to where they are ([param pos]). None for the
## hidden ones (asleep, inside, lent) nor for those a real body stands for ([param by_body]: Callable(citizen) -> bool).
func draw(before: PackedVector3Array, pos: PackedVector3Array, hidden: PackedByteArray, activity: PackedInt32Array,
		by_body: Callable) -> void:
	var lift := Vector3(0.0, BODY_HEIGHT_M * 0.5, 0.0)
	for citizen in mini(multimesh.instance_count, pos.size()):
		var gone: bool = hidden[citizen] != 0 or bool(by_body.call(citizen))
		var shown: Basis = Basis.IDENTITY.scaled(Vector3.ZERO) if gone else Basis.IDENTITY
		# No slide from nowhere, nor over a jump.
		var from: Vector3 = before[citizen] if citizen < before.size() else pos[citizen]
		var way := pos[citizen] - from
		if hidden[citizen] != 0 or way.length() > CrowdScene.JUMP_M:
			from = pos[citizen]
			way = Vector3.ZERO
		multimesh.set_instance_transform(citizen, Transform3D(shown, from + lift))
		multimesh.set_instance_custom_data(citizen, Color(way.x, way.y, way.z, 0.0))
		multimesh.set_instance_color(citizen, ACTIVITY_COLORS[activity[citizen]])


## Slide every capsule to [param progress] (0..1) of its way.
func slide(progress: float) -> void:
	_material.set_shader_parameter("progress", progress)
