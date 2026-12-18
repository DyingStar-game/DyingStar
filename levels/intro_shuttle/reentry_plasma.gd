extends Node3D
## The flames of the atmospheric entry: a sheath of glowing air over the shuttle's hull, drawn as an overlay
## of its outside parts (the hull, its glass: seen from the cabin through the windows too), pushed out from
## the hull, thickest and brightest on the faces the air hits, torn into streaks that run to the tail. It
## follows the way's heat (ShuttleSound.heat, set_heat); with none it is not drawn at all.
##
## The shuttle stands at the origin of the rendered world (the universe moves around it), so the shader
## reads the world's coordinates as the shuttle's: the air flows from its nose (-Z) to its tail (+Z).

const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")
## Under this heat the sheath is not drawn.
const HEAT_MIN := 0.01
const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float heat = 0.0;
// How far the sheath stands off the hull at full heat (m), on the faces the air hits; a third of it elsewhere.
uniform float thickness = 0.7;
// How fast the streaks run to the tail (m/s), and how long they are (m along the flow, m across it).
uniform float flow_speed = 9.0;
uniform float streak_length = 4.0;
uniform float streak_width = 0.6;
uniform float brightness = 1.5;
// The hull's axis (shuttle frame): along z from nose_z to tail_z, at axis_y. A face looking away from it is
// the outside, which burns; one looking towards it (the cabin's walls, a window's reveal) does not.
uniform float axis_y = 1.5;
uniform float nose_z = -23.5;
uniform float tail_z = 14.0;
uniform vec4 hot_colour : source_color = vec4(1.0, 0.36, 0.08, 1.0);
uniform vec4 core_colour : source_color = vec4(1.0, 0.62, 0.3, 1.0);

varying vec3 world_pos;
varying float facing;
varying float outside;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + 0.1);
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec3 e = vec3(1.0, 0.0, 0.0);
	float near_z = mix(mix(hash(i), hash(i + e.xyy), f.x), mix(hash(i + e.yxy), hash(i + e.xxy), f.x), f.y);
	float far_z = mix(mix(hash(i + e.yyx), hash(i + e.xyx), f.x), mix(hash(i + e.yxx), hash(i + e.xxx), f.x), f.y);
	return mix(near_z, far_z, f.z);
}

float fbm(vec3 p) {
	float sum = 0.0;
	float amp = 0.55;
	for (int i = 0; i < 4; i++) {
		sum += noise(p) * amp;
		p *= 2.03;
		amp *= 0.5;
	}
	return sum;
}

void vertex() {
	vec3 normal_w = normalize((MODEL_NORMAL_MATRIX * NORMAL));
	facing = clamp(-normal_w.z, 0.0, 1.0);  // towards the nose: into the air
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 from_axis = world_pos - vec3(0.0, axis_y, clamp(world_pos.z, nose_z, tail_z));
	outside = smoothstep(0.15, 0.45, dot(normal_w, normalize(from_axis + vec3(0.0, 0.0, 1e-4))));
	world_pos += normal_w * thickness * heat * (0.33 + 0.67 * facing) * outside;
	VERTEX = (inverse(MODEL_MATRIX) * vec4(world_pos, 1.0)).xyz;
}

void fragment() {
	vec3 p = world_pos;
	vec3 q = vec3(p.x / streak_width, p.y / streak_width, (p.z - TIME * flow_speed) / streak_length);
	float n = fbm(q + vec3(0.0, 0.0, TIME * 0.7));
	float flicker = 0.8 + 0.2 * noise(vec3(TIME * 6.0, p.x, p.y));
	float rim = pow(1.0 - abs(dot(NORMAL, VIEW)), 1.5);
	float glow = outside * heat * flicker * smoothstep(0.32, 0.75, n) * (0.25 + 0.45 * rim + 0.6 * facing);
	ALBEDO = mix(hot_colour.rgb, core_colour.rgb, clamp(facing * n * 1.4, 0.0, 1.0)) * glow * brightness;
}
"""

var _material: ShaderMaterial = null
var _parts: Array[MeshInstance3D] = []
var _shown: bool = false


func _ready() -> void:
	name = "ReentryPlasma"
	var shader := Shader.new()
	shader.code = SHADER
	_material = ShaderMaterial.new()
	_material.shader = shader
	var shuttle := get_parent()
	if shuttle == null:
		return
	_parts = CabinScript.parts_of(shuttle, CabinScript.HULL_PARTS)


## How hot the way is now (0..1): the sheath's thickness and glow.
func set_heat(heat: float) -> void:
	if _material == null:
		return
	var drawn: bool = heat > HEAT_MIN
	if drawn != _shown:
		_shown = drawn
		for mesh: MeshInstance3D in _parts:
			if is_instance_valid(mesh):
				mesh.material_overlay = _material if drawn else null
	if drawn:
		_material.set_shader_parameter(&"heat", heat)
