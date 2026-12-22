extends Node
## What cutting a rock costs and gives, by CSG (RockMining._make_cut_box) and by the native carver (RockCarver.cs):
## the same histories of cuts on a mine's blocks and on the field rocks, their boxes, volumes and times. Run:
##   godot --headless --path . res://test/perf/rock_carve_probe.tscn -- [layers=4]

const CARVER := "res://scenes/planet/cave/RockCarver.cs"
const FIELD_MESHES: Array[String] = [
	"res://assets/_universe/environment/terrain/rocks/rock_mining_001.mesh",
	"res://assets/_universe/environment/terrain/rocks/rock_medium.res",
	"res://assets/_universe/environment/terrain/rocks/rock_large.res",
]
const MAX_CUTS := 5


func _ready() -> void:
	var layers := 4
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("layers="):
			layers = int(arg.trim_prefix("layers="))
	seed(20261222)
	var mine := MineSite.new()
	mine.seed = 4242
	mine._layout = MineLayout.generate(mine.seed, mine.layout_settings(), MineLayout.STYLE_STRAIGHT)
	var limits := {}
	for gallery: Dictionary in mine._layout.galleries:
		limits[str(gallery.id)] = float(gallery.initial_m) + 20.0
	mine.gallery_max_m = limits
	mine._dug = MineLayout.dug(mine._layout, mine.faces, mine.gallery_max_m)
	var meshes: Array[Mesh] = []
	for step in layers:
		var from := float(mine._dug[0]) + step * mine.layer_m
		for block: Dictionary in MineFracture.build(MineFracture.plan(mine, 0, step, from, from + mine.layer_m, 0.0)):
			if not MineFracture.is_dust(block):
				meshes.append(MineFracture.rock_mesh(block))
	await _compare("mine blocks", meshes)
	for path in FIELD_MESHES:
		var mesh := load(path) as Mesh
		var again: Array[Mesh] = []
		for i in 12:
			again.append(mesh)
		await _compare(path.get_file(), again)
	mine.free()
	get_tree().quit()


func _compare(label: String, meshes: Array[Mesh]) -> void:
	var carver: RefCounted = (load(CARVER) as Script).new()
	var maker := RockMining.new()
	var failed := {}
	var done := 0
	var csg_ms := 0.0
	var hull_ms := 0.0
	var native_ms := 0.0
	var worst_native := 0.0
	var worst_box := 0.0
	var worst_volume := 0.0
	var triangles := 0
	var boxes_short := {}
	for mesh in meshes:
		var arrays := mesh.surface_get_arrays(0)
		var cuts: Array = []
		var box := mesh.get_aabb()
		for depth in MAX_CUTS:
			if maxf(box.size.x, maxf(box.size.y, box.size.z)) < 0.3:
				break
			var plane := maker._compute_fracture_plane(box)
			plane.fractured = true
			plane.keep_side = 1 + randi() % 2
			cuts.append(plane)
			# CSG
			var csg := CSGMesh3D.new()
			csg.mesh = mesh
			for cut: Dictionary in cuts:
				csg.add_child(_cut_box(cut, mesh.get_aabb()))
			var started := Time.get_ticks_usec()
			add_child(csg)
			csg.call("_update_shape")
			var baked := csg.get_meshes()[1] as Mesh
			csg_ms += (Time.get_ticks_usec() - started) / 1000.0
			var carved_box := baked.get_aabb()
			started = Time.get_ticks_usec()
			baked.create_convex_shape(true, false)
			hull_ms += (Time.get_ticks_usec() - started) / 1000.0
			# Native
			var rotations := PackedVector3Array()
			var offsets := PackedFloat64Array()
			var sides := PackedInt32Array()
			for cut: Dictionary in cuts:
				rotations.append(Vector3(deg_to_rad(cut.rotation_x), deg_to_rad(cut.rotation_y), deg_to_rad(cut.rotation_z)))
				offsets.append(cut.plane_offset)
				sides.append(cut.keep_side)
			started = Time.get_ticks_usec()
			var piece: Dictionary = carver.call("Carve", arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_NORMAL],
					arrays[Mesh.ARRAY_INDEX], rotations, offsets, sides)
			var spent := (Time.get_ticks_usec() - started) / 1000.0
			native_ms += spent
			worst_native = maxf(worst_native, spent)
			done += 1
			if piece.has("failed"):
				failed[piece.failed] = int(failed.get(piece.failed, 0)) + 1
				if piece.failed == "box":
					boxes_short[cuts.size()] = int(boxes_short.get(cuts.size(), 0)) + 1
			else:
				var native_box: AABB = piece.box
				worst_box = maxf(worst_box, maxf((native_box.position - carved_box.position).length(),
						(native_box.end - carved_box.end).length()))
				var volume := _volume(baked)
				worst_volume = maxf(worst_volume, absf(volume - float(piece.volume)) / volume)
				triangles += ((piece.skin.indices as PackedInt32Array).size() + (piece.cut.indices as PackedInt32Array).size()) / 3
			csg.free()
			box = carved_box
	maker.free()
	print(("PROBE %s: %d carves | csg %.1f ms + hull %.1f ms | native %.2f ms (worst %.1f) | box off %.6f m, "
			+ "volume off %.6f %% | %d triangles | failed %s, short boxes by cuts %s") % [
			label, done, csg_ms / done, hull_ms / done, native_ms / done, worst_native, worst_box, worst_volume * 100.0,
			triangles / maxi(done, 1), failed, boxes_short])


func _volume(mesh: Mesh) -> float:
	var faces := mesh.get_faces()
	var middle := mesh.get_aabb().get_center()
	var sum := 0.0
	for i in range(0, faces.size(), 3):
		sum += (faces[i] - middle).dot((faces[i + 2] - middle).cross(faces[i + 1] - middle)) / 6.0
	return sum


## RockMining._make_cut_box, without the rock.
func _cut_box(cut: Dictionary, whole: AABB) -> CSGBox3D:
	var box := CSGBox3D.new()
	box.size = whole.size * 2.0
	box.rotation = Vector3(deg_to_rad(cut.rotation_x), deg_to_rad(cut.rotation_y), deg_to_rad(cut.rotation_z))
	var side := -whole.size.x if int(cut.keep_side) == 1 else whole.size.x
	box.translate_object_local(Vector3(float(cut.plane_offset) + side, 0.0, 0.0))
	box.operation = CSGShape3D.OPERATION_SUBTRACTION
	return box
