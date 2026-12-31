class_name BodyIK
extends SkeletonModifier3D
## Puts a character's feet on the ground it stands on, over whatever clip plays: each foot that carries the body stays
## where it was set down, flat on the slope or the step under it, and the hips come down so that both legs reach. Runs
## before every other rig of the skeleton (HandsOnWheel, WristRaise, ScreenPoke): the arms reach from the body as this one
## left it.
##
## What was wrong without it, measured on the clips themselves (2026-12-25): standing still the right foot hangs 4.6 cm
## over flat ground, walking the carrying foot rises 9 cm before it leaves it (the clips were made for longer legs), and on
## a slope one foot sinks while the other floats.
##
## BodyRigs builds it and says each frame how the body moves (follow); the skeleton then has it pose the legs. What it does, and
## how, is BodyFeetNative.cs's, one per body: there is no rig without it.

const NATIVE_PATH: String = "res://scenes/_universe/characters/humanoids/native/BodyFeetNative.cs"
const NATIVE_METHODS: Array[String] = ["Attach", "Measure", "Rest", "Follow", "Drive", "Look", "Pose", "AsksSlope",
	"TakeSlope", "Grounded"]
## How far (m) the hips may come down.
const MOST_DROP_M: float = 0.25

static var _ray: ReusableRay = null
static var _native_script: Script = null

## How far apart a body standing still keeps its feet, as a share of the clip's stance (1 = as the clip has them).
var stance: float = 1.0
## How far (0..1) the clip that plays has its feet exactly where a flat ground is (its meta "grounded": the walks of clip_paces.gd):
## they are then left as they are but for the ground's slope and steps. 0: the clip's feet hang and slide, and are put right.
var grounded: float = 0.0:
	set(value):
		if value != grounded:
			grounded = value
			_feet.Grounded(value)

var _feet: RefCounted = null  # BodyFeetNative


## Build the rig under [param skeleton], by the humanoid profile's bone names. Null when a leg lacks a bone, or without the
## C# class (NativeScript).
static func attach(skeleton: Skeleton3D) -> BodyIK:
	if _ray == null:
		_ray = ReusableRay.new()
		_ray.query.collision_mask = Globals.MASK_OBSTACLE
		_native_script = NativeScript.load_usable(NATIVE_PATH, NATIVE_METHODS)
	if skeleton == null or _native_script == null:
		return null
	var feet: RefCounted = _native_script.new()
	if not feet.Attach(skeleton, _ray.query, _ray.hit):
		return null
	var rig := BodyIK.new()
	rig.name = "BodyIK"
	rig._feet = feet
	rig.remeasure(skeleton)
	skeleton.add_child(rig)
	rig.active = false
	return rig


## Measure the legs again from the skeleton's rests: a new body (HumanAppearance) moved the joints, or wears other shoes
## (HumanBuilder.Baked.soles, the skeleton's meta "soles").
func remeasure(skeleton: Skeleton3D) -> void:
	_feet.Measure(skeleton, skeleton.get_meta(&"soles", Vector3.ZERO))


## Once a frame, before the skeleton is posed: blend in by [param weight] (0 the clip alone, 1 the feet on the ground, and
## only over the ground: never in the air). The skeleton is at [param in_puppet] in [param puppet], itself under [param body]
## that goes [param going] (m/s, in its own axes: X right, -Z ahead) and turns at [param yaw_rate] (radians/s); its hips may
## come down by [param most_drop] (m). [param space] is asked for what lies under its feet, a capsule of [param radius] (m).
func follow(weight: float, body: Node3D, puppet: Node3D, in_puppet: Transform3D, space: PhysicsDirectSpaceState3D, going: Vector3,
		yaw_rate: float, most_drop: float, radius: float, delta: float) -> void:
	if weight <= 0.0:
		rest()
		return
	if weight != influence:
		influence = weight
	if not active:
		active = true
	_feet.Follow(body, puppet, in_puppet, space, going, yaw_rate, most_drop, radius, delta)


## The two halves of [method follow], apart: where the body is and how it moves, then the ground under its feet.
## [param to_parent]: the skeleton in the frame the body stands in (its parent [param parent_id]), through local transforms
## only. [param velocity] (m/s) and [param yaw_rate] (radians/s): how the body moves over that ground, in the skeleton's
## axes. [param most_drop]: how far (m) the hips may come down.
func drive(weight: float, to_parent: Transform3D, parent_id: int, velocity: Vector3, yaw_rate: float,
		most_drop: float = MOST_DROP_M) -> void:
	if weight <= 0.0:
		rest()
		return
	active = true
	influence = weight
	_feet.Drive(to_parent, parent_id, velocity, yaw_rate, most_drop)


## The feet are the clip's at once: nothing holds them, or nobody sees the body. Driven again, they start from the clip's place.
func rest() -> void:
	active = false
	influence = 0.0
	_feet.Rest()


## After drive: [param space] is asked with a ray down ([param to_world]:
## the skeleton's space in the world); a foot over nothing takes the slope the body goes over, on whose plane its capsule,
## of [param radius] (m), rests. A foot that stays where it is asks nothing.
func look_for_ground(space: PhysicsDirectSpaceState3D, to_world: Transform3D, radius: float, delta: float) -> void:
	_feet.Look(space, to_world, radius, delta)


## Does the body stand on ground whose slope it cannot tell: nothing a ray meets under either foot, and no way gone yet?
func asks_slope() -> bool:
	return active and _feet.AsksSlope()


## The slope of the ground under the body, for one that has gone no way to learn it: how it rises ([param rise], m per m along
## it, in the frame the body stands in). A few steps are worth more.
func take_slope(rise: Vector3) -> void:
	_feet.TakeSlope(rise)


func _process_modification_with_delta(delta: float) -> void:
	var skeleton: Skeleton3D = get_skeleton()
	if skeleton != null and delta > 0.0:
		_feet.Pose(skeleton, delta, stance)
