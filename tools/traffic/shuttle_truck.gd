extends Node3D
## BENCH ONLY: one background truck on its round (TrafficRun), seen as in the game: the players' own truck, frozen and off
## the network as on the menu's stage (StageDriver), with someone of the crowd at the wheel; and beside it the body a server
## would move. Each is put where the shared clock says, on its own: the drawn one every frame, the body every physics step.

const PUPPET := preload("res://scenes/_universe/characters/humanoids/human_puppet.tscn")
const CharacterAnimatorScript := preload("res://scenes/_universe/characters/humanoids/character_animator.gd")

var run: TrafficRun = null
var ground := TrafficGround.over(null)
## The time the round is read at (s): the shared clock, or what a picture asks for.
var clock := func() -> float: return Globals.reference_time()
var vehicle: Vehicle = null
var body: AnimatableBody3D = null
## The time the drawn truck was last put at (s).
var shown_at := 0.0
var _spec: BackgroundTruck = null
var _driver: Node3D = null
var _looks: HumanAppearance = null
var _hands: HandsOnWheel = null
var _hands_near := 0.0


func setup(on: TrafficRun, crowd_seed: int, citizen: int) -> void:
	run = on
	_spec = BackgroundTruck.data()
	vehicle = (load(BackgroundTruck.TRUCK_PATH) as PackedScene).instantiate() as Vehicle
	ReplicaDress.prepare(vehicle, true)
	vehicle.collision_layer = 0  # drawn only: the body below is what is met
	vehicle.collision_mask = 0
	add_child(vehicle)
	PropSerial.fill(vehicle, TrafficLooks.serial_of(crowd_seed, 1000))
	vehicle.set_engine(true)
	body = AnimatableBody3D.new()
	body.sync_to_physics = false
	body.collision_layer = 1 << (Globals.LAYER_VEHICLE - 1)
	body.collision_mask = 0
	for hull in _spec.hulls:
		var holder := CollisionShape3D.new()
		var shape := ConvexPolygonShape3D.new()
		shape.points = hull
		holder.shape = shape
		body.add_child(holder)
	add_child(body)
	_seat_driver(crowd_seed, citizen)
	_place()


## Where the truck is at [param time], in this node's frame.
func pose_at(time: float) -> Transform3D:
	var now := run.at(time)
	var rear: Vector2 = now["rear"]
	var way: Vector2 = now["way"]
	return _spec.stand(Vector3(rear.x, 0.0, rear.y), Vector3(way.x, 0.0, way.y), ground.height_at)


func has_driver() -> bool:
	return _looks != null and _looks.shows_wanted()


func _process(delta: float) -> void:
	if run == null:
		return
	_place()
	_hold_wheel(delta)


func _physics_process(_delta: float) -> void:
	if run != null:
		body.transform = pose_at(clock.call())


func _place() -> void:
	var time: float = clock.call()
	shown_at = time
	vehicle.transform = pose_at(time)
	# To the right is a negative turn about the up axis.
	var steer := -atan((_spec.rear_axle_z - _spec.front_axle_z) * float(run.at(time)["turn"]))
	vehicle.client_channel_data_update({ "steering": steer })


## A citizen's body and clothes, the materials shared with theirs, sitting as a player does (Player.sit_on, then the
## animator's own offset for a seated body).
func _seat_driver(crowd_seed: int, citizen: int) -> void:
	_driver = PUPPET.instantiate()
	var animator := CharacterAnimatorScript.new()
	var offset: Vector3 = animator.seated_puppet_offset
	animator.free()
	var seat := vehicle.get_node("SeatDriver") as VehicleSeat
	vehicle.add_child(_driver)
	var frame := seat.sit_in(vehicle)
	var drop: Vector3 = (load("res://scenes/player/player.gd") as Script).get_property_default_value(&"seat_body_drop")
	frame.origin -= frame.basis * drop
	_driver.transform = frame * Transform3D(Basis.IDENTITY, offset) * Transform3D(Basis.from_scale(Vector3(-1, 1, -1)))
	_looks = _driver.get_node("HumanAppearance") as HumanAppearance
	_looks.dye = CrowdLooks.dye_of(crowd_seed, citizen)
	_looks.set_appearance(CrowdLooks.citizen_look(crowd_seed, citizen))
	var clips := _driver.get_node("AnimationPlayer") as AnimationPlayer
	clips.play(&"Driving")
	clips.animation_finished.connect(func(_done: StringName) -> void: clips.play(&"Driving"))


func _hold_wheel(delta: float) -> void:
	var skeleton := _looks.skeleton()
	if skeleton == null:
		return
	if _hands == null:
		_hands = HandsOnWheel.attach(skeleton)
	var grips := vehicle.steering_grips()
	var hub := vehicle.steering_hub()
	if _hands == null or grips.size() != 2 or hub == null:
		return
	_hands_near = move_toward(_hands_near, 1.0, delta / 0.35)
	var to_skeleton := LocalFrame.of(skeleton, vehicle).affine_inverse()
	_hands.drive(_hands_near, [to_skeleton * LocalFrame.of(grips[0], vehicle).origin, to_skeleton * LocalFrame.of(grips[1], vehicle).origin],
			to_skeleton * LocalFrame.of(hub, vehicle).origin)
