extends GutTest
## A forest left behind goes with its pictures (FoliageField._leave), and comes back with its first plant. Kept for the whole
## session, those of the three forests of tarsis_4 took 1.2 GB of the card (2027-01-02).

const Field := preload("res://scenes/planet/nova/foliage/foliage_field.gd")
const Library := preload("res://scenes/planet/nova/foliage/foliage_library.gd")
const RaySurvey := preload("res://scenes/planet/rays/ray_survey.gd")

var _field: Node3D
var _plants: Dictionary
var _materials: Dictionary
var _undressed: Dictionary


func before_each() -> void:
	_plants = Library._plants
	_materials = Library._materials
	_undressed = Library._undressed
	Library._plants = {}
	Library._materials = {}
	Library._undressed = {}
	for folder: String in ["res://a", "res://b"]:
		var mats := {"near": ShaderMaterial.new(), "card": ShaderMaterial.new(), "ground": null, "views": {}}
		(mats.near as ShaderMaterial).shader = Library.SHADER
		(mats.card as ShaderMaterial).shader = Library.CARD_SHADER
		Library._materials[folder] = mats
		_dress(folder)
		for plant: String in ["fern", "moss"]:
			var path := folder.path_join(plant + ".glb")
			Library._plants[path] = {"path": path, "meshes": [_mesh(), _mesh()], "shade": null, "near": mats.near, "card": mats.card,
					"ground": null, "view": -1, "info": {"etage": "sol", "hauteur": 1.0, "rayon_h": 0.5}}
	_field = _new_field()


func after_each() -> void:
	Library._plants = _plants
	Library._materials = _materials
	Library._undressed = _undressed


func _new_field() -> Node3D:
	var field: Node3D = Field.new()
	add_child_autofree(field)
	field.set_process(false)
	return field


## The pictures of [param folder], as Library.dressed leaves them.
func _dress(folder: String) -> void:
	Library._materials[folder].near.set_shader_parameter("sheet_color", PlaceholderTexture2DArray.new())
	Library._materials[folder].card.set_shader_parameter("view_color", PlaceholderTexture2DArray.new())
	Library._undressed[folder] = []


func _has_pictures(folder: String) -> bool:
	return Library._materials[folder].near.get_shader_parameter("sheet_color") != null \
			or Library._materials[folder].card.get_shader_parameter("view_color") != null


func _mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, QuadMesh.new().get_mesh_arrays())
	return mesh


func _lay(field: Node3D, id: int, path: String) -> void:
	var rows := PackedFloat32Array()
	rows.resize(Field.ROW)
	field.add_block(id, path, rows, Vector3.ZERO, 100.0)
	field._build_lists()


## [member Field.LEFT_MS] later.
func _wait(field: Node3D) -> void:
	for folder: String in field._left:
		field._left[folder] -= Field.LEFT_MS
	field._leave()


func test_a_forest_left_goes_with_its_pictures() -> void:
	_lay(_field, 1, "res://a/fern.glb")
	_lay(_field, 2, "res://b/fern.glb")
	_lay(_field, 3, "res://b/moss.glb")
	var lists: int = _field._lists.size()
	_field.remove_block(1)
	_field._leave()
	assert_true(_has_pictures("res://a"), "not at once: one may turn back")
	_wait(_field)
	assert_false(_has_pictures("res://a"))
	assert_true(_has_pictures("res://b"), "the one that stands keeps its own")
	assert_eq(_field._plant_index, {"res://b/fern.glb": 0, "res://b/moss.glb": 1})
	assert_eq([_field._blocks[2].plant, _field._blocks[3].plant], [0, 1], "its plants have moved up")
	assert_eq(_field._known, 2)
	assert_lt(_field._lists.size(), lists)
	for key: Array in _field._pool:
		assert_false((Library._plants["res://a/fern.glb"].meshes as Array).has(key[0]), "no list left for it")
	assert_false(_field._worn.keys().any(func(k: Array) -> bool: return k[0] == Library._materials["res://a"].near), "nor copy")
	assert_false(_field._card_meshes.has(Library._materials["res://a"].card))


func test_a_forest_that_loses_some_of_its_plants_stays() -> void:
	_lay(_field, 1, "res://a/fern.glb")
	_lay(_field, 2, "res://a/moss.glb")
	_field.remove_block(1)
	_wait(_field)
	assert_true(_has_pictures("res://a"))
	assert_eq(_field._plants.size(), 2)


func test_who_turns_back_in_time_finds_it() -> void:
	_lay(_field, 1, "res://a/fern.glb")
	_field.remove_block(1)
	_lay(_field, 2, "res://a/moss.glb")
	_wait(_field)
	assert_true(_has_pictures("res://a"))


func test_nothing_goes_while_a_new_plant_is_waited_for() -> void:
	_lay(_field, 1, "res://a/fern.glb")
	_field.remove_block(1)
	var rows := PackedFloat32Array()
	rows.resize(Field.ROW)
	_field.add_block(2, "res://b/fern.glb", rows, Vector3.ZERO, 100.0)
	_wait(_field)
	assert_true(_has_pictures("res://a"), "the card still knows the plants by their old place")
	_field._build_lists()
	_field._leave()
	assert_false(_has_pictures("res://a"))


func test_the_last_forest_leaves_nothing_on_the_card() -> void:
	_lay(_field, 1, "res://a/fern.glb")
	_field.remove_block(1)
	_wait(_field)
	assert_false(_has_pictures("res://a"))
	assert_eq(_field._plants.size() + _field._lists.size() + _field._pool.size() + _field._near_mats.size(), 0)
	_field._process(0.1)  # nothing to draw: it waits
	_dress("res://a")
	_lay(_field, 2, "res://a/moss.glb")
	assert_eq(_field._known, 1, "and it comes back")
	assert_gt(_field._lists.size(), 0)


func test_the_pictures_another_field_draws_with_stay() -> void:
	var other := _new_field()
	for field: Node3D in [_field, other]:
		_lay(field, 1, "res://a/fern.glb")
	_field.remove_block(1)
	_wait(_field)
	assert_eq(_field._plants.size(), 0)
	assert_true(_has_pictures("res://a"))
	other.remove_block(1)
	_wait(other)
	assert_false(_has_pictures("res://a"))


func test_pictures_being_read_are_let_be() -> void:
	Library._undressed["res://a"] = [[Library._materials["res://a"].near, "sheet_color", "res://a/flore_couleur.webp"]]
	Library.undress("res://a")
	assert_true(_has_pictures("res://a"))
	assert_eq((Library._undressed["res://a"] as Array).size(), 1)


## The rays take the blocks round the eye, then wait for their plants' places (RayLight._round): meanwhile a block may go, and a
## forest left behind, which gives the plants that stay other numbers.
func test_the_rays_leave_out_a_block_that_went_while_they_waited() -> void:
	_lay(_field, 1, "res://a/fern.glb")
	_lay(_field, 2, "res://b/fern.glb")
	_lay(_field, 3, "res://b/moss.glb")
	_field.remove_block(1)
	var blocks: Dictionary = _field.blocks_near(Vector3.ZERO, 1000.0)
	assert_eq(blocks.keys(), [2, 3])
	_field.remove_block(3)
	_wait(_field)
	assert_eq(int(blocks[3].plant), _field._plants.size(), "its number is nobody's now")
	blocks = _field.still_there(blocks)
	assert_eq(blocks.keys(), [2])
	var survey := RaySurvey.new(Vector3.ZERO, 120.0)
	survey.note_plants(_field, blocks, {2: []})
	assert_eq(survey._noted.size(), 1)


func test_a_block_laid_again_under_the_same_number_is_another() -> void:
	_lay(_field, 1, "res://a/fern.glb")
	var blocks: Dictionary = _field.blocks_near(Vector3.ZERO, 1000.0)
	_field.remove_block(1)
	_lay(_field, 1, "res://a/moss.glb")
	assert_eq(_field.still_there(blocks), {})
