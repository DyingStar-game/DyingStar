extends Node
## Bake the collision hull of every mining rock mesh into a resource beside it (rock_medium.res ->
## rock_medium_hull.res), read by RockMining._shared_uncut_hull.
##
## Why: the hull is Mesh.create_convex_shape(true, true), the engine's convex decomposition, 90-130 ms
## a mesh. RockMining already shares one per mesh for the whole game, but the FIRST rock of each size
## still paid it on the main thread: a 133 ms frame when a field came into reach (2026-11-29 preprod
## log). Baked here, the game only loads it. Unscaled: the variants scale it as they did.
## Run it again whenever a rock mesh changes:
##   godot --headless --path . res://tools/bake_rock_hulls.tscn

const MESHES: Array[String] = [
	"res://assets/_universe/environment/terrain/rocks/rock_small.res",
	"res://assets/_universe/environment/terrain/rocks/rock_medium.res",
	"res://assets/_universe/environment/terrain/rocks/rock_large.res",
]


func _ready() -> void:
	for path: String in MESHES:
		var mesh := load(path) as Mesh
		var start := Time.get_ticks_msec()
		var shape: ConvexPolygonShape3D = mesh.create_convex_shape(true, true) if mesh != null else null
		var out := RockMining.baked_hull_path(path)
		var err := ResourceSaver.save(shape, out) if shape != null else ERR_CANT_CREATE
		print("[bake_rock_hulls] %s: %d points in %d ms -> %s (%s)" % [
			path, shape.points.size() if shape != null else 0, Time.get_ticks_msec() - start, out,
			error_string(err)])
	get_tree().quit()
