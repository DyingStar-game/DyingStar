class_name SurfaceCatch
extends RefCounted
## The real ground for the server's below-surface catch (PlayerServer, Vehicle).
##
## The decision itself is rescue_dist, shared by every body with a net: the player, the truck, the mining rocks.
##
## The catch measures a body against the THEORETICAL surface, the relief sampled at
## the body's own point (PlanetData.carved_surface_dist). The collision the body
## stands on is a grid of triangles ~25 m apart, and on a sharp convex crest the
## triangles run under the relief: 7.6 m on a tarsis_3 crater rim
## (39.593 W 24.443 N). A player standing on that collision was "7 m under the
## ground", thrown back onto the theoretical surface, fell back onto the triangles,
## and was thrown again: he hopped on the spot.
##
## So once the theoretical test says "below", the WORLD collision is asked: a ray
## from just above the theoretical surface down to under the body finds the
## topmost solid there. If it is at the body's feet, the body stands on it; if it is
## above, the body really went through it and is put back ON it.
##
## The other way round in a hollow narrower than the triangles, and under a Dying Mountain massif, whose rock stands up to
## a kilometre OVER that relief. A body put down on the relief starts under them, and falls; a ray from just above the
## relief misses them, and put it back on the relief, under them again, for ever. So the ground is the massif's rock
## where there is one, and the terrain's own triangles are looked for from higher up.

const GlobalsDefs := preload("res://scenes/globals/globals.gd")
## The ray starts this far above the theoretical surface (m).
const RAY_LIFT_M := 1.0
## The terrain's own triangles (PlanetTerrain.COLLISION_GROUP: the chunks, the massifs' rock) are looked for from this far
## above it (m); whatever else stands there (a bridge, a rock) is not the ground of a body under it.
const TERRAIN_LIFT_M := 30.0
## How many solids over the ground one search looks through.
const MAX_OVERHEAD := 8

static var _ray := ReusableRay.new()  # ground_dist's ray (hit_back_faces: the query's default, true)


## Distance from the centre of [param planet] of the topmost world-layer solid along
## [param dir] (planet frame), searched from just above [param surface_dist] down to
## [param margin] under [param body_dist]; the terrain itself from [param terrain_lift] above (0: no higher than the
## rest). -1.0 when there is none: no collision is built there, the theoretical surface is all there is.
static func ground_dist(space: PhysicsDirectSpaceState3D, planet: Node3D, dir: Vector3,
		surface_dist: float, body_dist: float, margin: float, exclude: Array[RID], terrain_lift := 0.0) -> float:
	if space == null:
		return -1.0
	var basis := planet.global_transform.basis
	var from: Vector3 = planet.global_position + basis * (dir * (surface_dist + maxf(RAY_LIFT_M, terrain_lift)))
	var to: Vector3 = planet.global_position + basis * (dir * (body_dist - margin))
	var passed: Array = exclude
	for i in MAX_OVERHEAD:
		if not _ray.cast(space, from, to, 1 << (GlobalsDefs.LAYER_WORLD - 1), passed):
			return -1.0
		var dist := (basis.inverse() * (_ray.hit.position - planet.global_position)).length()
		if dist <= surface_dist + RAY_LIFT_M or (_ray.hit.collider as Node).is_in_group(&"terrain_collision"):
			return dist
		passed = passed + [_ray.hit.collider_rid]
	return -1.0


## Where the lowest point of a body belongs, as a distance from the centre of [param planet], when it has
## clearly gone under the ground; -1.0 when it has not: at the surface or above it (within [param margin], m),
## in a cave, in a village mine's dug air, in a cutting or a tunnel of a profiled line, or standing on the
## collision where it runs under the theoretical crest.
##
## [param local_body] is the body in the planet's frame, [param bottom_dist] the distance of its lowest point from
## the planet's centre (its feet, its wheels, the underside of a rock), [param global_point] the body in the world
## (for the mine test). The cheap raw relief is asked first; the dearer tests only once it says "under".
## The rescue into a mine (MineSite.mine_near) is left to the caller: each body is released at its own height.
static func rescue_dist(space: PhysicsDirectSpaceState3D, planet: Node3D, pdata: PlanetData, local_body: Vector3,
		bottom_dist: float, global_point: Vector3, margin: float, exclude: Array[RID]) -> float:
	if local_body.length_squared() < 1.0:
		return -1.0
	var dir: Vector3 = local_body.normalized()
	var surface_dist: float = pdata.crack_aware_surface_dist(dir)
	if bottom_dist >= surface_dist - margin:
		return -1.0  # at or above the ground: the collision handles it
	# Under the relief on purpose: a cave, a village mine (its lift, a station, a gallery).
	if CavePlanetRegistry.contains(pdata, local_body) or MineSite.contains_point(global_point):
		return -1.0
	# A cutting or a tunnel is ground carved away on purpose, and the body stands on its floor: the terrain over it is
	# its walls or its roof.
	var carved: float = pdata.carved_surface_dist(dir)
	var lift := TERRAIN_LIFT_M if carved > surface_dist - RAY_LIFT_M else 0.0
	surface_dist = carved
	if bottom_dist >= surface_dist - margin:
		return -1.0
	if lift > 0.0:
		surface_dist += MountainRelief.rock_over(pdata, dir)
	var ground: float = ground_dist(space, planet, dir, surface_dist, bottom_dist, margin, exclude, lift)
	if ground > 0.0:
		if bottom_dist >= ground - margin:
			return -1.0  # on the collision, under the theoretical crest: nothing fell through
		return ground
	return surface_dist
