extends GutTest
## Broken rock thrown out of a mine's face (RockSpray, RockBlow, MineBreakage): the same for the driller and for whoever
## watches, from the rock one sees, and none of it where nothing is drawn.


## A solid half space: rock (under 0) past z = [member surface_z].
class Slab:
    extends RefCounted
    var surface_z := 0.0

    func Sample(point: Vector3) -> float:
        return point.z - surface_z


## What the tool drills: counts the strikes.
class Face:
    extends StaticBody3D
    var strikes := 0
    var progress := 0.0

    func fracture_begin(hit: Vector3) -> Vector3:
        return hit

    func fracture_progress(share: float) -> void:
        progress = share

    func fracture_end(_completed: bool) -> void:
        pass

    func drill_strike() -> void:
        strikes += 1


class Body:
    extends Node3D
    var owns_mining_tool := true
    var remote_player := false


func test_most_chips_are_small() -> void:
    var blow := RockBlow.new()
    blow.chip_min_m = 0.01
    blow.chip_max_m = 0.2
    assert_almost_eq(blow.chip_size(0.0), 0.01, 1.0e-6)
    assert_almost_eq(blow.chip_size(1.0), 0.2, 1.0e-6)
    assert_lt(blow.chip_size(0.5), 0.05, "half of them under a quarter of the biggest")


func test_a_chip_never_flies_back_into_the_rock() -> void:
    seed(5)
    for spread: float in [0.0, 0.5, 1.0]:
        for n in 200:
            var way := RockSpray._way(Vector3.BACK, spread)
            assert_true(way.z >= -1.0e-6 and absf(way.length() - 1.0) < 1.0e-4, "out of the wall, at spread %.1f" % spread)


func test_the_bit_stands_on_the_rock_one_sees() -> void:
    var rock := Slab.new()
    rock.surface_z = -2.0
    var at := MineCells.way_out(rock, Vector3(0.5, 1.0, -2.3), Vector3.BACK, 1.5)
    assert_almost_eq(at, Vector3(0.5, 1.0, -2.0), Vector3.ONE * MineCells.WAY_OUT_STEP_M, "out to the surface")
    var air := Vector3(0.0, 1.0, -1.0)
    assert_eq(MineCells.way_out(rock, air, Vector3.BACK, 1.5), air, "already in the air")


func test_a_crack_shows_where_the_wall_meets_the_break() -> void:
    # A corner: the wall in two triangles, the break folding back from their shared bottom edge. Its points are split.
    var block := {"vertices": PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0),
        Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)]),
        "wall": PackedInt32Array([0, 1, 2, 0, 2, 3]), "crack": PackedInt32Array([4, 6, 5])}
    var rim := MineFracture.rim_points(block)
    assert_eq(rim.size(), 2, "the two points they share")
    assert_true(rim.has(Vector3(0, 0, 0)) and rim.has(Vector3(1, 0, 0)))
    var inner := {"vertices": PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP]), "wall": PackedInt32Array(),
        "crack": PackedInt32Array([0, 1, 2])}
    assert_eq(MineFracture.rim_points(inner).size(), 3, "a piece with no wall: all of it")


func test_every_player_sees_the_drill_strike() -> void:
    for remote: bool in [false, true]:
        var body := Body.new()
        body.remote_player = remote
        var tool := MiningTool.new()
        body.add_child(tool)
        add_child_autofree(body)
        var face := Face.new()
        add_child_autofree(face)
        tool.perforation_hammer_freq = 4.0
        tool._perforator = Node3D.new()
        tool.add_child(tool._perforator)
        tool._fracture_face = face
        tool.is_perforating = true
        tool._target_duration = 20.0
        for frame in 120:
            tool._update_perforation_visual(1.0 / 60.0)
        assert_eq(face.strikes, 16, "8 a second, %s" % ("an onlooker" if remote else "the driller"))
        tool._fracture_face = null


func test_one_spray_takes_every_blow() -> void:
    var place := Node3D.new()
    add_child_autofree(place)
    var spray := RockSpray.lay(place, Transform3D.IDENTITY, Plane(Vector3.UP, 0.0), 3.0, 7.8)
    if spray == null:
        assert_true(GameOrchestrator.is_server() or not DustEmitter.enabled(), "none only where nothing is drawn")
        return
    var systems := spray.get_child_count()
    var blow: RockBlow = load("res://scenes/_universe/structures/industrial/mines/shaft/blows/fall.tres")
    var began := Time.get_ticks_usec()
    for n in 25:
        spray.throw_off(blow, PackedVector3Array([Vector3.UP]), Vector3.BACK)
    gut.p("a layer's fall thrown in %.2f ms" % ((Time.get_ticks_usec() - began) / 1000.0))
    assert_eq(spray.get_child_count(), systems, "no node per blow")
    spray.throw_off(null, PackedVector3Array([Vector3.UP]), Vector3.BACK)
    spray.throw_off(blow, PackedVector3Array(), Vector3.BACK)
    pass_test("nothing to throw, nothing thrown")


func test_the_game_server_throws_nothing() -> void:
    var place := Node3D.new()
    add_child_autofree(place)
    var role: Variant = GameOrchestrator.current_network_role
    GameOrchestrator.current_network_role = GameOrchestrator.NetworkRole.SERVER
    var spray := RockSpray.lay(place, Transform3D.IDENTITY, Plane(Vector3.UP, 0.0), 3.0, 7.8)
    GameOrchestrator.current_network_role = role
    assert_null(spray)
    assert_eq(place.get_child_count(), 0, "no node either")


func test_the_blows_of_the_mine_are_set() -> void:
    var mine := MineSite.new()
    for blow: RockBlow in [mine.drill_blow, mine.crack_blow, mine.trickle_blow, mine.fall_blow, mine.burst_blow]:
        assert_not_null(blow)
        assert_true(blow.chip_min_m <= blow.chip_max_m)
    mine.free()
