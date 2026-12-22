extends GutTest
## The first-person eye of a baked body (HumanBuilder.Baked.eye_in_head, given to the skeleton by
## HumanAppearance): the centre of the pupils the body is drawn with, carried by its head bone, at the
## eye height of a person of its size -- short or tall, the camera looks from the avatar's own eyes.

const PUPPET := "res://scenes/_universe/characters/humanoids/human_puppet.tscn"


func before_all() -> void:
	HumanBuilder.generate_lods = false  # most of a bake's time, and not what is tested here


func after_all() -> void:
	HumanBuilder.generate_lods = true


## A puppet wearing the default male body at [param height] (0..1, HumanMacros): [looks, skeleton].
func _body(height: float) -> Array:
	var puppet: Node3D = (load(PUPPET) as PackedScene).instantiate()
	add_child_autofree(puppet)
	var look := CharacterAppearance.preset("default_male")
	look.macros["height"] = height
	look.canonicalise()
	var looks: HumanAppearance = puppet.get_node("HumanAppearance")
	looks.set_appearance_now(look)
	return [looks, puppet.get_node("Body/Armature/GeneralSkeleton") as Skeleton3D]


## The eye at rest (skeleton space) as the camera takes it.
func _rest_eye(skeleton: Skeleton3D) -> Vector3:
	return skeleton.get_bone_global_rest(skeleton.find_bone("Head")) * (skeleton.get_meta(&"eye_in_head") as Vector3)


func test_the_eye_is_the_centre_of_the_drawn_pupils() -> void:
	var pair: Array = _body(0.5)
	var looks: HumanAppearance = pair[0]
	var skeleton: Skeleton3D = pair[1]
	var baked: HumanBuilder.Baked = looks._baked
	var surface: int = baked.head_surface_assets.find(StringName(HumanBuilder.EYE_ZONE))
	assert_ne(surface, -1, "the head is drawn with its pupils")
	if surface == -1:
		return
	var arrays: Array = baked.head_mesh.surface_get_arrays(surface)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var centre := Vector3.ZERO
	var seen: Dictionary = {}
	for i in vertices.size():
		if seen.has(vertices[i]):
			continue  # a point cut by a UV seam is drawn twice
		seen[vertices[i]] = true
		var at := Vector3.ZERO
		for k in 4:  # skinned at rest, as the GPU draws it
			var bind: int = bones[i * 4 + k]
			var bone: int = skeleton.find_bone(baked.skin.get_bind_name(bind))
			at += (skeleton.get_bone_global_rest(bone) * baked.skin.get_bind_pose(bind) * vertices[i]) * weights[i * 4 + k]
		centre += at
	centre /= float(seen.size())
	assert_almost_eq(_rest_eye(skeleton), centre, Vector3.ONE * 0.002, "the camera's eye, the pupils' centre")


func test_a_tall_body_looks_from_higher_up() -> void:
	var short_eye: Vector3 = _rest_eye(_body(0.0)[1])
	var tall_eye: Vector3 = _rest_eye(_body(1.0)[1])
	var short_m: float = HumanMacros.height_m(0.0)
	var tall_m: float = HumanMacros.height_m(1.0)
	# A person's eyes are at about 93 % of their height (soles at y = 0).
	assert_between(short_eye.y / short_m, 0.91, 0.95, "short body: eye %.3f m for %.2f m" % [short_eye.y, short_m])
	assert_between(tall_eye.y / tall_m, 0.91, 0.95, "tall body: eye %.3f m for %.2f m" % [tall_eye.y, tall_m])
	assert_almost_eq(tall_eye.y - short_eye.y, 0.93 * (tall_m - short_m), 0.03, "the eye rises with the stature")
	assert_almost_eq(short_eye.x, 0.0, 0.002, "between the two eyes")
