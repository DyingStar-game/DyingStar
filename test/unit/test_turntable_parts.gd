extends GutTest
## The Asset TurnTable's parts switch (addons/dyingstar/turntable/turntable_parts.gd) forces one level of detail
## or hides the decals or the collision meshes on the copy of the asset on show. These checks build a small asset by hand: the named
## levels it finds, what a forced level shows and hides, and that "as in the game" puts back exactly what the
## copy had (visibility, distance ranges, decals).
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_turntable_parts.gd -gexit

const Parts := preload("res://addons/dyingstar/turntable/turntable_parts.gd")

var _stage: SubViewport
var _root: Node3D


func before_each() -> void:
	_stage = autofree(SubViewport.new())
	_root = autofree(Node3D.new())
	_root.name = "crate"


## crate / crate_LOD0 (to 15 m, parent LOD1) · crate_LOD1 (15 m on) · Far_LOD2 / Panel (hidden) · Handle · Logo.
func _asset() -> Dictionary:
	var lod0 := _mesh("crate_LOD0", _root)
	var lod1 := _mesh("crate_LOD1", _root)
	lod0.visibility_range_end = 15.0
	lod0.visibility_parent = NodePath("../crate_LOD1")
	lod1.visibility_range_begin = 15.0
	var far := Node3D.new()
	far.name = "Far_LOD2"
	_root.add_child(far)
	var panel := _mesh("Panel", far)
	panel.visible = false
	var handle := _mesh("Handle", _root)
	var logo := Decal.new()
	logo.name = "Logo"
	_root.add_child(logo)
	return {"lod0": lod0, "lod1": lod1, "panel": panel, "handle": handle, "logo": logo}


func _mesh(node_name: String, parent: Node) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = node_name
	parent.add_child(mesh)
	return mesh


func test_named_levels_are_found_in_names_and_parents() -> void:
	var parts := _asset()
	assert_eq(Parts.level_of(_root, parts["lod1"]), 1)
	assert_eq(Parts.level_of(_root, parts["panel"]), 2, "a mesh under a node named _LOD2")
	assert_eq(Parts.level_of(_root, parts["handle"]), Parts.AUTO)
	var switch := Parts.new(_stage)
	switch.take(_root)
	assert_eq(switch.levels(), [0, 1, 2])
	assert_eq(switch.level(), Parts.AUTO, "the game's own choice to start with")
	assert_true(switch.has_decals())


func test_a_forced_level_shows_alone_at_any_distance() -> void:
	var parts := _asset()
	var switch := Parts.new(_stage)
	switch.take(_root)
	switch.set_level(1)
	assert_false(parts["lod0"].visible)
	assert_true(parts["lod1"].visible)
	assert_true(parts["handle"].visible, "what belongs to no level is always drawn")
	assert_eq(parts["lod1"].visibility_range_begin, 0.0, "no distance hides the forced level")
	assert_eq(_stage.mesh_lod_threshold, 0.0, "nor the engine's automatic LODs")
	switch.set_level(2)
	assert_false(parts["panel"].visible, "a part hidden in the asset stays hidden")
	switch.set_level(7)
	assert_eq(switch.level(), Parts.AUTO, "a level the asset lacks falls back to the game's choice")


func test_as_in_the_game_puts_everything_back() -> void:
	var parts := _asset()
	var switch := Parts.new(_stage)
	var threshold := _stage.mesh_lod_threshold
	switch.take(_root)
	switch.set_level(0)
	switch.set_decals(false)
	assert_false(parts["logo"].visible)
	switch.set_level(Parts.AUTO)
	switch.set_decals(true)
	assert_true(parts["lod0"].visible)
	assert_true(parts["lod1"].visible)
	assert_eq(parts["lod0"].visibility_range_end, 15.0)
	assert_eq(parts["lod0"].visibility_parent, NodePath("../crate_LOD1"))
	assert_eq(parts["lod1"].visibility_range_begin, 15.0)
	assert_true(parts["logo"].visible)
	assert_eq(_stage.mesh_lod_threshold, threshold)


func test_the_switches_carry_over_to_the_next_asset() -> void:
	_asset()
	var switch := Parts.new(_stage)
	switch.take(_root)
	switch.set_level(1)
	switch.set_decals(false)
	var other: Node3D = autofree(Node3D.new())
	_mesh("box_LOD0", other)
	_mesh("box_LOD1", other)
	var sticker := Decal.new()
	other.add_child(sticker)
	switch.take(null)  # the stage empties between two assets
	assert_eq(switch.levels(), [])
	assert_eq(switch.level(), Parts.AUTO, "nothing on show, nothing forced")
	switch.take(other)
	assert_eq(switch.level(), 1, "the next asset has a LOD1 too: it stays forced")
	assert_false(sticker.visible, "decals stay off")
	var plain: Node3D = autofree(Node3D.new())
	_mesh("bolt", plain)
	switch.take(plain)
	switch.take(other)
	assert_eq(switch.level(), Parts.AUTO, "an asset without levels on the way resets the choice")


func test_collision_meshes_are_hidden_unless_asked() -> void:
	var body := _mesh("Carrosserie", _root)
	var cabin := _mesh("Col_cabin", body)
	var hint := _mesh("wall-colonly", _root)
	var convex := _mesh("bed_convcol", _root)
	var column := _mesh("Column_01", _root)
	assert_true(Parts.is_collision(_root, cabin), "Col_…")
	assert_true(Parts.is_collision(_root, hint), "…-colonly")
	assert_true(Parts.is_collision(_root, convex), "…_convcol")
	assert_false(Parts.is_collision(_root, column), "a name that only begins like it")
	assert_false(Parts.is_collision(_root, body))
	var switch := Parts.new(_stage)
	switch.take(_root)
	assert_true(switch.has_collisions())
	assert_false(switch.collisions_shown(), "hidden as in the game to start with")
	assert_false(cabin.visible)
	assert_true(body.visible and column.visible)
	switch.set_collisions(true)
	assert_true(cabin.visible and hint.visible and convex.visible)
	switch.set_collisions(false)
	assert_false(hint.visible)
