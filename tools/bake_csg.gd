extends Node
## Bake the CSG blockouts of CsgBake.SCENES into meshes beside their scenes (<scene>_csg/<node>.res),
## which CsgBake.swap() puts in their place when a prop is instantiated: Godot then works out none of
## their booleans at run time (a garage arriving cost ~90 ms of them, 2026-11-29).
## Run it again whenever one of those blockouts changes (test_csg_bakes_current says which):
##   godot --headless --path . res://tools/bake_csg.tscn
## Progress goes to stdout and to user://bake_csg.log.

var _log: FileAccess = null


func _ready() -> void:
	_log = FileAccess.open("user://bake_csg.log", FileAccess.WRITE)
	for path: String in CsgBake.SCENES:
		await _bake_scene(path)
	_say("[bake_csg] done")
	get_tree().quit()


func _bake_scene(path: String) -> void:
	var scene := load(path) as PackedScene
	if scene == null:
		_say("[bake_csg] %s: not loaded" % path)
		return
	var root := scene.instantiate()
	var jobs: Array[Dictionary] = []
	for csg in CsgBake.own_roots(root):
		# Signature first, before the brand marker below changes a material.
		var job := {"csg": csg, "node_path": str(root.get_path_to(csg)), "signature": CsgBake.signature(csg)}
		# The brand's faces in a surface of their own: a marker material on them for the bake.
		var marker := StandardMaterial3D.new()
		var authored: Material = null
		var nodes: Array[Node] = [csg]
		nodes.append_array(csg.find_children("*", "CSGShape3D", true, false))
		for node in nodes:
			if node.is_in_group(CsgBake.BRAND_GROUP) and "material" in node:
				if authored == null:
					authored = node.get("material")
				node.set("material", marker)
		job["marker"] = marker
		job["authored"] = authored
		jobs.append(job)
	# Out of the tree: the CSG is worked out all the same (from the instantiation on), and the machine's
	# scripts do not run (their _ready paints the brand faces over the marker, or drops a part).
	for _f in 3:
		await get_tree().process_frame
	for job in jobs:
		var csg := job["csg"] as CSGShape3D
		var mesh: ArrayMesh = csg.bake_static_mesh()
		if mesh == null or mesh.get_surface_count() == 0:
			_say("[bake_csg] %s:%s baked nothing" % [path, job["node_path"]])
			continue
		var brand: Array[int] = []
		for i in mesh.get_surface_count():
			if mesh.surface_get_material(i) == job["marker"]:
				brand.append(i)
				mesh.surface_set_material(i, job["authored"])
		mesh.set_meta(CsgBake.BRAND_META, brand)
		mesh.set_meta(CsgBake.SIGNATURE_META, job["signature"])
		var out := CsgBake.baked_path(path, job["node_path"])
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out.get_base_dir()))
		var err := ResourceSaver.save(mesh, out)
		_say("[bake_csg] %s:%s -> %s: %d surfaces (%d brand), %d vertices (%s)" % [path, job["node_path"], out,
			mesh.get_surface_count(), brand.size(), _vertices(mesh), error_string(err)])
	root.free()


static func _vertices(mesh: ArrayMesh) -> int:
	var n := 0
	for i in mesh.get_surface_count():
		n += mesh.surface_get_array_len(i)
	return n


func _say(line: String) -> void:
	print(line)
	if _log != null:
		_log.store_line(line)
		_log.flush()
