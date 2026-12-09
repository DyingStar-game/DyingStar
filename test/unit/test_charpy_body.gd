extends GutTest
## Charpy for any prop (layer 11): a CharpyBody makes a crate take blows and sand like a vehicle, replicated
## in its "damage" key; a structure that does not move (a shipping container) takes its share of what hits it.

const CRATE := "res://scenes/_universe/props/containers/pallet_crate.tscn"
const CONTAINER := "res://scenes/_universe/props/containers/container_standard_a_1200x240x240.tscn"
const SCAN_DIR := "res://scenes"


func _spawn(path: String) -> Node3D:
	var node := (load(path) as PackedScene).instantiate() as Node3D
	add_child_autofree(node)
	return node


func test_a_crate_s_blows_reach_its_component() -> void:
	var crate := _spawn(CRATE)
	await wait_physics_frames(1)
	var charpy := CharpyBody.of(crate)
	assert_not_null(charpy, "the crate carries a CharpyBody")
	assert_eq(CharpyWatch.receiver(crate), charpy, "CharpyWatch hands it the blows")
	assert_eq(CharpyBody.target_of(crate.get_node("CollisionShape3D")), crate, "aimed at, it is the crate")
	assert_true(CharpyBody.all_in(get_tree()).has(crate), "found among the damageable")
	assert_true(CharpyWatch.of(get_tree()).is_watching(crate), "off the network, it simulates: watched")
	assert_true(CharpyWeathering.of(get_tree()).is_exposed(crate), "and weathered")
	assert_eq(CharpyWatch._stiffness(crate), charpy.crush_force_n, "as stiff as its shell")


func test_a_blow_dents_the_crate_and_its_meshes_bend() -> void:
	var crate := _spawn(CRATE)
	await wait_physics_frames(1)
	var charpy := CharpyBody.of(crate)
	var top := crate.to_global(Vector3(0.0, 1.0, 0.0))
	var impact := CharpyHammer.impact_of(crate, "pole", 30.0, top, crate.global_basis.y, -crate.global_basis.y)
	charpy.charpy_impact(impact)
	assert_lt(charpy.damage.health(charpy.zone), 1.0, "it lost some health")
	assert_eq(charpy.damage.dents().size(), 1, "and took a dent")
	await wait_process_frames(10)
	var bent := false
	for n in crate.find_children("*", "MeshInstance3D", true, false):
		bent = bent or n.has_meta(CharpyDents.ORIGINAL_META)
	assert_true(bent, "drawn on its meshes")
	charpy.server_repair()
	assert_false(charpy.damage.is_damaged(), "repaired")


func test_another_copy_draws_the_same_damage_from_the_key() -> void:
	var source := _spawn(CRATE)
	var copy := _spawn(CRATE)
	await wait_physics_frames(1)
	var hit := CharpyBody.of(source)
	hit.damage.hit(hit.zone, 20000.0, Vector3(0.0, 0.5, 0.4), Vector3.FORWARD)
	hit.damage.sandblast(0.3, Vector3.BACK)
	var data := {}
	hit.damage.write_changes(data)
	PropSync.of(copy).data_received.emit(JSON.parse_string(JSON.stringify(data)))
	var got := CharpyBody.of(copy)
	assert_eq(got.damage.dents().size(), 1, "the dent came with the key")
	assert_almost_eq(got.damage.sand(), 0.3, 0.006, "and the sand")
	await wait_process_frames(10)
	var worn := false
	for n in copy.find_children("*", "MeshInstance3D", true, false):
		worn = worn or (n as MeshInstance3D).material_overlay is ShaderMaterial
	assert_true(worn, "the sand drawn over its meshes")


func test_a_structure_that_does_not_move_takes_its_share() -> void:
	var container := _spawn(CONTAINER)
	await wait_physics_frames(1)
	assert_true(CharpyWatch._is_static_taker(container), "a container with a CharpyBody takes blows")
	assert_eq(CharpyWatch._stiffness(container), CharpyBody.of(container).crush_force_n, "with its own stiffness")
	assert_false(CharpyWatch.of(get_tree()).is_watching(container), "never watched: what hits it is")
	var wall := StaticBody3D.new()
	add_child_autofree(wall)
	assert_eq(CharpyWatch._stiffness(wall), INF, "a plain wall takes nothing")


func test_every_prop_with_a_charpy_body_sends_its_damage_to_horizon() -> void:
	var missing: Array[String] = []
	var seen := 0
	for path in _scenes(SCAN_DIR):
		var text := FileAccess.get_file_as_string(path)
		if not text.contains("charpy_body.gd"):
			continue
		seen += 1
		var found := RegEx.create_from_string("\\[node name=\"PropSync\"[^\\[]*?type_name = \"([^\"]+)\"").search(text)
		if found == null:
			missing.append("%s: no PropSync type" % path)
			continue
		var def := FileAccess.get_file_as_string("res://items_def/%s_def.json" % found.get_string(1))
		for key: String in ["damage", "impacts"]:
			if not def.contains("\"%s\"" % key):
				missing.append("%s: items_def/%s_def.json lists no %s" % [path, found.get_string(1), key])
	assert_gt(seen, 0, "the crates carry one")
	assert_eq(missing, [] as Array[String], "every one is declared to Horizon")


func test_every_damageable_body_has_a_blow_sound() -> void:
	var silent: Array[String] = []
	var heard: Array[String] = []
	var paths := _scenes(SCAN_DIR)
	paths.append("res://scenes/_universe/vehicles/ground/trucks/truck.tscn")
	for path in paths:
		var text := FileAccess.get_file_as_string(path)
		if not text.contains("charpy_body.gd") and not path.ends_with("truck.tscn"):
			continue
		var root := (load(path) as PackedScene).instantiate()
		var family := SurfaceProbe.dominant_family(root)
		root.free()
		if CharpyImpactSounds.shared().samples_of(family).is_empty():
			silent.append("%s (%s)" % [path.get_file(), family])
		else:
			heard.append("%s (%s)" % [path.get_file(), family])
	gut.p("heard: %s" % ", ".join(heard))
	assert_gt(heard.size(), 0, "the shared set plays something")
	assert_eq(silent, [] as Array[String], "every body made of a family the shared set plays")


func test_the_shared_set_is_the_truck_s_metal_blows() -> void:
	var sounds := CharpyImpactSounds.shared()
	assert_false(sounds.samples_of(&"metal").is_empty(), "metal is the truck's 14 blows")
	assert_eq(sounds.samples_of(&"metal").size(), 14)
	assert_eq(sounds.samples_of(&"no_such_family"), sounds.samples_of(&"metal"),
			"a material not named after its family yet sounds like metal, the game's commonest")


func test_a_server_reads_the_database_s_damage_then_never_its_own_echo() -> void:
	# Restored at boot or when the prop wakes from streaming: the data reaches it once networked.
	assert_true(CharpyBody.takes_data(true, true, false, false), "the database's first word, uuid already set")
	assert_false(CharpyBody.takes_data(true, true, true, false), "then its own echo: ignored")
	assert_true(CharpyBody.takes_data(true, true, true, true), "unless another server simulates it")
	assert_true(CharpyBody.takes_data(true, false, true, false), "off the network: a bench")
	assert_true(CharpyBody.takes_data(false, true, true, false), "a client always reads")
	assert_eq(CharpyBody.ZONE_FROZEN_META, GameServer.ZONE_FROZEN_META, "the copy of the server's meta")


func test_a_prop_handed_over_keeps_its_dents() -> void:
	var source := _spawn(CRATE)
	var taker := _spawn(CRATE)
	await wait_physics_frames(1)
	var hit := CharpyBody.of(source)
	hit.damage.hit(hit.zone, 30000.0, Vector3(0.0, 0.5, 0.4), Vector3.FORWARD)
	var data := {}
	hit.damage.write_changes(data)
	CharpyBody.of(taker).server_adopt_state(JSON.parse_string(JSON.stringify(data)))
	assert_eq(CharpyBody.of(taker).damage.dents().size(), 1)
	assert_almost_eq(CharpyBody.of(taker).damage.health("body"), hit.damage.health("body"), 0.01)


func _scenes(dir: String) -> Array[String]:
	var out: Array[String] = []
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".tscn"):
			out.append(dir.path_join(f))
	for d in DirAccess.get_directories_at(dir):
		out.append_array(_scenes(dir.path_join(d)))
	return out
