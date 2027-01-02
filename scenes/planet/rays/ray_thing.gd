extends RefCounted
## One surface of a mesh as one material paints it, and everywhere it stands round the eye.

const RayLook := preload("res://scenes/planet/rays/ray_look.gd")
## Which rays it stops: those that look for light all round, those that look whether the sun or a lamp is seen.
const BOUNCES := 1
const SUN := 2
const ALL := 3

var mesh: ArrayMesh
var surface := 0
var places: Array[Transform3D] = []  # in the home's frame (RayLight)
var worn_by: Dictionary = {}  # which place -> [the node that draws it, how the mesh stands in it]: it may move
var look: RayLook
var sheet := -1  # a plant: which of the survey's sheets holds its pictures; -1: none, it is as its look says
var met_by := ALL
var hollow := false  # a ray that starts inside goes out: what bends, for which something rounder stands


func wear(node: Node3D, home: Transform3D, fit := Transform3D.IDENTITY) -> void:
	worn_by[places.size()] = [node, fit]
	places.append(home * node.global_transform * fit)


## Two with the same shape are stored once, and two of the same kind are told of once.
func shape() -> Array:
	return [mesh, surface]


func kind() -> Array:
	return [mesh, surface, sheet, look.values()]
