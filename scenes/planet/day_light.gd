class_name DayLight
extends RefCounted
## The light of day where a thing is, for what lights itself (water, spray, smoke): the brightest sun of its viewport, and the light the sky
## gives round it (CloudSky). Engine units: what a white wall facing it sends back.

## Between two looks for the sun among the lights of the scene.
const SUN_EVERY_MS := 1000

## Towards the sun (world), its light with nothing over it, and the sky's.
var to_sun := Vector3.UP
var sun := Color.BLACK
var sky := Color.BLACK

var _sun: DirectionalLight3D = null
var _due_ms := 0


## Brings it up to date for [param node], whose up is [param up] (world).
func read(node: Node3D, up: Vector3) -> void:
	if Time.get_ticks_msec() >= _due_ms:
		_due_ms = Time.get_ticks_msec() + SUN_EVERY_MS
		_sun = brightest_sun(node)
	sky = CloudSky.soft_light
	sun = Color.BLACK
	if is_instance_valid(_sun):
		to_sun = _sun.global_basis.z.normalized()
		sun = _sun.light_color.srgb_to_linear() * minf(_sun.light_energy, 4.0) * smoothstep(-0.03, 0.03, to_sun.dot(up))


## The strongest directional light [param node]'s viewport shows, null without any.
static func brightest_sun(node: Node3D) -> DirectionalLight3D:
	var sun: DirectionalLight3D = null
	for found in node.get_tree().root.find_children("*", "DirectionalLight3D", true, false):
		var l := found as DirectionalLight3D
		if l.get_viewport() == node.get_viewport() and l.is_visible_in_tree() and (sun == null or l.light_energy > sun.light_energy):
			sun = l
	return sun
