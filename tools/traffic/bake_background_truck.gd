extends Node
## Makes the light copy of the players' truck the background draws (BackgroundTruck): its 26 pieces in one mesh with one
## surface a material (the game's own materials, not copies), with its levels of detail, its number plates, and beside
## them its size and collision hulls. Run it again when the truck's model changes (test_traffic_parking says so):
##   godot --headless --path . res://tools/traffic/bake_background_truck.tscn

## Past this (m) a truck is not drawn; its plates and numbers, past the second.
const SEEN_M := 700.0
const LABELS_SEEN_M := 40.0
## Its body's paint: the surface a background truck's paint goes on.
const PAINT := "mat_metal_yellow_hauling"


func _ready() -> void:
	var scene := load(BackgroundTruck.TRUCK_PATH) as PackedScene
	var truck := scene.instantiate()
	var data := BackgroundTruck.new()
	data.signature = BackgroundTruck.signature_of(scene)
	var tools: Dictionary = {}  # material -> SurfaceTool
	var bounds := AABB()
	var wheels: Array[Vector3] = []
	for node: Node in truck.find_children("*", "MeshInstance3D", true, false):
		var piece := node as MeshInstance3D
		var frame: Transform3D = LayoutLine.frame_in(piece, truck)
		if str(piece.name).to_lower().begins_with("col_"):
			data.hulls.append(frame * _hull(piece.mesh))
			continue
		if not piece.visible or piece.mesh == null:
			continue
		if "wheel" in str(piece.name).to_lower() and not "steering" in str(piece.name).to_lower():
			wheels.append(frame.origin)
		bounds = frame * piece.get_aabb() if bounds.size == Vector3.ZERO else bounds.merge(frame * piece.get_aabb())
		for i in piece.mesh.get_surface_count():
			var material := piece.get_active_material(i)
			if not tools.has(material):
				tools[material] = SurfaceTool.new()
			(tools[material] as SurfaceTool).append_from(piece.mesh, i, frame)
	assert(wheels.size() == 4)
	data.box = bounds
	data.front_axle_z = minf(wheels[0].z, wheels[-1].z)
	data.rear_axle_z = maxf(wheels[0].z, wheels[-1].z)
	data.half_track_m = absf(wheels[0].x)
	# A wheel at rest hangs where it was modelled and touches the ground a radius (the physics' one) below.
	data.clearance_m = float(truck.get("wheel_radius")) - wheels[0].y
	print("saved ", ResourceSaver.save(data, BackgroundTruck.DATA_PATH), " box ", data.box, " axles ", data.front_axle_z, " ",
			data.rear_axle_z, " track ", data.half_track_m, " clearance ", data.clearance_m, " hulls ", data.hulls.size())
	var made := ImporterMesh.new()
	var paint := -1
	for material: Material in tools:
		if material.resource_name == PAINT:
			paint = made.get_surface_count()
		made.add_surface(Mesh.PRIMITIVE_TRIANGLES, (tools[material] as SurfaceTool).commit_to_arrays(), [], {}, material,
				material.resource_name)
	made.generate_lods(60.0, 25.0, [])
	var mesh := made.get_mesh()
	assert(paint >= 0)
	print("mesh ", ResourceSaver.save(mesh, BackgroundTruck.MESH_PATH, ResourceSaver.FLAG_COMPRESS), ", ",
			mesh.get_surface_count(), " surfaces, paint ", paint)
	mesh.take_over_path(BackgroundTruck.MESH_PATH)
	_save_scene(truck, mesh, paint)
	truck.free()
	get_tree().quit()


## The points of a hull's mesh, once each.
func _hull(mesh: Mesh) -> PackedVector3Array:
	return (mesh.create_convex_shape(true, false) as ConvexPolygonShape3D).points


func _save_scene(truck: Node, mesh: Mesh, paint: int) -> void:
	var root := Node3D.new()
	root.name = "BackgroundTruck"
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = mesh
	body.visibility_range_end = SEEN_M
	body.set_meta(&"paint_surface", paint)
	root.add_child(body)
	body.owner = root
	for node: Node in truck.find_children("*", "Label3D", true, false):
		var label := node.duplicate(0) as Label3D
		label.name = ("%s%s" % [node.get_parent().name, node.name]).replace("_", "")  # its parent is Blender's: Hatch_FL
		label.transform = LayoutLine.frame_in(node, truck)
		label.visibility_range_end = LABELS_SEEN_M
		for group: StringName in node.get_groups():
			label.add_to_group(group, true)
		if label.is_in_group(&"prop_owner_label"):
			label.text = ""
		root.add_child(label)
		label.owner = root
	var scene := PackedScene.new()
	scene.pack(root)
	print("scene ", ResourceSaver.save(scene, BackgroundTruck.SCENE_PATH), ", ", root.get_child_count() - 1, " labels")
	root.free()
