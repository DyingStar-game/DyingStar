class_name RainFall
extends Node3D
## The rain round the eye (CloudSky makes one under the camera): two boxes of falling drops drawn on the graphics card
## (rain_drop.gdshader), a near one of fine streaks and a wide one of thicker, paler ones; the clouds' own picture has the curtains
## farther off. As many drops as it rains, blown by the wind, none under a roof: rays cast up from round the eye find the roofs,
## a few each physics step. Fewer and heavier drops under a forest's crowns.

const DROP_SHADER := preload("res://scenes/planet/clouds/rain_drop.gdshader")
## [the box's sides (m), its drops in the heaviest rain, a streak's width (m)]
const BOXES := [[Vector3(20.0, 14.0, 20.0), 18000, 0.0034], [Vector3(74.0, 44.0, 74.0), 24000, 0.013]]
## The rain (mm/h) that brings every drop.
const FULL_MM_H := 30.0
const FALL_M_S := 8.0
const ROOF_M := 1.5
const ROOF_SIDE := 32
const ROOF_RAYS := 24
const ROOF_REACH := Vector2(12.0, 60.0)  # how far under and over the eye a ray goes (m)
const NO_ROOF := -1.0e6
const CELL_WRAP := 4096

static var _ray := ReusableRay.new()  # what stands over the lattice's cells

var player: Node3D = null
## How much of the drops is seen (0..1): CloudSky dims them for the instant a flash comes on.
var strength := 1.0

var _materials: Array[ShaderMaterial] = []
var _boxes: Array[MultiMeshInstance3D] = []
var _fallen := 0.0
var _blown := Vector3.ZERO
var _was := Vector3.ZERO
var _goes := Vector3.ZERO
var _amount := 0.0
var _roof_px := PackedFloat32Array()
var _roof_tex: ImageTexture = null
var _roof_at := Vector3.ZERO     # where the lattice's frame was laid (the planet's axes, from its centre)
var _roof_axes := Basis()        # east, north, up there
var _roof_step := 0
var _roof_new := false
var _eye := Vector3.ZERO
var _planet: Planet = null


func _ready() -> void:
	name = "RainFall"
	top_level = false
	_roof_px.resize(ROOF_SIDE * ROOF_SIDE * 3)
	_roof_px.fill(NO_ROOF)
	_roof_tex = ImageTexture.create_from_image(_roof_image())
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	for one: Array in BOXES:
		var material := ShaderMaterial.new()
		material.shader = DROP_SHADER
		material.set_shader_parameter("box", one[0])
		material.set_shader_parameter("wide", one[2])
		material.set_shader_parameter("speed", FALL_M_S)
		material.set_shader_parameter("roofs", _roof_tex)
		var many := MultiMesh.new()
		many.transform_format = MultiMesh.TRANSFORM_3D
		many.mesh = quad
		many.instance_count = one[1]
		var node := MultiMeshInstance3D.new()
		node.multimesh = many
		node.material_override = material
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.custom_aabb = AABB(Vector3.ONE * -500.0, Vector3.ONE * 1000.0)
		node.layers = Globals.RENDER_MASK_LOCAL
		node.visible = false
		add_child(node)
		_materials.append(material)
		_boxes.append(node)


func _roof_image() -> Image:
	return Image.create_from_data(ROOF_SIDE, ROOF_SIDE, false, Image.FORMAT_RGBF, _roof_px.to_byte_array())


## Whether drops are drawn now.
func falls() -> bool:
	return _amount > 0.0


## Once a frame, right before it is drawn. [param eye]: from the planet's centre, its axes; [param frame]: the world's axes to the
## planet's; [param rain]: mm/h at the eye; [param wind]: the planet's axes (m/s); [param light]: what lights the drops.
func advance(planet: Planet, eye: Vector3, frame: Basis, camera: Basis, rain: float, wind: Vector3, light: Vector3, delta: float) -> void:
	_planet = planet
	var moved := eye - _was
	_was = eye
	_eye = eye
	var share := clampf(rain / FULL_MM_H, 0.0, 1.0)
	_amount = pow(share, 0.55) if rain > 0.03 else 0.0
	if _amount <= 0.0 or delta <= 0.0:
		for node in _boxes:
			node.visible = false
		return
	var goes := moved / delta
	_goes = _goes.lerp(goes if goes.length() < 400.0 else Vector3.ZERO, clampf(delta * 12.0, 0.0, 1.0))
	_fallen = fposmod(_fallen + FALL_M_S * delta, 40000.0)
	_blown += wind * delta
	var up := eye.normalized()
	var to_view := camera.transposed() * frame.transposed()
	if _roof_new:
		_roof_new = false
		_roof_tex.update(_roof_image())
	var from := eye - _roof_at
	for i in _boxes.size():
		var m := _materials[i]
		var box: Vector3 = BOXES[i][0]
		m.set_shader_parameter("eye_at", _shares(eye, box))
		m.set_shader_parameter("blown", _shares(_blown, box))
		m.set_shader_parameter("fallen", _fallen)
		m.set_shader_parameter("up_dir", up)
		m.set_shader_parameter("wind", wind)
		m.set_shader_parameter("eye_goes", _goes)
		m.set_shader_parameter("to_view", to_view)
		m.set_shader_parameter("light", light)
		m.set_shader_parameter("strength", strength)
		m.set_shader_parameter("roof_east", _roof_axes.x)
		m.set_shader_parameter("roof_north", _roof_axes.y)
		m.set_shader_parameter("roof_eye", Vector3(from.dot(_roof_axes.x), from.dot(_roof_axes.y), from.dot(_roof_axes.z)))
		_boxes[i].multimesh.visible_instance_count = ceili(int(BOXES[i][1]) * _amount)
		_boxes[i].visible = true


static func _shares(v: Vector3, box: Vector3) -> Vector3:
	return Vector3(fposmod(v.x / box.x, 1.0), fposmod(v.y / box.y, 1.0), fposmod(v.z / box.z, 1.0))


## The roofs: a few cells round the eye each step, from the nearest out.
func _physics_process(_delta: float) -> void:
	if _amount <= 0.0 or not is_instance_valid(_planet):
		return
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	if _eye.distance_to(_roof_at) > 1500.0:
		var up := _eye.normalized()
		var east := Vector3(up.z, 0.0, -up.x).normalized() if absf(up.y) < 0.999 else Vector3.RIGHT
		_roof_axes = Basis(east, up.cross(east), up)
		_roof_at = _eye
		_roof_px.fill(NO_ROOF)
	var from := _eye - _roof_at
	var here := Vector2i(floori(from.dot(_roof_axes.x) / ROOF_M), floori(from.dot(_roof_axes.y) / ROOF_M))
	var high := from.dot(_roof_axes.z)
	var world := _planet.global_transform.basis.orthonormalized()
	var ignored: Array[RID] = []
	if player is CollisionObject3D:
		ignored.append((player as CollisionObject3D).get_rid())
	for k in ROOF_RAYS:
		_roof_step = (_roof_step + 1) % (ROOF_SIDE * ROOF_SIDE)
		var cell := here + Vector2i(_roof_step % ROOF_SIDE - ROOF_SIDE / 2, _roof_step / ROOF_SIDE - ROOF_SIDE / 2)
		var flat := _roof_at + _roof_axes.x * ((cell.x + 0.5) * ROOF_M) + _roof_axes.y * ((cell.y + 0.5) * ROOF_M)
		var above := _planet.global_position + world * (flat + _roof_axes.z * (high + ROOF_REACH.y))
		var below := _planet.global_position + world * (flat + _roof_axes.z * (high - ROOF_REACH.x))
		var covered := _ray.cast(space, above, below, Globals.MASK_OBSTACLE, ignored)
		var o := (posmod(cell.y, ROOF_SIDE) * ROOF_SIDE + posmod(cell.x, ROOF_SIDE)) * 3
		_roof_px[o] = high + ROOF_REACH.y - above.distance_to(_ray.hit.position) if covered else NO_ROOF
		_roof_px[o + 1] = cell.x
		_roof_px[o + 2] = cell.y
	_roof_new = true
