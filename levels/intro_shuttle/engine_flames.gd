extends Node3D
## The shuttle's main engines alight: a white flame out of each of the four nozzles at the back (the ARES
## shuttle's model, ares_shuttle_build.py: x +-2.3, y 0.3 and 3.55, their mouths at z 27), long and bright
## at full thrust, a short pale tongue at idle. A cone each, drawn additively by a shader of its own: white
## at the nozzle, a pale blue towards the tip, its edges soft, a few shock rings flickering along it.
## Played on this machine only, like the rest of the intro; ShuttleSound's thrust drives it (set_thrust).

## The nozzles' mouths (shuttle frame) and the flame's radius there (m, the nozzle's inner one).
const NOZZLES: Array = [Vector3(-2.3, 0.3, 27.0), Vector3(2.3, 0.3, 27.0), Vector3(-2.3, 3.55, 27.0),
		Vector3(2.3, 3.55, 27.0)]
const MOUTH_RADIUS_M := 1.0
## The flame's length (m) at idle and at full thrust; under this thrust there is no flame at all.
const LENGTH_IDLE_M := 2.0
const LENGTH_FULL_M := 9.0
const THRUST_MIN := 0.02
## The flame's light at no thrust (share of its full light): the idle tongue still shows.
const IDLE_GLOW := 0.6
const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform float thrust = 0.0;
uniform float brightness = 3.0;
uniform vec3 core : source_color = vec3(1.0, 0.98, 0.95);
uniform vec3 tip : source_color = vec3(0.62, 0.76, 1.0);
varying float along;
void vertex() {
	along = 0.5 - VERTEX.y;  // 0 at the nozzle, 1 at the tip (a unit-high cone)
}
void fragment() {
	// A soft silhouette from the side; seen along its axis (the opening shot starts behind the shuttle) the
	// cone's faces are all edge-on, so they keep a floor of light.
	float edge = 0.4 + 0.6 * pow(abs(dot(NORMAL, VIEW)), 1.4);
	float fade = pow(clamp(1.0 - along, 0.0, 1.0), 1.4);
	float rings = 0.86 + 0.14 * sin(along * 34.0 - TIME * 55.0);
	float flicker = 0.9 + 0.06 * sin(TIME * 41.0) + 0.04 * sin(TIME * 97.0 + along * 9.0);
	float glow = thrust * fade * edge * rings * flicker;
	ALBEDO = mix(core, tip, smoothstep(0.1, 0.8, along)) * brightness;
	ALPHA = clamp(glow, 0.0, 1.0);
}
"""

var _material: ShaderMaterial = null
var _flames: Array[MeshInstance3D] = []


func _ready() -> void:
	name = "EngineFlames"
	var shader := Shader.new()
	shader.code = SHADER
	_material = ShaderMaterial.new()
	_material.shader = shader
	var cone := CylinderMesh.new()
	cone.top_radius = MOUTH_RADIUS_M
	cone.bottom_radius = 0.05
	cone.height = 1.0
	cone.radial_segments = 24
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = false
	for mouth: Vector3 in NOZZLES:
		var flame := MeshInstance3D.new()
		flame.mesh = cone
		flame.material_override = _material
		flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flame.position = mouth
		flame.visible = false
		add_child(flame)
		_flames.append(flame)


## The engines at [param thrust] (0..1, ShuttleSound.thrust).
func set_thrust(thrust: float) -> void:
	var on: bool = thrust > THRUST_MIN
	var length: float = lerpf(LENGTH_IDLE_M, LENGTH_FULL_M, clampf(thrust, 0.0, 1.0))
	# A flame seen at idle too: its light from IDLE_GLOW up to full at full thrust.
	_material.set_shader_parameter(&"thrust", lerpf(IDLE_GLOW, 1.0, clampf(thrust, 0.0, 1.0)))
	for flame: MeshInstance3D in _flames:
		flame.visible = on
		# The cone's top (its wide end, +Y) turned to the nozzle: -90 degrees about X sends +Y to -Z.
		flame.basis = Basis(Vector3.RIGHT, -PI * 0.5) * Basis.from_scale(Vector3(1.0, length, 1.0))
		flame.position.z = float(NOZZLES[0].z) + length * 0.5
