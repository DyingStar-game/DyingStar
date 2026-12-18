extends RefCounted
## Turns the ARES shuttle's model into something to stand in: its Col_* boxes become static bodies on the
## world layer (hidden meshes), its cabin gets the lights its ceiling strips stand for, and its seats some
## passengers (the menu stage's Mannequin: the player's model, in looks of their own, no network, no physics).
## Used by the intro prototype until the shuttle has its own vehicle scene.
##
## The lights are in three sets the scene plays with (light_cabin): the ceiling's white, the floor's amber
## night lights, and the glow of the hot air through the windows. The passengers' bodies are fitted to the
## seats and the rail once dressed (fit_passengers): the clips were made for other furniture.

const MODEL := "res://assets/_universe/vehicles/spaceship/ares_shuttle.glb"
## Ceiling lights of the passenger cabin, in the shuttle's frame: two rows under the light strips.
const CABIN_LIGHT_ZS: Array = [-23.5, -20.0, -16.5, -13.0, -10.5]
const CABIN_LIGHT_XS: Array = [-1.6, 1.6]
const CABIN_LIGHT_Y := 2.7
const CABIN_LIGHT_RANGE := 6.5
const CABIN_LIGHT_ENERGY := 2.6
## A warm white, the colour of the strips.
const CABIN_LIGHT_COLOUR := Color(1.0, 0.95, 0.88)
## Night lights low along the aisle, both sides: an amber that leaves the windows the brightest thing aboard.
const NIGHT_LIGHT_ZS: Array = [-22.5, -18.5, -14.5, -10.8]
const NIGHT_LIGHT_XS: Array = [-1.75, 1.75]
const NIGHT_LIGHT_Y := 0.35
const NIGHT_LIGHT_RANGE := 4.0
const NIGHT_LIGHT_ENERGY := 1.1
const NIGHT_LIGHT_COLOUR := Color(1.0, 0.62, 0.28)
## The glow of the hot air, just outside the windows of both sides and ahead of the front one.
const GLOW_AT: Array = [
	Vector3(-5.4, 1.6, -21.0), Vector3(-5.4, 1.6, -14.5), Vector3(5.4, 1.6, -21.0), Vector3(5.4, 1.6, -14.5),
	Vector3(0.0, 1.6, -27.5),
]
const GLOW_RANGE := 11.0
const GLOW_ENERGY := 10.0
const GLOW_COLOUR := Color(1.0, 0.42, 0.12)
## The names of the three sets of lights, under the shuttle.
const LIGHTS_CEILING := ^"Lights/Ceiling"
const LIGHTS_NIGHT := ^"Lights/Night"
const LIGHTS_GLOW := ^"Lights/Glow"
## The passengers: a Mannequin each. Seats are [row 0..7 from the front, seat 0..5 from left to right]; the
## first row's right seats stay free, the opening shot (ShuttleFlyIn) passes just over them, and so does the
## player's (PLAYER_SEAT, by the second right window).
const MANNEQUIN_SCENE := "res://levels/menu_stage/mannequin.tscn"
## Who they are, in the order of SEATED then STANDING.
const PassengerLooks := preload("res://levels/intro_shuttle/passenger_looks.gd")
const SEAT_ROW0_Z := -22.3
const SEAT_ROW_STEP := 1.22
const SEAT_ROWS := 8
const SEAT_XS: Array = [-3.45, -2.85, -2.25, 2.25, 2.85, 3.45]
## The seats' letters, left to right (seat_name).
const SEAT_LETTERS := "ABCDEF"
## Where a seated figure's origin goes from the seat's centre (m): its hips over the cushion.
const SEATED_OFFSET := Vector3(0.0, 0.0, 0.1)
const SEATED_CLIPS: Array = [&"Sitting_Idle", &"Sitting_Idle02", &"Sitting_Idle03", &"Sitting_Nodding", &"Sitting_Talking"]
const SEATED: Array = [
	[2, 4], [1, 0], [1, 1], [1, 4], [2, 3], [2, 5], [3, 0], [3, 2], [4, 3], [4, 4], [5, 1], [5, 5],
	[6, 0], [6, 3], [7, 2], [7, 4],
]
## The player's seat [row, seat], and where they stand on leaving it: in the aisle beside it (the rows are
## solid to the walker, Col_seats_*), x from the cabin's axis (m, the seat's side).
const PLAYER_SEAT: Array = [1, 5]
const AISLE_X := 1.5
## The back of a seat (shuttle frame, from its row's z): its face at the cushion's height and how far back it
## leans (m per m up) -- where the seat behind's screen is hung.
const BACK_REAR_DZ := 0.3
const BACK_REAR_LEAN := 0.162
## Passengers on their feet: [position, facing in degrees (0 = the nose, + = to the left), clip, the seat they
## go back to at the crew's call, the way there (floor points, the last in front of the seat)]. One leans on the
## front rail, one looks out of the last right window.
const STANDING: Array = [
	[Vector3(-2.2, 0.0, -24.25), 0.0, &"Idle_Rail", [0, 2], [Vector3(-2.25, 0.0, -23.0)]],
	[Vector3(3.3, 0.0, -11.9), -90.0, &"Idle_FoldArms", [7, 3],
			[Vector3(1.5, 0.0, -12.4), Vector3(1.5, 0.0, -14.35), Vector3(2.25, 0.0, -14.35)]],
]
## On a standing passenger: their seat ([row, seat]) and the way to it (PackedVector3Array).
const META_RETURN_SEAT := &"return_seat"
const META_RETURN_PATH := &"return_path"
## Fitting the bodies (fit_passengers): the clips were made for other chairs and rails, and each body has
## its own size (its skeleton's motion scale is its hips' height). The seat, in the shuttle's frame from its
## row's z: the cushion's top, the backrest's front face at the cushion and how far back it leans (m per m up).
const SEAT_TOP_Y := 0.48
const BACK_FRONT_DZ := 0.2
const BACK_LEAN := 0.176
## The hips' joint over the cushion (m), the lowest an ankle may go (m over the floor), and how far the body
## reaches behind each trunk bone (m): the back against the backrest, not through it.
const HIPS_OVER_SEAT := 0.1
const ANKLE_MIN_Y := 0.08
const BODY_BEHIND: Dictionary = {&"Hips": 0.12, &"Spine": 0.11, &"Chest": 0.12, &"UpperChest": 0.11, &"Neck": 0.07}
## The hand rail's top bar in front of the panoramic window (shuttle frame): the leaner's forearms lie on it.
const RAIL_TOP := Vector3(0.0, 1.05, -24.725)
const FOREARM_HALF := 0.04
const META_SEAT_Z := &"seat_z"
const META_ON_RAIL := &"on_rail"
## The model's outside parts (their names begin so): what the opening shot's planetshine lights and the
## entry's flames cover.
const HULL_PARTS: Array = ["hull", "decals", "door", "gear", "glass_dark"]
## The landing gear's part (its name begins so), and how far up into the belly it is drawn when stowed (m).
const GEAR_PARTS: Array = ["gear"]
const GEAR_STOW_M := 1.0
const META_GEAR_REST_Y := &"gear_rest_y"
const META_GEAR := &"gear_parts"
## The collision boxes' name prefix, as the vehicles read it (Vehicle._build_model_collision).
const COLLISION_PREFIX := "col_"


## The shuttle, ready to stand in. Null if the model is not imported.
static func build() -> Node3D:
	var packed := load(MODEL) as PackedScene
	if packed == null:
		push_error("[ShuttleCabin] %s is not imported" % MODEL)
		return null
	var shuttle := Node3D.new()
	shuttle.name = "AresShuttle"
	var model: Node3D = packed.instantiate()
	shuttle.add_child(model)
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 1 << (Globals.LAYER_WORLD - 1)
	body.collision_mask = 0
	shuttle.add_child(body)
	for node: Node in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if not String(mesh.name).to_lower().begins_with(COLLISION_PREFIX):
			continue
		var box: AABB = mesh.mesh.get_aabb()
		var shape := CollisionShape3D.new()
		shape.name = mesh.name
		var size := BoxShape3D.new()
		size.size = box.size
		shape.shape = size
		var at: Transform3D = model.transform * _model_local(mesh, model)
		shape.transform = Transform3D(at.basis, at * box.get_center())
		body.add_child(shape)
		mesh.visible = false
	var lights := Node3D.new()
	lights.name = "Lights"
	shuttle.add_child(lights)
	var ceiling: Array[Vector3] = []
	for z: float in CABIN_LIGHT_ZS:
		for x: float in CABIN_LIGHT_XS:
			ceiling.append(Vector3(x, CABIN_LIGHT_Y, z))
	var night: Array[Vector3] = []
	for z: float in NIGHT_LIGHT_ZS:
		for x: float in NIGHT_LIGHT_XS:
			night.append(Vector3(x, NIGHT_LIGHT_Y, z))
	var glow: Array[Vector3] = []
	glow.assign(GLOW_AT)
	_lamps(lights, "Ceiling", ceiling, CABIN_LIGHT_RANGE, CABIN_LIGHT_ENERGY, CABIN_LIGHT_COLOUR)
	_lamps(lights, "Night", night, NIGHT_LIGHT_RANGE, NIGHT_LIGHT_ENERGY, NIGHT_LIGHT_COLOUR)
	_lamps(lights, "Glow", glow, GLOW_RANGE, 0.0, GLOW_COLOUR)
	_seat_passengers(shuttle)
	return shuttle


## The cabin's light: [param ceiling] and [param night] are shares (0..1) of each set's own energy,
## [param glow] of the hot air's through the windows.
static func light_cabin(shuttle: Node3D, ceiling: float, night: float, glow: float) -> void:
	_set_energy(shuttle.get_node_or_null(LIGHTS_CEILING), CABIN_LIGHT_ENERGY * ceiling)
	_set_energy(shuttle.get_node_or_null(LIGHTS_NIGHT), NIGHT_LIGHT_ENERGY * night)
	_set_energy(shuttle.get_node_or_null(LIGHTS_GLOW), GLOW_ENERGY * glow)


static func _set_energy(group: Node, energy: float) -> void:
	if group == null:
		return
	for lamp: Node in group.get_children():
		(lamp as OmniLight3D).light_energy = energy
		(lamp as OmniLight3D).visible = energy > 0.001


static func _lamps(under: Node3D, group_name: String, places: Array[Vector3], reach: float, energy: float,
		colour: Color) -> void:
	var group := Node3D.new()
	group.name = group_name
	under.add_child(group)
	for at: Vector3 in places:
		var lamp := OmniLight3D.new()
		lamp.position = at
		lamp.omni_range = reach
		lamp.light_energy = energy
		lamp.light_color = colour
		lamp.visible = energy > 0.001
		group.add_child(lamp)


## The z of seat row [param row] (shuttle frame).
static func row_z(row: int) -> float:
	return SEAT_ROW0_Z + row * SEAT_ROW_STEP


## The model's visible meshes in [param shuttle] whose names begin with one of [param prefixes] (lower case):
## its outside parts, its gear (the collision boxes are hidden, so left out).
static func parts_of(shuttle: Node, prefixes: Array) -> Array[MeshInstance3D]:
	var found: Array[MeshInstance3D] = []
	for node: Node in shuttle.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if not mesh.visible and not mesh.has_meta(META_GEAR_REST_Y):
			continue
		var part := String(mesh.name).to_lower()
		for prefix: String in prefixes:
			if part.begins_with(prefix):
				found.append(mesh)
				break
	return found


## The landing gear [param out] of the belly (0 stowed and hidden, 1 down on its legs).
static func set_gear(shuttle: Node3D, out: float) -> void:
	if not shuttle.has_meta(META_GEAR):
		shuttle.set_meta(META_GEAR, parts_of(shuttle, GEAR_PARTS))  # found once: this is asked every frame
	for gear: MeshInstance3D in shuttle.get_meta(META_GEAR):
		if not gear.has_meta(META_GEAR_REST_Y):
			gear.set_meta(META_GEAR_REST_Y, gear.position.y)
		gear.position.y = float(gear.get_meta(META_GEAR_REST_Y)) + (1.0 - out) * GEAR_STOW_M
		gear.visible = out > 0.0


## A seat as the badges and the crew name it: its row from 1 and its letter, left to right ("2F").
static func seat_name(seat: Array) -> String:
	return "%d%s" % [int(seat[0]) + 1, SEAT_LETTERS[int(seat[1])]]


## Where a seated body's origin goes on seat [param seat] ([row, seat]): its centre on the floor (with
## SEATED_OFFSET), facing the nose.
static func seat_transform(seat: Array) -> Transform3D:
	return Transform3D(Basis.IDENTITY, Vector3(float(SEAT_XS[int(seat[1])]), 0.0, row_z(int(seat[0]))) + SEATED_OFFSET)


## Where someone leaving [param seat] stands: in the aisle, level with it.
static func aisle_beside(seat: Array) -> Vector3:
	return Vector3(AISLE_X * signf(float(SEAT_XS[int(seat[1])])), 0.05, row_z(int(seat[0])))


## A screen on the back of the seat in front of [param seat], [param height] m over the floor (shuttle frame,
## facing the seat: +Z), standing [param off] m off the backrest.
static func seat_back_screen(seat: Array, height: float, off: float) -> Transform3D:
	var ahead_z: float = row_z(int(seat[0]) - 1)
	var z: float = ahead_z + BACK_REAR_DZ + (height - SEAT_TOP_Y) * BACK_REAR_LEAN + off
	return Transform3D(Basis(Vector3.RIGHT, atan(BACK_REAR_LEAN)), Vector3(float(SEAT_XS[int(seat[1])]), height, z))


## Refugees on some of the seats and two on their feet, each a chosen person (PassengerLooks).
static func _seat_passengers(shuttle: Node3D) -> void:
	var packed := load(MANNEQUIN_SCENE) as PackedScene
	if packed == null:
		return
	var passengers := Node3D.new()
	passengers.name = "Passengers"
	shuttle.add_child(passengers)
	var count: int = 0
	for seat: Array in SEATED:
		var row_z: float = SEAT_ROW0_Z + int(seat[0]) * SEAT_ROW_STEP
		var at := Vector3(float(SEAT_XS[int(seat[1])]), 0.0, row_z) + SEATED_OFFSET
		var figure := _passenger(passengers, packed, count, at, 0.0, SEATED_CLIPS[count % SEATED_CLIPS.size()])
		figure.set_meta(META_SEAT_Z, row_z)
		count += 1
	for standing: Array in STANDING:
		var figure := _passenger(passengers, packed, count, standing[0], float(standing[1]), standing[2])
		if StringName(standing[2]) == &"Idle_Rail":
			figure.set_meta(META_ON_RAIL, true)
		figure.set_meta(META_RETURN_SEAT, standing[3])
		figure.set_meta(META_RETURN_PATH, PackedVector3Array(standing[4]))
		count += 1


static func _passenger(under: Node3D, packed: PackedScene, index: int, at: Vector3, facing_deg: float,
		clip: StringName) -> Node3D:
	var figure: Node3D = packed.instantiate()
	figure.name = "Refugee%02d" % index
	figure.set(&"clip", clip)
	if index < PassengerLooks.LOOKS.size():
		figure.set(&"look", PassengerLooks.LOOKS[index])
	figure.position = at
	figure.rotation.y = deg_to_rad(facing_deg)  # a Mannequin faces its -Z, as the shuttle's nose
	under.add_child(figure)
	return figure


## Seats each passenger on its seat, the hips on the cushion and the back against the backrest, and lays the
## leaner's forearms on the rail, from where their bones are now. To call once the bodies are dressed (their
## size known) and posed; calling it again moves nothing. Returns what it did, for the log.
static func fit_passengers(shuttle: Node3D) -> String:
	var group := shuttle.get_node_or_null(^"Passengers")
	if group == null:
		return "no passengers"
	var to_shuttle: Transform3D = shuttle.global_transform.affine_inverse()
	var seated_moves: Array[String] = []
	var rail_text: String = ""
	for figure: Node in group.get_children():
		var skeleton := _skeleton_of(figure)
		if skeleton == null:
			continue
		var move := Vector3.ZERO
		if figure.has_meta(META_SEAT_Z):
			move = seat_move(skeleton, to_shuttle, float(figure.get_meta(META_SEAT_Z)))
			seated_moves.append("%+.2f/%+.2f" % [move.y, move.z])
		elif figure.has_meta(META_ON_RAIL):
			var forearms: Variant = _forearms_at(skeleton, to_shuttle)
			if forearms != null:
				move = Vector3(0.0, 0.0, RAIL_TOP.z - (forearms as Vector3).z)
				rail_text = ", the leaner moved %+.2f m, forearms %+.2f m over the rail" % [move.z,
						(forearms as Vector3).y - RAIL_TOP.y - FOREARM_HALF]
		(figure as Node3D).position += move
	return "seated moved (up/back, m): %s%s" % [" ".join(seated_moves), rail_text]


## How far a seated body must move (shuttle frame): hips at their height over the cushion (the ankles kept
## over the floor), and the back's furthest point on the backrest's face.
static func seat_move(skeleton: Skeleton3D, to_shuttle: Transform3D, row_z: float) -> Vector3:
	var hips: Variant = _bone_at(skeleton, to_shuttle, &"Hips")
	if hips == null:
		return Vector3.ZERO
	var dy: float = SEAT_TOP_Y + HIPS_OVER_SEAT - (hips as Vector3).y
	for foot: StringName in [&"LeftFoot", &"RightFoot"]:
		var ankle: Variant = _bone_at(skeleton, to_shuttle, foot)
		if ankle != null:
			dy = maxf(dy, ANKLE_MIN_Y - (ankle as Vector3).y)
	var overlap: float = -INF
	for bone_name: StringName in BODY_BEHIND:
		var at: Variant = _bone_at(skeleton, to_shuttle, bone_name)
		if at == null:
			continue
		var bone: Vector3 = (at as Vector3) + Vector3(0.0, dy, 0.0)
		var face: float = row_z + BACK_FRONT_DZ + maxf(bone.y - SEAT_TOP_Y, 0.0) * BACK_LEAN
		overlap = maxf(overlap, bone.z + float(BODY_BEHIND[bone_name]) - face)
	return Vector3(0.0, dy, -overlap if overlap > -INF else 0.0)


## The middle of both forearms (shuttle frame), or null.
static func _forearms_at(skeleton: Skeleton3D, to_shuttle: Transform3D) -> Variant:
	var sum := Vector3.ZERO
	var count: int = 0
	for side: String in ["Left", "Right"]:
		var elbow: Variant = _bone_at(skeleton, to_shuttle, StringName(side + "LowerArm"))
		var wrist: Variant = _bone_at(skeleton, to_shuttle, StringName(side + "Hand"))
		if elbow != null and wrist != null:
			sum += ((elbow as Vector3) + (wrist as Vector3)) * 0.5
			count += 1
	return sum / count if count > 0 else null


static func _bone_at(skeleton: Skeleton3D, to_shuttle: Transform3D, bone_name: StringName) -> Variant:
	var bone: int = skeleton.find_bone(bone_name)
	if bone == -1:
		return null
	return to_shuttle * (skeleton.global_transform * skeleton.get_bone_global_pose(bone).origin)


static func _skeleton_of(figure: Node) -> Skeleton3D:
	var found: Array[Node] = figure.find_children("*", "Skeleton3D", true, false)
	return found[0] as Skeleton3D if not found.is_empty() else null


## [param node]'s transform in [param model]'s frame (the glTF keeps its objects under a few levels).
static func _model_local(node: Node3D, model: Node3D) -> Transform3D:
	var xform: Transform3D = Transform3D.IDENTITY
	var walk: Node = node
	while walk != null and walk != model:
		xform = (walk as Node3D).transform * xform
		walk = walk.get_parent()
	return xform
