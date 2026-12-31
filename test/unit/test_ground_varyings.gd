extends GutTest
## The planets' ground stays within the 32 varyings the engine allows a shader. One more and the shader does not
## compile: the ground of every planet goes undrawn, which no headless test sees (nothing compiles a shader there).

const GROUNDS: PackedStringArray = ["res://assets/_universe/environment/terrain/terrain_biome.gdshader",
		"res://assets/_universe/environment/terrain/terrain_biome_nova.gdshader"]
## What the engine allows, and what it takes for itself in a spatial shader (18 of ours were refused as 33).
const LIMIT := 32
const ENGINE_OWN := 15


func test_the_ground_has_no_more_varyings_than_the_engine_takes() -> void:
	for path in GROUNDS:
		var names := _varyings(path, {})
		assert_gt(names.size(), 0, "%s: its varyings are read" % path)
		assert_lte(names.size() + ENGINE_OWN, LIMIT,
				"%s: put a new value in the free component of another varying (nova_view.w): %s" % [path, ", ".join(names)])


## The names of the varyings of [param path] and of all it includes, each file once.
func _varyings(path: String, seen: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	if path in seen:
		return out
	seen[path] = true
	var of_varying := RegEx.create_from_string("^\\s*varying\\s+(?:(?:flat|smooth|lowp|mediump|highp)\\s+)*\\w+\\s+(\\w+)")
	var of_include := RegEx.create_from_string("^\\s*#include\\s+\"([^\"]+)\"")
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var varying := of_varying.search(line)
		if varying != null:
			out.append(varying.get_string(1))
		var include := of_include.search(line)
		if include != null:
			out.append_array(_varyings(include.get_string(1), seen))
	return out
