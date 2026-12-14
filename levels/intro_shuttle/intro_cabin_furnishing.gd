extends RefCounted
## What the intro puts in the shuttle's cabin besides its seats and passengers (ShuttleCabin): its screens and
## the game's ration dispenser. Two rows of screens over the heads (the route, Sandbox's weather and the
## crew's screen), at the front and in the middle, the planet's
## facts in the rear bulkhead's left screen panel, a screen on the back of every seat that has one in front
## (the first row's have none) -- a passenger's badge where someone sits, switched off elsewhere -- and the
## dispenser in the rear right corner. Shuttle frame throughout (nose -Z, floor y 0).

const CabinScript := preload("res://levels/intro_shuttle/shuttle_cabin.gd")
const RouteScreenScript := preload("res://levels/intro_shuttle/intro_route_screen.gd")
const BadgeScreenScript := preload("res://levels/intro_shuttle/intro_badge_screen.gd")
const OfflineScreensScript := preload("res://levels/intro_shuttle/intro_offline_screens.gd")
const WeatherScreenScript := preload("res://levels/intro_shuttle/intro_weather_screen.gd")
const AnnounceScreenScript := preload("res://levels/intro_shuttle/intro_announce_screen.gd")
const SandboxScreenScript := preload("res://levels/intro_shuttle/intro_sandbox_screen.gd")
const DispenserScript := preload("res://levels/intro_shuttle/intro_dispenser.gd")

## A row of screens over the heads, tipped towards the seats behind it: the route on the right, Sandbox's
## weather on the left, the crew's screen in between. One at the front (its crew's screen in the model's panel
## above the window), one in the middle of the cabin for the rows behind (between two ceiling ribs).
const ROW_TIP_DEG := 10.0
const ROW_SIDE_X := 2.0
const ROW_SIDE_Y := 2.15
const ROWS_Z: Array[float] = [-23.4, -16.5]
const MIDDLE_ANNOUNCE_Y := 2.55
## The middle crew's screen's width (m): clear of the route and the weather on its sides.
const MIDDLE_ANNOUNCE_W := 2.6
## The planet's facts, in the rear bulkhead's left screen panel (the model's: x -3.1..-1.3, y 1.15..2.15, its
## glass at z -9.57), facing the cabin.
const SANDBOX_SCREEN_AT := Transform3D(Basis(Vector3.UP, PI), Vector3(-2.2, 1.65, -9.6))
## The front crew's screen in the panel above the front window (the model's: x -1.6..1.6, y 2.42..2.86, its
## glass facing the cabin at z -25.23), its frame's back on it.
const ANNOUNCE_SCREEN_AT := Transform3D(Basis.IDENTITY, Vector3(0.0, 2.64, -25.18))
## The crew's screens' group: the seat rules show the call on all of them.
const ANNOUNCE_GROUP := &"intro_announce_screens"
## The seat backs' screens: their height over the floor and how far off the backrest (m).
const SEAT_SCREEN_HEIGHT_M := 0.95
const SEAT_SCREEN_OFF_M := 0.01
## The ration dispenser in the rear right corner, its back on the bulkhead (face at z -9.54) and its side on
## the cabin's wall (x 3.9), its front (+Z, 1 m wide, 0.8 m deep) turned to the cabin.
const DISPENSER_SCENE := "res://scenes/_universe/structures/dispenser/food_dispenser.tscn"
const DISPENSER_AT := Transform3D(Basis(Vector3.UP, PI), Vector3(3.38, 0.0, -9.96))
## What the game's dispenser scene carries for a planet's ground and map, not for a cabin.
const DISPENSER_LEFT_OUT: Array[StringName] = [&"TerrainPad", &"MapMarker"]


## The screens and the dispenser in [param shuttle]: the route follows [param approach] at the time
## [param now] gives (s), the facts are those of [param planet] at [param village_local] (planet-local).
## Returns the dispenser (IntroDispenser).
static func furnish(shuttle: Node3D, approach: RefCounted, now: Callable, planet: Planet,
		village_local: Vector3) -> Node3D:
	for row in ROWS_Z.size():
		_add_screen_row(shuttle, row, approach, now)
	var facts: Node3D = SandboxScreenScript.new()
	facts.setup(planet, village_local)
	_add(shuttle, facts, "SandboxScreen", SANDBOX_SCREEN_AT)
	_add_seat_screens(shuttle)
	return _add_dispenser(shuttle)


## The crew's screens (IntroAnnounceScreen) in [param shuttle].
static func announce_screens_of(shuttle: Node3D) -> Array[Node]:
	return shuttle.get_tree().get_nodes_in_group(ANNOUNCE_GROUP).filter(
			func(screen: Node) -> bool: return shuttle.is_ancestor_of(screen))


## Row [param row] of ROWS_Z: the route (following [param approach] at the time [param now] gives), the
## weather, the crew's screen.
static func _add_screen_row(shuttle: Node3D, row: int, approach: RefCounted, now: Callable) -> void:
	var z: float = ROWS_Z[row]
	var tip := Basis(Vector3.RIGHT, deg_to_rad(ROW_TIP_DEG))
	var route: Node3D = _add(shuttle, RouteScreenScript.new(), "RouteScreen%d" % row,
			Transform3D(tip, Vector3(ROW_SIDE_X, ROW_SIDE_Y, z)))
	route.setup(approach, now)
	_add(shuttle, WeatherScreenScript.new(), "WeatherScreen%d" % row, Transform3D(tip, Vector3(-ROW_SIDE_X, ROW_SIDE_Y, z)))
	var at: Transform3D = ANNOUNCE_SCREEN_AT if row == 0 else Transform3D(tip, Vector3(0.0, MIDDLE_ANNOUNCE_Y, z))
	var announce: Node3D = AnnounceScreenScript.new()
	if row > 0:
		announce.width_m = MIDDLE_ANNOUNCE_W
	_add(shuttle, announce, "AnnounceScreen%d" % row, at)
	announce.add_to_group(ANNOUNCE_GROUP)


static func _add(shuttle: Node3D, screen: Node3D, node_name: String, at: Transform3D) -> Node3D:
	screen.name = node_name
	screen.transform = at
	shuttle.add_child(screen)
	return screen


## One on the back of each seat with a seat in front: a badge where a passenger (or the player) sits.
static func _add_seat_screens(shuttle: Node3D) -> void:
	var offline: Node3D = OfflineScreensScript.new()
	shuttle.add_child(offline)
	var taken: Array = CabinScript.SEATED + [CabinScript.PLAYER_SEAT]
	for row in range(1, CabinScript.SEAT_ROWS):
		for column in CabinScript.SEAT_XS.size():
			var seat: Array = [row, column]
			var at: Transform3D = CabinScript.seat_back_screen(seat, SEAT_SCREEN_HEIGHT_M, SEAT_SCREEN_OFF_M)
			if not seat in taken:
				offline.add_at(at)
				continue
			var badge: Node3D = BadgeScreenScript.new()
			badge.seat_name = CabinScript.seat_name(seat)
			badge.is_players = seat == CabinScript.PLAYER_SEAT
			_add(shuttle, badge, "BadgeScreen" + CabinScript.seat_name(seat), at)


## The game's ration dispenser, played here (IntroDispenser): its baked blockout, no ground pad, no marker.
static func _add_dispenser(shuttle: Node3D) -> Node3D:
	var machine: Node3D = (load(DISPENSER_SCENE) as PackedScene).instantiate()
	CsgBake.swap(machine)  # its blockout's baked meshes, as the game puts it down
	for part: StringName in DISPENSER_LEFT_OUT:
		var node: Node = machine.get_node_or_null(NodePath(part))
		if node != null:
			machine.remove_child(node)
			node.free()
	DispenserScript.adopt(machine, DispenserScript)
	return _add(shuttle, machine, "Dispenser", DISPENSER_AT)
