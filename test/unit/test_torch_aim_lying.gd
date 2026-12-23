extends GutTest
## The torch is worn on the head but placed from the view (CharacterAnimator.aim_torch, top_level): the beam
## goes where the player LOOKS -- lying on a bed, feet included -- with only the breath of its own; the
## head's animation never reaches it (playtest 2026-12-23: it shook the beam at each frame).

const OFFSET := Vector3(0.0, 0.08, -0.2)

var _mount: Node3D
var _torch: SpotLight3D
var _view: Node3D


func before_each() -> void:
	_mount = Node3D.new()
	add_child_autofree(_mount)
	# The head as the lay clip leaves it: on the pillow, its "forward" to the ceiling.
	_mount.global_transform = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(90.0)), Vector3(1.0, 0.6, 2.0))
	_torch = SpotLight3D.new()
	_mount.add_child(_torch)
	_torch.top_level = true  # as PlayerClient._mount_torch leaves it
	_torch.transform = Transform3D(Basis(), OFFSET)
	_view = Node3D.new()
	add_child_autofree(_view)


func _forward(node: Node3D) -> Vector3:
	return -node.global_basis.z.normalized()


func test_lying_the_beam_goes_where_the_view_looks() -> void:
	_view.rotation = Vector3(deg_to_rad(-20.0), 0.0, 0.0)  # towards one's feet, a little down
	CharacterAnimator.aim_torch(_torch, _view, OFFSET)
	assert_almost_eq(_forward(_torch).dot(_forward(_view)), 1.0, 0.001, "the beam is the view's")
	assert_lt(_forward(_torch).y, 0.0, "and so it comes down to the feet")


func test_the_torch_shines_from_its_offset_before_the_eyes() -> void:
	_view.position = Vector3(3.0, 1.7, -2.0)
	_view.rotation = Vector3(deg_to_rad(-20.0), deg_to_rad(35.0), 0.0)
	CharacterAnimator.aim_torch(_torch, _view, OFFSET)
	var expected: Vector3 = _view.global_position + _view.global_basis * OFFSET
	assert_almost_eq(_torch.global_position.distance_to(expected), 0.0, 0.0001, "up and forward of the eyes")


func test_standing_the_head_s_sway_does_not_move_the_beam() -> void:
	_view.rotation = Vector3(deg_to_rad(-10.0), deg_to_rad(20.0), 0.0)
	CharacterAnimator.aim_torch(_torch, _view, OFFSET)
	var beam: Vector3 = _forward(_torch)
	var place: Vector3 = _torch.global_position
	_mount.rotate_object_local(Vector3.FORWARD, deg_to_rad(8.0))  # a step, the idle's sway
	_mount.rotate_object_local(Vector3.UP, deg_to_rad(12.0))  # the body turning after the mouse
	_mount.position += Vector3(0.0, 0.03, 0.02)  # the stride's bob
	assert_almost_eq(_forward(_torch).dot(beam), 1.0, 0.0001, "the head moved: the beam did not")
	assert_almost_eq(_torch.global_position.distance_to(place), 0.0, 0.0001, "nor its place")


func test_the_breath_is_the_beam_s_only_movement() -> void:
	CharacterAnimator.aim_torch(_torch, _view, OFFSET, CharacterAnimator.breath_angle(1.0, 0.35, 4.0))
	assert_almost_eq(_forward(_torch).angle_to(_forward(_view)), deg_to_rad(0.35), 0.0001, "half a breath in")
	assert_eq(CharacterAnimator.breath_angle(2.0, 0.35, 4.0), sin(PI) * deg_to_rad(0.35))
	assert_eq(CharacterAnimator.breath_angle(1.0, 0.35, 0.0), 0.0, "no period, no breath")
