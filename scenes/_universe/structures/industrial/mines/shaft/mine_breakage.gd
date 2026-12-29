class_name MineBreakage
extends RefCounted
## What a mine's face throws out as a layer of it is broken (client): chips and dust off the drill's point at each blow,
## out of a crack as it opens, a trickle of grit from the open ones, and the whole face as the layer falls. It knows the
## face (its frame, its floor, its rock's colour) and where on it things come from; RockSpray throws and draws them.
##
## One per layer drilled (MineSite._previews). Its spray outlives it: the chips lie at the foot of the face until their
## time is up. Every client makes its own from what it already sees, so nothing of it is on the network.

## The hole the bit makes: how wide (m) its bruised rim gets, and how long (s) of drilling it takes to get there.
const PIT_M := 0.7
const PIT_S := 14.0
## How bright the rock's powder is, beside the rock itself.
const POWDER := 1.15
## Grit falling from the open cracks: blows a second, for the whole face.
const TRICKLE_HZ := 7.0

var _mine: MineSite
var _spray: RockSpray = null
var _into := Transform3D.IDENTITY
var _struck := PackedVector3Array()
var _open: Array[PackedVector3Array] = []
var _trickle_s := 0.0
var _pit: Decal = null
var _drilled_s := 0.0
static var _pit_texture: ImageTexture = null


## At the face of gallery [param id] of [param mine], dug to [param distance].
func _init(mine: MineSite, id: int, distance: float) -> void:
    _mine = mine
    var frame := mine.face_frame(id, distance)
    _into = frame.affine_inverse()
    var gallery: Dictionary = mine.layout().galleries[id]
    var way := MineLayout.direction_at(gallery, distance)
    # The floor follows the gallery's grade; the face's frame stands upright.
    var grade := way.y / maxf(Vector2(way.x, way.z).length(), 0.01)
    _spray = RockSpray.lay(mine, frame, Plane(Vector3(0.0, 1.0, grade).normalized(), 0.0),
        float(mine.layout().settings.gallery_width_m) * 0.5, mine.gravity())
    if _spray == null:
        return
    var mineral := mine.wall_mineral()
    _spray.dust_colour = mine.dust_color.srgb_to_linear()
    if mineral != null:
        _spray.rock_colour = mineral.broken_colour(mine.mineral_style)
        _spray.dust_colour = _spray.rock_colour * POWDER


## The bit stands at [param point] (mine frame) of the rock one sees.
func aim(point: Vector3) -> void:
    _struck = PackedVector3Array([_into * point])
    _drilled_s = 0.0
    if not _drawn():
        return
    if _pit == null:
        _pit = Decal.new()
        _pit.texture_albedo = _bruise()
        _mine.add_child(_pit)
    # A decal projects along its -Y: into the face.
    var out := _into.basis.inverse()
    _pit.transform = Transform3D(Basis(out.x, out.z, -out.y).rotated(out.z.normalized(), randf() * TAU), point)
    _pit.size = Vector3.ZERO


## The drill strikes.
func drill() -> void:
    if _drawn():
        _spray.throw_off(_mine.drill_blow, _struck, Vector3.BACK)


## [param block] (MineFracture) cracks loose: dust and chips are pushed out along its crack.
func crack(block: Dictionary) -> void:
    if not _drawn():
        return
    var rim := _rim(block)
    _spray.throw_off(_mine.crack_blow, rim, Vector3.BACK)
    if not rim.is_empty():
        _open.append(rim)


## [param delta] seconds more of drilling: the hole grows, grit trickles from the cracks open so far.
func work(delta: float) -> void:
    if not _drawn():
        return
    _drilled_s += delta
    var wide := PIT_M * sqrt(minf(_drilled_s / PIT_S, 1.0))
    _pit.size = Vector3(wide, 0.6, wide)
    if _open.is_empty():
        return
    _trickle_s += delta * TRICKLE_HZ
    while _trickle_s >= 1.0:
        _trickle_s -= 1.0
        _spray.throw_off(_mine.trickle_blow, _open[randi() % _open.size()], Vector3(0.0, -0.4, 1.0))


## The layer falls: every block of [param blocks] sheds chips and dust from its broken edges, and the thin rock of the
## rim, which makes no block (MineFracture.is_dust), goes to pieces. Without blocks (a player who came as it fell), the
## face's whole dome does.
func fall(blocks: Array) -> void:
    if not _drawn():
        return
    end()
    if blocks.is_empty():
        var dome := MineFace.dome(float(_mine.layout().settings.gallery_width_m) * 0.5,
            float(_mine.layout().settings.gallery_height_m))
        _spray.throw_off(_mine.fall_blow, dome, Vector3.BACK, _mine.fragment_min)
    for block: Dictionary in blocks:
        _spray.throw_off(_mine.burst_blow if MineFracture.is_dust(block) else _mine.fall_blow, _rim(block), Vector3.BACK)
    _open.clear()


## The rock drilled is gone, or whole again: so is the hole.
func end() -> void:
    if is_instance_valid(_pit):
        _pit.queue_free()
    _pit = null


## The bruised rock round the bit, made once: a dark ragged hole, white powder round it, in rays.
static func _bruise() -> ImageTexture:
    if _pit_texture != null:
        return _pit_texture
    var size := 72
    var image := Image.create(size, size, true, Image.FORMAT_RGBA8)
    var noise := FastNoiseLite.new()
    noise.seed = 411
    noise.frequency = 0.11
    for y in size:
        for x in size:
            var at := Vector2(x + 0.5, y + 0.5) / size * 2.0 - Vector2.ONE
            var ray := noise.get_noise_2dv(at.normalized() * 28.0)
            var r := at.length() * (1.0 + ray * 0.9) + noise.get_noise_2d(x * 2.0, y * 2.0) * 0.18
            var hole := 1.0 - smoothstep(0.16, 0.36, r)
            var powder := (1.0 - smoothstep(0.4, 0.85, r)) * 0.8
            image.set_pixel(x, y, Color(0.86, 0.84, 0.79).lerp(Color(0.05, 0.045, 0.04), hole) * Color(1, 1, 1, maxf(hole, powder)))
    image.generate_mipmaps()
    _pit_texture = ImageTexture.create_from_image(image)
    return _pit_texture


## Nothing is drawn on the game server, and a spray long out of sight is gone.
func _drawn() -> bool:
    return is_instance_valid(_spray)


func _rim(block: Dictionary) -> PackedVector3Array:
    return _into * MineFracture.rim_points(block)
