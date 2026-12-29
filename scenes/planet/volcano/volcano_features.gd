@tool
class_name VolcanoFeatures
## The per-volcano nodes that are not relief: the crater's lava lake and the
## summit plume. CLIENT (and editor) only — the lake has no collision (it is
## lava) and the plume is particles; the server stands on the relief alone.
##
## One node per volcano whatever the number of LODs showing it:
## PlanetTerrain keeps them in a registry keyed by [method key_of], refcounted
## by the chunks that own the summit (PlanetData.volcanoes_owned_by), so a
## parent chunk and its children never draw two lakes.
##
## Colour: the crust of the lake is the ground's own rock (PlanetData.
## ground_albedo_at at the summit — blue on a blue corundum plateau), darkened;
## the glow shows through its cracks when the volcano is active.

const VOLCANO_SOUND := preload("res://scenes/audio/volcano/volcano_sound.gd")
const LAKE_SHADER :="res://assets/_universe/environment/terrain/lava_surface.gdshader"
## Rings and sectors of the lake disc (it follows the sphere's curvature).
const LAKE_RINGS := 10
const LAKE_SECTORS := 64
## The crust is the rock at the summit × this.
const CRUST_DARKEN := 0.6
## The lake never rises closer than this share of the crater depth to the rim.
const MAX_FILL_FRAC := 0.9

## A volcano has its nodes while the eye is nearer than this (m): past the distance its smoke is drawn from
## (VolcanoPlume.MAX_VIEW_M), by what a ship covers while they are built.
const BUILD_M := VolcanoPlume.MAX_VIEW_M * 1.25
## Or while it passes this near (m) under the eye, however high: its fine ground is drawn from any altitude
## (DmFineField: FAR_M and the tile across it).
const BUILD_UNDER_M := 150000.0
## Once built, its nodes are kept until this much further: a ship along the limit does not build and free in turn.
const KEEP_SHARE := 1.2

static var _lake_shader: Shader = null


## Registry key of a volcano (stable across tiles and LODs).
static func key_of(v: VolcanoRelief.Volcano) -> String:
	return "%s@%.6f,%.6f" % [v.name, v.lon, v.lat]


## Can anything of [param v] be seen or heard from [param eye] (m, the planet's frame)? [param built]: it has its nodes
## already. The whole planet's volcanoes were built as an approach showed it (293 of 353, 3 of them drawn); within
## BUILD_M there are 9, 22 at most.
static func in_reach(v: VolcanoRelief.Volcano, eye: Vector3, planet_radius: float, built: bool) -> bool:
	if v.lake and not LavaSettings.simulated_craters:
		return true  # an authored lake shows from anywhere
	var share := KEEP_SHARE if built else 1.0
	if eye.distance_to(v.c * planet_radius) < BUILD_M * share:
		return true
	return eye.normalized().distance_to(v.c) * planet_radius < BUILD_UNDER_M * share


## Does [param v] need a node at all?
static func wants_node(v: VolcanoRelief.Volcano, profile: VolcanoActivityProfile = null) -> bool:
	return v.lake or v.activity != "dormant" or (profile != null and profile.has_events(key_of(v)))


## What [method build] reads of the ground at the summit of [param v]: {"crust": the lake's crust colour,
## "level": the lake's level (PlanetData.volcano_lake_level)}. Any thread: PlanetTerrain works it out on a worker,
## a first reading of a tile not sampled yet costing 10-350 ms (vol:albedo in the intro of 2026-12-14).
static func ground_of(data: PlanetData, v: VolcanoRelief.Volcano) -> Dictionary:
	return {"crust": data.ground_albedo_at(v.c).darkened(CRUST_DARKEN), "level": data.volcano_lake_level(v)}


## The lake + plume of [param v], positioned in the planet's frame (the parent
## is PlanetTerrain's chunk node, centred on the planet). Null when it needs none.
## [param ground]: its [method ground_of] when worked out already, else read here.
static func build(data: PlanetData, v: VolcanoRelief.Volcano, ground: Dictionary = {}) -> Node3D:
	var profile := VolcanoActivityProfile.for_planet(data.planet_name)
	if not wants_node(v, profile):
		return null
	var root := Node3D.new()
	root.name = "Volcano_%s" % (v.name if v.name != "" else str(v.seed))
	if ground.is_empty():
		var tok: int = 0 if Engine.is_editor_hint() else ClientPerf.scope_begin()
		ground = ground_of(data, v)
		if tok != 0:
			ClientPerf.scope_end("vol:albedo", tok)
	var crust: Color = ground["crust"]
	var level: float = ground["level"]
	if v.lake:
		# Never over the rim: the lake stays inside the crater it fills.
		var floor_h := level - v.fill
		level = minf(level, floor_h + v.dc * MAX_FILL_FRAC)
	var centre := v.c * (data.radius + level)
	root.position = centre
	if v.lake and v.rc > 0.0 and not LavaSettings.simulated_craters:
		root.add_child(_lake(data, v, level, centre, crust))
	if v.activity != "dormant" or profile.has_events(key_of(v)):
		var plume := VolcanoPlume.create(data, v, centre)
		root.add_child(plume)
		# Not in the editor: this script is a tool, the sounds are not.
		var tok_sound: int = 0 if Engine.is_editor_hint() else ClientPerf.scope_begin()
		var sound: Node3D = null if Engine.is_editor_hint() else VOLCANO_SOUND.create(plume)
		if tok_sound != 0:
			ClientPerf.scope_end("vol:sound", tok_sound)
		if sound != null:
			root.add_child(sound)
		if v.activity == "active" and v.lake and not LavaSettings.simulated_craters:
			var light := OmniLight3D.new()
			light.name = "LakeGlow"
			light.light_color = Color(1.0, 0.45, 0.12)
			light.light_energy = 6.0
			light.omni_range = maxf(v.rc * 1.5, 50.0)
			light.shadow_enabled = false
			light.position = v.c * maxf(v.rc * 0.15, 10.0)
			root.add_child(light)
	return root


## A disc of radius rc on the sphere of radius (planet radius + level),
## vertices relative to [param centre]; NORMAL = the sphere direction, which
## is what lava_surface.gdshader reads.
static func _lake(data: PlanetData, v: VolcanoRelief.Volcano, level: float, centre: Vector3, crust: Color) -> MeshInstance3D:
	var up := v.c.normalized()
	var ref := Vector3.UP if absf(up.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var ex := up.cross(ref).normalized()
	var ey := up.cross(ex).normalized()
	var r_ang := v.rc / (data.radius + level)
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.append(Vector3.ZERO)
	norms.append(up)
	for ring in range(1, LAKE_RINGS + 1):
		var a := r_ang * float(ring) / float(LAKE_RINGS)
		for s in LAKE_SECTORS:
			var t := TAU * float(s) / float(LAKE_SECTORS)
			var d := (up * PortableMath.cosine(a) + (ex * PortableMath.cosine(t) + ey * PortableMath.sine(t)) * PortableMath.sine(a)).normalized()
			verts.append(d * (data.radius + level) - centre)
			norms.append(d)
	for s in LAKE_SECTORS:
		var s1 := (s + 1) % LAKE_SECTORS
		# Front faces are clockwise in Godot, seen from above (+up).
		idx.append_array([0, 1 + s1, 1 + s])
	for ring in range(1, LAKE_RINGS):
		var i0 := 1 + (ring - 1) * LAKE_SECTORS
		var i1 := 1 + ring * LAKE_SECTORS
		for s in LAKE_SECTORS:
			var s1 := (s + 1) % LAKE_SECTORS
			idx.append_array([i0 + s, i0 + s1, i1 + s])
			idx.append_array([i0 + s1, i1 + s1, i1 + s])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if _lake_shader == null:
		_lake_shader = load(LAKE_SHADER) as Shader
	var mat := ShaderMaterial.new()
	mat.shader = _lake_shader
	mat.set_shader_parameter("crust_color", crust)
	mat.set_shader_parameter("lava_cool_color", crust.lerp(Color(0.15, 0.02, 0.0), 0.5))
	mat.set_shader_parameter("planet_radius", data.radius)
	var active := v.activity == "active"
	mat.set_shader_parameter("crust_coverage", 0.45 if active else 0.8)
	mat.set_shader_parameter("glow_intensity", 4.0 if active else 1.0)
	var mi := MeshInstance3D.new()
	mi.name = "LavaLake"
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
