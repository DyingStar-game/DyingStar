extends GutTest
## What a garment leaves of the skin under its edges (HumanAssetData.shown, tools/character/garments/hide_again.py): triangles
## drawn although one of their corners is hidden, or there is a black hole beside a neck, under a sleeve, over a wrist.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd -gtest=res://test/unit/test_garment_edges.gd -gexit


func before_all() -> void:
	HumanBuilder.prepare()


func _suits() -> Array[HumanAssetData]:
	var out: Array[HumanAssetData] = []
	for entry: Dictionary in CharacterAppearance.garment_entries():
		if (entry.get("zones", []) as Array).has("3"):  # over the torso
			out.append(load(GarmentFormat.path_of(String(entry["id"]))))
	return out


func _hidden_by(worn: Array[HumanAssetData]) -> PackedByteArray:
	var hidden := PackedByteArray()
	hidden.resize(HumanMorph.shared().bank.base.size())
	for asset in worn:
		for v in asset.delete:
			hidden[v] += 1
	return hidden


func _shown(worn: Array[HumanAssetData]) -> int:
	var hidden: PackedByteArray = _hidden_by(worn)
	var count: int = 0
	for z in HumanMorph.shared().bank.zone_names.size():
		var corners: PackedInt32Array = HumanBuilder.shown_at_edges(worn, hidden, z)
		var drawn: PackedInt32Array = HumanMorph.shared().visible_triangles(corners, HumanBuilder._zone_map[z], hidden)
		assert_eq(drawn.size(), 0, "only triangles that a hidden corner took away")
		count += floori(corners.size() / 3.0)
	return count


func test_a_suit_shows_the_skin_at_its_edges() -> void:
	assert_gt(_suits().size(), 4)
	for suit in _suits():
		assert_gt(suit.shown.size(), 20, suit.resource_path)
		assert_eq(_shown([suit]), suit.shown.size(), "%s: worn alone, all of them" % suit.resource_path)


func test_skin_another_garment_hides_stays_hidden() -> void:
	var suit: HumanAssetData = _suits()[0]
	var over := HumanAssetData.new()
	over.kind = &"garment"
	over.delete = suit.delete
	assert_eq(_shown([suit, over]), 0, "a coat over the same skin")
	assert_eq(_shown([over]), 0, "and the coat shows none by itself")
