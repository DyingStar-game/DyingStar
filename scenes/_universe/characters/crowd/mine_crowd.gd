class_name MineCrowd
extends Node3D

## CLIENT: the miners one comes across down a village's mine: those of the village's crowd who are at work there now
## (VillageCrowd.miners; the village shows nobody at work inside a building), each at a post of their own along the walls of
## the stations and of what is dug of the galleries. Decor: nothing goes over the network, they have no collision and are
## not spoken to; the same people as above, though, and gone when their day is over.
##
## A few of them take the mine's lift when the players run it (MineLiftRiders). Child of the mine (MineSite), in its frame.

## How far (m) from the camera a miner is there, and how much further one already there stays.
@export var reach_m: float = 45.0
## Miners shown at once at most; never more than the graphics settings give the village's crowd.
@export var most: int = 10
## Of them, how many take the lift (three at most).
@export_range(0, 3) var lift_riders: int = 3

@export_group("Head lamp")
## Brightness of a miner's head lamp: higher = the rock round them brighter, 0 = no lamp.
@export_range(0.0, 8.0, 0.1) var lamp_energy: float = 2.0
## How far (m) a miner's head lamp lights: higher = lit further, a little dearer to draw.
@export_range(1.0, 15.0, 0.5, "suffix:m") var lamp_range_m: float = 7.0
## Colour of the miners' head lamps.
@export var lamp_color: Color = Color(1.0, 0.86, 0.66)

@export_group("Hammer drill")
## Loudness (dB) of a miner's hammer drill: higher = louder.
@export var drill_db: float = -8.0
## How far (m) a miner's hammer drill is heard.
@export var drill_heard_m: float = 35.0

const LOOK_EVERY_S := 0.5
const KEEP_M := 10.0
## Nobody appears closer than this (m) before the camera.
const UNSEEN_M := 14.0
## Posts along a gallery: from this far (m) of its mouth, one every so far, and none this near its face, where players dig.
const GALLERY_FROM_M := 7.0
const GALLERY_EVERY_M := 8.0
const FACE_CLEAR_M := 14.0
## How far (m) from the wall they stand: against it, out of the vehicles' way.
const WALL_M := 1.0
const Glance := preload("res://scenes/_universe/characters/crowd/crowd_glance.gd")
## The tool the players have (MiningTool): some drill the wall with it, both hands on it, the others wear it on the belt.
const DRILL_SCENE := preload("res://scenes/_universe/props/tools/hammerdrill.tscn")
const DRILL_SOUND := preload("res://assets/_universe/audio/sfx/machine/tools/hammer-drill-loop.ogg")
const BIT := ^"hammerdrill_chiselflat"
## On the belt, as MiningTool stows it (player.tscn).
const STOWED_AT := Vector3(-0.145, 0.07, -0.1)
## The head lamp's bulb, from the head's bone (m, in the miner's own frame: up, then before them), and its light, further out:
## it falls on them and on what they work at.
const BULB_AT := Vector3(0.0, 0.2, 0.09)
const LIGHT_AT := Vector3(0.0, 0.3, 0.45)
const BULB_M := 0.022
const STOWED_DEG := Vector3(19.6, 83.175, 99.77)
## In hand: what of the model (its bit points to -X) is between the hands, and how far from the wall one stands.
const GRIP := Vector3(-0.02, 0.17, 0.0)
const DRILL_FROM_WALL_M := 0.95
## Everybody placed, the farthest one out of sight goes to a free post this much (m) nearer.
const NEARER_M := 12.0
## The lift's ramp, from its deck's edge (m).
const RAMP_M := 1.4
## They drill this long out of so long (s); the bit comes and goes so much (m), so often a second.
const DRILLS_S := 6.0
const DRILLS_EVERY_S := 11.0
const BIT_TRAVEL_M := 0.05
const BIT_HZ := 9.0
## At their post: some drill, some are busy at the foot of the wall, the others stand.
const DRILLING := &"crowd/Press"
const DRILLING_SHARE := 0.4
const BUSY_SHARE := 0.6
const BUSY := &"crowd/Kneel"
const STANDING: Array[StringName] = [&"ds_idle", &"ds_idle_2", &"Idle_Tired", &"ds_idle_5"]
const TALKING := &"Idle_Talking"


class Miner:
	var post := -1
	var rider: MineLiftRiders.Rider = null
	var citizen := -1
	var puppet: Node3D = null
	var looks: HumanAppearance = null
	var anim: AnimationPlayer = null
	var glance: Glance = null
	var drill: Node3D = null
	var bit: Node3D = null
	var bit_rest := Vector3.ZERO
	## Where the plan has their post.
	var at := Vector3.ZERO
	var belt: BoneAttachment3D = null
	var hands: Array[BoneAttachment3D] = []
	var head: BoneAttachment3D = null
	var lamp: Node3D = null
	var sound: AudioStreamPlayer3D = null
	var drills := false
	var clock := 0.0

	func is_free() -> bool:
		return post < 0 and rider == null


var _crowd: VillageCrowd = null
var _riders := MineLiftRiders.new()
var _levels := PackedFloat32Array()
var _fit_of := PackedInt32Array()
var _fit_ones := PackedInt32Array()
var _posts: Array = []
var _posts_of: Array = []
var _miners: Array[Miner] = []
var _since := 0.0


## The posts of the mine [param layout] of which [param dug] is dug: `[{ "at": Vector3, "faces": Vector3, "clip": StringName }]`,
## the same on every machine, those of a gallery in the order it is dug. Pure.
static func posts(layout: Dictionary, dug: Dictionary) -> Array:
	var out: Array = []
	if layout.is_empty():
		return out
	var mine: int = layout["seed"]
	var s: Dictionary = layout["settings"]
	var aside := float(s["station_width_m"]) * 0.5 - 3.5
	for level: Dictionary in layout["levels"]:
		for side: float in [-1.0, 1.0]:
			# Two who talk against each wall of the station, by the galleries, clear of the lift.
			var at: Vector3 = level["station"] + Vector3(side * aside, 0.0, -2.0)
			out.append({ "at": at, "faces": Vector3.FORWARD, "clip": TALKING })
			out.append({ "at": at + Vector3.FORWARD * 1.3, "faces": Vector3.BACK, "clip": &"ds_idle_2" })
	var wall := float(s["gallery_width_m"]) * 0.5 - WALL_M
	for gallery: Dictionary in layout["galleries"]:
		var id := int(gallery["id"])
		var along := GALLERY_FROM_M
		var n := 0
		while along < float(dug.get(id, 0.0)) - FACE_CLEAR_M:
			var draw := CrowdPlan.unit(mine, id * 1000 + n, 60)
			var way := MineLayout.direction_at(gallery, along)
			var out_to := Vector3(-way.z, 0.0, way.x).normalized() * (1.0 if CrowdPlan.unit(mine, id * 1000 + n, 61) < 0.5 else -1.0)
			var middle := MineLayout.point_at(gallery, along)
			var clip: StringName = DRILLING if draw < DRILLING_SHARE else (BUSY if draw < BUSY_SHARE
					else STANDING[int(draw * 97.0) % STANDING.size()])
			out.append({ "at": middle + out_to * (wall + WALL_M - DRILL_FROM_WALL_M if clip == DRILLING else wall),
					"faces": out_to if draw < BUSY_SHARE else -out_to, "clip": clip })
			n += 1
			along += GALLERY_EVERY_M * (0.8 + 0.4 * draw)
	return out.filter(func(p: Dictionary) -> bool: return MineLayout.contains(layout, dug, p["at"] + Vector3.UP))


func _ready() -> void:
	# After the lift has been drawn where it is this frame: those who ride it move with it.
	process_priority = 100


func _process(delta: float) -> void:
	_since += delta
	if _since >= LOOK_EVERY_S:
		_since = 0.0
		_look()
	_ride(delta)
	for m in _miners:
		if not m.is_free() and m.puppet.visible:
			_glance(m, delta)
			_hold(m, delta)
			m.lamp.position = m.puppet.global_transform.affine_inverse() * m.head.global_position


func _look() -> void:
	var camera := get_viewport().get_camera_3d()
	var mine := get_parent() as MineSite
	var village := _village(mine) if mine != null else null
	var here := to_local(camera.global_position) if camera != null else Vector3.INF
	if village == null or here == Vector3.INF or not mine.contains_global(camera.global_position):
		_empty()
		return
	if _posts_of != [mine.layout().get("seed"), mine.dug()]:
		_posts_of = [mine.layout().get("seed"), mine.dug().duplicate()]
		_posts = posts(mine.layout(), mine.dug())
		_levels.clear()
		# Not the bottom: the platform stops above its floor there, over the pit.
		for level: Dictionary in mine.layout().get("levels", []).slice(0, -1):
			_levels.append(-float(level["y"]))
	var working := _fit(village)
	var taken := {}
	var people := {}
	for m in _miners:
		if m.is_free():
			continue
		var gone := here.distance_to(m.puppet.position) > reach_m + KEEP_M
		if m.rider == null:
			gone = gone or m.post >= _posts.size() or not (_posts[m.post]["at"] as Vector3).is_equal_approx(m.at)
		# Their day is over: they leave when nobody looks.
		if gone or (not working.has(m.citizen) and not camera.is_position_in_frustum(m.puppet.global_position)):
			_dismiss(m)
			continue
		if m.rider == null:
			taken[m.post] = true
		people[m.citizen] = true
		if not m.puppet.visible and m.looks.shows_wanted():
			m.puppet.visible = true
	if working.is_empty():
		return
	_wait_for_lift(here, camera, working, people, village)
	var close: Array = []
	for i in _posts.size():
		var d := here.distance_to(_posts[i]["at"])
		if d < reach_m and not taken.has(i):
			close.append([d, i])
	close.sort()
	var places := mini(most, village.people_shown()) - people.size()
	if places <= 0 and not close.is_empty():
		_free_farthest(here, camera, close[0][0] + NEARER_M)
		return
	for entry: Array in close:
		if places <= 0:
			break
		var citizen: int = working[int(entry[1]) % working.size()]
		var at: Vector3 = _posts[entry[1]]["at"]
		if people.has(citizen) or (entry[0] < UNSEEN_M and camera.is_position_in_frustum(to_global(at + Vector3.UP))):
			continue
		people[citizen] = true
		places -= 1
		_employ(entry[1], citizen, village)


## The crowd of the village [param mine] belongs to: the one whose ground it is on (the mine is the planet's child in the world,
## not the village's).
func _village(mine: MineSite) -> VillageCrowd:
	if not is_instance_valid(_crowd) or not _crowd.is_inside_tree():
		_crowd = null
		for node: Node in get_tree().get_nodes_in_group(CrowdBorrowServer.POI_VILLAGES.GROUP):
			var view := node.get_node_or_null("VillageCrowd") as VillageCrowd
			if view != null and view.reaches(mine.global_position):
				_crowd = view
	return _crowd


## The miners at work who are dressed for it: a body is baked per outfit, nobody gets another one to go down.
func _fit(village: VillageCrowd) -> PackedInt32Array:
	var miners := village.miners()
	if miners != _fit_of:
		_fit_of = miners
		_fit_ones.clear()
		for c in miners:
			if CrowdLooks.fit_for_mine(village.crowd_seed(), village.holder_of(c)):
				_fit_ones.append(c)
	return _fit_ones


## Gives back the farthest miner out of sight, when farther than [param beyond] (m): someone nearer takes the place next time.
func _free_farthest(here: Vector3, camera: Camera3D, beyond: float) -> void:
	var farthest: Miner = null
	for m in _miners:
		var d := here.distance_to(m.puppet.position)
		if m.post >= 0 and d > beyond and not camera.is_position_in_frustum(m.puppet.global_position):
			farthest = m
			beyond = d
	if farthest != null:
		_dismiss(farthest)


func _employ(post: int, citizen: int, village: VillageCrowd) -> void:
	var m := _become(citizen, village)
	m.post = post
	m.at = _posts[post]["at"]
	var faces: Vector3 = _posts[post]["faces"]
	m.drills = _posts[post]["clip"] == DRILLING
	m.puppet.position = m.at
	m.puppet.rotation = Vector3(0.0, atan2(faces.x, faces.z), 0.0)
	_play(m, _posts[post]["clip"], village)


## A body for [param citizen], as they look.
func _become(citizen: int, village: VillageCrowd) -> Miner:
	var m: Miner = null
	for other in _miners:
		if other.is_free():
			m = other
			break
	if m == null:
		m = _new_miner()
	m.citizen = citizen
	var crowd_seed := village.crowd_seed()
	var who := village.holder_of(citizen)
	m.looks.dye = CrowdLooks.dye_of(crowd_seed, who)
	m.looks.set_appearance(CrowdLooks.citizen_look(crowd_seed, who))
	m.glance.become(crowd_seed, who)
	var wide := CrowdLooks.width_of(crowd_seed, who)
	m.puppet.scale = Vector3(wide, CrowdLooks.height_of(crowd_seed, who), wide)
	return m


func _play(m: Miner, clip: StringName, village: VillageCrowd) -> void:
	var phase := CrowdLooks.phase_of(village.crowd_seed(), village.holder_of(m.citizen))
	m.clock = phase * DRILLS_EVERY_S
	m.anim.play(clip)
	m.anim.seek(phase * m.anim.current_animation_length, true)


## Some wait for the lift at the level nearest the camera.
func _wait_for_lift(here: Vector3, camera: Camera3D, working: PackedInt32Array, people: Dictionary, village: VillageCrowd) -> void:
	var lift := _lift()
	if lift == null or _levels.is_empty():
		return
	var level := 0
	for i in _levels.size():
		if absf(here.y + _levels[i]) < absf(here.y + _levels[level]):
			level = i
	for slot in mini(lift_riders, village.people_shown()):
		if _riders.riders.any(func(r: MineLiftRiders.Rider) -> bool: return r.slot == slot):
			continue
		var spot := _deck_point(lift, MineLiftRiders.WAITING[slot])
		spot.y = -_levels[level]
		var citizen := -1
		for i in working.size():
			citizen = working[(level * 7 + slot * 3 + i) % working.size()]
			if not people.has(citizen):
				break
		var d := here.distance_to(spot)
		if people.has(citizen) or d > reach_m or (d < UNSEEN_M and camera.is_position_in_frustum(to_global(spot + Vector3.UP))):
			continue
		people[citizen] = true
		var m := _become(citizen, village)
		m.rider = _riders.wait_at(slot, level)
		m.puppet.position = spot
		m.puppet.rotation = Vector3.ZERO
		_play(m, &"ds_idle_2", village)


## Those who wait for the lift or ride it, where they are this frame.
func _ride(delta: float) -> void:
	if _riders.riders.is_empty():
		return
	var lift := _lift()
	if lift == null:
		return
	var deck := _deck(lift)
	var players := PackedVector2Array()
	var vehicle := false
	for body: Node in deck.get_parent().get_children():
		if body is VehicleBody3D:
			vehicle = true
		elif body is CharacterBody3D:
			var p := deck.transform.affine_inverse() * (body as Node3D).position
			players.append(Vector2(p.x, p.z))
	var moving := lift.is_moving()
	var depth := lift.platform_progress_ratio / 100.0 * lift.descent_depth
	_riders.step(delta, moving, -1 if moving else MineLiftRiders.level_at(_levels, depth), vehicle, players)
	for m in _miners:
		if m.rider == null:
			continue
		var r := m.rider
		var at := _deck_point(lift, r.at)
		if not r.on_deck():
			# Down the ramp, then on the station's floor.
			at.y = lerpf(at.y, -_levels[r.level], minf(1.0, (r.at.y - MineLiftRiders.DECK_EDGE_M) / RAMP_M))
		m.puppet.position = at
		# Towards where they go; waiting they face the lift, aboard the way out.
		var way := r.to - r.at if r.walks() else (Vector2.DOWN if r.on_deck() else Vector2.UP)
		var faces := MineSite.lift_basis() * Vector3(way.x, 0.0, way.y)
		m.puppet.rotation.y = lerp_angle(m.puppet.rotation.y, atan2(faces.x, faces.z), minf(1.0, 6.0 * delta))
		var clip := CrowdBody.WALK if r.walks() else (&"ds_idle" if r.on_deck() else &"ds_idle_2")
		if m.anim.current_animation != clip:
			m.anim.play(clip, 0.25, MineLiftRiders.WALK_M_S / CrowdNear.WALK_SPEED_M if r.walks() else 1.0)


func _lift() -> VehicleLift:
	for child in get_parent().get_children():
		if child is VehicleLift and _deck(child) != null:
			return child
	return null


## The deck of [param lift]: what its system carries that detects what stands on it.
static func _deck(lift: VehicleLift) -> Node3D:
	var system := lift.get_node_or_null(^"Platform System")
	if system != null:
		for child in system.get_children():
			if child.has_node(^"Area Detection"):
				return child
	return null


## A place of the deck in the mine's frame, by the frames in between: a planet's coordinates would shake it.
static func _deck_point(lift: VehicleLift, at: Vector2) -> Vector3:
	var deck := _deck(lift)
	return lift.transform * (deck.get_parent() as Node3D).transform * deck.transform * Vector3(at.x, 0.0, at.y)


func _new_miner() -> Miner:
	var m := Miner.new()
	m.puppet = CrowdNear.PUPPET.instantiate()
	m.puppet.visible = false
	for mesh: Node in m.puppet.find_children("*", "GeometryInstance3D", true, false):
		(mesh as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(m.puppet)
	m.looks = m.puppet.get_node("HumanAppearance") as HumanAppearance
	m.anim = m.puppet.get_node("AnimationPlayer") as AnimationPlayer
	m.anim.add_animation_library(CrowdBody.Gestures.LIBRARY, CrowdBody.Gestures.library())
	m.glance = Glance.on(m.puppet.find_children("*", "Skeleton3D", true, false)[0])
	_equip(m)
	_miners.append(m)
	return m


## A head lamp: the bulb one sees, and a light without shadows.
func _lamp() -> Node3D:
	var out := Node3D.new()
	var bulb := MeshInstance3D.new()
	bulb.mesh = SphereMesh.new()
	(bulb.mesh as SphereMesh).radius = BULB_M
	(bulb.mesh as SphereMesh).height = 2.0 * BULB_M
	var glow := StandardMaterial3D.new()
	glow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	glow.albedo_color = lamp_color
	bulb.material_override = glow
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bulb.position = BULB_AT
	out.add_child(bulb)
	var light := OmniLight3D.new()
	light.light_color = lamp_color
	light.light_energy = lamp_energy
	light.omni_range = lamp_range_m
	light.shadow_enabled = false
	light.position = LIGHT_AT
	out.add_child(light)
	out.visible = lamp_energy > 0.0
	return out


func _equip(m: Miner) -> void:
	var skeleton: Skeleton3D = m.puppet.find_children("*", "Skeleton3D", true, false)[0]
	m.belt = _on_bone(skeleton, &"Hips")
	m.hands = [_on_bone(skeleton, &"LeftHand"), _on_bone(skeleton, &"RightHand")]
	m.head = _on_bone(skeleton, &"Head")
	m.lamp = _lamp()
	m.puppet.add_child(m.lamp)
	m.drill = DRILL_SCENE.instantiate()
	m.puppet.add_child(m.drill)
	m.bit = m.drill.get_node(BIT)
	m.bit_rest = m.bit.position
	m.sound = AudioStreamPlayer3D.new()
	m.sound.stream = DRILL_SOUND
	m.sound.volume_db = drill_db
	m.sound.max_distance = drill_heard_m
	m.sound.bus = &"SFX" if AudioServer.get_bus_index(&"SFX") >= 0 else &"Master"
	m.drill.add_child(m.sound)


static func _on_bone(skeleton: Skeleton3D, bone: StringName) -> BoneAttachment3D:
	var out := BoneAttachment3D.new()
	skeleton.add_child(out)
	out.bone_name = bone
	return out


## The drill where it is held: between the hands, at work by spells, or on the belt.
func _hold(m: Miner, delta: float) -> void:
	if not m.drills:
		m.drill.global_transform = m.belt.global_transform.orthonormalized() \
				* Transform3D(Basis.from_euler(STOWED_DEG * (PI / 180.0)), STOWED_AT)
		return
	m.clock = fmod(m.clock + delta, DRILLS_EVERY_S)
	var works := m.clock < DRILLS_S
	if works != m.sound.playing:
		m.sound.playing = works
	m.anim.speed_scale = 1.0 if works else 0.25
	m.bit.position = m.bit_rest + (Vector3.LEFT * BIT_TRAVEL_M * absf(sin(m.clock * PI * BIT_HZ)) if works else Vector3.ZERO)
	var between := (m.hands[0].global_position + m.hands[1].global_position) * 0.5
	var turned := m.puppet.global_basis.orthonormalized() * Basis(Vector3.UP, PI * 0.5)
	m.drill.global_transform = Transform3D(turned, between - turned * GRIP)


## They look at whoever comes by, unless they are busy.
func _glance(m: Miner, delta: float) -> void:
	if m.glance == null or m.drills or (m.rider == null and _posts[m.post]["clip"] == BUSY):
		return
	var me := PlayerLocation.local_player() as Node3D
	var to := Vector3.INF
	if me != null and me.global_position.distance_to(m.puppet.global_position) < Glance.REACH_M:
		to = (to_local(me.global_position) - m.puppet.position).rotated(Vector3.UP, -m.puppet.rotation.y)
	m.glance.look(to, delta)


func _dismiss(m: Miner) -> void:
	m.post = -1
	_riders.riders.erase(m.rider)
	m.rider = null
	m.drills = false
	m.citizen = -1
	m.puppet.visible = false
	m.sound.stop()
	m.bit.position = m.bit_rest
	m.anim.speed_scale = 1.0
	m.anim.pause()


## Nobody down there to see them: their bodies are given back.
func _empty() -> void:
	for m in _miners:
		m.puppet.queue_free()
	_miners.clear()
	_riders = MineLiftRiders.new()
