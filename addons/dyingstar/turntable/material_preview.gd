@tool
extends RefCounted

## A material on the TurnTable: shown on a model made to judge one, rather than on a sphere or a cube.
##
## The model is the commemorative bust: rounded forms and sharp edges side by side, where a material shows how it
## takes light on a curve and on an edge. The material is laid over every surface of the copy on the stage
## (surface overrides), so the bust's own file is never touched, and the inspector's Materials and Textures read
## it as the bust's.
##
## A preview of the look, not of the scale: the material follows the bust's UVs, not its tile size
## (physical_size_m of the library's manifest).

## The model a material is shown on.
const PREVIEW_MODEL := "res://assets/_universe/props/furniture/CommemorativeBust/ChrisR.01.glb"
## The files a Godot material is saved in.
const EXTENSIONS: PackedStringArray = ["tres", "res", "material"]


## Whether [param path] is a file a material is saved in (what it holds is checked once loaded).
static func is_material(path: String) -> bool:
	return path.get_extension().to_lower() in EXTENSIONS


## Lay [param material] over every surface of every mesh under [param root]. Returns how many surfaces.
static func dress(root: Node, material: Material) -> int:
	var count := 0
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		var instance := node as MeshInstance3D
		if instance != null and instance.mesh != null:
			for surface in instance.mesh.get_surface_count():
				instance.set_surface_override_material(surface, material)
				count += 1
		stack.append_array(node.get_children())
	return count
