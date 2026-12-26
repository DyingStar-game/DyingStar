class_name RockSpray
extends Node3D
## What breaking rock throws out where it is broken (client): sharp chips that tumble, bounce and stay lying on the
## floor, dust that hangs in the light of the lamps, sparks off the steel. One of these stands at a place being worked
## and is fed blow after blow (throw_off): the same four particle systems for all of it, none made per blow. It frees itself once
## the last chip is gone.
##
## No network state: every client throws its own from what it already sees (a player drilling, a layer falling), so two
## players see the same blows and not the same chips. Nothing on the game server.
##
## Its frame: +Y up. Everything is in it (local coordinates): exact and steady at a planet's coordinates.

const CHIP_SHADER := preload("res://assets/_universe/vfx/rock_chip.gdshader")
const CHIP_PROCESS := preload("res://assets/_universe/vfx/rock_chip_process.gdshader")
const DUST_SHADER := preload("res://assets/_universe/vfx/rock_dust.gdshader")
const DUST_PROCESS := preload("res://assets/_universe/vfx/ground_dust_process.gdshader")
const SPARK_SHADER := preload("res://assets/_universe/vfx/rock_spark.gdshader")
## Chips there may be at once, flying and lying, and how long (s) one stays before it goes: a drilled face has its own
## rubble at its foot. The pool holds a face's drilling (some 90 a second) and still all of what its fall throws at once.
const CHIPS := 2800
const CHIP_LIFE_S := 12.0
## Chips longer than this (m) are shards: seen from near, cut from a finer ball. Few of them.
const SHARD_M := 0.07
const SHARDS := 600
const PUFFS := 160
const PUFF_LIFE_S := 3.2
const SPARKS := 64
const SPARK_LIFE_S := 0.4
const SPARK_SIZE_M := Vector2(0.007, 0.09)
const SPARK_COLOUR := Color(1.0, 0.45, 0.12)
## Past this distance (m) from the camera nothing is thrown nor drawn.
const VISIBLE_M := 60.0
## How far (m) round it its chips may go: what the engine culls it by.
const REACH_M := 14.0
const EMIT_FLAGS := GPUParticles3D.EMIT_FLAG_POSITION | GPUParticles3D.EMIT_FLAG_ROTATION_SCALE \
        | GPUParticles3D.EMIT_FLAG_VELOCITY | GPUParticles3D.EMIT_FLAG_COLOR

## Colour of the broken rock, and of its dust.
var rock_colour := Color(0.55, 0.52, 0.48)
var dust_colour := Color(0.62, 0.6, 0.56)

var _chips: GPUParticles3D = null
var _shards: GPUParticles3D = null
var _puffs: GPUParticles3D = null
var _sparks: GPUParticles3D = null
var _last_ms := 0


## A spray under [param parent], in its frame [param frame] (+Y up). [param floor_plane] (this spray's frame) is what
## the chips fall on, [param half_width] (m, 0 = none) the walls either side, [param gravity] (m/s²) the body's.
## Null where nothing is drawn (the game server, the editor).
static func lay(parent: Node3D, frame: Transform3D, floor_plane: Plane, half_width: float, gravity: float) -> RockSpray:
    if parent == null or not DustEmitter.enabled() or GameOrchestrator.is_server():
        return null
    var spray := RockSpray.new()
    spray.name = "RockSpray"
    spray.transform = frame
    spray._build(floor_plane, half_width, gravity)
    parent.add_child(spray)
    return spray


## Throws what [param blow] knocks off the rock, [param strength] times as much of it, from any of [param points] (this
## spray's frame), out along [param out].
func throw_off(blow: RockBlow, points: PackedVector3Array, out: Vector3, strength := 1.0) -> void:
    if blow == null or points.is_empty() or not _seen():
        return
    _last_ms = Time.get_ticks_msec()
    for i in _count(blow.chips * strength):
        var size := blow.chip_size(randf())
        # Small chips fly, big ones drop.
        var speed := blow.chip_speed_m_s * randf_range(0.25, 1.0) * lerpf(1.0, 0.45, size / blow.chip_max_m)
        var shape := Vector3(1.0, randf_range(0.3, 0.7), randf_range(0.5, 0.9)) * size
        _emit(_shards if size > SHARD_M else _chips, points, shape, _way(out, blow.spread) * speed, rock_colour)
    for i in _count(blow.puffs * strength):
        var colour := dust_colour
        colour.a = blow.puff_density * randf_range(0.6, 1.0)
        _emit(_puffs, points, Vector3.ONE * blow.puff_m * randf_range(0.6, 1.3),
            _way(out, blow.spread) * blow.puff_speed_m_s * randf_range(0.3, 1.0), colour)
    if randf() < blow.spark_chance:
        for i in randi_range(1, maxi(1, blow.sparks)):
            var length := randf_range(0.4, 1.2)
            _emit(_sparks, points, Vector3(SPARK_SIZE_M.x, SPARK_SIZE_M.y * length, 1.0),
                _way(out, 0.9) * randf_range(2.5, 7.0), SPARK_COLOUR)


## The surfaces the warm-up compiles ahead (Warmup.RUNTIME_SURFACES), or the first blow would wait for its shaders.
static func warm_surfaces() -> Array:
    return [[_ball(6, 2), [_material(CHIP_SHADER)]], [QuadMesh.new(), [_material(DUST_SHADER), _material(SPARK_SHADER)]]]


func _process(_delta: float) -> void:
    if Time.get_ticks_msec() - _last_ms > CHIP_LIFE_S * 1500.0:
        queue_free()


func _build(floor_plane: Plane, half_width: float, gravity: float) -> void:
    var plane := Vector4(floor_plane.normal.x, floor_plane.normal.y, floor_plane.normal.z, floor_plane.d)
    _last_ms = Time.get_ticks_msec()
    var flight := _material(CHIP_PROCESS)
    flight.set_shader_parameter(&"gravity", gravity)
    flight.set_shader_parameter(&"floor_plane", plane)
    flight.set_shader_parameter(&"half_width", half_width)
    _chips = _system("Chips", CHIPS, CHIP_LIFE_S, flight, _ball(6, 2), CHIP_SHADER)
    _shards = _system("Shards", SHARDS, CHIP_LIFE_S, flight, _ball(12, 6), CHIP_SHADER)
    # A chip lying in a lamp's beam without its shadow floats.
    _chips.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
    _shards.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
    var hang := _material(DUST_PROCESS)
    hang.set_shader_parameter(&"settle", DustEmitter.settle_in_air(0.25, gravity))
    hang.set_shader_parameter(&"drag", 3.0)
    hang.set_shader_parameter(&"growth", 3.2)
    _puffs = _system("Dust", PUFFS, PUFF_LIFE_S, hang, QuadMesh.new(), DUST_SHADER)
    var fly := flight.duplicate() as ShaderMaterial
    fly.set_shader_parameter(&"tumble", 0.0)
    fly.set_shader_parameter(&"bounce", 0.5)
    fly.set_shader_parameter(&"drag", 1.5)
    fly.set_shader_parameter(&"shrink_s", 0.05)
    _sparks = _system("Sparks", SPARKS, SPARK_LIFE_S, fly, QuadMesh.new(), SPARK_SHADER)
    _sparks.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY


func _system(what: String, amount: int, life: float, motion: ShaderMaterial, mesh: Mesh, look: Shader) -> GPUParticles3D:
    var system := GPUParticles3D.new()
    system.name = what
    system.emitting = false  # fed by hand (DustEmitter._make_particles)
    system.amount = amount
    system.lifetime = life
    system.fixed_fps = 60
    system.local_coords = true
    system.process_material = motion
    system.draw_pass_1 = mesh
    system.material_override = _material(look)
    system.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    system.visibility_range_end = VISIBLE_M
    system.visibility_aabb = AABB(Vector3.ONE * -REACH_M, Vector3.ONE * REACH_M * 2.0)
    add_child(system)
    return system


func _emit(system: GPUParticles3D, points: PackedVector3Array, size: Vector3, velocity: Vector3, colour: Color) -> void:
    system.emit_particle(Transform3D(Basis.from_scale(size), points[randi() % points.size()]), velocity, colour, Color(), EMIT_FLAGS)


## The ball chips are cut from (rock_chip.gdshader), one metre across so that a chip's scale is its longest side.
static func _ball(segments: int, rings: int) -> Mesh:
    var ball := SphereMesh.new()
    ball.radius = 0.5
    ball.height = 1.0
    ball.radial_segments = segments
    ball.rings = rings
    return ball


static func _material(shader: Shader) -> ShaderMaterial:
    var material := ShaderMaterial.new()
    material.shader = shader
    return material


## A way out of the rock: [param out], up to every way in front of it for a [param spread] of 1.
static func _way(out: Vector3, spread: float) -> Vector3:
    var side := Vector3(randfn(0.0, 1.0), randfn(0.0, 1.0), randfn(0.0, 1.0)).normalized()
    var way := out.normalized() * (1.05 - spread) + side * spread * sqrt(randf())
    # Never back into the rock.
    var back := minf(way.dot(out), 0.0)
    return (way - out * back * 2.0).normalized()


## A count whose share under one is a chance: 0.3 of a chip is one chip three times in ten.
static func _count(wanted: float) -> int:
    return int(wanted) + (1 if randf() < fposmod(wanted, 1.0) else 0)


func _seen() -> bool:
    var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
    return camera == null or camera.global_position.distance_squared_to(global_position) <= VISIBLE_M * VISIBLE_M
