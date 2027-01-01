extends Node
## Fails when the game has a shader its warm-up does not compile ahead (Warmup): left out, it compiles the first time it is
## drawn, and holds the picture then, a few ms to several seconds. Nothing else tells: the game runs, and stutters.
##
##   godot --headless --path . res://tools/ci/shader_warmup_check.tscn
##
## It asks the warm-up itself what it puts out (Warmup.wanted, surfaces_of, by_use_of, fixed_surfaces, compute_of), and looks
## for what is not in it among the project's .gdshader and .glsl files and the scripts that hold a shader's text. A shader
## only LOADED by the warm-up counts as left out: its pipelines are made for the mesh it is drawn on.
##
## It does not say whether each is put out on every vertex format the game draws it in: test_world_surfaces.gd and
## test_arrival_surfaces.gd do. Nor does it see the StandardMaterial3D made at run time.
##
## The result line is "SHADER_WARMUP pass=true|false"; the exit code says the same.

## Folders whose shaders no player draws.
const OUTSIDE: Array[String] = ["res://addons/", "res://test/", "res://tools/", "res://build/", "res://.godot/"]
## Shaders the game never draws, or that no player meets: path -> why. One that is warmed after all, or is gone, fails too.
const EXEMPT: Dictionary = {
	"res://scenes/planet/nova/nova_scatter_collision_debug.gd": "a debug option's drawing",
	"res://scenes/planet/sea/sea_gpu_fft.gd": "the sea bench's W3 technique: no body of the game is set to it",
	"res://assets/_universe/environment/terrain/meadow_grass.gdshader": "no body has its spawner (meadow_steppe_meadow)",
	"res://assets/_universe/environment/terrain/volcanic_rock.gdshader": "nothing in the game uses it",
	"res://scenes/planet/terrain.gdshader": "only terrain_mat.tres has it, which no body wears",
}
const WHERE := {
	"gdshader": "give it its surfaces in scenes/globals/world_surfaces.gd (BY_FORMAT, BY_PRIMITIVE, or BY_USE for a particles, sky or"
			+ " canvas_item shader)",
	"glsl": "add it to COMPUTE in scenes/globals/world_surfaces.gd",
	"gd": "add the script to IN_CODE (or COMPUTE_IN_CODE) in scenes/globals/world_surfaces.gd",
}


func _ready() -> void:
	var found := all_shaders("res://")
	var prepared := prepared_shaders()
	var faults := faults_of(found, prepared, EXEMPT)
	for fault in faults:
		printerr("::error::" + fault)
	print("[Shaders] %d of the game's, %d not in the warm-up, %d left out on purpose" % [found.size(), faults.size(), EXEMPT.size()])
	print("SHADER_WARMUP pass=%s" % (faults.is_empty()))
	get_tree().quit(0 if faults.is_empty() else 1)


## One line a fault: a shader of [param found] that [param prepared] does not hold, an exemption with no use. Pure.
static func faults_of(found: Array[String], prepared: Dictionary, exempt: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for path in found:
		if not prepared.has(path) and not exempt.has(path):
			out.append("%s is not compiled by the warm-up: %s." % [path, WHERE[path.get_extension()]])
	for path: String in exempt:
		if not path in found:
			out.append("%s is left out on purpose, but there is no such shader: take it out of EXEMPT." % path)
		elif prepared.has(path):
			out.append("%s is left out on purpose, but the warm-up compiles it: take it out of EXEMPT." % path)
	return out


## The game's shaders under [param dir]: the .gdshader and .glsl files, and the scripts with a shader's text in them.
static func all_shaders(dir: String) -> Array[String]:
	var out: Array[String] = []
	for sub in DirAccess.get_directories_at(dir):
		var path := dir.path_join(sub) + "/"
		if not path in OUTSIDE and not sub.begins_with(".") and not FileAccess.file_exists(path + ".gdignore"):
			out.append_array(all_shaders(path))
	for file in DirAccess.get_files_at(dir):
		var path := dir.path_join(file)
		if file.get_extension() in ["gdshader", "glsl"] or (file.get_extension() == "gd" and holds_shader(FileAccess.get_file_as_string(path))):
			out.append(path)
	return out


## Whether the script [param text] has a shader written in it: a line of its own that starts one, or a text that does.
static func holds_shader(text: String) -> bool:
	return RegEx.create_from_string("(?m)^(?:[^#\\n]*\"\"\")?\\s*(?:shader_type\\s+\\w+\\s*;|#version\\s+\\d+)").search(text) != null


## Every shader the warm-up compiles: path of its file, or of the script it is written in -> true.
static func prepared_shaders() -> Dictionary:
	var out := {Warmup.SSS_PRIMER.resource_path: true}  # drawn before the loads (Warmup._ready)
	var seen := {}
	var surfaces := Warmup.fixed_surfaces()
	for path in Warmup.wanted() + Warmup.INTRO_SCENES:  # (not wanted once the intro was seen)
		if not ResourceLoader.exists(path):
			continue
		var loaded := load(path)
		surfaces.append_array(Warmup.surfaces_of(path, loaded, seen))
		for shader in Warmup.by_use_of(path, loaded):
			out[_source_of(shader)] = true
		if not Warmup.compute_of(path, loaded).is_empty():
			out[path] = true
	for entry: Array in surfaces:
		for what: Variant in entry[1] + _own_materials(entry[0]):
			if what is Shader:
				out[_source_of(what as Shader)] = true
				continue
			var material := what as Material
			while material != null:
				if material is ShaderMaterial and (material as ShaderMaterial).shader != null:
					out[_source_of((material as ShaderMaterial).shader)] = true
				material = material.next_pass
	return out


## The file [param shader] comes from: its own, or the script that holds its text.
static func _source_of(shader: Shader) -> String:
	return shader.resource_path if shader.resource_path != "" else str(shader.get_meta(Warmup.WorldSurfaces.Formats.SOURCE_META, ""))


static func _own_materials(mesh: Mesh) -> Array:
	return range(mesh.get_surface_count()).map(func(surface: int) -> Material: return mesh.surface_get_material(surface))
