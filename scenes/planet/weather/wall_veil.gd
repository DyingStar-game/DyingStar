class_name WallVeil
extends RefCounted
## What the dust walls let through between the eye and a point, for the effects drawn after them.
##
## A dust wall is drawn as one volume (dust_wall_volume.gdshader, or the medium pass where it crosses the smoke):
## an effect drawn after it -- a crater's glow, its flowing lava, the streaks of its bombs, a dust devil -- was
## laid on top of it whole, crisp in the middle of a wall that hid the volcano itself (PROD report, 2026-12).
## Each such effect registers its material here once (veil); every frame the medium pass hands feed() the walls
## near the eye, and each material gets `wall_veil` (dust_sea_light.gdshaderinc): what the walls let through
## along the view to its anchor. sea_fog carries it, so the effect fades behind a wall as it fades in the sea.
##
## The dust is the wall's shape without its billows (dust_wall_volume.gdshader wall_shape, coarse): in its box,
## behind its front, falling off over its tail, up to its height. One value per effect, at its anchor: an effect
## is small beside a wall's hundreds of metres of dust.

## Points along the part of the view inside a wall's box.
const SAMPLES := 12
## The wall's extinction where its dust is whole (1/m), when its material does not set it (its default).
const EXTINCTION := 0.012
## The share of the whole dust the billows leave on average (wall_eaten over the swells).
const EATEN := 0.6
## A change of veil smaller than this is not sent.
const SEND_STEP := 0.005
const HALF := Vector3(0.5, 0.5, 0.5)

## The registered effects: [material, anchor, last veil sent], both by weak reference.
static var _users: Array = []


## Have [param material] (its shader including dust_sea_light.gdshaderinc) fade behind the dust walls between
## the eye and [param anchor] from now on. Once per material (again is harmless); a freed one drops out by itself.
static func veil(material: ShaderMaterial, anchor: Node3D) -> void:
	if material == null or anchor == null:
		return
	for user: Array in _users:
		if (user[0] as WeakRef).get_ref() == material:
			user[1] = weakref(anchor)
			return
	_users.append([weakref(material), weakref(anchor), 1.0])


## Send every registered effect what [param walls] (their nodes, as WeatherPhenomena shows them) let through
## between [param eye] and its anchor. Called each frame by the medium pass.
static func feed(eye: Vector3, walls: Array[Node3D]) -> void:
	var alive: Array = []
	for user: Array in _users:
		var material := (user[0] as WeakRef).get_ref() as ShaderMaterial
		var anchor := (user[1] as WeakRef).get_ref() as Node3D
		if material == null or anchor == null:
			continue
		alive.append(user)
		var through := 1.0
		if anchor.is_inside_tree():
			through = through_walls(eye, anchor.global_position, walls)
		if absf(through - float(user[2])) > SEND_STEP or (through == 1.0 and float(user[2]) != 1.0):
			user[2] = through
			material.set_shader_parameter("wall_veil", through)
	_users = alive


## What [param walls] let through between [param eye] and [param point] (0..1).
static func through_walls(eye: Vector3, point: Vector3, walls: Array[Node3D]) -> float:
	var depth := 0.0
	for node: Node3D in walls:
		if is_instance_valid(node) and node.get_child_count() > 0:
			depth += optical_depth(eye, point, node.global_transform, form_of(node.get_child(0) as GeometryInstance3D))
	return exp(-depth)


## A wall's numbers, read off its drawn part: its instance's and its material's (their defaults when unset).
static func form_of(part: GeometryInstance3D) -> Dictionary:
	var material := part.material_override as ShaderMaterial
	var size: Vector3 = MediumPass._instance(part, "size", Vector3(8000.0, 1500.0, 3000.0))
	return {
		"size": size,
		"deep": float(MediumPass._instance(part, "body", 0.4)) * size.z,
		"top_m": float(MediumPass._instance(part, "wall_tall_m", 1500.0)) + WeatherPhenomena.WALL_UNDER_M,
		"extinction": float(MediumPass._param(material, "extinction", EXTINCTION)) * float(MediumPass._instance(part, "strength", 1.0)),
		"open_air": float(MediumPass._instance(part, "open_air", 1.0)),
		"front_margin": float(MediumPass._param(material, "front_margin", 0.85)),
		"bow": float(MediumPass._param(material, "bow", 0.12)),
		"tail_fall": float(MediumPass._param(material, "tail_fall", 0.9)),
		"tail_dust": float(MediumPass._param(material, "tail_dust", 0.03)),
	}


## The wall's optical depth between [param eye] and [param point] (world), the wall's box being the unit box
## placed by [param box] (-0.5 to 0.5 each way). Pure.
static func optical_depth(eye: Vector3, point: Vector3, box: Transform3D, form: Dictionary) -> float:
	var to_box := box.affine_inverse()
	var a := to_box * eye
	var b := to_box * point
	var span := _inside(a, b)
	if span.y <= span.x:
		return 0.0
	var step_m := eye.distance_to(point) * (span.y - span.x) / SAMPLES
	var sum := 0.0
	for i in SAMPLES:
		sum += density_at(a.lerp(b, lerpf(span.x, span.y, (i + 0.5) / SAMPLES)), form)
	return sum * step_m * float(form["extinction"]) * float(form["open_air"])


## The wall's dust at [param u] in its box (-0.5 to 0.5 each way), 0..1: none ahead of its front, whole just
## behind it, falling off over its tail, none over its height. Pure.
static func density_at(u: Vector3, form: Dictionary) -> float:
	if absf(u.x) > 0.5 or absf(u.y) > 0.5 or absf(u.z) > 0.5:
		return 0.0
	var size: Vector3 = form["size"]
	if (u.y + 0.5) * size.y > float(form["top_m"]):
		return 0.0
	var deep: float = form["deep"]
	var along := u.x * 2.0
	var front: float = size.z * 0.5 - deep * float(form["front_margin"]) \
			- float(form["bow"]) * size.x * 0.5 * along * along
	var behind := front - u.z * size.z
	if behind < 0.0:
		return 0.0
	var left := exp(-behind / maxf(deep * float(form["tail_fall"]), 1.0))
	return maxf(left, float(form["tail_dust"])) * EATEN


## Where the segment from [param a] to [param b] (box coordinates) runs inside the unit box: (t in, t out), along
## it from 0 to 1; t out <= t in when it misses the box.
static func _inside(a: Vector3, b: Vector3) -> Vector2:
	var t0 := 0.0
	var t1 := 1.0
	var d := b - a
	for axis in 3:
		if absf(d[axis]) < 1e-12:
			if absf(a[axis]) > 0.5:
				return Vector2(1.0, 0.0)
			continue
		var near := (-0.5 - a[axis]) / d[axis]
		var far := (0.5 - a[axis]) / d[axis]
		t0 = maxf(t0, minf(near, far))
		t1 = minf(t1, maxf(near, far))
	return Vector2(t0, t1)

