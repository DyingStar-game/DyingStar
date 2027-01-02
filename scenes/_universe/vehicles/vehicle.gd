# gdlint: disable=max-public-methods
# The vehicle's public surface (seats, bays, network state, its static helpers) is called from many scripts.
@tool
class_name Vehicle
extends VehicleBody3D

## Parametric blockout vehicle (truck MVP placeholder, GDD 6.1).
##
## While we wait for the real 3D model, this builds its body, chassis collision and four
## wheels from exported dimensions — so the shape can be tuned live in the editor (CSG
## blockout) and the driving can already be developed/tested. At runtime it drives with
## Godot's VehicleBody3D physics (4x4 traction, front-wheel steering).
##
## SOLID/DRY: this is the generic vehicle base. A concrete vehicle (truck.tscn) is just
## this node with its exported dimensions; later vehicles reuse the same base. The seat /
## enter-exit / networking are added in later bricks (kept out of here for now).
##
## All generated nodes are transient (no owner) so the .tscn stays minimal: it only holds
## this node + script, and the blockout is rebuilt on load.

## Server-authoritative networking (in-game): the game server simulates the physics and
## replicates position/rotation to the clients, which show a frozen copy. In bench mode
## (no uuid assigned) the vehicle drives locally instead. (GenericProp contract.)
signal hs_server_prop_update
signal hs_server_prop_delete

## Which wheels receive engine force: FRONT = FWD, REAR = RWD, ALL = 4x4.
enum DriveMode {FRONT, REAR, ALL}
## Powertrain: ELECTRIC = single-speed instant torque; THERMAL = gearbox with auto-shift.
## Driving view: CHASE = 3rd-person orbit, CAB = 1st-person from the cab.


# Meta marker put on every node we generate, so a rebuild can clear the old ones.
const GENERATED := "vehicle_generated"
## The wind on open doors. Preloaded rather than named by its class: a server started before the
## editor has registered a new class_name must still compile the vehicle.
const DOOR_WIND := preload("res://scenes/_universe/vehicles/door_wind.gd")
## How often the wind on open doors is checked, in physics frames: 6 = ten times a second.
const WIND_CHECK_EVERY_FRAMES := 6
## Metadata a static body may carry to state its own grip (see
## [member wheel_friction_slip_default]). BridgeSpawner sets it on every deck.
const GRIP_META := "grip_slip"
# Thickness of the generated bed floor / walls (m). Shared by the collider and the cargo-rest math.
const BED_WALL_THICKNESS := 0.08
## Group a dev adds to any Light3D in their vehicle scene to make it a head light (drop-in, no code).
const LIGHT_GROUP := "vehicle_light"
## Group put (in Godot) on the instanced real 3D model (GLB) root. Its presence (or real wheels)
## switches off the procedural blockout — the model provides body/wheels/steering wheel/doors.
const MODEL_GROUP := "vehicle_model"
## How far the horn is taken down (dB) during its fade-out, before the player is stopped.
const HORN_FADE_DB := -30.0
## SERVER: how long (s) the horn's state stays on once pressed, however short the tap. Pressed and
## released between two updates, the "on" reached nobody: a tap made no sound, only a held key did.
const HORN_MIN_HOLD_S := 0.3
## Below this envelope level a scrub loop is inaudible and is stopped outright, rather than left
## running at -60 dB for the rest of the session.
const TYRE_SILENT := 0.001
## Scan the bed for a settled fallen crate every N physics frames (see _scan_bay_for_settled_cargo).
const BAY_SCAN_FRAMES := 6
## How many scans in a row a loose load must be seen at rest before the bed locks it where it lies:
## about a third of a second, longer than the top of a bounce or the instant it is let go.
const BAY_STILL_SCANS := 3
## A loose load turning faster than this (rad/s) is not at rest.
const BAY_STILL_SPIN := 1.0
## How far over the bed (m) a load at rest is still the bed's: what was put on top of the others.
const BAY_PILE_HEADROOM_M := 1.2
## Gap left between two neighbouring loads of the bed grid (m), when there is room for it.
const BED_GRID_GAP_M: float = 0.005
## How far the loads of a row may press into each other (m, the whole row): a row of crates whose
## boxes are a fraction of a millimetre too wide for the bed still goes in (playtest 2026-11-10: four
## ore crates, 1.5814 m, in a 1.5813 m bed); their models are narrower than their boxes.
const BED_GRID_SQUEEZE_M: float = 0.005
## Two boxes that meet by less than this (m) are apart: the squeeze above, and rounding.
const BED_GRID_SLACK_M: float = 0.005
## At most this many cells along one side of the bed: a load a few millimetres wide does not make a
## grid of a hundred thousand.
const BED_GRID_MAX_CELLS: int = 32
## A load lies ON another when its underside is at least this much (m) above the other's.
const RESTS_ON_RISE_M: float = 0.05
## How long (s) a sampled surface family is reused before probing again. See _scrub_surface_family.
const SCRUB_SAMPLE_S: float = 0.5
## Below this speed (km/h) a vehicle raises no dust, so its ground is not probed for it. See _dust_probe_wanted.
const DUST_PROBE_MIN_KMH: float = 1.0
## How long after spawning the server keeps trying to re-link restored parts to their bays, and how
## often it retries. 600 frames at 60 Hz is ten seconds, which is the same order the shelf uses to
## find its own crates again.
const REBIND_WINDOW_FRAMES: int = 600
## How long after spawn the whole state is sent again (s), see _full_resend_in.
const FULL_STATE_RESEND_S: float = 2.0
const REBIND_EVERY_FRAMES: int = 30
## How long a hand-over's velocity waits for a frozen truck to wake (ms): later, it is no longer
## the speed the truck had, and launching it would be worse than a stop.
const ADOPTED_VELOCITY_MS: int = 1500
## Below this speed (km/h) the drive axis pressed against the motion stops braking and drives the other
## way: the vehicle has stopped, the key now backs it up (or pulls it forward). See _service_brake.
const REVERSE_ENGAGE_KMH: float = 2.0

# --- Driving ------------------------------------------------------------------
@export_group("Drive")
## Wheels off the ground, throttle down: how fast the driven wheels spin up towards full speed (km/h of
## road speed per second). Nothing holds a wheel in the air back, so the motor revs up quickly. Higher =
## a sharper rev-up on a jump.
@export var airborne_rev_up_kmh_s: float = 120.0
## Wheels off the ground, throttle released: how fast they spin down (km/h per second). Lower = they keep
## turning longer after the foot comes off.
@export var airborne_spin_down_kmh_s: float = 30.0
## How fast the applied torque ramps to the throttle (1/s). Lower = gentler launch (keeps a
## heavy vehicle from leaping off the line).
@export var torque_response: float = 2.5
## Full braking deceleration (m/s²): the brake key (Space) at full, and the decelerate key (S) against
## the motion by how far it is pressed (see _service_brake). A deceleration, not a force: the brakes are
## re-sized to the CURRENT mass every step (_full_brake), so the truck stops as hard loaded as empty —
## a fixed force of 30 gave 5 m/s² empty and 1.6 loaded with 3 t, "too soft" (2026-10-06). Real trucks
## are built for ~0.7 g at full load. The tyres' grip still caps it (wheel_friction_slip_default, under
## the body's own gravity): ask more than they hold and the wheels lock and slide.
@export_range(0.5, 15.0, 0.1) var brake_deceleration: float = 7.0
## Engine braking: brake force applied per wheel when coasting (no throttle, no brake). The tyres'
## rolling resistance and the air are real forces now (VehicleResistance); this is the motor alone.
## Keep it well below the brakes (_full_brake) — it should bleed speed off gently, not stop the truck dead.
@export var engine_brake: float = 6.0
## Throttle released: share of the speed lost per second on top of engine_brake (1/s; 0.1 = 10 %/s).
## It stood in for a drag the game did not model; the air and the tyres now hold the vehicle back at
## every throttle (VehicleResistance), so it is 0 -- kept for a vehicle that wants more engine braking.
@export_range(0.0, 1.0, 0.01) var coast_drag: float = 0.0
## Parking brake hold (m/s per second): how hard the engaged hand brake damps motion ABOVE the
## release speed — a real collision impulse exceeds this so a hit truck still gets pushed (it
## just re-settles). Kept dynamic, never frozen.
@export var handbrake_hold: float = 30.0
## Parking-brake "static friction": horizontal speed (m/s) below which the engaged hand brake
## FULLY cancels motion each frame — a heavy parked truck must NOT move from a player bump or a
## gentle slope. Above it (a genuine vehicle ramming) it's only damped, so a real hit still pushes.
@export var handbrake_release_speed: float = 2.0
## Driven wheels: FRONT (FWD), REAR (RWD) or ALL (4x4).
@export var drive_mode: DriveMode = DriveMode.ALL:
	set(v):
		drive_mode = v
		_rebuild_deferred()
# Vehicle mass is the standard RigidBody3D "Mass" property (set on the node — ~1 t empty;
# cargo physically loads the bed on top). No duplicate here, to avoid two mass fields.
# The vehicle only drives while a pilot is aboard (enter with E) — no force-drive flag, so
# walking around on foot can never move the wheels.
## Center of mass, as an offset (m) from the wheelbase center (average of the wheel positions). We pin
## the COM ourselves instead of letting the RigidBody derive it from the collision shapes — otherwise
## the col_ pieces (a big cab box, thin bed pieces) drag it forward and the truck nose-dives. Default
## (0,0,0) = balanced on the wheels; lower Y (negative) for roll stability, shift Z for a weight bias.
@export var center_of_mass_offset: Vector3 = Vector3.ZERO

@export_group("Chassis physics")
## What this chassis is made of, in the design sheet's terms. These belong to the VEHICLE, not to
## the engines bolted into it: the transmission, the bodywork and the tyres are the chassis. They
## feed VehicleDriveSpec, which turns them plus the fitted engines into force and top speed.
##
## Components fitted at the factory (engines, batteries…), one per bay in bay order. The chassis
## leaves the works with these, and they are what makes it drivable before anyone opens a hatch. Leave
## empty for a vehicle that must be equipped first.
@export var factory_components: Array[VehicleComponentSpec] = []
## Drag coefficient (Cx): 1.05 for a perfect cube, 0.2 for a sports car, 0.45 for a jeep.
@export var drag_coefficient: float = 1.0
## Frontal area facing the airflow (m2) — width x height, near enough.
@export var frontal_area_m2: float = 3.0
## Transmission losses downstream of the motor's own efficiency. The design sheet splits them in
## two stages, a pump and a hydraulic one, both typically 0.8.
@export_range(0.0, 1.0, 0.01) var pump_efficiency: float = 0.8
## Second (hydraulic) stage of those transmission losses, 0..1. Multiplied with pump_efficiency on the
## motor's force: lower = less force at the wheels.
@export_range(0.0, 1.0, 0.01) var hydraulic_efficiency: float = 0.8
## Fixed gearing of the chassis: how its transmission trades speed for pull. A hauler uses a high
## factor (more torque, less speed), a buggy a low one. Applied to TORQUE only.
@export var torque_factor: float = 1.0
## Tyre correction on top of the ground's own rolling resistance (soft tyres drag more).
@export var rolling_factor: float = 1.0
## Ground rolling resistance: 0.001 on good road, 0.01 default, 0.3 on soft sand. A per-surface
## value could come from SurfaceProbe later; one number is enough while nothing samples it.
@export var rolling_coefficient: float = 0.01
## How many engines this chassis will run — the sheet's "Nb moteur T1" per vehicle. It belongs to
## the CHASSIS, not to any one bay: the truck's four hatches are four identical boxes, and typing a
## kind into each would freeze game design into a scene. -1 = no limit. Other kinds of component
## get their own line in VehicleComponentBays.limit_for() when they need one.
@export var max_engines: int = 3
## Mass of the BARE chassis (kg): modules and payload excluded. The design sheet's mVide MINUS the
## factory modules — 1500 - 3 x 25 for the MVP truck (two T1 motors and a T1 battery).
##
## DECLARED, not captured from `mass` at _ready, and that distinction is a bug fix. A persisted
## vehicle has its replicated mass written BEFORE _ready runs: create_generic_object applies the
## channel data first, and `uuid` is still empty at that point, so the "the server never applies
## channel updates" guard does not fire. The old snapshot therefore captured a TOTAL — chassis plus
## whatever was fitted and whoever sat in it last session — and the vehicle grew heavier at every
## single reload.
@export var empty_mass: float = 1425.0
## Top speed in reverse, as a fraction of the forward top speed. A fraction rather than a km/h so
## it follows whatever engines are fitted instead of contradicting them.
@export_range(0.0, 1.0, 0.01) var reverse_max_ratio: float = 0.15
## Width of the band below top speed over which the drive tapers off (km/h).
##
## The design sheet is an EQUILIBRIUM model: it predicts the speed a vehicle settles at, not a
## torque curve. Used as a curve it has no constant-power region at all, so the force would fall
## from 100%% to 0 in 0.1 km/h — a wall, not a taper. The band is the motor reaching its top revs;
## the air (VehicleResistance) usually settles the speed just before it, the motors still pushing.
@export_range(0.0, 30.0, 0.5) var speed_taper_kmh: float = 10.0
## Air density (kg/m3) used when the planet's atmosphere cannot say (a profile imported before it
## carried its pressure, or no planet): Tarsis 3's 1.26 at its reference sphere. air_density_now()
## reads the real one at the vehicle's altitude — 0.77 at the villages' 5130 m.
@export var air_density: float = 1.26

@export_group("Water")
## Side (m) of the cells the hull is cut into to work out what the water does to it: a quarter of its width or less.
@export_range(0.1, 2.0, 0.05, "suffix:m") var water_cell_m: float = 0.2
## The share of the cab that no water can take (seats, dashboard), and the share of the open parts (bed, chassis) that is matter.
@export_range(0.0, 1.0, 0.01) var water_solid: float = 0.12
## The holes the water comes in by with every door shut (m2): vents, seals, pedals.
@export_range(0.0, 1.0, 0.001, "suffix:m2") var water_leak_m2: float = 0.02

@export_group("Steering")
## Maximum steering angle of the front wheels, in degrees.
@export var max_steer_deg: float = 30.0
## How fast a HELD key turns the wheels further, in rad/s. The keys are a rate, not a position:
## a tap turns a little, releasing leaves the wheels where they are (see VehicleSteering).
@export var steer_speed: float = 1.6
## How fast a held key winds the wheels back when it points against the current angle, in rad/s.
## A bit snappier than steer_speed so straightening up does not feel sluggish.
@export var steer_return_speed: float = 3.0
## Hands-off drift back to centre while rolling (caster), in rad/s, reached at
## steer_self_center_ref_kmh. Parked, the wheels keep their angle. 0 = they never move on their own.
@export var steer_self_center_speed: float = 0.3
## Forward speed (km/h) at which the hands-off drift reaches steer_self_center_speed.
@export var steer_self_center_ref_kmh: float = 50.0
## Above this forward speed (km/h) the steering lock shrinks (down to steer_min_ratio of max) so
## the truck can't snap-turn at speed — agile when slow, stable when fast. Set 0 to disable.
@export var steer_speed_falloff_kmh: float = 80.0
## Fraction of the max steer angle still available at/above steer_speed_falloff_kmh.
@export var steer_min_ratio: float = 0.35
@export_subgroup("Steering wheel (visual)")
## Steering wheel cosmetic ratio: how many radians the volant turns per radian of front-wheel
## steer (real cars ~8-16 lock-to-lock). Cosmetic only — does not affect driving.
@export var steering_wheel_ratio: float = 8.0
## The steering wheel's OWN local axis it spins about (its disc/column axis). Intrinsic to the mesh,
## so it's tilt-independent: try a cardinal axis (0,0,1)/(0,1,0)/(1,0,0) — one matches the disc.
@export var steering_wheel_axis: Vector3 = Vector3(0.0, 0.0, 1.0)
## Where the driver's hands hold the rim, in degrees either side of its top: 60 = "ten to two", 90 =
## "quarter to three", on the sides. The rim itself (radius, plane) is measured on the wheel mesh (see
## _make_steering_grips).
@export_range(0.0, 90.0, 1.0) var steering_grip_angle_deg: float = 85.0
## How far (degrees) the hands turn WITH the wheel before they slide on the rim: past it a driver
## shuffles the rim through their hands rather than crossing their arms. On a wheel the hands hold, the
## wheel itself turns no further at full lock (visual_steering_ratio caps steering_wheel_ratio).
@export_range(0.0, 180.0, 1.0) var steering_grip_follow_deg: float = 90.0

@export_group("Speed limiter")
## One step of the limiter / cruise selector (the wheel), in km/h.
@export var limiter_step_kmh: int = 5
## Highest limit the pilot can select, in km/h.
@export var limiter_max_kmh: int = 130
## Limit the selector starts on, in km/h.
@export var limiter_default_kmh: int = 30
## The engine eases off over this many km/h below the limit, so the truck settles on it.
@export var limiter_taper_kmh: float = 3.0

# --- Dimensions (meters) — changing one rebuilds the blockout -----------------
@export_group("Body")
## Blockout body length (m), front to rear. NOT inert on a vehicle with a real 3D model: it also places
## the cameras and the drop-off point used when a player exits, and builds the fallback collision box
## when the model carries no col_* meshes.
@export var body_length: float = 4.6:
	set(v):
		body_length = v
		_rebuild_deferred()
## Blockout body width (m). Same reach as body_length — cameras, exit drop-off, fallback collision.
@export var body_width: float = 2.0:
	set(v):
		body_width = v
		_rebuild_deferred()
## Blockout body height (m): the flat deck the bed sits on. Half of it is the deck height above the
## vehicle origin, which is what the camera and exit offsets are measured from.
@export var body_height: float = 0.5:
	set(v):
		body_height = v
		_rebuild_deferred()

@export_group("Cab")
## Blockout cab length (m), taken out of body_length so the rest is bed. Also shifts the cameras and
## the exit drop-off toward the front.
@export var cab_length: float = 1.5:
	set(v):
		cab_length = v
		_rebuild_deferred()
## Blockout cab height (m) above the deck. Sets how high the chase camera rides.
@export var cab_height: float = 1.9:
	set(v):
		cab_height = v
		_rebuild_deferred()

@export_group("Bed")
## Blockout bed side and rear wall height (m). Only the FALLBACK collision uses it: a real 3D model
## brings its own col_* walls and this value then does nothing.
@export var bed_wall_height: float = 0.7:
	set(v):
		bed_wall_height = v
		_rebuild_deferred()

# --- Blockout only: the CSG stand-in drawn when NO 3D model is plugged in ----
# A vehicle with a GLB model ignores every setting below. They are kept so a new vehicle can be
# prototyped and driven before its model exists — see also the Body / Cab / Bed dimensions, which are
# NOT purely blockout (they also place the cameras, the exit drop-off and the fallback collision).
@export_group("Blockout (no 3D model)")
## Width (m) of the blockout tyre.
@export var wheel_width: float = 0.35:
	set(v):
		wheel_width = v
		_rebuild_deferred()
## Distance (m) between the left and right blockout wheels.
@export var track_width: float = 1.55:
	set(v):
		track_width = v
		_rebuild_deferred()
## Cabin cutout (windshield / door opening) carved from the blockout body. A CSG subtraction added
## INSIDE the generated body combiner — a sibling CSGBox under the vehicle root would not cut, CSG only
## combines within one CSGCombiner. Tunable live.
@export var cab_cutout_size: Vector3 = Vector3(2.255, 0.969, 0.744):
	set(v):
		cab_cutout_size = v
		_rebuild_deferred()
## Where that cutout sits, relative to the body centre. Pairs with cab_cutout_size — move it here,
## resize it there.
@export var cab_cutout_offset: Vector3 = Vector3(-0.017, 1.454, -2.062):
	set(v):
		cab_cutout_offset = v
		_rebuild_deferred()

@export_group("Wheels")
## Radius (m) of the PHYSICS wheel. Match the tyre of the 3D model: it is what decides whether a wheel
## climbs an obstacle or the chassis grounds on it first. It also sets the visual spin rate
## (turns = speed / radius) and the blockout tyre. Ride height follows too — the contact sits
## suspension_rest + wheel_radius below the wheel mount.
@export var wheel_radius: float = 0.55:
	set(v):
		wheel_radius = v
		_rebuild_deferred()
## Distance (m) between the front and rear axles. NOT cosmetic: it is the reference the centre of mass
## is pinned to, which is what keeps the truck from nose-diving whatever shape the collision takes. It
## also lays out the blockout wheels.
@export var wheelbase: float = 3.0:
	set(v):
		wheelbase = v
		_rebuild_deferred()
## Suspension rest length (m): how far the wheel hangs below its mount, unloaded. With wheel_radius it
## sets ride height — the contact point sits suspension_rest + wheel_radius below the mount — so raising
## the radius to match a model means lowering this by as much to keep the same stance.
@export var suspension_rest: float = 0.4:
	set(v):
		suspension_rest = v
		_rebuild_deferred()
## Suspension spring stiffness (small 1 t truck ~20-25). Too high + any ground penetration
## launches the body.
@export var suspension_stiffness: float = 22.0:
	set(v):
		suspension_stiffness = v
		_apply_wheel_tuning()
## Max force EACH suspension can push (N). Must exceed the LOADED static load per wheel
## (~5600 N at 2.3 t) with margin for bumps/landings, or the bed bottoms out when full.
@export var suspension_max_force: float = 15000.0:
	set(v):
		suspension_max_force = v
		_apply_wheel_tuning()
## Damping while the spring COMPRESSES (0 = none, 1 = fully damped). At 0 the body stores the bump
## and gives it straight back, so it keeps bouncing; ~0.3 reads as a normal car. Raise it together
## with the stiffness -- a stiff spring with weak damping rolls MORE, not less.
@export_range(0.0, 1.0, 0.01) var suspension_damping_compression: float = 0.5:
	set(v):
		suspension_damping_compression = v
		_apply_wheel_tuning()
## Damping while the spring EXTENDS back. Keep it slightly above the compression value, or the
## outside wheels rebound faster than the inside ones load up and the body pitches into the turn.
@export_range(0.0, 1.0, 0.01) var suspension_damping_relaxation: float = 0.7:
	set(v):
		suspension_damping_relaxation = v
		_apply_wheel_tuning()
## How much of the cornering force is allowed to ROLL the body (0 = none, 1 = full). This is the
## direct anti-rollover dial: lower it and a hard turn slides the vehicle instead of tipping it.
## Godot's own default is 0.1. Reach for the centre of mass first -- this one hides the symptom.
@export_range(0.0, 1.0, 0.01) var wheel_roll_influence: float = 0.1:
	set(v):
		wheel_roll_influence = v
		_apply_wheel_tuning()
## Grip on ordinary ground, as VehicleWheel3D's friction slip.
##
## Godot's VehicleBody3D is the Bullet raycast-vehicle port: the friction budget
## for a wheel is suspension_force x step x wheel_friction_slip, and NOTHING in
## that path reads the contacted body's PhysicsMaterial. A slippery-feeling
## surface therefore cannot be fixed by putting a PhysicsMaterial on it; the
## value has to be chosen here, from the body the wheel is standing on. A body
## that wants its own grip declares it as the [constant GRIP_META] metadata —
## the bridge decks do, so a deck can be tuned without touching this.
@export var wheel_friction_slip_default: float = 3.0

# --- Real 3D model (Blender GLB) — all OPTIONAL drop-ins -----------------------
# When a real model is present (a child in group "vehicle_model", or wheel meshes named below),
# the procedural blockout VISUAL is skipped; collisions/cameras/cargo + invisible VehicleWheel3D
# physics are still built. The designer ships the GLB; gameplay nodes (seats, cargo, cameras,
# door handles) are placed in Godot. Names are matched case-insensitively, ignoring _LODx.
@export_group("Real 3D model")
## Spin axis of a real wheel mesh, in the mesh's local space (its axle). Blender +Y-up export
## usually leaves the axle on local X. Flip/change if real wheels spin around the wrong axis.
@export var real_wheel_spin_axis: Vector3 = Vector3.RIGHT
## Door fallback ONLY (when a door has no Blender animation clip): open hinge angle in degrees…
@export var door_open_angle_deg: float = 75.0
## …about this local axis (the door's hinge). A proper swing can still be authored in Blender, and
## a clip named "<door_id>_open" / "_close" takes precedence over the code swing below.
@export var door_hinge_axis: Vector3 = Vector3.UP
## How long that fallback swing takes (s). 0 = snap instantly, which is what every door did before
## — the truck GLB carries no animation at all, so this path is the one every door actually uses.
@export_range(0.0, 2.0, 0.05) var door_swing_secs: float = 0.45
## Names of the model's materials that glow with the head lights (the lamp glass, emissive in the
## model): lit only while the lights are on (LampGlow). Empty = no glass to switch.
@export var headlight_glass_materials: PackedStringArray = []

# The engine's own settings — propulsion type, motor speed, gearbox — are NOT here any more.
# They belong to the PART that is fitted (VehicleEngineSpec), so that swapping an engine changes
# how the vehicle drives. See _sync_powertrain, which reads them from bays.first_engine().

@export_group("Debug")
## Tint the driven wheels green (idle wheels stay dark) to see FWD / RWD / 4x4 at a glance.
@export var debug_color_driven_wheels: bool = true:
	set(v):
		debug_color_driven_wheels = v
		_rebuild_deferred()
## Draw the SIMULATED wheel (the VehicleWheel3D the physics actually uses) as a translucent magenta
## cylinder, on top of the model's own wheel mesh. The two should overlap: if the model's wheel sits
## off the simulated one, the visual is lying about where the vehicle really rolls. Off in play.
@export var debug_show_physics_wheels: bool = false:
	set(v):
		debug_show_physics_wheels = v
		_rebuild_deferred()

@export_group("Cargo")
## Max payload (kg) before the vehicle is overloaded (GDD load limiter). Empty 1 t + this =
## full weight (~2-2.3 t for the truck). Going over flags "overloaded" on the HUD.
@export var max_payload: float = 1300.0
## Above max_payload x this factor the vehicle is immobilized (won't move) — GDD. 1.2 = 20%.
@export var overload_immobilize: float = 1.2
## Overloaded (past max_payload, short of immobilized), the battery drains this many times faster: the
## motors strain past what they are built for (playtest 2026-11-08).
@export var overload_drain_factor: float = 3.0
## The plate labels that show who had the vehicle delivered (VehicleSpawnedBy).
const OWNER_PLATE_GROUP := &"prop_owner_label"
## Size of the cargo bay box -- ONLY for a vehicle whose model has no bed collision (a blockout): a
## real model's bed is read off its own col_bed* pieces (see _bay_box). Any massive body that comes to
## rest inside is absorbed into the truck (its mass is added once).
@export var cargo_bay_size: Vector3 = Vector3(2.0, 1.5, 3.1):
	set(v):
		cargo_bay_size = v
		_rebuild_deferred()
## Centre of the cargo bay box, relative to the vehicle origin.
@export var cargo_bay_offset: Vector3 = Vector3(0.0, 1.0, 0.75):
	set(v):
		cargo_bay_offset = v
		_rebuild_deferred()
## How far above the top of the side boards (m) a load still counts as in the bed: a crate stacked
## proud of them, or put down reaching over from outside.
@export_range(0.0, 2.0, 0.05) var bed_headroom_m: float = 0.4
## A body is locked into the bed once it slows below this speed (m/s).
@export var cargo_settle_speed: float = 0.6
## Tilt (degrees from upright) past which the bed unlocks and spills its load — a rollover drops
## the cargo (GDD: the lock releases on a certain inclination). 0 disables.
@export var cargo_unlock_tilt_deg: float = 65.0
## Show a translucent box marking the cargo bay zone.
@export var debug_show_cargo_bay: bool = true:
	set(v):
		debug_show_cargo_bay = v
		_rebuild_deferred()

# --- Audio SFX — all OPTIONAL: an unassigned sound simply plays nothing -------
# Drop an audio file straight into a Sound slot; each sound then has its own volume, fade-out curve
# and audible radius. Sounds are positional (AudioStreamPlayer3D) and fire on the CLIENTS: the door
# state and the pilot are already replicated by the server, so everyone around hears them at the right
# place. More sounds (engine loop, brakes…) will be added here, one subgroup each.
#
# The four knobs of every sound (see Sfx3D):
#   Sound     — the audio file.
#   Volume    — its loudness in dB, at the Falloff distance.
#   Falloff   — reference distance (m): past it the sound starts really fading, per Attenuation.
#   Distance  — hard cut-off (m): further away the sound is not computed at all (CPU saver).
#   Attenuation — HOW it fades with distance (see the enum below).

@export_group("Audio SFX")
@export_subgroup("Door open")
## Played at the door, when it opens.
@export var sfx_door_open: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_door_open_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_door_open_falloff: float = 5.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_door_open_distance: float = 40.0
## How the sound fades with distance.
@export var sfx_door_open_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Door close")
## Played at the door, when it closes.
@export var sfx_door_close: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_door_close_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_door_close_falloff: float = 5.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_door_close_distance: float = 40.0
## How the sound fades with distance.
@export var sfx_door_close_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Engine start")
## Played when a driver takes the wheel (engine cranking / start-up).
@export var sfx_engine_start: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_engine_start_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_engine_start_falloff: float = 10.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_engine_start_distance: float = 60.0
## How the sound fades with distance.
@export var sfx_engine_start_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC

@export_subgroup("Engine stop")
## Played when the driver cuts the engine (key I again).
@export var sfx_engine_stop: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_engine_stop_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_engine_stop_falloff: float = 10.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_engine_stop_distance: float = 60.0
## How the sound fades with distance.
@export var sfx_engine_stop_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC

@export_subgroup("Lights on")
## Played when the head lights are switched on (key L).
@export var sfx_lights_on: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_lights_on_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_lights_on_falloff: float = 4.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_lights_on_distance: float = 25.0
## How the sound fades with distance.
@export var sfx_lights_on_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Lights off")
## Played when the head lights are switched off.
@export var sfx_lights_off: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_lights_off_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_lights_off_falloff: float = 4.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_lights_off_distance: float = 25.0
## How the sound fades with distance.
@export var sfx_lights_off_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Handbrake on")
## Played when the hand brake is pulled (hold Space at low speed).
@export var sfx_handbrake_on: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_handbrake_on_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_handbrake_on_falloff: float = 5.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_handbrake_on_distance: float = 30.0
## How the sound fades with distance.
@export var sfx_handbrake_on_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Handbrake off")
## Played when the hand brake is released — by the key, or automatically when the driver accelerates.
@export var sfx_handbrake_off: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_handbrake_off_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_handbrake_off_falloff: float = 5.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_handbrake_off_distance: float = 30.0
## How the sound fades with distance.
@export var sfx_handbrake_off_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT

@export_subgroup("Engine running")
## Engine note: ONE looped sample, played for as long as the engine runs. Record it at IDLE — the
## revving is made from it by raising its pitch (and its volume) with the engine RPM, so a single
## sample covers idle → full throttle. See _update_engine_sound.
@export var sfx_engine_idle: AudioStream
## Loudness at idle.
@export_range(-40.0, 12.0, 0.5) var sfx_engine_idle_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_engine_idle_falloff: float = 8.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_engine_idle_distance: float = 50.0
## How the sound fades with distance.
@export var sfx_engine_idle_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC
## Playback speed of the sample at the red line: 2 = an octave up. This IS the revving effect — the
## higher, the more the engine "screams" at speed. 1 = no pitch change at all.
@export_range(1.0, 3.0, 0.05) var sfx_engine_rev_pitch: float = 2.0
## Extra loudness (dB) added on top of the idle volume at the red line — an engine under load is
## louder, not just higher-pitched. 0 = same volume everywhere.
@export_range(0.0, 24.0, 0.5) var sfx_engine_rev_db: float = 6.0
## How fast the note follows the RPM (per second). Low = lazy, heavy engine; high = instant, nervous.
@export_range(0.5, 20.0, 0.5) var sfx_engine_rev_response: float = 5.0
## Seconds the note takes to rise from silence to its level once the engine has started: an electric
## motor spools up, it does not burst in at full volume. 0 = at once.
@export_range(0.0, 5.0, 0.1) var sfx_engine_idle_fade_in_s: float = 1.5

@export_subgroup("Horn")
## Normal horn (key H): HELD — it blows for as long as the key is down (looped automatically); a tap
## gives a short honk.
@export var sfx_horn: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_horn_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_horn_falloff: float = 40.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_horn_distance: float = 150.0
## How the sound fades with distance.
@export var sfx_horn_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.FAR_REACHING
## Shortest honk (s): a quick tap still blows for this long, instead of being cut mid-sample. Holding
## the key simply keeps it going — one sample covers both.
@export_range(0.0, 2.0, 0.05) var sfx_horn_min_secs: float = 0.25
## Fade-out (s) when the horn is released: cutting a tone dead makes an audible click.
@export_range(0.0, 1.0, 0.01) var sfx_horn_fade_secs: float = 0.06

@export_subgroup("Horn (special)")
## Special horn — air horn, siren… (key Alt+H): ONE SHOT, the sample plays once in full, no loop.
@export var sfx_horn_special: AudioStream
## Loudness in decibels (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_horn_special_db: float = 0.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_horn_special_falloff: float = 60.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_horn_special_distance: float = 250.0
## How the sound fades with distance.
@export var sfx_horn_special_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.FAR_REACHING

@export_subgroup("Tyre scrub (steering)")
## Tyres dragging sideways as the wheel is turned. A SurfaceSounds set, not a single stream: the
## noise depends on what the tyre is standing on, and one repeated sample is instantly heard as one
## repeated sample. Same resource type the footsteps use -- drop the files in, fill a family slot.
@export var sfx_wheel_scrub: SurfaceSounds
## Loudness in decibels at full scrub (0 = the sample's own level, negative = quieter).
@export_range(-40.0, 12.0, 0.5) var sfx_wheel_scrub_db: float = -6.0
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading. Also used by the tyre roll.
@export_range(0.5, 200.0, 0.5) var sfx_wheel_scrub_falloff: float = 4.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off). Also used by the tyre roll.
@export_range(1.0, 500.0, 1.0) var sfx_wheel_scrub_distance: float = 30.0
## How the sound fades with distance. Also used by the tyre roll.
@export var sfx_wheel_scrub_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.VERY_SHORT
## How fast the steering must turn (rad/s) before a tyre is heard scrubbing. Below it the driver is
## trimming their line, which makes no noise; above it they are hauling the wheel round.
@export_range(0.05, 5.0, 0.05) var sfx_wheel_scrub_min_rate: float = 0.35
## How long (s) the scrub takes to die once the wheel stops turning. Keep it SHORT: the sound belongs
## to the movement, and anything that outlives it is heard as a sound that forgot to stop. It exists
## at all only because cutting a loop dead makes an audible click.
@export_range(0.01, 1.0, 0.01) var sfx_wheel_scrub_fade_secs: float = 0.08
@export_subgroup("Tyre roll (driving)")
## Rolling noise: the tyres on the ground while the vehicle MOVES, turning or not. One looped sample,
## held for as long as it drives. Nothing to do with steering -- it is the sound of the wheels going
## round, so it is gated on speed alone.
##
## It must LOOP cleanly: unlike the manoeuvre scuffs it runs for as long as the drive lasts, so a seam
## comes back every few seconds and is unmistakable.
@export var sfx_wheel_roll: AudioStream
## Loudness in decibels at the top speed (sfx_wheel_roll_top_kmh); slower, it is quieter (see
## sfx_wheel_roll_db_per_doubling). Its falloff, distance and attenuation are the Tyre scrub ones.
@export_range(-40.0, 12.0, 0.5) var sfx_wheel_roll_db: float = -6.0
## Speed (km/h) by which the rolling noise has faded in from standstill. A ramp, not a switch: a loop
## appearing at once would be heard as a sound effect being triggered rather than as a vehicle picking
## up. From this speed on the noise follows the speed (VehicleTyreSound).
@export_range(1.0, 120.0, 1.0) var sfx_wheel_roll_kmh: float = 20.0
## Speed (km/h) of the loudest and highest rolling noise; it holds past it.
@export_range(5.0, 200.0, 1.0) var sfx_wheel_roll_top_kmh: float = 80.0
## Decibels the rolling noise loses each time the speed is halved below the top speed. Real tyres lose
## about 10; a game wants less, or a slow drive is silent.
@export_range(0.0, 12.0, 0.5) var sfx_wheel_roll_db_per_doubling: float = 4.0
## Playback speed of the rolling noise at sfx_wheel_roll_kmh (1 = as recorded, below 1 = lower).
@export_range(0.5, 2.0, 0.01) var sfx_wheel_roll_low_pitch: float = 0.85
## Playback speed of the rolling noise at the top speed: the tread strikes the ground faster.
@export_range(0.5, 2.0, 0.01) var sfx_wheel_roll_high_pitch: float = 1.15
## Longest the level may take (s) to cross its whole range. A speed limiter on the ramp, not a fade:
## it only bites when the speed jumps rather than climbs -- a vehicle spawning mid-drive, or landing.
@export_range(0.0, 2.0, 0.01) var sfx_wheel_roll_attack_secs: float = 0.25
@export_subgroup("Suspension shocks")
## The suspension answering a knock: a bump, a pothole, a landing. Played at the wheel's suspension
## mount, as a reaction to how fast the wheel was driven up towards the body (VehicleSuspensionShocks).
## List the samples from the SOFTEST to the HARDEST: a light knock plays one from the start of the
## list, a hard one from its end (one of the three nearest, never the same twice in a row).
@export var sfx_suspension_shocks: Array[AudioStream] = []
## Loudness in decibels of the lightest knock that is heard at all.
@export_range(-40.0, 12.0, 0.5) var sfx_suspension_soft_db: float = 0.0
## Loudness in decibels of a full-strength knock (see suspension_shock_full_speed).
@export_range(-40.0, 12.0, 0.5) var sfx_suspension_hard_db: float = 8.0
## Playback speed of the lightest knock (1 = as recorded, above 1 = higher and shorter).
@export_range(0.5, 2.0, 0.01) var sfx_suspension_soft_pitch: float = 1.1
## Playback speed of a full-strength knock: below 1, lower and longer -- a heavy hit.
@export_range(0.5, 2.0, 0.01) var sfx_suspension_hard_pitch: float = 0.9
## Random spread of the playback speed (share, 0.04 = +/-4 %), so two equal knocks never sound alike.
@export_range(0.0, 0.3, 0.01) var sfx_suspension_pitch_jitter: float = 0.04
## Reference distance (m) at which the sound has its nominal volume; past it, it starts fading.
@export_range(0.5, 200.0, 0.5) var sfx_suspension_falloff: float = 5.0
## Distance (m) past which this sound is no longer audible at all (hard cut-off).
@export_range(1.0, 500.0, 1.0) var sfx_suspension_distance: float = 40.0
## How the sound fades with distance.
@export var sfx_suspension_attenuation: Sfx3D.Attenuation = Sfx3D.Attenuation.REALISTIC
## Speed (m/s) at which a wheel must be pushed up towards the body for its suspension to be heard.
## Below it the suspension is just following the ground. Measured by the game server, on its physics.
@export_range(0.05, 10.0, 0.05) var suspension_shock_min_speed: float = 0.8
## Compression speed (m/s) of a full-strength knock: loudest, lowest, hardest sample.
@export_range(0.1, 20.0, 0.1) var suspension_shock_full_speed: float = 3.0
## Shortest time (s) between two knocks of the same wheel: on a washboard track the suspension works
## all the time, and a sound per ripple would be a rattle.
@export_range(0.0, 2.0, 0.01) var suspension_shock_cooldown_secs: float = 0.25
@export_subgroup("Impacts (Charpy)")
## The sound of a blow the body takes: a wall, another vehicle, a rock (VehicleImpacts, measured by
## CharpyWatch), played where it hit, by the family of what the body is made of. Empty = the game's shared
## set (CharpyImpactSounds.SHARED_PATH, the truck's metal blows), like every damageable prop.
@export var sfx_impact_sounds: CharpyImpactSounds
## The material family the blows sound like ("metal", "plastic"...). Empty = the family most of the
## vehicle's meshes are made of (their mat_<family>_... materials).
@export var impact_family: StringName = &""
## Energy (J) the body must lose in a blow for it to be heard: ~1 kJ is this truck nudging a wall at
## 8 km/h (crash-test bench, test/charpy/). Below it, the blow is only a contact.
@export_range(10.0, 100000.0, 10.0) var impact_min_energy_j: float = 1000.0
## Energy (J) of a full-strength blow: loudest, hardest sample. ~130 kJ is this truck into a wall at
## 50 km/h. The scale between the two is logarithmic, like hearing.
@export_range(100.0, 10000000.0, 100.0) var impact_full_energy_j: float = 150000.0
## Strength (0..1) from which a blow against something hard (metal, rock, another vehicle) throws sparks.
@export_range(0.0, 1.0, 0.01) var impact_sparks_min_strength: float = 0.35
@export_subgroup("Damage (Charpy)")
## Mean force (N) the body resists with while it crumples: a blow of E joules dents it by E / this (VehicleDamage).
## 260 kN puts the truck's 50 km/h wall crash (~130 kJ) at ~0.5 m of crush, as real crash tests do; 8 km/h
## (~5 kJ) is a 2 cm dent. Lower = softer body, deeper dents.
@export_range(1000.0, 10000000.0, 1000.0) var damage_crush_force_n: float = 260000.0
## Deepest dent (m) a single blow leaves: a harder blow widens the dent instead (up to 1.5 m across the
## push), so a 100 km/h crash still looks worse than a 50 km/h one. Higher = deeper wrecks.
@export_range(0.01, 2.0, 0.01) var damage_max_dent_m: float = 0.5
## Energy (J) that takes a collision zone (col_cabin, col_bed...) from full health to none. 300 kJ: the
## 50 km/h wall crash costs the cab ~45 %. Lower = a more fragile vehicle.
@export_range(1000.0, 10000000.0, 1000.0) var damage_zone_energy_j: float = 300000.0
## A door (or bay hatch) whose zone has less health than this (0..1) is jammed: it stays as it is, open or
## shut, and the wind cannot move it either; from inside, a shove still opens it (nobody is shut in).
## Higher = doors jam sooner.
@export_range(0.0, 1.0, 0.01) var damage_door_jam_health: float = 0.4
## A door (or bay hatch) pulled out of shape by this much (m) when the body crumples around it leaves its hinges; bent
## less, it only loses health, and jams. Higher = doors hold on better.
@export_range(0.05, 2.0, 0.01) var damage_door_tear_m: float = 0.4
## A head light under a dent at least this deep (m) is broken: it stays dark, switched on or not.
## Lower = lamps break at lighter knocks.
@export_range(0.0, 0.5, 0.005) var damage_lamp_break_depth_m: float = 0.03
## A wheel whose health (0..1) falls under this is torn off: it is no longer drawn and no longer holds the
## body up, so that corner drops onto the ground and drags. A blow takes a wheel's health like a zone's
## (damage_zone_energy_j for all of it). Higher = wheels come off at lighter blows.
@export_range(0.0, 1.0, 0.01) var damage_wheel_tear_health: float = 0.5
## How far (m) past the tyre a blow still reaches a wheel, from its hub: a blow on the wing above it shakes
## it too. Higher = more blows count against the wheels.
@export_range(0.0, 2.0, 0.05) var damage_wheel_reach_m: float = 0.4
## A blow of at least this energy (J, this vehicle's share) knocks a fitted part (motor, battery) out of its
## bay when it lands within damage_component_reach_m of it: the part falls out, loose, and the bay is free.
## Lower = parts come out at lighter blows.
@export_range(1000.0, 10000000.0, 1000.0) var damage_component_eject_j: float = 80000.0
## How close (m) to a bay a blow must land to knock its part out. Higher = more blows reach the parts.
@export_range(0.0, 3.0, 0.05) var damage_component_reach_m: float = 0.8
## A blow of at least this energy (J, this vehicle's share) shakes the whole load out of the bed, wherever
## it lands, as a rollover does. Lower = the load spills at lighter blows.
@export_range(1000.0, 10000000.0, 1000.0) var damage_cargo_spill_j: float = 50000.0
## Damage summed over the zones (1 = one zone gone) from which the vehicle smokes, thicker as it nears
## damage_wreck_at. Lower = it smokes sooner.
@export_range(0.0, 20.0, 0.05) var damage_smoke_from: float = 0.6
## Damage summed over the zones (1 = one zone gone) that makes the vehicle a wreck: the motor stalls and
## never starts again until it is repaired, and it smokes black. Lower = a vehicle is written off sooner.
@export_range(0.1, 20.0, 0.05) var damage_wreck_at: float = 2.5
## A wheel or a fitted part comes off once the zone it is bolted to (the nearest one: the cab for the front
## wheels, the bed for the rear ones) falls under this health (0..1), wherever the blows landed. Higher =
## they come off sooner.
@export_range(0.0, 1.0, 0.01) var damage_mount_loose_health: float = 0.25
## Seconds of a full sand storm (the wind at twice the ground's threshold) that wear the paint and the glass
## out on the windward side (Charpy, layer 10; real time, CharpyWeathering). Lower = the sand wears it sooner.
@export_range(60.0, 1000000.0, 60.0) var damage_sand_full_s: float = 7200.0

@export_group("Ground dust")
## How much dust each kind of ground gives up under the tyres (see SurfaceDust). Null = no dust.
@export var dust: SurfaceDust = preload("res://scenes/common/ground_dust.tres")
## Speed (km/h) at which the tyres throw their full share of dust. A ramp, not a switch: the dust
## grows with the speed from standstill to here, then holds. A spinning wheel throws more on top.
@export_range(1.0, 150.0, 1.0) var dust_full_kmh: float = 40.0

@export_group("Registration plate")
## The plate's "company-type" prefix (see PropSerial): the same serial as a crate's, on the vehicle's
## plates — the Label3D nodes in the group PropSerial.LABEL_GROUP. Set per vehicle scene.
@export var id_company: String = "ARES"
## The plate's "type" part of the serial (company-TYPE-uuid), e.g. TRUCK. Set per vehicle scene.
@export var id_type: String = "TRUCK"
## Only the uuid's first block, uppercased: a full uuid is far wider than a plate.
@export var id_short_display: bool = true
@export_group("")

# Networking (GenericProp contract). uuid is set by the prop spawn pipeline; an EMPTY uuid
# means bench / standalone mode (the vehicle drives locally instead of being replicated).
var uuid: String = "":
	set(value):
		uuid = value
		# The client sets it before the vehicle enters the tree, the server may set it after: both
		# orders end with the plates written (see _ready).
		_update_plates()
var type_name: String = "vehicle"
var spawn_position: Vector3 = Vector3.ZERO
var spawn_rotation: Vector3 = Vector3.ZERO
var has_parent: bool = false
## Replicated: client_uuid of the player currently driving ("" = free). Set server-side.
var pilot_uuid: String = ""

var _steering_model: VehicleSteering = VehicleSteering.new()  # tuned from the exports, see _sync_steering
## Tyre scrub bookkeeping: last steering angle (rad) to measure the turn RATE, the single held player
## (one, so two scrubs can never overlap), how much of its fade-out is left, the cached surface family
## (probing is a raycast -- far too costly every tick), its age, and the last sample played so a new
## turn never draws the same one twice.
var _scrub_last_steer: float = 0.0
var _scrub_slow_player: AudioStreamPlayer3D = null   # manoeuvre scuff (sample set), below the crossover
var _scrub_slow_level: float = 0.0                   # its envelope, 0 = silent, 1 = full
var _roll_player: AudioStreamPlayer3D = null         # rolling noise (constant loop) while driving
var _roll_level: float = 0.0
var _tyre_ground: float = 1.0  # 0..1: how much of the tyre noise the ground contact still allows
var _scrub_family: StringName = &""
var _scrub_probed: bool = false  # the ground was probed once (its family may still be unknown: &"")
var _scrub_family_age: float = 999.0
var _splash := BodySplash.new()  # client: the water it throws up
var _girth := Vector3.ZERO  # its size (m), and how far under its origin its lowest point is
var _foot := 0.0
var _dust: VehicleDust = null  # client: the tyres' dust, built on first use (see VehicleDust)
## Client: the speed (km/h, forward positive) the wheels are SHOWN rolling at, from the replica's own
## motion (see _update_wheels_visual) — what the tyres' dust follows. It is the only speed a set piece
## has: the menu's trucks are frozen and carried (StageDriver), their physics speed stays at zero.
var shown_speed_kmh: float = 0.0
var _scrub_last_sample: AudioStream = null
var _wheels: Array[VehicleWheel3D] = []
## Tick counter for the grip diagnostic (see _log_wheel_contacts).
var _grip_log_ticks: int = 0
## Physics frame of the last _integrate_forces, i.e. of the last time the engine re-cast the wheel
## rays (both run from the same body-state callback). A wheel's contact body is a RAW pointer inside
## VehicleWheel3D that is only rewritten by that ray cast: while the body sleeps (parked truck) the
## callback never runs, and once the terrain chunk under the wheels is swapped by a LOD/residency
## change the pointer dangles — get_contact_body() then hands GDScript freed memory
## ("Condition slot >= slot_max is true" from ObjectDB). Anything reading contact bodies must be
## gated on this stamp being the current frame.
var _wheel_contacts_frame: int = -1
var _throttle: float = 0.0
## SERVER: the driven wheels' speed (km/h) while none touches the ground: Godot stops driving a wheel in
## the air, so its free spin is kept here instead (see _update_free_wheels).
var _free_wheel_kmh: float = 0.0
var _pilot: Node3D = null
## Server: until this time (Time.get_ticks_msec) the driver a hand-over or the database told us about
## (pilot_uuid) is still expected to be re-seated here; after it, an empty driver seat means nobody
## drives (see _pilot_uuid_now).
var _expected_pilot_until_ms: int = 0
## How long a driver announced by a hand-over or a restore is waited for before the seat is said free.
const EXPECTED_PILOT_MS := 10000
var _cab_cam: Camera3D = null
var _empty_mass: float = 0.0  # runtime copy of empty_mass (see _ready)
var _occupant_mass: float = 0.0  # kg of seated players (driver + passengers), added to the mass
var _locked_cargo: Dictionary = {}  # RigidBody3D cargo -> its mass (kg), summed into the load
var _locked_cargo_local: Dictionary = {}  # RigidBody3D cargo -> its rest LOCAL transform in the bed
var _bed_players: Dictionary = {}  # set of on-foot players standing in the bed (player -> true)
var _bay_loose: Array[RigidBody3D] = []  # loads seen loose in the bed by the last scan (_bed_obstacles)
var _bay_still: Dictionary = {}  # loose load -> scans in a row it was seen at rest (BAY_STILL_SCANS)
var _cargo_area: Area3D = null
var _bed_box: AABB = AABB()  # the model's bed pieces, vehicle frame (empty = none: see _bay_box)
var _bed_floor: AABB = AABB()  # the bed floor inside the boards, vehicle frame (empty = none: see bed_floor)
var _bay_scan_tick: int = 0  # throttles _scan_bay_for_settled_cargo (see BAY_SCAN_FRAMES)
var _bay_hits := PhysicsIntersectShapeResult3D.new()  # the bay scan's result, reused scan after scan
var _cargo_debug: bool = false  # Settings > General: draw a green envelope on really-locked cargo
var _cargo_debug_accum: float = 0.0  # throttle the debug refresh (dev aid, off by default)
var _cargo_debug_markers: Dictionary = {}  # RigidBody3D cargo -> its MeshInstance3D envelope
var _net_last_position: Vector3 = Vector3.ZERO
var _net_last_rotation: Vector3 = Vector3.ZERO
## SERVER: last replicated parent uuid, change detection. Replicated positions are PARENT-LOCAL, so
## the receiver must know which frame they are in — see _replicate_transform.
var _net_last_parent_id: String = ""
## Consecutive server ticks the pilotless vehicle has been quasi-still — after
## 30 (0.5 s) the body is put to sleep to stop suspension micro-jitter.
var _idle_still_ticks: int = 0
## SERVER: true while this vehicle is registered as a PARKED obstacle with the NPC navmesh cache (asleep
## with nobody at the wheel). A VehicleBody3D is a RigidBody: no navmesh bake ever sees it on its own.
var _nav_parked: bool = false
## SERVER, debug builds: the velocity of the last tick, for _log_knock (a sudden change of it is a knock).
var _knock_last_velocity := Vector3.INF
## A change of velocity in one tick, m/s, that _log_knock takes for a knock (a hard brake on gravel is ~0.3).
const KNOCK_DV_MS := 2.5
## How far round the vehicle's bounds _log_knock looks for what it hit, metres.
const KNOCK_MARGIN_M := 0.4
## Latched once the vehicle has entered the game on the SERVER: only then does freeing it mean anything
## to Horizon (see _notification). Cached because the autoload may already be gone at that point.
var _server_live: bool = false
## Set by the server just before it frees a vehicle it unloads or hands over rather than destroys
## (server meshing, dormancy, a bulk unload): that free must not delete it from Horizon. Same contract
## as PropSync.server_reparenting; re-armed by _enter_tree so it never outlives one free.
var server_reparenting: bool = false
## Tick phase for the reduced-rate scans of a parked vehicle (see _physics_process_impl).
var _parked_scan_phase: int = randi() % 10
## Local AABB of the body's own compound collision, computed once per _rebuild (see nav_footprint_aabb).
var _nav_footprint: AABB = AABB()
var _nav_footprint_valid: bool = false
var _net_throttle: float = 0.0  # pilot input relayed by the server (networked)
var _net_steer: float = 0.0
var _net_brake: bool = false
var _net_steering: float = 0.0  # replicated front-wheel steer angle (rad)
var _wheel_last_pos: Vector3 = Vector3.ZERO  # client: to derive wheel spin from speed
var _net_speed: float = 0.0  # client: real speed (km/h) replicated from the server
## Client: the driven wheels' speed (km/h) replicated from the server (get_wheel_kmh), and whether the
## server sent it at all — a Horizon that does not relay "wheel_kmh" yet leaves the gauge on _net_speed.
var _net_wheel_kmh: float = 0.0
var _net_wheel_seen: bool = false
## Whether a driven wheel touches the ground: the server's _driven_wheels_grounded, replicated
## ("grounded"), because a replica has no physics and the client no terrain collision to find out. The
## tyres' dust follows it (VehicleDust): off a cliff they rose a trail all the way down (2026-10-16).
## True until told otherwise -- a Horizon that does not relay it yet keeps the dust as it was.
var wheels_grounded: bool = true
var _net_cargo_mass: float = 0.0  # client: real cargo load (kg) replicated from the server
## The real "up" for this vehicle: opposite the gravity acting on it (radial on a planet, world-up on
## the bench). Read from state.total_gravity in _integrate_forces; the rollover check + reset_upright
## measure tilt against THIS, not world Y. Defaults to world up until the first physics step.
var _gravity_up: Vector3 = Vector3.UP
## Strength of that same gravity (m/s2), read from the physics engine alongside _gravity_up. It
## drives rolling resistance and the climbable slope, so those follow the planet the truck is on.
## Sandbox's 6.867 until the first physics step tells us better. Public because the drive model
## reads it — as a variable rather than a getter, vehicle.gd being at gdlint's method ceiling.
var gravity_magnitude: float = 6.867
var _handbrake: bool = true  # server: hand brake engaged — vehicles SPAWN parked (released on throttle)
var _net_handbrake: bool = false  # client: replicated hand brake state (for the HUD)
var _headlights_on: bool = false  # server: head lights on/off
var _lamp_glow: LampGlow  # this vehicle's own lamp glass, found once in the tree (set_headlights)
## True when a head lamp is broken (Charpy: a dent over it), switched on or not -- the dashboard's fault light.
## Worked out from the replicated damage on every side, each time it changes (set_headlights). Read only.
var headlights_broken: bool = false
var _interp := NetInterpolator.new()  # client-side smoothing of the replica
var _powertrain := VehiclePowertrain.new()
## What is bolted into this vehicle, and what the chassis will take. Kept out of this file on
## purpose — see VehicleComponentBays.
##
## Exposed as a PROPERTY, not a getter: vehicle.gd sits exactly on gdlint's 40 public-method ceiling
## on develop, so there is no room for another one. Built lazily because _ready() returns early in
## the editor, and it is where the "something changed" wiring is made.
var bays: VehicleComponentBays:
	get:
		if _bays == null:
			_bays = VehicleComponentBays.new(self)
			_bays.changed.connect(_on_bays_changed)
		return _bays
var _bays: VehicleComponentBays = null
## Distance driven over the vehicle's life, and the pilot's speed limiter. Replicated state of their
## own (see VehicleNetPart), exposed as properties for the same reason as bays: no room for getters.
var odometer: VehicleOdometer:
	get:
		if _odometer == null:
			_odometer = VehicleOdometer.new()
		return _odometer
var _odometer: VehicleOdometer = null
## Who had it delivered (VehicleSpawnedBy): their name on the plate.
var spawned_by: VehicleSpawnedBy:
	get:
		if _spawned_by == null:
			_spawned_by = VehicleSpawnedBy.new()
		return _spawned_by
var _spawned_by: VehicleSpawnedBy = null
var limiter: VehicleSpeedLimiter:
	get:
		if _limiter == null:
			_limiter = VehicleSpeedLimiter.new()
			_limiter.step_kmh = limiter_step_kmh
			_limiter.max_kmh = limiter_max_kmh
			_limiter.min_kmh = mini(limiter_step_kmh, limiter_max_kmh)
			_limiter.cap_kmh = clampi(limiter_default_kmh, _limiter.min_kmh, limiter_max_kmh)
			_limiter.taper_kmh = limiter_taper_kmh
		return _limiter
var _limiter: VehicleSpeedLimiter = null
## The pilot's cruise control (Ctrl+T, the wheel), exclusive with the limiter: same steps and range.
var cruise: VehicleCruiseControl:
	get:
		if _cruise == null:
			_cruise = VehicleCruiseControl.new()
			_cruise.step_kmh = limiter_step_kmh
			_cruise.max_kmh = limiter_max_kmh
			_cruise.min_kmh = mini(limiter_step_kmh, limiter_max_kmh)
		return _cruise
var _cruise: VehicleCruiseControl = null
var _air_density_tick: int = -1  # air_density_now: the tick it was last read, and what it read
var _air_density_seen: float = 0.0
var _wind := WindPush.new()  # the storm's wind on the body, read in the physics step for _integrate_forces
var _water: WaterFloat:  # what the water does to the body, where its physics runs
	get:
		if _water == null:
			_water = WaterFloat.new(scene_file_path, water_cell_m, water_solid)
			_water.leaks = Vector2(water_leak_m2, 0.0)
		return _water
## What the cab's switchable screen shows (camera, chart, off): the same for everyone aboard.
var screen_mode: VehicleScreenMode:
	get:
		if _screen_mode == null:
			_screen_mode = VehicleScreenMode.new()
		return _screen_mode
var _screen_mode: VehicleScreenMode = null
## The chart's view on that screen, shared by everyone aboard (whoever handles it drives it).
var chart_view: VehicleChartView:
	get:
		if _chart_view == null:
			_chart_view = VehicleChartView.new()
		return _chart_view
var _chart_view: VehicleChartView = null
## The knocks the suspensions take: detected by the server, heard by the clients (VehicleNetPart).
var shocks: VehicleSuspensionShocks:
	get:
		if _shocks == null:
			_shocks = VehicleSuspensionShocks.new()
			_shocks.min_speed = suspension_shock_min_speed
			_shocks.full_speed = suspension_shock_full_speed
			_shocks.cooldown_s = suspension_shock_cooldown_secs
		return _shocks
var _shocks: VehicleSuspensionShocks = null
## The blows the body takes: measured by the server (CharpyWatch), heard and seen by the clients.
var impacts: VehicleImpacts:
	get:
		if _impacts == null:
			_impacts = VehicleImpacts.new()
			_impacts.min_energy_j = impact_min_energy_j
			_impacts.full_energy_j = impact_full_energy_j
		return _impacts
var _impacts: VehicleImpacts = null
## What the blows did: zone health and dents, written by the server, kept until a repair (Charpy, layer 3).
var damage: VehicleDamage:
	get:
		if _damage == null:
			_damage = VehicleDamage.new()
			_damage.crush_force_n = damage_crush_force_n
			_damage.max_dent_m = damage_max_dent_m
			_damage.zone_energy_j = damage_zone_energy_j
		return _damage
var _damage: VehicleDamage = null
## The body crushed by a blow: its shape, its collision and what it carries (Charpy, the frame).
var crumple: VehicleFrame:
	get:
		if _crumple == null:
			_crumple = VehicleFrame.new(self)
		return _crumple
var _crumple: VehicleFrame = null
## What the damage breaks: jammed doors, broken lamps, torn-off wheels (Charpy, layer 5). Rules only, read
## on both sides from the replicated damage.
var failures: VehicleFailures:
	get:
		if _failures == null:
			_failures = VehicleFailures.new(damage)
			_failures.door_jam_health = damage_door_jam_health
			_failures.door_tear_m = damage_door_tear_m
			_failures.lamp_break_depth_m = damage_lamp_break_depth_m
			_failures.wheel_tear_health = damage_wheel_tear_health
			_failures.wheel_reach_m = damage_wheel_reach_m
			_failures.component_eject_j = damage_component_eject_j
			_failures.component_reach_m = damage_component_reach_m
			_failures.cargo_spill_j = damage_cargo_spill_j
			_failures.smoke_from = damage_smoke_from
			_failures.wreck_at = damage_wreck_at
			_failures.mount_loose_health = damage_mount_loose_health
		if _parts_wheels != _wheels.size():  # the wheels are found as the vehicle is set up, not all at once
			_parts_wheels = _wheels.size()
			for wheel in _wheels:
				_failures.parts[VehicleFailures.wheel_zone(wheel)] = true
			for id in door_ids():
				_failures.parts[id] = true
		return _failures
var _failures: VehicleFailures = null
var _parts_wheels: int = -1  # how many wheels failures.parts was filled with (and the doors' zones)
var _smoke: VehicleSmoke = null  # client: the smoke of a damaged vehicle (Charpy, layer 8), built at the first puff
var _damage_debug: bool = false  # Settings > Debug: draw the dents and the zones' health
var _damage_debug_seen: int = -1  # damage.changes when the debug drawing was last built
var _damage_debug_node: Node3D = null
var _dents_view: CharpyDents = null  # client: the dents drawn on the model's meshes
var _sand_view: CharpySandView = null  # client: the wind's sand wear drawn on them (Charpy, layer 10)
## How long (ms) after a vehicle appears its state is still how we found it (the slowest channel sends once a second).
const MET_MS := 2500
var _met_ms: int = Time.get_ticks_msec()
var _metal_ready: bool = false  # client: whether the first blow has nothing left to wait for (CharpyDents.prepare)
var _doors_seen: int = 0  # damage.changes when the torn doors were last applied
var _wheels_posed: bool = false  # the wheels' meshes were placed by hand, as a set piece
var _dents_seen: int = -1  # damage.changes when the dents were last handed to _dents_view
var _dents_started_usec: int = 0  # when the current dents' rebuild began (measurement line)
var _damage_effects_seen: int = 0  # damage.changes when the lamps were last checked against the dents
var _shock_last_sample: int = -1  # client: index of the last knock sample played, never twice in a row
## The batteries fitted and what the motors draw on them (VehicleEnergy): one at a time, in bay order.
## A property like bays, for the same reason.
var energy: VehicleEnergy:
	get:
		if _energy == null:
			_energy = VehicleEnergy.new(bays)
		return _energy
var _energy: VehicleEnergy = null
# Real-model parts (all optional). Empty / null when the vehicle uses the procedural blockout.
var _real_wheel_meshes: Array[Node3D] = []  # GLB wheel meshes reparented under VehicleWheel3D (runtime)
var _real_wheel_rest: Dictionary = {}       # mesh -> [parent, local transform], to restore before rebuild
var _steering_wheel: Node3D = null          # GLB "steering_wheel" mesh that turns with the steer angle
var _steering_wheel_rest: Basis = Basis.IDENTITY  # its closed/centered orientation
## The two points the driver's hands hold (CharacterAnimator -> HandsOnWheel): siblings of the wheel mesh,
## moved with it in _update_steering_wheel. Empty when the model has no wheel mesh to measure.
var _steering_grips: Array[Node3D] = []
var _steering_grip_points: Array[Vector3] = []  # the same two points, in the wheel mesh's own frame
var _steering_hub: Node3D = null  # the rim's centre, on the spin axis (how the hands face the rim)
var _anim: AnimationPlayer = null           # the GLB's AnimationPlayer (door open/close clips)
var _engine_on: bool = false                # engine running (server state; mirrored on each replica)
## Client: false until _ready is done. Replicated state that lands BEFORE that is the spawn snapshot
## (the truck's current state, which we are only now hearing about) and must be applied SILENTLY;
## anything after it is a real change and gets its sound. Late-join guard for engine + hand brake.
var _spawned: bool = false
var _horn_on: bool = false                  # server: the normal horn blows (key held, or a tap's honk)
var _horn_hold_left: float = 0.0            # server: seconds the horn still has to stay on (HORN_MIN_HOLD_S)
var _horn_release_due: bool = false         # server: the key came up before that, the horn stops when it is over
var _horn_special_count: int = 0            # server: number of special-horn (Alt) shots fired so far
var _net_horn_special_count: int = -1       # client: last shot count seen (-1 = none received yet)
var _horn_player: AudioStreamPlayer3D = null  # client: the looping horn sound while it blows
var _idle_player: AudioStreamPlayer3D = null  # client: the looping engine-idle sound
var _idle_sfx_on: bool = false              # client: is the engine sound currently running?
var _rev: float = 0.0                       # client: smoothed rev ratio, 0 = idle, 1 = red line
var _idle_rise: float = 1.0                 # client: how far the note has risen since the start, 0..1
var _engine_sound_wait: float = 0.0         # client: seconds left of the start-up sample (loop waits)
var _horn_held_secs: float = 0.0            # client: how long the current honk has been sounding
var _horn_fade_left: float = 0.0            # client: seconds left of the horn's fade-out (0 = not fading)
var _door_state: Dictionary = {}            # SERVER: door_id (String) -> open (bool)
var _door_leaves: Dictionary = {}           # SERVER: door_id -> Vector2(area, width) the wind meets (door_leaf)
var _wind_handles: Array[Node] = []         # SERVER: this vehicle's door handles, listed once for the wind
var _net_doors: Dictionary = {}             # CLIENT: replicated door state
## door_id -> the Tween swinging it right now, so a second toggle can cancel the first one
## instead of stacking on top of it. Server and client both run these (see _swing_door).
var _door_tweens: Dictionary = {}
var _door_shapes: Dictionary = {}  # door_id -> [its CollisionShape3D, the door mesh it follows]
## Convex hulls of the model's imported meshes, shared by every vehicle of the session: "<mesh path>|
## <simplify>|<scale>" -> ConvexPolygonShape3D. A door hull is a simplified one, a convex DECOMPOSITION
## (~90 ms a call), and each vehicle that streams in used to build its own, client and server alike.
## Only meshes with a resource path are kept: a runtime copy (a Charpy-dented door) is unique.
static var _hull_cache: Dictionary = {}
## CLIENT: the bay table as last received. Kept because a part named in it may not EXIST yet — props
## and their vehicle are created independently — so the table has to be re-applied until every part
## it names has turned up. Without that, a late part stays a loose dynamic body and falls out.
var _net_components: Dictionary = {}
## SERVER: frames left to keep looking for parts that came back from the database and still have to
## be re-linked to their bay. A window rather than a one-shot, because a prop and its vehicle are
## recreated independently and in no guaranteed order — the part may not exist yet when we spawn.
var _rebind_frames: int = REBIND_WINDOW_FRAMES
## SERVER: a hand-over's velocity waiting for the body to be dynamic (server_adopt_velocity).
var _adopted_velocity_local := Vector3.ZERO
var _adopted_velocity_until_ms: int = 0
## SERVER: the factory fit has been turned into real parts (once per vehicle, ever).
var _factory_fitted: bool = false
## CLIENT: the wheel heights received (cm, vehicle frame), applied instead of the flat rest pose so a
## replica shows the real suspension.
var _net_suspension: Array = []
## SERVER: the last value sent for each key of full_state(). A key absent from it has never been sent,
## so it goes out on the next tick: the whole state on the first one, from spawn, every key with its
## value — an admin reading the database sees "headlights": false, not nothing.
var _net_sent: Dictionary = {}
## The share of the motors' full force the drive asks for (0..1): SERVER, set by _draw_energy each tick;
## a replica gets it as "power", rounded to POWER_STEP so it only travels when it really changes. The
## dashboard's power gauge (an electric truck has no meaningful RPM).
var _power_share: float = 0.0
var _net_power: float = 0.0
const POWER_STEP: float = 0.05
## SERVER: seconds until the whole state is sent once more. Horizon drops, without a word, an update
## for an object it has not finished creating (handlers/update.rs: no gorc id, nothing done) — and
## the first tick of a vehicle spawned at runtime races its own create_object. Sent again once, a
## moment later, so nothing waits for the next change to reach the database.
var _full_resend_in: float = FULL_STATE_RESEND_S
var _net_seats: Dictionary = {}             # CLIENT: seat name -> occupant uuid ("" = free), for prompts

func _ready() -> void:
	_empty_mass = empty_mass
	_rebuild()
	if Engine.is_editor_hint():
		return
	_update_plates()
	_door_state = _own_doors(_door_state)  # every door in the state from the start, shut
	_server_live = GameOrchestrator.is_server()
	add_to_group("vehicle")  # so a pilot can find and enter us
	if not OS.has_feature("dedicated_server"):
		_cargo_debug = SettingsManager.debug.is_on(&"cargo_debug")  # dev aid: green envelope on locked cargo
		SettingsManager.debug.watch(&"cargo_debug", _on_cargo_debug_changed)
		_damage_debug = SettingsManager.debug.is_on(&"damage_debug")  # dev aid: the dents and zone health
		SettingsManager.debug.watch(&"damage_debug", _on_damage_debug_changed)
	_sync_powertrain()
	bays.rebuild_drive_spec()  # the model of what is fitted; rebuilt whenever that changes
	set_headlights(_headlights_on)  # start in a known state (off) on the server and every client
	# Real-model drop-ins (no-op when the vehicle uses the blockout): reparent the GLB wheel meshes
	# under the physics wheels, find the steering wheel + the GLB AnimationPlayer, and start closed.
	_attach_real_wheel_meshes()
	_discover_steering_wheel()
	_anim = _find_anim_player()
	_attach_door_handles()  # make each handle ride its door so look-at works open OR closed
	_apply_center_of_mass()  # pin COM to the wheelbase, so collision shapes can't make the truck nose-dive
	# Late-join replay: a client replica receives the current door state into _net_doors via
	# client_channel_data_update BEFORE this node is in the tree — where _apply_door can't find the
	# model yet and no-ops. Now that the model + AnimationPlayer are ready, replay it so a player who
	# joins after a door was opened sees it open. (The code-swing fallback snaps instantly; a Blender
	# clip plays its open animation once.)
	if _is_networked() and not GameOrchestrator.is_server():
		for door_id in _net_doors:
			_apply_door(str(door_id), bool(_net_doors[door_id]), false)  # no sfx: nobody just opened it
	if _is_networked():
		# Replicated prop: place it where the server spawned it (client_channel_data_update
		# also applies position/rotation, this is the initial fallback).
		if spawn_position != Vector3.ZERO:
			position = spawn_position
		if spawn_rotation != Vector3.ZERO:
			rotation = spawn_rotation
		# Created already on a moving carrier (a truck parked on a lift's platform when we arrive): ride it
		# KINEMATIC, as client_parent_change does for one driven onto it and PropSync for any prop. Left STATIC,
		# the physics server wrote its world pose back every step while the interpolator moved it: the truck
		# hopped on the mine's lift going down (playtest 2026-11-12, the 2026-11-11 fix covered the reparent only).
		PropNet.apply_ride_freeze_mode(self)
	_spawned = true  # from now on, replicated engine / hand brake changes are real events → they sound
	_charpy_watch(true)

## CLIENT, under Settings > Debug "movement": how many positions after a change of frame are still traced.
var _frame_trace_left := 0
## CLIENT: after a change of parent, a position this far (m) from where the reparent left the vehicle belongs to the
## previous frame (client_channel_data_update): skipped, at most STALE_FRAME_SKIPS of them -- no vehicle covers that
## between two updates, and a real teleport still lands on the one after.
const STALE_FRAME_M := 50.0
const STALE_FRAME_SKIPS := 2
var _stale_frame_skips := 0

## The registration: "company-type-uuid", as on a crate (PropSerial). Empty until the uuid arrives.
func serial() -> String:
	return PropSerial.format(id_company, id_type, uuid, id_short_display)


## Write the registration on the plates. A no-op without a uuid: the plate keeps its placeholder.
func _update_plates() -> void:
	PropSerial.fill(self, serial())
	_update_owner_plate()


## Who had it delivered, on the plate above the serial (the OWNER_PLATE_GROUP labels); empty when unknown.
func _update_owner_plate() -> void:
	for label: Node in find_children("*", "Label3D", true, false):
		if label.is_in_group(OWNER_PLATE_GROUP):
			(label as Label3D).text = spawned_by.name


## In-game (replicated prop) when a uuid was assigned by the spawn pipeline; bench otherwise.
func _is_networked() -> bool:
	return uuid != ""

## True when the local client drives this vehicle. The driver is NOT interpolated (lerp would
## add input lag — "floaty at the wheel"); only observed copies are smoothed.
func _is_local_driver() -> bool:
	if pilot_uuid == "":
		return false
	var agent = NetworkOrchestrator.network_agent
	if agent == null or agent.player_entity == null:
		return false
	return str(agent.player_entity.client_uuid) == pilot_uuid

func _rebuild_deferred() -> void:
	if is_inside_tree():
		call_deferred("_rebuild")

## Clear previously generated children, then rebuild collision + visual body + wheels.
func _rebuild() -> void:
	_detach_real_wheel_meshes()  # runtime: restore GLB wheel meshes to the model BEFORE freeing their wheels
	for child in get_children():
		if child.has_meta(GENERATED):
			remove_child(child)
			child.free()
	_wheels.clear()
	_bed_box = AABB()  # read again off the model's col_bed* pieces (_build_model_collision)
	_bed_floor = AABB()
	_cargo_area = null
	_cab_cam = null
	_nav_footprint_valid = false  # the collision shapes are about to be regenerated
	_build_collision()
	if not _has_real_model():
		_build_body_visual()  # procedural blockout only when there is no real GLB model
	_build_wheels()
	_build_cargo_area()
	_build_cameras()

# ------------------------------------------------------------------------------
# Build helpers
# ------------------------------------------------------------------------------
func _build_collision() -> void:
	# Best: collision authored in the model (meshes named "col_*") — it matches the real shape exactly.
	# If the model ships any, use them and skip the parametric boxes entirely.
	if _build_model_collision():
		_build_door_collision()
		return
	# Otherwise (blockout, or a model with no col_ meshes yet) build the parametric boxes. A real GLB is
	# placed wherever it visually fits — usually offset from the vehicle origin (and so are the wheels,
	# which come from the model). The generated collision must sit UNDER the model, not at the origin, or
	# it overhangs the body and you bump an invisible wall. So follow the model's own local placement;
	# the blockout stays at origin (base = 0). Box DIMENSIONS come from the Body / Cab / Bed exports.
	var base: Vector3 = _collision_base_offset()
	var top: float = body_height * 0.5
	# Chassis box.
	_add_collision_box(Vector3(body_width, body_height, body_length), base)
	# Bed floor + 4 walls, so cargo rests inside the bed instead of falling through the
	# (collision-less) visual. These add to the VehicleBody3D compound collider.
	var bed_len: float = body_length - cab_length
	var bed_z: float = (body_length - bed_len) * 0.5
	var wall: float = BED_WALL_THICKNESS
	_add_collision_box(Vector3(body_width, wall, bed_len), base + Vector3(0.0, top + wall * 0.5, bed_z))
	_add_collision_box(Vector3(wall, bed_wall_height, bed_len),
		base + Vector3(body_width * 0.5 - wall * 0.5, top + bed_wall_height * 0.5, bed_z))
	_add_collision_box(Vector3(wall, bed_wall_height, bed_len),
		base + Vector3(-(body_width * 0.5 - wall * 0.5), top + bed_wall_height * 0.5, bed_z))
	_add_collision_box(Vector3(body_width, bed_wall_height, wall),
		base + Vector3(0.0, top + bed_wall_height * 0.5, bed_z - bed_len * 0.5 + wall * 0.5))
	_add_collision_box(Vector3(body_width, bed_wall_height, wall),
		base + Vector3(0.0, top + bed_wall_height * 0.5, bed_z + bed_len * 0.5 - wall * 0.5))

## Local offset the generated collision is built around: the real model's own placement (so the
## collision sits under the visible body + wheels), or zero for the procedural blockout.
func _collision_base_offset() -> Vector3:
	var mr := _find_model_root()
	if mr is Node3D:
		return (mr as Node3D).position
	return Vector3.ZERO

## Push the suspension settings onto the wheels that already exist, so they can be tuned from the
## inspector (or the bench) WITHOUT rebuilding the vehicle. Rebuilding drops the real model's wheel
## meshes and re-attaches them, which is both slow and visible; these values need none of that.
func _apply_wheel_tuning() -> void:
	for wheel in _wheels:
		wheel.suspension_stiffness = suspension_stiffness
		wheel.suspension_max_force = _wheel_max_force(wheel)
		wheel.damping_compression = suspension_damping_compression
		wheel.damping_relaxation = suspension_damping_relaxation
		wheel.wheel_roll_influence = wheel_roll_influence

## Pin the center of mass instead of letting the RigidBody auto-derive it from the collision shapes.
## Auto-COM follows the col_ volumes (a big cab box pulls it forward → the truck nose-dives); we want
## it balanced on the wheels regardless of how the collision was modeled. Default = the wheelbase
## centre (average wheel position) + center_of_mass_offset. Only the COLLISION shapes ever affect
## inertia/COM in Godot — the visual meshes never do — so this fully decouples handling from the body
## art. Run after the wheels exist (they come from _rebuild).
func _apply_center_of_mass() -> void:
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	var com := center_of_mass_offset
	if not _wheels.is_empty():
		var sum := Vector3.ZERO
		for w in _wheels:
			sum += (w as Node3D).position
		# Reference the RESTING HUB, not the mount. A VehicleWheel3D node is the TOP of the suspension
		# and the wheel hangs suspension_rest below it, so averaging the mounts puts the centre of mass
		# a whole rest length too high -- and centre-of-mass HEIGHT is what decides whether a vehicle
		# slides or tips in a hard turn. Subtracting it keeps the mass where the axles are, so raising
		# the mounts to fix ride height cannot silently make the vehicle roll over.
		com = sum / float(_wheels.size()) - Vector3.UP * suspension_rest + center_of_mass_offset
	center_of_mass = com

## Build collision from "col_*" meshes authored in the GLB (the artist shapes the volumes in Blender).
## Each becomes ONE convex shape — a moving VehicleBody3D needs convex, so a hollow bed is made of
## several convex pieces (col_bed_floor, col_bed_left, col_cab…), not one concave mesh (a single mesh's
## convex hull would fill the bed). Each piece is placed at its spot in the model and hidden in game
## (collision-only). Returns true if at least one was found → the parametric boxes are skipped.
func _build_model_collision() -> bool:
	var root := _find_model_root()
	if root == null:
		return false
	var found := false
	var bed_points := PackedVector3Array()  # the bed pieces' corners, in the vehicle's frame
	var bed_pieces: Array[AABB] = []  # each bed piece's box, in the vehicle's frame
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not _strip_lod(mi.name).begins_with("col_"):
			continue
		var col := CollisionShape3D.new()
		col.set_meta(GENERATED, true)
		col.shape = _hull_of(mi.mesh, false, Vector3.ONE)
		col.transform = global_transform.affine_inverse() * mi.global_transform
		col.set_meta(CHARPY_ZONE_META, _strip_lod(mi.name).trim_prefix("col_"))  # the zone a blow there damages
		add_child(col)
		mi.visible = false  # collision-only mesh: never rendered (hidden in the editor AND in game)
		found = true
		if _strip_lod(mi.name).begins_with("col_bed") and col.shape is ConvexPolygonShape3D:
			var piece := PackedVector3Array()
			for point in (col.shape as ConvexPolygonShape3D).points:
				piece.append(col.transform * point)
			bed_points.append_array(piece)
			bed_pieces.append(points_box(piece))
	_bed_box = points_box(bed_points)
	_bed_floor = bed_floor(bed_pieces)
	return found

## Each door (and bay hatch) its own collision, its mesh's convex hull, moved with the door as it swings
## (_set_door_angle): an open door stops what it meets instead of letting it through, and a blow on a
## door is a blow on that door's zone (Charpy), named after its door_id. A door mesh's scale is baked
## into its hull (a collision shape must not be scaled), so only its rotation and place follow the door.
func _build_door_collision() -> void:
	_door_shapes.clear()
	for id in door_ids():
		var door := _door_mesh(id)
		var mi := door as MeshInstance3D
		if mi == null and door != null:
			var meshes := door.find_children("*", "MeshInstance3D", true, false)
			mi = meshes[0] as MeshInstance3D if not meshes.is_empty() else null
		if mi == null or mi.mesh == null:
			continue
		var hull := _hull_of(mi.mesh, true, _relative_transform(mi).basis.get_scale())
		if hull == null or hull.points.is_empty():
			continue
		var col := CollisionShape3D.new()
		col.name = "DoorCollision_%s" % id
		col.set_meta(GENERATED, true)
		col.set_meta(CHARPY_ZONE_META, id)
		col.shape = hull
		add_child(col)
		_door_shapes[id] = [col, mi]
		_place_door_shape(id)
		col.set_meta(VehicleFrame.REST_META, col.transform)  # shut, as built: what bends it is written there


## The convex hull of [param mesh], [param scale] baked into its points (a collision shape must not be
## scaled), from _hull_cache when the mesh is an imported one. The shape may be shared: never edit it.
static func _hull_of(mesh: Mesh, simplify: bool, scale: Vector3) -> ConvexPolygonShape3D:
	var key := ""
	# Not in the editor: a model re-imported there keeps its path, and would keep its old hull.
	if mesh.resource_path != "" and not Engine.is_editor_hint():
		key = "%s|%s|%s" % [mesh.resource_path, simplify, scale]
		var cached: ConvexPolygonShape3D = _hull_cache.get(key)
		if cached != null:
			return cached
	var hull := mesh.create_convex_shape(true, simplify) as ConvexPolygonShape3D
	if hull == null:
		return null
	if scale != Vector3.ONE:
		var points := PackedVector3Array()
		for point in hull.points:
			points.append(point * scale)
		hull.points = points
	if key != "":
		_hull_cache[key] = hull
	return hull


## Put door [param id]'s collision where its mesh is now.
func _place_door_shape(id: String) -> void:
	var entry: Array = _door_shapes.get(id, [])
	if entry.is_empty() or not is_instance_valid(entry[0]) or not is_instance_valid(entry[1]):
		return
	var at := _relative_transform(entry[1] as Node3D)
	(entry[0] as CollisionShape3D).transform = Transform3D(at.basis.orthonormalized(), at.origin)


## [param node] in this vehicle's frame, by its parents' local transforms (exact far from the origin).
func _relative_transform(node: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != self:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


func _add_collision_box(box_size: Vector3, pos: Vector3) -> void:
	var shape := CollisionShape3D.new()
	shape.set_meta(GENERATED, true)
	shape.position = pos
	var box := BoxShape3D.new()
	box.size = box_size
	shape.shape = box
	add_child(shape)

## Build the cargo bay: an Area3D that detects bodies to absorb, plus a translucent box so
## the zone is visible and tunable (Cargo group).
func _build_cargo_area() -> void:
	var area := Area3D.new()
	area.name = "CargoBay"
	area.set_meta(GENERATED, true)
	area.add_to_group("vehicle_cargo")
	# PASSIVE zone (same rule as the seats): the bed never MONITORS. It is MONITORABLE-only, on the
	# dedicated vehicle-zone layer, so the player's AreaDetector reports when a walker steps in (for
	# the load weight) and crates are locked at DROP time instead of polled every frame. The zone
	# layer is off the interact ray's mask (layer 1) so it never eats the carry aim.
	area.collision_layer = Globals.VEHICLE_ZONE_LAYER
	area.collision_mask = 0
	area.monitoring = false
	area.monitorable = true
	var bay: AABB = _bay_box()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = bay.size
	col.shape = box
	col.position = bay.get_center()
	area.add_child(col)
	add_child(area)
	_cargo_area = area
	if debug_show_cargo_bay:
		var ghost := MeshInstance3D.new()
		ghost.set_meta(GENERATED, true)
		var ghost_mesh := BoxMesh.new()
		ghost_mesh.size = bay.size
		ghost.mesh = ghost_mesh
		ghost.position = bay.get_center()
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.2, 0.8, 1.0, 0.12)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ghost.material_override = mat
		add_child(ghost)

## First-person cab camera (the driver's eye). It sits on the driver seat's SitPoint — the same
## "eye point" convention F5 uses — so it follows the real model (not the blockout). Falls back to
## a blockout-derived spot if there is no driver seat. Inactive until you drive in cab view.
func _build_cameras() -> void:
	_cab_cam = Camera3D.new()
	_cab_cam.set_meta(GENERATED, true)
	add_child(_cab_cam)
	var seat := _driver_seat()
	if seat != null:
		# Eye = the driver SitPoint (Marker3D), in the vehicle's local space (seat is a direct child).
		var marker: Node3D = seat.sit_point
		if marker == null:
			marker = seat.get_node_or_null("SitPoint") as Node3D
		if marker != null:
			_cab_cam.transform = seat.transform * marker.transform
		else:
			_cab_cam.transform = seat.transform
	else:
		_cab_cam.position = Vector3(
			-body_width * 0.25,
			body_height * 0.5 + cab_height * 0.6,
			-(body_length * 0.5 - cab_length * 0.45))

## The driver seat (a VehicleSeat child with role DRIVER), or null.
func _driver_seat() -> VehicleSeat:
	for c in get_children():
		if c is VehicleSeat and (c as VehicleSeat).is_driver_seat():
			return c
	return null

## Flip the vehicle back onto its wheels (GDD anti-rollover): keep the heading, cancel pitch
## and roll, lift it a touch and zero the velocities so it settles upright.
func reset_upright() -> void:
	var up := _gravity_up  # the vehicle's real vertical (radial on a planet, world-up on the bench)
	# Only flip a genuinely tipped-over vehicle (more than ~60° from upright). If it is already
	# roughly upright, do nothing — otherwise spamming R keeps lifting it (+1 m each call) and
	# the truck flies away.
	if global_transform.basis.y.dot(up) > 0.5:
		return
	var forward := -global_transform.basis.z
	forward = (forward - up * forward.dot(up))  # flatten onto the horizontal plane
	if forward.length() < 0.01:
		forward = Vector3.FORWARD
	global_transform.basis = Basis.looking_at(forward.normalized(), up)
	global_position += up * 1.0
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO

## Load a crate the player just dropped while standing in this bed. Replaces the old per-frame
## bay polling: the bed no longer monitors, so the carrier (the single monitor that knows it is in
## the bed) hands the crate straight to the truck. Server-authoritative; ignores non-cargo bodies.
## Returns TRUE when the bed took it. The caller MUST honour a false: the drop path hands the item
## over and then forgets it, so a silent refusal here strands the crate — still mounted on the
## carrier, phantom and frozen, with nobody holding it any more.
func lock_dropped_cargo(body: Node) -> bool:
	if _locked_cargo.has(body):
		return true  # already aboard: the caller's job is done either way
	if not _may_lock(body):
		return false
	var pose: Variant = _bed_pose(body)
	if pose == null:
		return false  # no cell left: the load is let go, and locked where it comes to rest
	_lock_cargo(body as RigidBody3D, pose)
	return true


## Whether the bed may take [param body] as a load: a body a player could carry (is_loadable), not a
## vehicle, not a part bolted into a bay (part of the vehicle, not a load it is carrying).
func _may_lock(body: Node) -> bool:
	if body == null or body is Vehicle or not (body is RigidBody3D):
		return false
	if body is VehicleComponent and (body as VehicleComponent).is_fitted():
		return false
	return (body as RigidBody3D).mass > 0.0 and is_loadable(body)


## Whether [param body] may ride in a bed: only what a player could carry (playtest 2026-11-07: a whole
## rock, backed into, was taken in as a load). A carriable prop (group "carriable") that can be carried
## NOW: a rock only once cut down to carrying size (RockMining.can_be_carried).
static func is_loadable(body: Node) -> bool:
	if body == null or not body.is_in_group("carriable"):
		return false
	return not body.has_method("can_be_carried") or bool(body.call("can_be_carried"))

## Catch a carriable that FELL, bounced or was thrown into the bed (the carry-drop path only locks an
## item released BY HAND inside the zone). Every few frames, ask the PHYSICS ENGINE which prop bodies
## overlap the loading zone — by collision MASK (the prop layer), so it returns exactly the crates/rocks
## inside it, no world-wide group scan — and lock those that have come to REST. Same zone box as the
## hand-drop (the designer CargoLoadingZone, else the cargo bay); throttled, it only rescues free-fall.
func _scan_bay_for_settled_cargo() -> void:
	_bay_scan_tick += 1
	if _bay_scan_tick < BAY_SCAN_FRAMES:
		return
	_bay_scan_tick = 0
	var space := get_world_3d().direct_space_state
	if space == null:
		return
	var q := PhysicsShapeQueryParameters3D.new()
	q.collide_with_bodies = true
	q.collide_with_areas = false
	q.collision_mask = 1 << (Globals.LAYER_PROP - 1)  # props only (crates/rocks live on LAYER_PROP)
	var bay: AABB = _bay_box()
	bay.size.y += BAY_PILE_HEADROOM_M  # and what lies on top of the load
	var box := BoxShape3D.new()
	box.size = bay.size
	q.shape = box
	q.transform = global_transform.translated_local(bay.get_center())
	_bay_loose.clear()
	var still: Dictionary = {}
	# A full bed holds sixteen crates: room for them and for what is thrown on top (16 hid the rest).
	_bay_hits.max_intersections = 64  # a resize to the same size: free after the first scan
	var count: int = _bay_hits.get_intersection_count() if space.intersect_shape_into(q, _bay_hits) else 0
	for i in count:
		var body = _bay_hits.get_collider(i)
		if not (body is RigidBody3D) or _locked_cargo.has(body):
			continue
		var rb := body as RigidBody3D
		if rb.mass <= 0.0 or rb.get_parent() is Player:
			continue  # carried items ride under a Player — not free cargo, don't absorb them
		_bay_loose.append(rb)
		# A LOOSE part is ordinary cargo — hauling a spare motor is the point of the feature. Only a
		# FITTED one is refused: two of the hatches sit inside the loading zone, so the engines
		# bolted into them overlap this query and would otherwise be absorbed as a load.
		if rb is VehicleComponent and (rb as VehicleComponent).is_fitted():
			continue
		# At rest ON THE TRUCK (its speed against the bed under it, so a load settles on a truck that
		# rolls too), several scans in a row: locked where it lies. Physics set it down -- on the floor,
		# against a board, on top of the others -- so it is inside nothing; moved to a cell of the grid
		# instead, it had none when the bed was full and stayed loose for good, shaken at every start
		# (playtest 2026-11-10).
		var bed_velocity: Vector3 = linear_velocity + angular_velocity.cross(rb.global_position - global_position)
		var at_rest: bool = (rb.linear_velocity - bed_velocity).length() <= cargo_settle_speed
		if at_rest and rb.angular_velocity.length() <= BAY_STILL_SPIN:
			still[rb] = int(_bay_still.get(rb, 0)) + 1
			if int(still[rb]) >= BAY_STILL_SCANS and lock_resting_cargo(rb):
				still.erase(rb)
	_bay_still = still  # a load that moved, or left, starts again


## Lock [param body] where it came to rest in the bed (the scan's, once physics has set it down): it
## keeps its place and its turn, and rides the truck from there. The same loads as lock_dropped_cargo.
func lock_resting_cargo(body: Node) -> bool:
	if _locked_cargo.has(body):
		return true
	if not _may_lock(body):
		return false
	_lock_cargo(body as RigidBody3D, global_transform.affine_inverse() * (body as Node3D).global_transform)
	return true

## True when a world point is inside the bed (where a dropped item is allowed to stick): the same box
## the settled loads and the walkers are counted in (_bay_box). The point is where the carry placement
## ray put the item, so loading is decided by where you aim -- the way a part finds its hatch.
func is_point_in_loading_zone(world_point: Vector3) -> bool:
	return _bay_box().has_point(to_local(world_point))


## The bed, in the vehicle's frame: the box around the model's own bed collision (col_bed, col_bed_left,
## col_bed_rear...), raised by bed_headroom_m above the side boards. One truth, the model, instead of
## boxes placed and kept in step by hand; a model without bed pieces (a blockout) uses cargo_bay_size /
## cargo_bay_offset.
func _bay_box() -> AABB:
	return bay_box(_bed_box, bed_headroom_m, cargo_bay_size, cargo_bay_offset)


## See _bay_box. Static and pure: tested without a vehicle.
static func bay_box(bed: AABB, headroom: float, fallback_size: Vector3, fallback_centre: Vector3) -> AABB:
	if bed.has_volume():
		return AABB(bed.position, bed.size + Vector3(0.0, maxf(headroom, 0.0), 0.0))
	return AABB(fallback_centre - fallback_size * 0.5, fallback_size)


## The box around [param points] (an empty AABB for none). Static and pure.
static func points_box(points: PackedVector3Array) -> AABB:
	if points.is_empty():
		return AABB()
	var box := AABB(points[0], Vector3.ZERO)
	for point in points:
		box = box.expand(point)
	return box

## A player walked into the bed on foot: count them in the load (and let them ride). Seated players
## are handled by _occupant_mass, so they are skipped in get_bed_mass — no double-count.
func add_bed_player(player: Node) -> void:
	if player == null or _bed_players.has(player):
		return
	_bed_players[player] = true
	_refresh_mass()

## A player left the bed (walked out, or sat down / was removed): drop them from the bed load.
func remove_bed_player(player: Node) -> void:
	if not _bed_players.has(player):
		return
	_bed_players.erase(player)
	_refresh_mass()

## Live weight (kg) of the on-foot players standing in the bed. Computed each call so a player who
## sat down (now in _occupant_mass) or vanished is skipped without needing an exit event.
func get_bed_mass() -> float:
	var total := 0.0
	for player in _bed_players:
		if is_instance_valid(player) and player._seat_vehicle_uuid == "":
			total += _player_mass(player) + _carried_mass(player)  # the walker AND what they hold
	return total

## Mass (kg) of the prop a bed walker carries in their hands (a carriable with a real mass, e.g. a
## mining rock), so a porter standing in the bed adds their load too. 0 when hands are empty.
func _carried_mass(player: Node) -> float:
	if not ("hands_item" in player):
		return 0.0
	var item = player.hands_item
	if is_instance_valid(item) and item is RigidBody3D:
		return maxf(0.0, (item as RigidBody3D).mass)
	return 0.0

## Lock a settled body into the bed: freeze it, drop its collision, ride rigidly with the
## truck, and fold its mass into the vehicle. Same idea as carried props (#124).
func _lock_cargo(body: RigidBody3D, pose: Transform3D) -> void:
	_locked_cargo[body] = body.mass
	body.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	body.freeze = true
	# Keep the crate's collision LAYER (so the carry ray can still target it for retrieval); just
	# stop the truck body and the crate from fighting each other where they overlap in the bed.
	add_collision_exception_with(body)
	# Into the bed through the prop's own reparent path. (A raw reparent() used to make the prop vanish
	# in-game: any exit from the tree counted as a despawn. Only a real free does now — see
	# PropSync._notification.)
	if body.has_method("server_parent_change"):
		body.server_parent_change(self)
	else:
		body.reparent(self)
	# Into its cell of the bed, on the floor (_bed_pose): it was frozen at hand height and askew, THEN
	# replicate that pose.
	body.global_transform = global_transform * pose
	_locked_cargo_local[body] = body.transform  # rest pose, re-asserted each frame so it rides rigidly
	if body.has_method("send_properties_to_client"):
		body.send_properties_to_client(str(uuid))
	_refresh_mass()

## The bed floor between the boards, from the model's bed pieces (vehicle frame): the piece with the
## LOWEST top is the floor (the boards all rise above it), and each board trims the side of it that it
## stands on -- a board long along Z is a side board, one long along X the front or the rear. Its top
## (end.y) is where loads rest, its X/Z the room they fit in. An empty AABB for no pieces. Static and pure.
static func bed_floor(pieces: Array[AABB]) -> AABB:
	if pieces.is_empty():
		return AABB()
	var floor_box: AABB = pieces[0]
	for piece in pieces:
		if piece.end.y < floor_box.end.y:
			floor_box = piece
	var lo := floor_box.position
	var hi := floor_box.end
	var mid := floor_box.get_center()
	for board in pieces:
		if board == floor_box:
			continue
		var axis: int = Vector3.AXIS_X if board.size.x < board.size.z else Vector3.AXIS_Z
		if board.get_center()[axis] < mid[axis]:
			lo[axis] = clampf(board.end[axis], lo[axis], mid[axis])
		else:
			hi[axis] = clampf(board.position[axis], mid[axis], hi[axis])
	return AABB(lo, hi - lo)

## Where [param body] goes in the bed (its pose in the vehicle's frame), or null when the bed is full.
## The bed holds one layer of loads on a grid (playtest 2026-11-10: crates landed askew, overlapping or
## inside each other): a crate stands upright, square to the bed (its heading snapped to a quarter turn),
## in the free cell nearest where it was aimed, its underside on the floor. A rock piece keeps its turn
## but takes a free cell of its own size the same way, never inside another load (playtest 2026-11-10).
## Uses the real collision AABB, so it works for any pivot (a cut ore piece keeps the original rock's
## off-centre pivot) and any size.
func _bed_pose(body: Node3D) -> Variant:
	var pose: Transform3D = global_transform.affine_inverse() * body.global_transform
	var room := AABB(cargo_bay_offset - cargo_bay_size * 0.5, cargo_bay_size)
	if _bed_floor.has_volume():
		room = _bed_floor
	if is_boxy(body):
		pose.basis = square_basis(pose.basis)
		# Long side along the bed's long side: every crate the same way, so they pack.
		var footprint := _collision_aabb(body, pose).size
		if (footprint.x > footprint.z) != (room.size.x > room.size.z):
			pose.basis = Basis(Vector3.UP, PI * 0.5) * pose.basis
	var bounds := _collision_aabb(body, pose)
	if bounds.size == Vector3.ZERO:
		return pose  # no collision shape found: leave it where it is
	var taken: Array[AABB] = _bed_obstacles(body)
	var centre := bounds.get_center()
	var cell: Variant = bed_slot(room, Vector2(bounds.size.x, bounds.size.z), Vector2(centre.x, centre.z), taken)
	if cell == null:
		return null
	pose.origin += Vector3((cell as Vector2).x - centre.x, _bed_floor_local_y() - bounds.position.y,
			(cell as Vector2).y - centre.z)
	return pose


## What stands in the bed besides [param body], as boxes in the vehicle's frame: no load is set down
## into any of them. Not only the loads locked here (playtest 2026-11-10: a rock was given a cell the
## grid thought free, inside something, and the physics threw everything about): every body riding the
## vehicle (a load that came back with it from a restart is its child before the bed counts it), the
## players standing in the bed -- a load under their feet throws them and the truck -- and what lies
## loose in it, not at rest yet (_bay_loose, from the last scan).
func _bed_obstacles(body: Node3D) -> Array[AABB]:
	var out: Array[AABB] = []
	var into: Transform3D = global_transform.affine_inverse()
	for child in get_children():
		if child == body or not (child is RigidBody3D):
			continue
		if child is VehicleComponent and (child as VehicleComponent).is_fitted():
			continue  # bolted in a bay under the floor: not in the bed
		out.append(_collision_aabb(child, _locked_cargo_local.get(child, (child as Node3D).transform)))
	for player in _bed_players:
		if is_instance_valid(player) and player is Node3D:
			out.append(_collision_aabb(player, into * (player as Node3D).global_transform))
	for loose in _bay_loose:
		if is_instance_valid(loose) and loose != body and loose.get_parent() != self:
			out.append(_collision_aabb(loose, into * loose.global_transform))
	return out.filter(func(box: AABB) -> bool: return box.size != Vector3.ZERO)


## Whether [param body] is a box (a crate: every collision shape of it a BoxShape3D), which the bed
## squares to itself; a rock piece keeps the turn it was dropped with (both take a cell of the grid).
static func is_boxy(body: Node) -> bool:
	var found := false
	for child in body.get_children():
		if child is CollisionShape3D:
			if not ((child as CollisionShape3D).shape is BoxShape3D):
				return false
			found = true
	return found


## [param basis] (a load's, in the vehicle's frame) stood upright and turned to the nearest quarter turn
## of the vehicle: square to the bed. Static and pure.
static func square_basis(basis: Basis) -> Basis:
	var heading := basis.z
	heading.y = 0.0
	var yaw := atan2(heading.x, heading.z) if heading.length() > 0.001 else 0.0
	return Basis(Vector3.UP, snappedf(yaw, PI * 0.5))


## The centre (x, z) of the bed cell for a load of [param size] (x, z): the grid of such cells laid over
## [param room] (as many as fit, BED_GRID_SQUEEZE_M allowed, centred, at most BED_GRID_GAP_M apart; one
## cell in the middle of an axis the load is wider than),
## its free cells (overlapping none of [param taken]), the one nearest [param aim]. Null when none is
## free: the bed is full. Static and pure.
static func bed_slot(room: AABB, size: Vector2, aim: Vector2, taken: Array[AABB]) -> Variant:
	var best: Variant = null
	var best_d := INF
	for x in _grid_centres(room.position.x, room.size.x, size.x):
		for z in _grid_centres(room.position.z, room.size.z, size.y):
			var cell := Rect2(x - size.x * 0.5, z - size.y * 0.5, size.x, size.y).grow(-BED_GRID_SLACK_M)
			var free := true
			for other in taken:
				if cell.intersects(Rect2(other.position.x, other.position.z, other.size.x, other.size.z)):
					free = false
					break
			var d := Vector2(x, z).distance_squared_to(aim)
			if free and d < best_d:
				best_d = d
				best = Vector2(x, z)
	return best


## Centres of the cells of [param cell] wide along a span from [param start], [param length] long.
static func _grid_centres(start: float, length: float, cell: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var count := clampi(floori((length + BED_GRID_SQUEEZE_M) / cell), 1, BED_GRID_MAX_CELLS) if cell > 0.0 else 1
	var gap := 0.0
	if count > 1:
		gap = minf((length - count * cell) / (count - 1), BED_GRID_GAP_M)  # below 0: squeezed
	var used := count * cell + (count - 1) * gap
	var first := start + (length - used) * 0.5 + cell * 0.5
	for i in count:
		out.append(first + i * (cell + gap))
	return out

## Local Y of the bed floor's top surface (where cargo rests): the model's own bed floor collision, or
## the generated floor box for a blockout. (The blockout's height on a real model sank every load into
## the floor by the gap between the two.)
func _bed_floor_local_y() -> float:
	if _bed_floor.has_volume():
		return _bed_floor.end.y
	return body_height * 0.5 + BED_WALL_THICKNESS

## AABB of a body's OWN collision shapes, expressed in `frame_from_body`: pass IDENTITY for
## body-local, or this vehicle's (global⁻¹ × body.global) for vehicle-local. The maths lives in
## Globals (the carry placement needs the same footprint); this stays as the vehicle-side name.
func _collision_aabb(body: Node3D, frame_from_body: Transform3D) -> AABB:
	return Globals.collision_aabb(body, frame_from_body)

# ------------------------------------------------------------------------------
# Cargo debug envelope (Settings > General > Cargo debug). Dev aid only, off by default.
# ------------------------------------------------------------------------------
## React live to the Settings toggle: draw or clear the green envelopes without a restart.
func _on_cargo_debug_changed(on: bool) -> void:
	_cargo_debug = on
	if on:
		_refresh_cargo_debug()
	else:
		for body in _cargo_debug_markers.keys():
			if is_instance_valid(_cargo_debug_markers[body]):
				_cargo_debug_markers[body].queue_free()
		_cargo_debug_markers.clear()

## Keep one green envelope per REALLY-locked cargo. A locked crate is reparented under the vehicle
## (server and client), so the body's direct RigidBody3D children ARE the stuck cargo — an item just
## resting loose in the bed stays a child of the world, so it gets no envelope (that is the point).
func _refresh_cargo_debug() -> void:
	var stuck := {}
	for child in get_children():
		if child is RigidBody3D:
			stuck[child] = true
			if not _cargo_debug_markers.has(child):
				_cargo_debug_markers[child] = _make_cargo_marker(child)
	for body in _cargo_debug_markers.keys():
		if not stuck.has(body) or not is_instance_valid(body):
			if is_instance_valid(_cargo_debug_markers[body]):
				_cargo_debug_markers[body].queue_free()
			_cargo_debug_markers.erase(body)

## Build a translucent green box matching the body's collision bounds, parented to it so it rides.
func _make_cargo_marker(body: Node3D) -> MeshInstance3D:
	var bounds := _body_local_aabb(body)
	var marker := MeshInstance3D.new()
	marker.set_meta(GENERATED, true)
	marker.add_to_group(Globals.GROUP_DEBUG_OVERLAY)  # a photo (F7) must not show the envelope
	var box := BoxMesh.new()
	box.size = bounds.size + Vector3.ONE * 0.05  # a hair bigger so it reads as a wrap, not z-fight
	marker.mesh = box
	marker.position = bounds.get_center()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.0, 1.0, 0.0, 0.25)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	marker.material_override = mat
	body.add_child(marker)
	return marker

## A body's collision AABB in its OWN local frame (for the debug envelope mesh).
func _body_local_aabb(body: Node3D) -> AABB:
	return _collision_aabb(body, Transform3D.IDENTITY)

## Release a crate from the bed back into the world / a player's hands (carry retrieval): stop
## ignoring it and drop it from the load. The caller (the carry pickup) then takes ownership.
func release_cargo(body: Node) -> void:
	if not _locked_cargo.has(body):
		return
	var gone := AABB()
	if body is Node3D and _locked_cargo_local.has(body):
		gone = _collision_aabb(body, _locked_cargo_local[body])
	remove_collision_exception_with(body)
	_locked_cargo.erase(body)
	_locked_cargo_local.erase(body)
	_refresh_mass()
	# What lay on it falls: back to physics, which sets it down again, and the bed locks it where it
	# rests (lock_resting_cargo). Left locked, it hung in the air over the gap.
	if not gone.has_volume():
		return
	for other in _locked_cargo.keys():
		if not is_instance_valid(other) or not _locked_cargo_local.has(other):
			continue
		if rests_on(_collision_aabb(other, _locked_cargo_local[other]), gone):
			_spill_cargo(other)


## Whether a load of box [param upper] lies on the one of box [param lower] (both in the vehicle's
## frame): over it -- their footprints really overlap, which two neighbours of the grid do not -- and
## higher, its underside RESTS_ON_RISE_M above the other's. Static and pure.
static func rests_on(upper: AABB, lower: AABB) -> bool:
	if upper.position.y < lower.position.y + RESTS_ON_RISE_M:
		return false
	return Rect2(upper.position.x, upper.position.z, upper.size.x, upper.size.z).grow(-BED_GRID_SLACK_M).intersects(
			Rect2(lower.position.x, lower.position.z, lower.size.x, lower.size.z))

## Server: hold every locked crate at its rest LOCAL pose each physics frame, so it rides the truck
## rigidly (a KINEMATIC child can drift relative to a moving parent body). Keeps the replicated local
## position constant -> clients stay perfectly stuck. Skips a crate that vanished (freed elsewhere).
func _pin_locked_cargo() -> void:
	for body in _locked_cargo_local.keys():
		if is_instance_valid(body):
			(body as Node3D).transform = _locked_cargo_local[body]
		else:
			_locked_cargo_local.erase(body)

## Spill the whole load when the vehicle tips past cargo_unlock_tilt_deg (GDD: the bed lock
## releases on a rollover). Each piece becomes a free dynamic prop again, back in the world.
func _check_rollover_unlock() -> void:
	if _locked_cargo.is_empty() or cargo_unlock_tilt_deg <= 0.0:
		return
	# Tilt is measured against the vehicle's OWN gravity-up, not world Y (see _gravity_up): a truck
	# resting flat on a planet must read as fully upright (dot ~ 1), whatever its world orientation.
	if global_transform.basis.y.dot(_gravity_up) > cos(deg_to_rad(cargo_unlock_tilt_deg)):
		return  # still upright enough
	for body in _locked_cargo.keys():
		_spill_cargo(body)

## Drop one locked piece back into the world (un-freeze, reparent, replicate) — no new carrier.
func _spill_cargo(body: Node) -> void:
	if not _locked_cargo.has(body):
		return  # spilled already: taking a load frees what lay on it, and a rollover goes through them all
	release_cargo(body)  # remove from the load + stop ignoring it
	CharpyBlame.note(body, pilot_uuid)  # what the spilled load breaks is the driver's (ARES Infra's fines)
	_release_to_world(body)


## Hand [param body] (a piece of the load, a part out of its bay) back to the world we stand in, loose and
## dynamic: un-frozen, not carried, reparented to our parent and replicated there.
func _release_to_world(body: Node) -> void:
	if body is RigidBody3D:
		(body as RigidBody3D).freeze = false
	if body.has_method("set_carried"):
		body.set_carried(false)
	var world: Node = get_parent()
	if body.has_method("server_parent_change"):
		body.server_parent_change(world)
		if body.has_method("send_properties_to_client"):
			body.send_properties_to_client(str(world.uuid) if "uuid" in world else "")
	elif body is Node3D:
		(body as Node3D).reparent(world)

func _refresh_mass() -> void:
	# A replica is TOLD its mass; recomputing here would fight the replicated value, and writing
	# `mass` on a RigidBody3D wakes it (see client_channel_data_update), so it would also stop the
	# truck ever sleeping.
	if _is_networked() and not GameOrchestrator.is_server():
		return
	# Components count as part of the VEHICLE, not of its payload: putting them through
	# get_cargo_mass() would eat the load limiter's budget and could immobilise a truck for being
	# overloaded by its own engines.
	mass = _empty_mass + bays.total_mass() + get_cargo_mass()

## Body mass (kg) of a seated player, added to the truck's weight while they ride.
func _player_mass(player: Node) -> float:
	return float(player.mass) if "mass" in player else 75.0

## Total PAYLOAD (kg) the truck is carrying = bed cargo + seated players. This is what the load
## limiter (max_payload / OVERLOADED) checks and what the dashboard "Load" shows. On the client
## replica the bed isn't simulated, so use the value replicated from the server.
func get_cargo_mass() -> float:
	if _is_networked() and not GameOrchestrator.is_server():
		return _net_cargo_mass
	var total := _occupant_mass + get_bed_mass()
	for body in _locked_cargo:
		total += _locked_cargo[body]
	return total

## True when the cargo exceeds the max payload (GDD load limiter).
func is_overloaded() -> bool:
	return get_cargo_mass() > max_payload

## How many times the battery's draw is taken: overload_drain_factor overloaded, else 1.
func drain_strain() -> float:
	return overload_drain_factor if is_overloaded() else 1.0

## True when the cargo is so far over the limit that the vehicle can no longer move (GDD).
func is_immobilized() -> bool:
	return get_cargo_mass() > max_payload * overload_immobilize

## Server: the pilot toggles the hand brake (long press at low speed, relayed as an action).
func toggle_handbrake() -> void:
	set_handbrake(not _handbrake)

## Server: set the hand brake. Single write point, so its sound fires whichever way it moves — the
## key, or the automatic release when the driver accelerates (see _apply_drive). The state is already
## replicated, so each client plays the click on its side (see client_channel_data_update).
func set_handbrake(on: bool) -> void:
	if _handbrake == on:
		return
	_handbrake = on
	_play_handbrake_sfx(on)  # bench: honk here (a game server is muted; its clients play it)

## The hand brake click, pulled or released.
func _play_handbrake_sfx(on: bool) -> void:
	if on:
		_play_sfx(sfx_handbrake_on, sfx_handbrake_on_db, sfx_handbrake_on_falloff,
				sfx_handbrake_on_distance, sfx_handbrake_on_attenuation)
	else:
		_play_sfx(sfx_handbrake_off, sfx_handbrake_off_db, sfx_handbrake_off_falloff,
				sfx_handbrake_off_distance, sfx_handbrake_off_attenuation)

## True when the hand brake is engaged — server state, or the replicated one on a client (HUD).
func is_handbraked() -> bool:
	if _is_networked() and not GameOrchestrator.is_server():
		return _net_handbrake
	return _handbrake

func _build_body_visual() -> void:
	var body := CSGCombiner3D.new()
	body.name = "BlockoutVisual"
	body.set_meta(GENERATED, true)
	body.use_collision = false
	add_child(body)

	var paint := _solid_material(Color(0.90, 0.45, 0.10))  # truck orange
	var top: float = body_height * 0.5  # chassis top surface (local Y)

	# Chassis slab (origin at its center).
	_add_box(body, Vector3(body_width, body_height, body_length), Vector3.ZERO, paint)

	# Cab-over: a tall, flat-faced cab at the very front (-Z), full width, over the front axle.
	_add_box(body, Vector3(body_width, cab_height, cab_length),
		Vector3(0.0, top + cab_height * 0.5, -(body_length - cab_length) * 0.5), paint)

	# Open bed behind the cab: a floor + four low side walls (loadable by hand, GDD 6.1).
	var bed_len: float = body_length - cab_length
	var bed_z: float = (body_length - bed_len) * 0.5
	var wall: float = BED_WALL_THICKNESS
	_add_box(body, Vector3(body_width, wall, bed_len), Vector3(0.0, top + wall * 0.5, bed_z), paint)  # floor
	_add_box(body, Vector3(wall, bed_wall_height, bed_len),
		Vector3(body_width * 0.5 - wall * 0.5, top + bed_wall_height * 0.5, bed_z), paint)  # right wall
	_add_box(body, Vector3(wall, bed_wall_height, bed_len),
		Vector3(-(body_width * 0.5 - wall * 0.5), top + bed_wall_height * 0.5, bed_z), paint)  # left wall
	_add_box(body, Vector3(body_width, bed_wall_height, wall),
		Vector3(0.0, top + bed_wall_height * 0.5, bed_z - bed_len * 0.5 + wall * 0.5), paint)  # front wall
	_add_box(body, Vector3(body_width, bed_wall_height, wall),
		Vector3(0.0, top + bed_wall_height * 0.5, bed_z + bed_len * 0.5 - wall * 0.5), paint)  # tailgate

	# Cabin cutout: a subtraction box INSIDE this combiner so it actually carves the body.
	var cut := CSGBox3D.new()
	cut.operation = CSGShape3D.OPERATION_SUBTRACTION
	cut.size = cab_cutout_size
	cut.position = cab_cutout_offset
	body.add_child(cut)

func _add_box(parent: Node, box_size: Vector3, pos: Vector3, mat: Material) -> void:
	var b := CSGBox3D.new()
	b.size = box_size
	b.position = pos
	b.material = mat
	parent.add_child(b)

func _build_wheels() -> void:
	# The wheel NODE is the TOP suspension mount: VehicleWheel3D makes the wheel hang below it by
	# ~suspension_rest and places the visual automatically. Mount it near the chassis center, else
	# it spawns penetrating the ground -> the body is launched into the air.
	var real := _real_wheel_data()
	if real.is_empty():
		# Procedural blockout: 4 wheels from dimensions, with CSG tire visuals. Front = steering.
		var hub_y: float = 0.0
		var half_track: float = track_width * 0.5
		var half_base: float = wheelbase * 0.5
		var layout := {
			"WheelFL": [Vector3(half_track, hub_y, -half_base), true],
			"WheelFR": [Vector3(-half_track, hub_y, -half_base), true],
			"WheelRL": [Vector3(half_track, hub_y, half_base), false],
			"WheelRR": [Vector3(-half_track, hub_y, half_base), false],
		}
		for wheel_name in layout:
			_make_wheel(wheel_name, layout[wheel_name][0], bool(layout[wheel_name][1]), true)
		return
	# Real model: one physics wheel per GLB wheel mesh, with NO CSG tire (the GLB mesh is reparented
	# under it at runtime by _attach_real_wheel_meshes).
	#
	# The mount goes suspension_rest ABOVE the mesh, not on it. VehicleWheel3D treats its node as the
	# TOP of the suspension and hangs the wheel that far below, so mounting straight on the modelled
	# hub parks the wheel a whole rest length too low — the body then floats by exactly that, and the
	# reparented visual goes with it. Lifting the mount lands the resting wheel where the artist put
	# it, with the full travel still available above it.
	for w in real:
		var mount: Vector3 = (w["pos"] as Vector3) + Vector3.UP * suspension_rest
		_make_wheel(str(w["name"]), mount, bool(w["is_front"]), debug_show_physics_wheels)

## Create one VehicleWheel3D (the shared per-wheel setup, DRY for both blockout and real wheels).
## with_csg_tire adds the procedural cylinder visual (blockout only). Returns the wheel.
func _make_wheel(wheel_name: String, pos: Vector3, is_front: bool, with_csg_tire: bool) -> VehicleWheel3D:
	var wheel := VehicleWheel3D.new()
	wheel.name = wheel_name
	wheel.set_meta(GENERATED, true)
	wheel.position = pos
	wheel.set_meta(WHEEL_MOUNT_META, wheel.transform)  # restored at every tree entry (_enter_tree)
	wheel.use_as_steering = is_front
	var traction := true
	match drive_mode:
		DriveMode.FRONT:
			traction = is_front
		DriveMode.REAR:
			traction = not is_front
		DriveMode.ALL:
			traction = true
	wheel.use_as_traction = traction
	wheel.wheel_radius = wheel_radius
	wheel.wheel_rest_length = suspension_rest
	wheel.suspension_stiffness = suspension_stiffness
	wheel.suspension_max_force = _wheel_max_force(wheel)  # a wheel rebuilt torn stays torn
	wheel.damping_compression = suspension_damping_compression
	wheel.damping_relaxation = suspension_damping_relaxation
	wheel.wheel_roll_influence = wheel_roll_influence
	wheel.wheel_friction_slip = wheel_friction_slip_default
	add_child(wheel)
	_wheels.append(wheel)
	if with_csg_tire:
		# Tire visual: a cylinder whose axis is along X (the axle).
		var tire := CSGCylinder3D.new()
		tire.radius = wheel_radius
		tire.height = wheel_width
		tire.sides = 20
		tire.rotation = Vector3(0.0, 0.0, PI * 0.5)
		var tire_color := Color(0.12, 0.12, 0.13)
		if debug_color_driven_wheels and traction:
			tire_color = Color(0.1, 0.8, 0.2)  # green = powered wheel
		var mat: StandardMaterial3D = _solid_material(tire_color)
		if _has_real_model():
			# Overlaid on the model's own wheel: it must read as a MARKER, not as a second tyre, or
			# you cannot tell which of the two you are looking at.
			mat.albedo_color = Color(1.0, 0.0, 1.0, 0.35)
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		tire.material = mat
		wheel.add_child(tire)
	return wheel

func _solid_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	return mat

# ------------------------------------------------------------------------------
# Real 3D model (Blender GLB) drop-ins — wheels, steering wheel, doors. All OPTIONAL:
# every function below no-ops when the vehicle uses the procedural blockout.
# ------------------------------------------------------------------------------
## True when a real model is plugged in (a child in group "vehicle_model", or wheel meshes named
## like a wheel). Switches the procedural blockout visual off in _rebuild().
func _has_real_model() -> bool:
	if _find_model_root() != null:
		return true
	return not _real_wheel_data().is_empty()

## The instanced GLB root (designer puts it in group "vehicle_model"), or null. Filtered to our own
## descendants so two vehicles never see each other's model.
func _find_model_root() -> Node:
	if not is_inside_tree():
		return null
	for n in get_tree().get_nodes_in_group(MODEL_GROUP):
		if n is Node3D and is_ancestor_of(n):
			return n
	return null

## Strip a trailing "_LODn" so part discovery is LOD-agnostic; returns the name lowercased.
func _strip_lod(node_name: String) -> String:
	var low := node_name.to_lower()
	var i := low.rfind("_lod")
	if i != -1 and low.length() >= i + 5 and low[i + 4].is_valid_int():
		return low.substr(0, i)
	return low

## Find wheel meshes in the model and classify each front (steering) or not. Returns an array of
## {name, node, pos (local to the vehicle), is_front}. Empty when there is no real model. Convention:
## a wheel node's name contains "wheel"; "front"/"_f" in the name = front axle, else the axle with
## the smallest local Z steers.
func _real_wheel_data() -> Array:
	var root := _find_model_root()
	if root == null:
		return []
	var found: Array = []
	var seen := {}  # stripped name -> true, so LOD siblings count once
	# 1) Preferred: nodes explicitly marked VehicleWheel3D in the model (common vehicle import
	# setup). They sit under the model so the physics ignores them — we re-create a direct-child
	# wheel at their place and reparent their visual mesh. The volant ("steering") is NOT a wheel.
	for n in root.find_children("*", "VehicleWheel3D", true, false):
		var b := _strip_lod(n.name)
		if "steering" in b or seen.has(b):
			continue
		seen[b] = true
		found.append(_wheel_entry(n, _first_mesh_child(n), b))
	# 2) Else: plain meshes named "*wheel*" (the "dumb model" convention).
	if found.is_empty():
		for n in root.find_children("*", "MeshInstance3D", true, false):
			var b := _strip_lod(n.name)
			if not ("wheel" in b) or ("steering" in b) or seen.has(b):
				continue
			seen[b] = true
			found.append(_wheel_entry(n, n, b))
	_classify_front(found)
	return found

## Build one wheel entry: anchor = the node giving the wheel POSITION, visual = the mesh to reparent
## under the physics wheel, base = the LOD-stripped lowercased name.
func _wheel_entry(anchor: Node, visual: Node, base: String) -> Dictionary:
	var pos: Vector3 = (global_transform.affine_inverse() * (anchor as Node3D).global_transform).origin
	var is_front := ("front" in base) or ("_f_" in base) or base.ends_with("_f") or base.begins_with("front")
	return {"name": String(anchor.name), "visual": visual, "pos": pos, "is_front": is_front}

## First MeshInstance3D child of a node (the visual of a VehicleWheel3D marker), or the node itself.
func _first_mesh_child(n: Node) -> Node3D:
	for c in n.get_children():
		if c is MeshInstance3D:
			return c
	return n as Node3D

## When no wheel is named front/rear, the axle nearest the cab (smallest local Z) is the steering one.
func _classify_front(found: Array) -> void:
	var any_front := false
	for w in found:
		if w["is_front"]:
			any_front = true
	if any_front or found.is_empty():
		return
	var min_z: float = INF
	for w in found:
		min_z = minf(min_z, (w["pos"] as Vector3).z)
	for w in found:
		w["is_front"] = absf((w["pos"] as Vector3).z - min_z) < 0.5

## The physics wheel whose local position is closest to pos (match a GLB mesh to its wheel).
func _wheel_at(pos: Vector3) -> VehicleWheel3D:
	var best: VehicleWheel3D = null
	var best_d: float = INF
	for wheel in _wheels:
		var d: float = wheel.position.distance_to(pos)
		if d < best_d:
			best_d = d
			best = wheel
	return best

## Runtime: reparent each GLB wheel mesh under its physics wheel so it rides suspension/steer/spin.
## Records each mesh's original parent + transform so _detach can restore it before a rebuild.
func _attach_real_wheel_meshes() -> void:
	if Engine.is_editor_hint():
		return
	for w in _real_wheel_data():
		var mesh := w["visual"] as Node3D
		var wheel := _wheel_at(w["pos"])
		if mesh == null or wheel == null:
			continue
		_real_wheel_rest[mesh] = [mesh.get_parent(), mesh.transform]
		mesh.reparent(wheel)
		mesh.position = Vector3.ZERO  # the wheel node is the hub; the mesh sits on it
		_real_wheel_meshes.append(mesh)

## Runtime: put the GLB wheel meshes back under the model (saved transform) BEFORE a rebuild frees
## the physics wheels — otherwise the designer's meshes would be orphaned/freed by the sweep.
func _detach_real_wheel_meshes() -> void:
	if Engine.is_editor_hint():
		return
	for mesh in _real_wheel_meshes:
		if not is_instance_valid(mesh):
			continue
		var rest = _real_wheel_rest.get(mesh)
		if rest == null:
			continue
		var parent := rest[0] as Node
		if is_instance_valid(parent):
			mesh.reparent(parent)
			mesh.transform = rest[1]
	_real_wheel_meshes.clear()
	_real_wheel_rest.clear()

## Spin a wheel's visual child about its axle. The blockout CSG tire spins about local UP (it was
## rotated 90° about Z); a real GLB wheel spins about real_wheel_spin_axis. One helper for both.
func _spin_wheel_visual(wheel: VehicleWheel3D, angle: float) -> void:
	var visual: Node3D = _wheel_visual(wheel)
	if visual == null:
		return
	var axis: Vector3 = Vector3.UP if visual is CSGCylinder3D else real_wheel_spin_axis.normalized()
	visual.rotate_object_local(axis, angle)


## The mesh that stands for this wheel on screen: the model's own wheel when one was reparented under
## it, else the blockout's CSG tyre.
##
## NEVER get_child(0). With the physics-wheel debug overlay on, the marker is added first and would be
## taken for the visual — the marker would then be spun and dropped while the real wheel sat still,
## which is exactly the confusion the overlay exists to remove.
func _wheel_visual(wheel: VehicleWheel3D) -> Node3D:
	var marker: Node3D = null
	for c in wheel.get_children():
		if c is CSGCylinder3D:
			marker = c as Node3D
		elif c is Node3D:
			return c as Node3D
	return marker


## SERVER: each wheel mesh's height in the VEHICLE's own frame, in centimetres.
##
## Measured where the mesh ENDS UP rather than read off the wheel node, because how the engine places a
## simulated wheel — moving the node or moving its child — is an implementation detail we should not
## depend on. This works either way.
##
## The centimetre rounding is the throttle, not a precision choice: on smooth ground the array stops
## changing, the change test above stops sending it, and a yard full of parked trucks costs nothing.
func _sample_suspension() -> Array:
	var heights: Array = []
	for h in _wheel_heights():
		heights.append(roundi(h * 100.0))
	return heights


## SERVER: each wheel mesh's height in the vehicle's own frame (m), unrounded: what the suspension
## shocks are measured on (a centimetre a tick is 0.6 m/s, too coarse for a speed).
func _wheel_heights() -> PackedFloat32Array:
	var heights := PackedFloat32Array()
	for wheel in _wheels:
		var visual: Node3D = _wheel_visual(wheel)
		heights.append(to_local(visual.global_position).y if visual != null else 0.0)
	return heights


## SERVER: look for this tick's suspension knocks (VehicleSuspensionShocks); they replicate with the
## state. A vehicle off the network (dropped straight into a scene) simulates itself: it plays them.
func _track_suspension_shocks(delta: float) -> void:
	for shot: Vector2i in shocks.track(_wheel_heights(), delta):
		if OS.is_debug_build():
			print("[Vehicle shock] %s %s: %.2f m/s -> %d %%" % [name, _wheels[shot.x].name,
					shocks.fired_speed(shot.x), shot.y])
		if not _is_networked():
			_play_suspension_shock(shot.x, float(shot.y) / 100.0)


## SERVER, debug builds: when the vehicle's velocity jumps by KNOCK_DV_MS in one tick (it ran into something),
## prints what its bounds, grown by KNOCK_MARGIN_M, touch — and for a Nova rock (NovaRockCollision's
## "<chunk>_rocks_col" bodies) its shape, its size and where it is, in its chunk's frame: the client's [NovaC] lines list the rocks it draws
## in that same frame, so a collider hit where no rock is drawn shows at once.
func _log_knock() -> void:
	var v := linear_velocity
	var before := _knock_last_velocity
	_knock_last_velocity = v
	if before == Vector3.INF or (v - before).length() < KNOCK_DV_MS:
		return
	var bounds := AABB()
	var first := true
	for c in get_children():
		var cs := c as CollisionShape3D
		if cs == null or cs.shape == null or cs.disabled:
			continue
		var b := cs.transform * cs.shape.get_debug_mesh().get_aabb()
		bounds = b if first else bounds.merge(b)
		first = false
	if first:
		return
	var probe := BoxShape3D.new()
	probe.size = bounds.size + Vector3.ONE * (KNOCK_MARGIN_M * 2.0)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = probe
	q.transform = global_transform * Transform3D(Basis(), bounds.get_center())
	q.exclude = [get_rid()]
	var hits := PhysicsIntersectShapeResult3D.new()  # 32 at most (its default); debug builds, a rare knock
	get_world_3d().direct_space_state.intersect_shape_into(q, hits)  # count 0 when nothing is touched
	var parts := PackedStringArray()
	for i in hits.get_intersection_count():
		var body := hits.get_collider(i) as CollisionObject3D
		if body == null:
			continue
		var what := str(body.name)
		if what.ends_with("_rocks_col"):
			var owner_id := body.shape_find_owner(hits.get_collider_shape(i))
			var shape := body.shape_owner_get_shape(owner_id, 0)
			var at := body.shape_owner_get_transform(owner_id)
			var bounds_size := shape.get_debug_mesh().get_aabb().size * at.basis.get_scale().x if shape != null \
					else Vector3.ZERO
			what = "Nova rock %s %s %s at %s (%.1f m from the vehicle)" % [what.trim_suffix("_rocks_col"),
					shape.get_class() if shape != null else "?", str(bounds_size.snappedf(0.1)),
					str(at.origin.snappedf(0.1)), (body.global_transform * at.origin).distance_to(global_position)]
		parts.append(what)
	print("[Vehicle knock] %s: %.1f -> %.1f m/s (dv %.1f), touching: %s" % [name, before.length(), v.length(),
			(v - before).length(), ", ".join(parts) if not parts.is_empty() else "nothing"])


## Where the physics runs (the game server, or this vehicle off the network on a bench): have CharpyWatch
## measure the blows the body takes ([param on]), or stop.
func _charpy_watch(on: bool) -> void:
	if not _feels_blows():
		return
	if on:
		CharpyWatch.of(get_tree()).watch(self)
		CharpyWeathering.of(get_tree()).expose(self)
		crumple.learn()
	else:
		CharpyWatch.of(get_tree()).unwatch(self)
		CharpyWeathering.of(get_tree()).unexpose(self)


## Whether its blows are worked out here: on the game server, or off the network on a bench.
func _feels_blows() -> bool:
	return not Engine.is_editor_hint() and is_inside_tree() and (not _is_networked() or GameOrchestrator.is_server())


## SERVER (CharpyWeathering): the wind's sand wore [param amount] (0..1) more of the body, from
## [param from_side] (our frame). Replicated and stored with the damage when the clients would see it.
func charpy_weather(amount: float, from_side: Vector3) -> void:
	if damage.sandblast(amount, from_side):
		print("[Charpy] Vehicle %s: sand-worn %d %% (from %s)" % [uuid, roundi(damage.sand() * 100.0),
				damage.sand_from()])


## CharpyWeathering: seconds of a full sand storm that wear the body out.
func charpy_full_wear_s() -> float:
	return damage_sand_full_s


## SERVER (CharpyWatch): a blow the body took. Recorded for the clients (VehicleImpacts) when it is strong
## enough to be heard; a vehicle off the network plays it itself.
func charpy_impact(impact: Dictionary) -> void:
	var local: Vector3 = impact.get("local", to_local(impact.point as Vector3))
	if impact.get("audible", true):  # one blow, one sound: only one body of the pair plays it
		var kind := VehicleImpacts.kind_of(str(impact.kind))
		var hit := impacts.record(float(impact.energy_j), local, kind)
		if hit > 0.0 and not _is_networked():
			_play_impact(hit, local, kind)
	# The normal points from what hit us towards us: the way our metal was pushed, in our frame. Our dents
	# take our share of the energy (CharpyWatch splits it by stiffness: two trucks alike, half each).
	var to_mine := global_transform.basis.inverse()
	var push := to_mine * (impact.normal as Vector3)
	# How wide the contact was and how much it slid: a pole punches, a wall flattens, a scrape drags.
	var patch: Dictionary = impact.get("patch", {})
	var contact := {"closing_ms": float(impact.get("closing_ms", 0.0)),
			"slide": to_mine * (impact.get("slide", Vector3.ZERO) as Vector3)}
	if not patch.is_empty():
		contact.major = float(patch.major)
		contact.minor = float(patch.minor)
		contact.axis = to_mine * (patch.axis as Vector3)
	var share := float(impact.get("share_j", impact.energy_j))
	var on_hubs := _wheels_on_hubs()  # before the blow: a wheel it brings to none in one go still falls
	var framed := crumple.took(impact.get("other"))  # the frame bent already: the dent is only the mark of it
	var zone := crumple.zone_before(int(impact.shape), local) if framed else charpy_zone(int(impact.shape), local)
	damage.hit(zone, share, crumple.rest_of(local), push, contact, framed)
	_knock_loose(local, push, share, on_hubs)


## SERVER (CharpyWatch): the first tick of a blow: a strong one is worked out from here (VehicleFrame).
func charpy_struck(blow: Dictionary) -> void:
	crumple.struck(blow)


## CharpyWatch: whether the body is still going through a blow.
func charpy_is_crashing() -> bool:
	return crumple.is_crashing()


## CharpyWatch: the velocity (m/s) the body has, or leaves the blow it is going through with.
func charpy_velocity() -> Vector3:
	return crumple.velocity()


## Speed (m/s) a part knocked out of its bay leaves with, on top of the vehicle's: along the blow and upwards.
const EJECT_SPEED_M_S := 2.5


## SERVER: what a blow of [param energy_j] J at [param local] (m, our frame), pushing our metal along
## [param push] (our frame), knocks loose. The wheels near it take it too: one it tears off falls on the
## ground, a prop of its own. A part whose bay it lands by is thrown out; a strong one spills the whole
## load; one that makes a wreck of us stalls the motor.
func _knock_loose(local: Vector3, push: Vector3, energy_j: float, on_hubs: Array[VehicleWheel3D]) -> void:
	_learn_mounts()
	failures.charge_wheels(_wheels, local, energy_j)
	# Every wheel still on its hub before the blow (on_hubs) and torn now -- by this blow, or by its mount,
	# broken by this blow's dent -- falls. Taken before: a blow that wears its zone to none at once (a wheel
	# hit square on) must not pass for one fallen long ago.
	for wheel in on_hubs:
		var zone := VehicleFailures.wheel_zone(wheel)
		if failures.is_wheel_torn(wheel):
			# Gone for good: its own zone at none, so mending the mount it fell off brings back no wheel --
			# only a wheel refitted on the hub does (VehicleRepair.refit).
			damage.wear(zone, damage.zone_energy_j)
			VehicleDebris.drop_wheel(self, wheel, _is_networked())
	for slot in bays.all():
		if slot.occupant != null and (failures.is_mount_gone(str(slot.name))
				or failures.ejects(to_local(slot.global_position), local, energy_j)):
			_eject_component(slot, push)
	if failures.spills_cargo(energy_j) and not _locked_cargo.is_empty():
		print("[Charpy] Vehicle %s: the load is shaken loose (%.0f kJ)" % [uuid, energy_j / 1000.0])
		for body in _locked_cargo.keys():
			_spill_cargo(body)
	if _engine_on and failures.is_wrecked():
		set_engine(false)
		print("[Charpy] Vehicle %s: wrecked, the motor stalls" % uuid)


## SERVER: the wheels still on their hub: a wheel that fell off has its own zone at none (_knock_loose),
## until one is refitted (VehicleRepair.refit).
func _wheels_on_hubs() -> Array[VehicleWheel3D]:
	var on: Array[VehicleWheel3D] = []
	for wheel in _wheels:
		if damage.health(VehicleFailures.wheel_zone(wheel)) > 0.0:
			on.append(wheel)
	return on


## Both sides: the zone each wheel and each bay is bolted to (the nearest one), told to the failure rules
## once.
func _learn_mounts() -> void:
	if not failures.mounts.is_empty():
		return
	for wheel in _wheels:
		failures.mounts[VehicleFailures.wheel_zone(wheel)] = charpy_zone(-1, VehicleFailures.wheel_hub(wheel), false)
	for slot in bays.all():
		failures.mounts[str(slot.name)] = charpy_zone(-1, to_local(slot.global_position), false)


## SERVER: the part in [param slot] knocked out by a blow pushing along [param push] (our frame): out of
## its bay, loose in the world, flying off along the blow.
func _eject_component(slot: Node, push: Vector3) -> void:
	var part: Node = bays.remove(slot)
	if part == null:
		return
	var hatch := str(slot.door_id)
	if hatch != "" and not failures.is_door_torn(hatch):
		# What threw the part out of its bay took the hatch with it: its zone to none, torn off.
		damage.wear(hatch, damage.zone_energy_j)
		print("[Charpy] Vehicle %s: %s torn off with the part of %s" % [uuid, hatch, slot.name])
	part.remove_meta("component_slot_ref")
	_release_to_world(part)
	if part is RigidBody3D:
		(part as RigidBody3D).linear_velocity = linear_velocity \
				+ (global_basis * push + _gravity_up) * EJECT_SPEED_M_S
	print("[Charpy] Vehicle %s: %s knocked out of %s" % [uuid, part.name, slot.name])


## The force [param wheel]'s suspension may push with: none once it is torn off (no support, no grip, no
## drive: VehicleBody3D caps the friction and the engine's push by it).
func _wheel_max_force(wheel: VehicleWheel3D) -> float:
	return 0.0 if failures.is_wheel_torn(wheel) else suspension_max_force


## Both sides, when the damage changes: a torn wheel is no longer drawn and no longer holds the body up; a
## repaired one is back. The body is woken, or a parked truck would float on its missing wheel.
func _apply_torn_wheels() -> void:
	_learn_mounts()
	for wheel in _wheels:
		var torn := failures.is_wheel_torn(wheel)
		wheel.suspension_max_force = _wheel_max_force(wheel)
		var visual := _wheel_visual(wheel)
		if visual != null:
			visual.visible = not torn
		if torn != wheel.has_meta(TORN_WHEEL_META):
			if torn:
				wheel.set_meta(TORN_WHEEL_META, true)
				print("[Charpy] Vehicle %s: %s torn off (%d %% health)" % [uuid, wheel.name,
						roundi(damage.health(VehicleFailures.wheel_zone(wheel)) * 100.0)])
			else:
				wheel.remove_meta(TORN_WHEEL_META)
			sleeping = false


## Both sides: each door (or bay hatch) torn off -- its zone at none (VehicleFailures.is_door_torn) -- is
## gone: not drawn, no collision, no handle to open it; its seat or bay stands open. Back once repaired.
func _apply_torn_doors() -> void:
	for id in door_ids():
		var torn := failures.is_door_torn(id)
		var door := _door_mesh(id)
		var entry: Array = _door_shapes.get(id, [])
		if torn and door != null and door.visible and not entry.is_empty() and is_witnessed() and VehicleScraps.drawn(self):
			VehicleScraps.drop_door(self, door, (entry[0] as CollisionShape3D).shape, (entry[0] as CollisionShape3D).transform)
		if door != null:
			door.visible = not torn
		if not entry.is_empty() and is_instance_valid(entry[0]):
			(entry[0] as CollisionShape3D).set_deferred("disabled", torn)
		var handle := _door_handle(id)
		if handle != null:
			for col in handle.find_children("*", "CollisionShape3D", false, false):
				(col as CollisionShape3D).set_deferred("disabled", torn)


## CLIENT: the smoke of a damaged vehicle (Charpy, layer 8), set when the damage changes: none under
## damage_smoke_from, thicker up to the wreck, black once it is one. It rises from the deepest dent, where
## the blow crushed the most. A game server draws none.
func _update_smoke() -> void:
	if DisplayServer.get_name() == "headless" or (_is_networked() and GameOrchestrator.is_server()):
		return
	var level := failures.smoke_level()
	if _smoke == null:
		if level <= 0.0:
			return
		_smoke = VehicleSmoke.new()
		add_child(_smoke)
	var origin := _smoke_origin()
	var deepest := 0.0
	for dent in damage.dents():
		deepest = maxf(deepest, float(dent.get("scar", dent.depth)))
	if _smoke.position != origin:
		print("[Charpy] smoke of %s from %s (vehicle frame), deepest dent %.2f m of %d, level %.2f"
				% [uuid, origin, deepest, damage.dents().size(), level])
	_smoke.position = origin
	_smoke.show_level(level, failures.is_wrecked())


## CLIENT: the wind's sand wear (Charpy, layer 10) on the model's meshes, set when the damage changes. A game
## server draws none.
func _update_sand() -> void:
	if DisplayServer.get_name() == "headless" or (_is_networked() and GameOrchestrator.is_server()):
		return
	if _sand_view == null:
		if damage.sand() <= 0.0:
			return
		_sand_view = CharpySandView.new(self)
		_sand_view.set_targets(dent_targets())
	_sand_view.show_wear(damage.sand(), damage.sand_from())


## Where the smoke rises from (m, our frame): the deepest dent ever made there (its scar: a dent the wrench
## flattened still marks where the blow went in), else the middle of the body zone that took the most.
func _smoke_origin() -> Vector3:
	var origin := Vector3.INF
	var deepest := -1.0
	for dent in damage.dents():
		var scar := float(dent.get("scar", dent.depth))
		if scar > deepest:
			deepest = scar
			origin = dent.position
	if origin != Vector3.INF:
		return origin
	var worst := ""
	for zone in damage.zones():
		if not failures.parts.has(zone) and (worst == "" or damage.health(zone) < damage.health(worst)):
			worst = zone
	for child in get_children():
		var col := child as CollisionShape3D
		if col != null and col.shape != null and str(col.get_meta(CHARPY_ZONE_META, "")) == worst:
			return (col.transform * col.shape.get_debug_mesh().get_aabb()).get_center()
	return Vector3.UP


## CharpyWatch: how stiff the body is (N), to share a blow's energy with what it hit -- the crush force
## its dents are worked out with.
func charpy_stiffness() -> float:
	return damage_crush_force_n


## The collision zone of our shape [param shape_index] (a contact's local shape): the name of the col_*
## mesh it was built from ("cabin", "bed_left"...), or "body" for a shape that names none. Unknown shape
## (-1: CharpyWatch read only the other body's contacts, ours barely moved): the zone whose shape is
## nearest [param local] (m, our frame), if one is given: never a door torn off (its shape is off), nor any door
## when [param doors] is false (what a wheel or a bay is bolted to is the body, never a hatch).
func charpy_zone(shape_index: int, local: Variant = null, doors: bool = true) -> String:
	if shape_index >= 0 and shape_index < shape_count():
		var owner_node := shape_owner_get_owner(shape_find_owner(shape_index))
		return str(owner_node.get_meta(CHARPY_ZONE_META, "body")) if owner_node != null else "body"
	if not (local is Vector3):
		return "body"
	var best := "body"
	var best_gap := INF
	for child in get_children():
		var col := child as CollisionShape3D
		if col == null or col.shape == null or col.disabled or not col.has_meta(CHARPY_ZONE_META):
			continue
		if not doors and _door_shapes.has(str(col.get_meta(CHARPY_ZONE_META))):
			continue
		var box := col.transform * col.shape.get_debug_mesh().get_aabb()
		var gap := (local as Vector3).distance_to((local as Vector3).clamp(box.position, box.end))  # 0 inside
		if gap < best_gap:
			best_gap = gap
			best = str(col.get_meta(CHARPY_ZONE_META))
	return best


## Whether what happens to the vehicle now happens before our eyes: its state when we met it came in the first moments.
func is_witnessed() -> bool:
	return Time.get_ticks_msec() - _met_ms > MET_MS


## How many collision shapes the body has, all owners together (what a contact's shape index counts).
func shape_count() -> int:
	var count := 0
	for owner_id in get_shape_owners():
		count += shape_owner_get_shape_count(owner_id)
	return count


## SERVER (an admin, a workshop): the vehicle as new, every zone at full health and no dent; replicated and
## stored like any change of its state.
func server_repair() -> void:
	damage.repair()


func _on_damage_debug_changed(on: bool) -> void:
	_damage_debug = on
	_damage_debug_seen = -1
	if not on and is_instance_valid(_damage_debug_node):
		_damage_debug_node.queue_free()
		_damage_debug_node = null


## CLIENT: the dents drawn on the model (Charpy, layer 4), handed over when the damage changes and rebuilt
## a few meshes a frame. The server has no picture to draw: it only keeps the numbers.
func _update_dents() -> void:
	if damage.changes == _dents_seen and (_dents_view == null or not _dents_view.is_pending()):
		if not _metal_ready and DisplayServer.get_name() != "headless":
			_metal_ready = CharpyDents.prepare(dent_targets())
		return
	if OS.has_feature("dedicated_server") or (_is_networked() and GameOrchestrator.is_server()):
		_dents_seen = damage.changes
		return
	if _dents_view == null:
		_dents_view = CharpyDents.new(self)
	if damage.changes != _dents_seen:
		_dents_seen = damage.changes
		_dents_view.set_targets(dent_targets())
		_dents_view.set_dents(damage.dents(), damage.frame(), is_witnessed())
		_dents_started_usec = Time.get_ticks_usec()
	_dents_view.process()
	var stats := _dents_view.cycle_stats
	if not _dents_view.is_pending() and stats.meshes > 0:  # a vehicle never hit draws nothing, says nothing
		print("[Charpy] %s dents drawn: %d dent(s), %d mesh(es), %d vertices moved, %.1f ms of work over %.0f ms%s"
				% [name, damage.dents().size(), stats.meshes, stats.moved, stats.usec / 1000.0,
				(Time.get_ticks_usec() - _dents_started_usec) / 1000.0,
				", %.0f ms on the workers" % stats.workers_ms if stats.has("workers_ms") else ""])


## The model's meshes a dent may bend: not the collision-only ones, not the parts that move on their own
## (the wheels, the steering wheel).
func dent_targets() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var alone: Array[Node] = []
	alone.append_array(_real_wheel_meshes)
	if is_instance_valid(_steering_wheel):
		alone.append(_steering_wheel)
	for n in find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if _strip_lod(mi.name).begins_with("col_") or mi.top_level or not _is_own_mesh(mi):
			continue
		var moves_alone := false
		for part in alone:
			if is_instance_valid(part) and (part == mi or part.is_ancestor_of(mi)):
				moves_alone = true
		if not moves_alone:
			out.append(mi)
	return out


## Whether [param mi] is part of this body: drawn (a mesh in a collision-only or debug branch is not),
## and under no other body on the way up (a crate in the bed, a seated player, a riding prop).
func _is_own_mesh(mi: MeshInstance3D) -> bool:
	if mi.mesh == null or mi.has_meta(GENERATED) or mi == _damage_debug_node:
		return false
	var n: Node = mi.get_parent()
	while n != null and n != self:
		if n is CollisionObject3D or n.has_meta(GENERATED) or n == _damage_debug_node:
			return false
		n = n.get_parent()
	return n == self


## Dev aid (Settings > Debug > damage): a ring per dent, across its push, yellow (shallow) to red (at
## damage_max_dent_m), a line as deep as the dent, and each zone's health above the vehicle.
func _draw_damage_debug() -> void:
	_damage_debug_seen = damage.changes
	if is_instance_valid(_damage_debug_node):
		_damage_debug_node.queue_free()
	_damage_debug_node = Node3D.new()
	_damage_debug_node.name = "DamageDebug"
	_damage_debug_node.add_to_group(Globals.GROUP_DEBUG_OVERLAY)  # a photo (F7) must not show it
	add_child(_damage_debug_node)
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.no_depth_test = true
	for dent in damage.dents():
		var at: Vector3 = dent.position
		var push: Vector3 = dent.push if (dent.push as Vector3).length_squared() > 0.01 else Vector3.UP
		var colour := Color.YELLOW.lerp(Color.RED, clampf(float(dent.depth) / damage_max_dent_m, 0.0, 1.0))
		var side := push.cross(Vector3.UP if absf(push.y) < 0.9 else Vector3.RIGHT).normalized()
		var up := push.cross(side).normalized()
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, mat)
		for i in 33:
			var a := TAU * i / 32.0
			mesh.surface_set_color(colour)
			mesh.surface_add_vertex(at + (side * cos(a) + up * sin(a)) * float(dent.radius))
		mesh.surface_end()
		mesh.surface_begin(Mesh.PRIMITIVE_LINES, mat)
		mesh.surface_set_color(colour)
		mesh.surface_add_vertex(at - push * float(dent.depth))
		mesh.surface_add_vertex(at + push * float(dent.depth))
		mesh.surface_end()
	var lines := PackedStringArray()
	for zone in damage.zones():
		lines.append("%s %d %%" % [zone, roundi(damage.health(zone) * 100.0)])
	if damage.sand() > 0.0:
		lines.append("sand %d %%" % roundi(damage.sand() * 100.0))
	if mesh.get_surface_count() > 0:
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_damage_debug_node.add_child(mi)
	if not lines.is_empty():
		var label := Label3D.new()
		label.text = "\n".join(lines)
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.font_size = 48
		label.pixel_size = 0.004
		label.modulate = Color(1.0, 0.85, 0.3)
		label.position = Vector3(0.0, 3.0, 0.0)
		_damage_debug_node.add_child(label)


## CLIENT: a blow of [param strength] (0..1) at [param local] (m, the vehicle's frame) against [param kind]
## (VehicleImpacts.Kind): its sound, softest to hardest sample, and sparks when it is hard and against
## something hard.
func _play_impact(strength: float, local: Vector3, kind: int) -> void:
	if OS.has_feature("dedicated_server") or (_is_networked() and GameOrchestrator.is_server()):
		return
	if not _sfx_muted():
		var sounds := sfx_impact_sounds if sfx_impact_sounds != null else CharpyImpactSounds.shared()
		if impact_family == &"":
			impact_family = SurfaceProbe.dominant_family(self)
		sounds.play(self, impact_family, strength, local)
	if strength >= impact_sparks_min_strength and kind != VehicleImpacts.Kind.RIGID:
		var sparks := MachineSparks.new()
		add_child(sparks)
		sparks.position = local
		sparks.set_running(true)
		get_tree().create_timer(MachineSparks.LIFETIME_S).timeout.connect(sparks.queue_free)


## CLIENT: one suspension knock of [param strength] (0..1), heard where the suspension is: at the top
## mount of wheel [param wheel_index] -- the wheel node itself, which a replica never moves. Harder =
## louder, lower and a heavier sample.
func _play_suspension_shock(wheel_index: int, strength: float) -> void:
	if _sfx_muted() or sfx_suspension_shocks.is_empty() or wheel_index < 0 or wheel_index >= _wheels.size():
		return
	var index: int = VehicleSuspensionShocks.pick_sample(strength, sfx_suspension_shocks.size(),
			_shock_last_sample, randf())
	_shock_last_sample = index
	var pitch: float = lerpf(sfx_suspension_soft_pitch, sfx_suspension_hard_pitch, strength) \
			* (1.0 + randf_range(-sfx_suspension_pitch_jitter, sfx_suspension_pitch_jitter))
	# Hosted by the vehicle, not the wheel: a wheel's first Node3D child is taken for its visual
	# (_wheel_visual), and a sound player there would be spun and dropped in its place.
	Sfx3D.play_pitched(self, sfx_suspension_shocks[index],
			lerpf(sfx_suspension_soft_db, sfx_suspension_hard_db, strength), sfx_suspension_falloff,
			sfx_suspension_distance, sfx_suspension_attenuation, pitch, _wheels[wheel_index].position)


## CLIENT: where to place wheel [param index]'s mesh, as a local height under its wheel node.
##
## A replica has no physics, so without this the wheel would sit at one fixed height and the vehicle
## would be drawn permanently unloaded -- springs never moving over a bump.
##
## Until a packet arrives -- a vehicle too far away to be worth replicating its suspension, or one that
## has only just come into view -- it falls back to the REST POSE, which is not a number to be tuned by
## eye: the wheel node is the top of the suspension and the wheel belongs suspension_rest below it,
## which is exactly where the model was authored. So the far pose is the editor pose, by construction.
## It used to be a hand-set wheel_visual_drop, which drifted to nearly double this and drew distant
## vehicles slumped on their axles until you got close enough for the real heights to snap them up.
func _replica_wheel_height(index: int, wheel: VehicleWheel3D) -> float:
	if index >= _net_suspension.size():
		return -suspension_rest
	return float(_net_suspension[index]) * 0.01 - wheel.position.y

## Find the steering-wheel mesh in the model (name "steering_wheel") and capture its rest basis.
func _discover_steering_wheel() -> void:
	var root := _find_model_root()
	if root == null:
		return
	for n in root.find_children("*", "Node3D", true, false):
		if "steering" in _strip_lod(n.name):
			# Spin the visual mesh: a child mesh if "steering" is a VehicleWheel3D wrapper, else itself.
			_steering_wheel = _first_mesh_child(n) if (n is VehicleWheel3D) else (n as Node3D)
			_steering_wheel_rest = _steering_wheel.transform.basis
			_make_steering_grips()
			return


## The two points a driver's hands hold the wheel at, for whoever drives (CharacterAnimator). Either order:
## each hand takes the one on its own side.
func steering_grips() -> Array[Node3D]:
	return _steering_grips


## The rim's centre, on the wheel's spin axis (null without grips): the hands turn their palms to it.
func steering_hub() -> Node3D:
	return _steering_hub


## Build the two grips on the wheel's rim, measured on its mesh: the outermost ring of vertices around
## the spin axis gives the rim's radius and its plane; "up" is the vehicle's up laid in that plane, and
## the grips sit steering_grip_angle_deg either side of it. Client only: nothing on the server holds them.
func _make_steering_grips() -> void:
	if OS.has_feature("dedicated_server") or Engine.is_editor_hint() or not (_steering_wheel is MeshInstance3D):
		return
	var mesh: Mesh = (_steering_wheel as MeshInstance3D).mesh
	if mesh == null or mesh.get_surface_count() == 0:
		return
	var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var up_in_wheel: Vector3 = (LocalFrame.of(_steering_wheel.get_parent(), self).basis * _steering_wheel_rest) \
			.inverse() * Vector3.UP
	_steering_grip_points = steering_grip_points(vertices, steering_wheel_axis.normalized(), up_in_wheel,
			deg_to_rad(steering_grip_angle_deg))
	if _steering_grip_points.is_empty():
		return
	for i in _steering_grip_points.size():
		var grip := Node3D.new()
		grip.name = "SteeringGrip%d" % i
		_steering_wheel.get_parent().add_child(grip)
		_steering_grips.append(grip)
	_steering_hub = Node3D.new()
	_steering_hub.name = "SteeringHub"
	_steering_wheel.get_parent().add_child(_steering_hub)
	_place_steering_grips(0.0)


## The two grip points of a wheel mesh, in its own frame, from its [param vertices]: on the rim (the ring
## of vertices furthest from [param axis]), [param angle] either side of [param up] laid in the rim's
## plane. Empty for a mesh with no rim to measure. Pure, for the tests.
static func steering_grip_points(vertices: PackedVector3Array, axis: Vector3, up: Vector3,
		angle: float) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var top: Vector3 = up - axis * up.dot(axis)
	if vertices.is_empty() or top.length() < 1e-6:
		return out
	top = top.normalized()
	var reach := 0.0
	for p in vertices:
		reach = maxf(reach, (p - axis * p.dot(axis)).length())
	var radius := 0.0
	var height := 0.0
	var count := 0
	for p in vertices:
		var r: float = (p - axis * p.dot(axis)).length()
		if r >= reach * 0.85:  # the rim: its tube, inside and out
			radius += r
			height += p.dot(axis)
			count += 1
	radius /= count
	height /= count
	var side: Vector3 = axis.cross(top).normalized()
	for s: float in [-1.0, 1.0]:
		out.append(axis * height + (top * cos(angle) + side * sin(angle) * s) * radius)
	return out


## Move the grips with the wheel turned by [param spin] (radians about its axis), the hands following it
## only up to steering_grip_follow_deg: past it the rim slides through them.
func _place_steering_grips(spin: float) -> void:
	if _steering_grips.is_empty():
		return
	var limit: float = deg_to_rad(steering_grip_follow_deg)
	var hands := Transform3D(_steering_wheel_rest * Basis(steering_wheel_axis.normalized(), clampf(spin, -limit, limit)),
			_steering_wheel.transform.origin)
	for i in _steering_grips.size():
		_steering_grips[i].position = hands * _steering_grip_points[i]
	# On the spin axis, level with the rim: the turn does not move it.
	var axis: Vector3 = steering_wheel_axis.normalized()
	_steering_hub.position = hands * (axis * _steering_grip_points[0].dot(axis))



## Turn the steering wheel mesh to match the steer angle (cosmetic). No-op if there is none.
## Rotates in the wheel's OWN LOCAL frame (post-multiply), so the axis is intrinsic to the mesh (its
## disc/column axis) and a tilted column still spins in-plane, whatever its placement in the cab.
## (transform.basis = … on a Node3D does nothing — transform returns a copy; copy-modify-assign.)
func _update_steering_wheel(angle: float) -> void:
	if _steering_wheel == null:
		return
	var t := _steering_wheel.transform
	var ratio: float = visual_steering_ratio(steering_wheel_ratio, max_steer_deg, steering_grip_follow_deg,
			not _steering_grips.is_empty())
	t.basis = _steering_wheel_rest * Basis(steering_wheel_axis.normalized(), -angle * ratio)
	_steering_wheel.transform = t
	_place_steering_grips(-angle * ratio)


## How far the steering wheel turns per radian of front-wheel steer, on screen: [param ratio], capped,
## on a wheel the hands hold, so that full lock ([param max_steer_deg]) turns it no further than the
## hands follow ([param hands_follow_deg]). Past that the rim spun on under still hands (playtest
## 2026-10-16). Cosmetic only: the road wheels steer as before. Pure, for the tests.
static func visual_steering_ratio(ratio: float, max_steer_deg: float, hands_follow_deg: float,
		held: bool) -> float:
	if not held or max_steer_deg <= 0.0:
		return ratio
	return minf(ratio, hands_follow_deg / max_steer_deg)

## The GLB's AnimationPlayer (door open/close clips), or null (then doors use the code tween).
func _find_anim_player() -> AnimationPlayer:
	var root := _find_model_root()
	if root == null:
		return null
	for n in root.find_children("*", "AnimationPlayer", true, false):
		return n as AnimationPlayer
	return null

## SERVER: flip a door's open state; _replicate_transform then pushes it to clients. A door handle
## is operated on foot by anyone nearby (not gated on the driver).
func server_toggle_door(door_id: String, from_inside: bool = false) -> void:
	if not door_ids().has(door_id):
		# Only this vehicle's doors: the id comes from a client, and whatever it names would otherwise
		# be written into the state and kept in the database for good.
		if door_id != "":
			push_warning("Vehicle %s: no door '%s', toggle refused" % [uuid, door_id])
		return
	if failures.is_door_torn(door_id):
		return  # torn off: nothing left to swing
	if failures.is_door_jammed(door_id) and not (from_inside and not is_door_open(door_id)):
		print("[Charpy] Vehicle %s: %s is jammed (%d %% health), it does not move" % [uuid, door_id,
				roundi(damage.health(door_id) * 100.0)])
		return
	_door_state[door_id] = not is_door_open(door_id)
	_apply_door(door_id, _door_state[door_id])

## SERVER, ten times a second, moving or parked (a door does not need 60 Hz to feel the wind): shut
## each open door the air presses closed harder than its check holds (DoorWind). The air on the doors
## is the weather's wind where the vehicle stands minus its own velocity: a head wind adds to the
## speed, a tail wind takes from it, and a gust (a dust wall's front) slams a door left open on a
## parked truck. Only what the place lets in of that wind counts (_wind_let_in): none down a mine,
## little in a hall. With every door shut — most of the time — it costs a counter test; with one open,
## one weather read, the six shelter rays and a few multiplications per door. The leaf is measured
## once (door_leaf) and the handles listed once.
func _wind_on_doors() -> void:
	if Engine.get_physics_frames() % WIND_CHECK_EVERY_FRAMES != 0 or not _door_state.values().has(true):
		return
	if _wind_handles.is_empty():
		_wind_handles = find_children("*", "VehicleDoorHandle", true, false)
	var to_local_basis : Basis = global_basis.orthonormalized().inverse()
	var planet := Planet.of(self)
	var wind_world : Vector3 = planet.wind_world_at(global_position) if planet != null else Vector3.ZERO
	if planet != null:
		wind_world *= _wind_let_in((global_position - planet.global_position).normalized(), wind_world)
	var air_local : Vector3 = to_local_basis * (wind_world - linear_velocity)
	var rho : float = air_density_now()
	for handle: VehicleDoorHandle in _wind_handles:
		if not _door_swings_open(handle.door_id):
			continue
		var leaf : Vector2 = door_leaf(handle)
		if leaf.x <= 0.0:
			continue
		var hinge : Vector3 = handle.hinge_axis if handle.hinge_axis.length_squared() > 0.000001 \
				else door_hinge_axis
		var push : Vector3 = DOOR_WIND.push_direction(handle.wind_shut_travel, hinge,
				to_local(handle.global_position), handle.open_angle_deg)
		var torque : float = DOOR_WIND.torque_from_air_nm(rho, air_local, push, leaf.x, leaf.y)
		if torque > handle.wind_hold_nm:
			print("🚚 Vehicle %s: the wind shuts %s (air on it %.0f km/h, weather wind %.0f km/h, %.0f N.m > %.0f)"
					% [uuid, handle.door_id, air_local.length() * 3.6, wind_world.length() * 3.6, torque,
					handle.wind_hold_nm])
			server_toggle_door(handle.door_id)


## The share (0..1) of the weather's wind [param wind_world] that reaches the vehicle where it stands,
## [param up] being the planet's: the weather is the open ground's, whatever is above or around. None deep in a mine
## (MineSite.underground_at), and what the roof and the walls around leave elsewhere (ShelterProbe, as for
## the sand's wear). From a physics frame (the rays).
func _wind_let_in(up: Vector3, wind_world: Vector3) -> float:
	if wind_world.is_zero_approx():
		return 1.0
	var open_air : float = 1.0 - MineSite.underground_at(global_position)
	if open_air <= 0.0:
		return 0.0
	var shelter : Dictionary = ShelterProbe.probe(self, global_position + up * CharpyWeathering.EYE_M, up,
			wind_world, Globals.MASK_OBSTACLE)
	return open_air * float(shelter["wind_factor"])


## The storm's wind that pushes the body (world, m/s), zero in ordinary weather (WindPush). Parked, the hand
## brake on and nobody at the wheel, it stays where it was left.
func _wind_now() -> Vector3:
	return Vector3.ZERO if _handbrake and not is_instance_valid(_pilot) else _wind.wind


## For the dashboard's door light: whether a door or hatch is open, and the lowest speed (km/h) at which
## the wind shuts one of the open doors in still air (DoorWind; _wind_on_doors adds the weather's wind,
## so a head wind shuts it sooner, a tail wind later) — INF when none
## open or the wind moves none of them (a hatch). Server and replica alike: the doors' state is
## replicated, the leaves measured from the meshes.
func open_doors_wind_kmh() -> Vector2:
	if _wind_handles.is_empty():
		_wind_handles = find_children("*", "VehicleDoorHandle", true, false)
	var any_open: bool = false
	var lowest: float = INF
	var rho: float = -1.0
	for handle: VehicleDoorHandle in _wind_handles:
		if not _door_swings_open(handle.door_id):
			continue  # shut, or torn off: nothing left to close, no light nor alarm for it
		any_open = true
		var leaf: Vector2 = door_leaf(handle)
		if leaf.x <= 0.0:
			continue
		if rho < 0.0:
			rho = air_density_now()
		lowest = minf(lowest, DOOR_WIND.shutting_speed_kmh(rho, leaf.x, leaf.y, handle.open_angle_deg,
				handle.wind_hold_nm))
	return Vector2(1.0 if any_open else 0.0, lowest)


## The leaf the wind presses on, for [param handle]'s door: Vector2(area m2, width m), Vector2.ZERO
## when the wind does not act on it. What the handle sets, else (-1) measured once from the door's
## mesh if it is a "_door" (DoorWind.by_default), else nothing.
func door_leaf(handle: VehicleDoorHandle) -> Vector2:
	if _door_leaves.has(handle.door_id):
		return _door_leaves[handle.door_id]
	var leaf := Vector2(handle.wind_area_m2, handle.wind_width_m)
	if leaf.x < 0.0 or leaf.y < 0.0:
		var measured := Vector2.ZERO
		var door := _door_mesh(handle.door_id)
		if DOOR_WIND.by_default(handle.door_id) and door != null:
			var hinge : Vector3 = handle.hinge_axis if handle.hinge_axis.length_squared() > 0.000001 \
					else door_hinge_axis
			measured = DOOR_WIND.leaf_of(DOOR_WIND.mesh_aabb(door), hinge)
		leaf = Vector2(measured.x if leaf.x < 0.0 else leaf.x, measured.y if leaf.y < 0.0 else leaf.y)
	_door_leaves[handle.door_id] = leaf
	return leaf


## The air's density (kg/m3) where the vehicle is: its planet's atmosphere at its altitude, else the
## air_density export.
## Read once per physics tick: the drag and the drive model both ask for it every tick.
func air_density_now() -> float:
	var tick: int = Engine.get_physics_frames()
	if tick == _air_density_tick:
		return _air_density_seen
	_air_density_tick = tick
	_air_density_seen = air_density
	var planet := Planet.of(self)
	if planet != null and planet.planet_data != null and planet.planet_data.atmosphere_profile != null:
		var rho : float = planet.planet_data.atmosphere_profile.air_density(planet.elevation_of(global_position))
		if rho > 0.0:
			_air_density_seen = rho
	return _air_density_seen


## The cab's screens have power: the engine runs and the battery holds. ONE rule for the screens that
## show it (RearCamera) and for the server that refuses to switch a dark one.
func screens_powered() -> bool:
	return is_engine_on() and energy.has_energy()


## The signed speed along the vehicle's heading (km/h; negative backing up), where the physics runs.
func forward_speed_kmh() -> float:
	return _forward_speed_kmh()


## The doors of this vehicle: the door_ids of its VehicleDoorHandle nodes (seats and bays name these
## too). The only keys the door state may hold.
func door_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for h in find_children("*", "VehicleDoorHandle", true, false):
		var id := str(h.door_id)
		if id != "" and not ids.has(id):
			ids.append(id)
	return ids


## [param saved] (a door state from the database or a hand-over) kept to this vehicle's doors, every one
## present: a door missing from it is shut, a key that is no door here (an old mesh name) is dropped.
func _own_doors(saved: Dictionary) -> Dictionary:
	var doors: Dictionary = {}
	for id in door_ids():
		doors[id] = bool(saved.get(id, false))
	return doors


## The VehicleDoorHandle node driving `door_id` on THIS vehicle (or null). Used server-side to
## line-of-sight-check a door toggle against the handle's real position (it rides its door at runtime).
func get_door_handle(door_id: String) -> Node3D:
	for h in get_tree().get_nodes_in_group("vehicle_door_handle"):
		if h is Node3D and "door_id" in h and str(h.door_id) == door_id and h.has_method("vehicle") \
				and h.vehicle() == self:
			return h
	return null

## True if `player` currently occupies a seat of THIS vehicle (driver or passenger). Server-authoritative
## (reads seat occupancy, set by server_enter/server_exit) — used to tell whether a player operating a
## door handle is inside (seated) or outside (on foot).
func is_occupied_by(player: Node) -> bool:
	if _pilot == player:
		return true
	for c in get_children():
		if c is VehicleSeat and (c as VehicleSeat).occupant == player:
			return true
	return false

## A seat may be boarded/left only through an open door: true when the seat is gated by a door that is
## currently shut. A seat with no door_id is never blocked. Used by server_enter/server_exit (the
## client gates this too, but the server is the source of truth — never trust the client).
func _seat_door_blocked(seat: Node) -> bool:
	return "door_id" in seat and str(seat.door_id) != "" and not is_door_open(str(seat.door_id))

## True if the door is open and still on its hinges: what the wind can swing and the dashboard warns about
## (a torn-off door counts as open for boarding and loading, never as one left open).
func _door_swings_open(door_id: String) -> bool:
	return not failures.is_door_torn(door_id) and is_door_open(door_id)

## True if the door is open — server reads _door_state, a client replica reads replicated _net_doors.
func is_door_open(door_id: String) -> bool:
	if failures.is_door_torn(door_id):
		return true  # torn off: nothing closes it any more
	if _is_networked() and not GameOrchestrator.is_server():
		return bool(_net_doors.get(door_id, false))
	return bool(_door_state.get(door_id, false))

## The GLB mesh node of a door (the one Blender animates / we swing), found by name == door_id,
## LOD- and case-insensitive. Null without a real model or when no mesh matches.
func _door_mesh(door_id: String) -> Node3D:
	var root := _find_model_root()
	if root == null:
		return null
	var want := door_id.to_lower()
	for n in root.find_children("*", "Node3D", true, false):
		if _strip_lod(n.name).to_lower() == want:
			return n as Node3D
	return null

## Runtime: re-parent each door handle UNDER its door mesh, keeping its world placement, so the handle
## swings WITH the door (the GLB door rotates on open/close; a handle left on the body would stay at
## the shut position and the player's look-at ray would miss it once the door is open). No-op without a
## real model or when the matching door mesh is absent — the handle then just stays where it was placed.
func _attach_door_handles() -> void:
	for n in find_children("*", "VehicleDoorHandle", true, false):
		var handle := n as VehicleDoorHandle
		var door := _door_mesh(handle.door_id)
		if door != null and handle.get_parent() != door:
			handle.reparent(door, true)

## The VehicleDoorHandle that drives a given door_id (for its per-door open angle / reverse), or null.
func _door_handle(door_id: String) -> VehicleDoorHandle:
	# Search our own descendants (no get_tree(): this can run before the vehicle is in the tree,
	# and we only ever want THIS vehicle's handles anyway).
	for n in find_children("*", "VehicleDoorHandle", true, false):
		if (n as VehicleDoorHandle).door_id == door_id:
			return n
	return null

## Play a door open/close: a named Blender clip "<door_id>_open"/"_close" if the GLB has one, else a
## code hinge-swing fallback. Runs on the server (logical) and every client (visible swing). The
## per-door open angle / reverse come from the door's VehicleDoorHandle (falls back to the exports).
## `sfx` is false for the late-join replay (the door is set to its CURRENT state — nobody just opened it).
func _apply_door(door_id: String, open: bool, sfx: bool = true) -> void:
	var handle := _door_handle(door_id)
	var reverse: bool = handle.reverse if handle != null else false
	var clip := door_id + ("_open" if open else "_close")
	if _anim != null and _anim.has_animation(clip):
		if sfx:
			_play_door_sfx(door_id, open)
		if reverse:
			_anim.play_backwards(clip)
		else:
			_anim.play(clip)
		return
	var angle: float = handle.open_angle_deg if handle != null else door_open_angle_deg
	# Per-door hinge when the handle names one, else the vehicle's: a cab door turns about the
	# vertical and a bay hatch usually does not.
	var axis: Vector3 = door_hinge_axis
	if handle != null and handle.hinge_axis.length_squared() > 0.000001:
		axis = handle.hinge_axis
	var tw := _swing_door(door_id, open, angle, reverse, axis, not sfx)
	if not sfx:
		return  # late-join replay: nobody just moved it, so there is nothing to hear
	if open or tw == null:
		# Opening, the handle clacks and the leaf starts moving: the sound belongs at the START.
		# A door that SNAPPED (swing turned off) is already shut, so its clang belongs now too.
		_play_door_sfx(door_id, open)
	else:
		# Closing, the clang IS the leaf meeting the frame — wait for the swing to land. kill()
		# does not emit finished, so re-opening mid-close never clangs, which is right: the door
		# never shut.
		tw.finished.connect(_play_door_sfx.bind(door_id, false), CONNECT_ONE_SHOT)

## The open or close sound of one door, played at its leaf so it comes from the right side of the
## cab. No-op on the server and in the editor (see _play_sfx).
func _play_door_sfx(door_id: String, open: bool) -> void:
	if open:
		_play_sfx(sfx_door_open, sfx_door_open_db, sfx_door_open_falloff, sfx_door_open_distance,
				sfx_door_open_attenuation, _door_mesh(door_id))
	else:
		_play_sfx(sfx_door_close, sfx_door_close_db, sfx_door_close_falloff,
				sfx_door_close_distance, sfx_door_close_attenuation, _door_mesh(door_id))

## Fallback for a door with no Blender clip: swing the mesh named door_id to its open or closed
## hinge angle. A Tween drives it, NOT _process or _physics_process — _physics_process_impl
## returns early as soon as the vehicle falls asleep, so a parked truck would freeze its door
## half open, and _process returns early on the server. A Tween runs itself, and runs headless.
##
## It swings on the SERVER as well as on every client, and it has to: _attach_door_handles
## reparents each handle UNDER its door, and the server line-of-sight-checks a toggle against the
## handle's real position. Were the server to snap while clients swing, then for the length of a
## swing the player would be aiming at something the server does not see there.
##
## `instant` skips the swing for a state nobody just changed — the late-join replay, same flag as
## the silent sfx: no one opened it, so there is nothing to watch moving.
## Returns the Tween doing the swinging, or null when the door was put in place at once — the
## caller uses that to decide whether a closing clang has to wait for the leaf to land.
func _swing_door(door_id: String, open: bool, angle_deg: float, reverse: bool,
		axis: Vector3, instant: bool = false) -> Tween:
	var door := _door_mesh(door_id)
	if door == null:
		return null
	if not door.has_meta("rest_basis"):
		door.set_meta("rest_basis", door.transform.basis)
	var target_deg: float = 0.0
	if open:
		target_deg = -angle_deg if reverse else angle_deg
	var running = _door_tweens.get(door_id)
	if running != null and is_instance_valid(running):
		running.kill()  # hammering E must not stack two swings on the same door
		_door_tweens.erase(door_id)
	var from_deg: float = float(door.get_meta("swing_deg", 0.0))
	if instant or door_swing_secs <= 0.0 or not is_inside_tree() \
			or is_equal_approx(from_deg, target_deg):
		_set_door_angle(target_deg, door, axis)
		return null
	# Time it by the distance actually left, so shutting a half-open door does not take as long as
	# shutting a fully open one.
	var span: float = absf(target_deg - from_deg) / maxf(absf(angle_deg), 1.0)
	var tw := create_tween()
	tw.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tw.tween_method(_set_door_angle.bind(door, axis), from_deg, target_deg, door_swing_secs * span)
	_door_tweens[door_id] = tw
	return tw

## Put a door mesh at a hinge angle (deg) and remember it: that angle is the swing's state, and
## the next one starts from it. transform.basis = … on a Node3D is a no-op (transform returns a
## copy), so copy-modify-assign.
func _set_door_angle(deg: float, door: Node3D, axis: Vector3) -> void:
	if not is_instance_valid(door):
		return
	var rest: Basis = door.get_meta("rest_basis")
	var t := door.transform
	t.basis = rest.rotated(axis.normalized(), deg_to_rad(deg))
	door.transform = t
	door.set_meta("swing_deg", deg)
	for id: String in _door_shapes:  # its collision swings with it
		var follows: Variant = (_door_shapes[id] as Array)[1]
		if is_instance_valid(follows) and (follows == door or door.is_ancestor_of(follows)):
			_place_door_shape(id)

# ------------------------------------------------------------------------------
# Audio SFX
# ------------------------------------------------------------------------------
## Fire-and-forget positional sound with its own volume / falloff / cut-off / attenuation, played AT
## `at` (a door mesh, the cab…) or at the vehicle's origin when null. The player node frees itself once
## the sample is over, so nothing accumulates. No-op without a sound, in the editor, and on the
## authority (a game server has no audio: each client fires the sound from the replicated state).
func _play_sfx(stream: AudioStream, db: float, falloff: float, distance: float,
		attenuation: Sfx3D.Attenuation, at: Node3D = null) -> void:
	if _sfx_muted():
		return
	Sfx3D.play(at if at != null else self, stream, db, falloff, distance, attenuation, true)

## True where SFX must not be heard: editor tooling and the game server (the clients play the sounds).
func _sfx_muted() -> bool:
	if Sfx3D.muted():
		return true
	# On top of the shared rule: a networked vehicle is silent on the authority even when that
	# authority is not a headless build (an editor instance running as the server).
	return _is_networked() and GameOrchestrator.is_server()

## SERVER: the driver turns the ignition key (I): on or off, at any speed — an electric motor needs no
## standstill to start, and the driver can always cut it. The engine must be running for the vehicle to
## drive, and a vehicle spawns engine off. The state is replicated, so every client hears the start-up
## + the idle, and a vehicle with a dead engine does not drive (see _physics_process).
## Every press is logged with what came of it: a refused start says nothing on screen.
func toggle_engine() -> void:
	var at : String = "%.0f km/h" % absf(get_display_speed_kmh())
	if not _engine_on and bays.first_engine() == null:
		print("[Vehicle] ignition refused: no motor (%s)" % at)
		return  # nothing to run: an empty bay has no ignition
	if not _engine_on and not energy.has_energy():
		print("[Vehicle] ignition refused: no charge (%s)" % at)
		return  # no charge left in any battery (or no battery at all): no ignition either
	if not _engine_on and failures.is_wrecked():
		print("[Vehicle] ignition refused: wrecked (%s)" % at)
		return  # a wreck (Charpy) never starts again until it is repaired
	set_engine(not _engine_on)
	print("[Vehicle] ignition: %s (%s)" % ["on" if _engine_on else "off", at])

## Engine on/off, on the server as well as on each replica (which gets it replicated). Switching it ON
## plays the start-up sound; the idle loop follows on its own (see _update_engine_idle).
func set_engine(on: bool) -> void:
	if _engine_on == on:
		return
	_engine_on = on
	if on:
		_play_sfx(sfx_engine_start, sfx_engine_start_db, sfx_engine_start_falloff,
				sfx_engine_start_distance, sfx_engine_start_attenuation)
		# Hold the engine loop back until the cranking sample is over, or it would start in the very
		# same frame and drown it — you would only ever hear the idle.
		_engine_sound_wait = sfx_engine_start.get_length() if sfx_engine_start != null else 0.0
	else:
		engine_force = 0.0  # cutting the engine stops powering the wheels at once
		_engine_sound_wait = 0.0  # cut mid-cranking: forget the pending loop
		_play_sfx(sfx_engine_stop, sfx_engine_stop_db, sfx_engine_stop_falloff,
				sfx_engine_stop_distance, sfx_engine_stop_attenuation)

## True while the engine runs (the dashboard / HUD can read it).
func is_engine_on() -> bool:
	return _engine_on

## The engine note. ONE looped sample (recorded at idle) covers the whole rev range: its pitch and its
## volume are pushed up with the engine RPM, which is exactly how a car engine reads to the ear. No
## replication of its own — the engine state and the wheels' speed are already known here, and
## get_engine_rpm() works on a replica too (it is derived from the replicated wheel_kmh). Called every frame.
func _update_engine_sound(delta: float) -> void:
	if _engine_sound_wait > 0.0:
		_engine_sound_wait -= delta  # cranking: the loop waits its turn (see set_engine)
	var running: bool = _engine_on and _engine_sound_wait <= 0.0
	if running != _idle_sfx_on:
		_idle_sfx_on = running
		_start_or_stop_engine_sound(running)
	if _idle_player == null or not _idle_player.playing:
		return
	# Chase the target rev ratio instead of jumping to it: the RPM comes from the (networked, snapped) wheel
	# speed, so a raw follow would step and warble. This is the engine's "inertia".
	var target: float = _rev_ratio()
	_rev = move_toward(_rev, target, sfx_engine_rev_response * delta)
	_idle_rise = move_toward(_idle_rise, 1.0, delta / maxf(sfx_engine_idle_fade_in_s, 0.001))
	_idle_player.pitch_scale = lerpf(1.0, sfx_engine_rev_pitch, _rev)
	_idle_player.volume_db = sfx_engine_idle_db + sfx_engine_rev_db * _rev + _rise_db(_idle_rise)

## The note's loudness offset (dB) [param rise] of the way up from silence (0) to its level (1): a
## linear rise in amplitude, which the ear hears as a smooth swell. Pure, for the tests.
static func _rise_db(rise: float) -> float:
	return linear_to_db(maxf(rise, 0.001))

## Where the engine sits between idle (0.0) and the red line (1.0) right now. THERMAL revs between
## idle_rpm and redline_rpm within each gear (so the note falls back on every shift, like a real
## gearbox); ELECTRIC has no gears: the RPM just tracks the driven wheels' speed up to motor_max_rpm.
func _rev_ratio() -> float:
	# Read from the POWERTRAIN, not from exports: those figures come from the engine that is
	# actually fitted now, so the note follows the part rather than a setting on the chassis.
	var thermal: bool = _powertrain.type == VehiclePowertrain.Type.THERMAL
	var low: float = _powertrain.idle_rpm if thermal else 0.0
	var high: float = _powertrain.redline_rpm if thermal else _powertrain.motor_max_rpm
	return clampf((get_engine_rpm() - low) / maxf(high - low, 1.0), 0.0, 1.0)

## Create + start (or stop) the looping engine player. The node is kept between runs, not freed.
func _start_or_stop_engine_sound(on: bool) -> void:
	if not on:
		if _idle_player != null:
			_idle_player.stop()
		return
	if sfx_engine_idle == null or _sfx_muted():
		return
	if _idle_player == null:
		_idle_player = AudioStreamPlayer3D.new()
		add_child(_idle_player)
	Sfx3D.configure(_idle_player, Sfx3D.as_looping(sfx_engine_idle), sfx_engine_idle_db,
			sfx_engine_idle_falloff, sfx_engine_idle_distance, sfx_engine_idle_attenuation)
	_rev = 0.0  # a fresh start is always at idle: the note climbs from there
	_idle_rise = 0.0  # and from silence (sfx_engine_idle_fade_in_s)
	_idle_player.pitch_scale = 1.0
	_idle_player.play()
	WorldSounds.stay(_idle_player)

## SERVER: the driver presses / releases a horn key. The two horns behave differently on purpose:
##   - normal (H): HELD — a replicated bool, so everyone around hears it for as long as it is held.
##     A tap honks too: the state stays on HORN_MIN_HOLD_S at least (_hold_horn), or a press and its
##     release squashed into one delta update would never reach the clients;
##   - special (Alt+H): ONE SHOT — the sample is played once, in full, on the press (the release does
##     nothing). It is replicated as a counter that ticks up on each press, because a "moment" cannot
##     be carried by an on/off state.
## Only the pilot can honk (checked by the caller in player_server); a driver leaving the seat
## releases the held horn (see server_exit).
func set_horn(on: bool, special: bool = false) -> void:
	if special:
		if on:
			_horn_special_count += 1
			_play_special_horn()  # bench (no replication loop): honk here — muted on a game server
		return
	if on:
		_horn_release_due = false  # pressed again before the tap's honk was over: held from here
		if not _horn_on:
			_horn_hold_left = HORN_MIN_HOLD_S
			_horn_on = true
			_apply_horn(true)
		return
	if not _horn_on:
		return
	if _horn_hold_left > 0.0:
		_horn_release_due = true  # _hold_horn lets go once the honk has had its time
		return
	_horn_on = false
	_apply_horn(false)


## Every physics frame, where the horn is decided (the server, the bench): a tap's honk gets its time
## (HORN_MIN_HOLD_S), then the horn stops if the key came up meanwhile.
func _hold_horn(delta: float) -> void:
	if _horn_hold_left <= 0.0:
		return
	_horn_hold_left -= delta
	if _horn_hold_left <= 0.0 and _horn_release_due:
		_horn_release_due = false
		set_horn(false)

## Start the looping horn. STOPPING is not done here: releasing the key only asks for it, and
## _update_horn takes care of the minimum honk + the fade-out. One player node is reused (kept).
func _apply_horn(on: bool) -> void:
	if not on:
		return  # _update_horn winds it down: hold it to sfx_horn_min_secs, then fade
	if sfx_horn == null or _sfx_muted():
		return
	if _horn_player == null:
		_horn_player = AudioStreamPlayer3D.new()
		add_child(_horn_player)
	Sfx3D.configure(_horn_player, Sfx3D.as_looping(sfx_horn), sfx_horn_db, sfx_horn_falloff,
			sfx_horn_distance, sfx_horn_attenuation)
	_horn_held_secs = 0.0
	_horn_fade_left = 0.0
	_horn_player.play()
	WorldSounds.follow(_horn_player)

## The tail of the held horn, every frame. A real horn is a continuous tone: a quick tap must not be
## chopped mid-sample (hence the minimum honk), and letting go must not cut it dead (hence the fade —
## an abrupt stop on a tone is heard as a click). Pressing again during the fade cancels it.
func _update_horn(delta: float) -> void:
	if _horn_player == null or not _horn_player.playing:
		return
	_horn_held_secs += delta
	if _horn_on:  # still (or again) pressed: full volume, forget any fade in progress
		if _horn_fade_left > 0.0:
			_horn_fade_left = 0.0
			_horn_player.volume_db = sfx_horn_db
		return
	if _horn_held_secs < sfx_horn_min_secs:
		return  # released, but the honk has not reached its minimum length yet — keep blowing
	var fade: float = maxf(sfx_horn_fade_secs, 0.001)
	if _horn_fade_left <= 0.0:
		_horn_fade_left = fade  # start winding down
	_horn_fade_left -= delta
	if _horn_fade_left <= 0.0:
		_horn_player.stop()
		_horn_player.volume_db = sfx_horn_db  # back to the nominal level for the next honk
		return
	_horn_player.volume_db = sfx_horn_db + HORN_FADE_DB * (1.0 - _horn_fade_left / fade)

## One shot of the special horn (air horn / siren): plays the sample once, to its end. Not looped —
## holding Alt+H does not extend it, and it is not cut when the key is released.
func _play_special_horn() -> void:
	_play_sfx(sfx_horn_special, sfx_horn_special_db, sfx_horn_special_falloff,
			sfx_horn_special_distance, sfx_horn_special_attenuation)

# ------------------------------------------------------------------------------
# Driving (runtime only)
# ------------------------------------------------------------------------------
## Client replica: physics is off (server-authoritative), so smoothly interpolate toward the
## latest replicated transform here every render frame — otherwise the truck, and any rider's
## camera glued to a seat, would step at the network rate. Then animate the wheels.
func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	# Sound upkeep — also on the bench (no network), hence before the replica guard below.
	_update_engine_sound(delta)
	_update_horn(delta)
	if _damage_debug and damage.changes != _damage_debug_seen:  # also on the bench: before the guards below
		_draw_damage_debug()
	_update_dents()  # also on the bench, and on a parked replica
	if _crumple != null:
		_crumple.settle(delta)
	if damage.changes != _damage_effects_seen:  # a lamp under a new dent goes dark (and back after a repair)
		_damage_effects_seen = damage.changes
		set_headlights(_headlights_on)
		crumple.show(is_witnessed())
		_apply_torn_wheels()
		_update_smoke()
		_update_sand()
	if damage.changes != _doors_seen and (_dents_view == null or not _dents_view.is_pending()):
		_doors_seen = damage.changes  # a door leaves with the metal that lets it go, not before it is seen to bend
		_apply_torn_doors()
	# Frozen and off the network — a set piece (the main menu's stage): no physics hangs the wheels
	# and no server sends them, so they would sit on their mounts, a whole rest length up in the body.
	# Drawn as a replica that has not heard yet: the rest pose, rolling with the moves it is given.
	if freeze and not _is_networked() and not GameOrchestrator.is_server():
		_update_wheels_visual(delta)
		_update_dust(delta)  # a carried truck still raises its dust: it is seen driving
		_wheels_posed = true
		return
	if _wheels_posed:  # let go: the physics hangs the wheels again, and their meshes with them
		_wheels_posed = false
		for wheel in _wheels:
			if _wheel_visual(wheel) != null:
				_wheel_visual(wheel).position.y = 0.0
	if not _is_networked() or GameOrchestrator.is_server():
		return
	# Smooth for everyone, driver included: the driver is parented to the vehicle, so the camera
	# rides the smoothly-interpolated body (no per-frame world jitter). Server stays authoritative.
	if PropNet.rides_parent(self):
		_interp.update_riding(self, delta)  # on a lift's platform: not from the pose the physics wrote back
	else:
		_interp.update(self, delta)
	_update_wheels_visual(delta)
	_update_dust(delta)
	# A part named in the bay table may not have been created yet — props and their vehicle are
	# recreated independently and in no order. Re-apply until every one has turned up, or a late
	# part stays a loose dynamic body and drops out of the truck while the server holds it pinned.
	if not _net_components.is_empty() and _components_pending():
		_apply_components(_net_components)
	if _cargo_debug:
		_cargo_debug_accum += delta
		if _cargo_debug_accum >= 0.5:  # cheap periodic refresh; this only runs when the toggle is ON
			_cargo_debug_accum = 0.0
			_refresh_cargo_debug()

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	# Perf bucket (dormant unless the server rig is armed): the body has many early returns, so it is
	# wrapped rather than bracketed in place.
	if not PropNet.prof_on:
		_physics_process_impl(delta)
		return
	var _tv: int = Time.get_ticks_usec()
	_physics_process_impl(delta)
	PropNet.prof_vehicle_usec += Time.get_ticks_usec() - _tv
	PropNet.prof_vehicle_calls += 1

func _physics_process_impl(delta: float) -> void:
	# Before the replica guard below: a client has physics off but still hears its own tyres.
	_update_tyre_audio(delta)
	_hold_horn(delta)  # nothing to do on a replica, which is told the horn's state
	# And sees their dust: keep the cached ground family fresh from HERE, the only place a probe works
	# (the dust itself is raised from _process, on the smoothed pose).
	if dust != null and DustEmitter.enabled() and _dust_probe_wanted():
		_scrub_surface_family()
	if not _is_networked() or GameOrchestrator.is_server():
		crumple.tick(delta)
	if _is_networked():
		# Server-authoritative: only the game server simulates + replicates. The client replica
		# has physics off; its smoothing + wheels are done in _process.
		if not GameOrchestrator.is_server():
			return
		_release_vanished_occupants()  # free seats + bed slots whose player disconnected (node freed)
		_apply_adopted_velocity()
		_track_suspension_shocks(delta)  # before the parked early-return: a knock wakes nothing up
		if OS.is_debug_build():
			_log_knock()
		# Parked (asleep, no pilot) <-> moving edge for the NPC navmesh. Detected HERE, on the actual
		# `sleeping` state, rather than where the settle block below sets it: Jolt also sleeps a body
		# on its own and wakes it on any collision, and neither passes through that block.
		var _parked_now: bool = sleeping and not is_instance_valid(_pilot)
		if _parked_now != _nav_parked:
			_nav_parked = _parked_now
			_nav_obstacle_set_parked(_parked_now)
		# A parked truck (asleep, nobody aboard) cannot change grip, tip over or shift its load between
		# two ticks: the wheel-contact, rollover and bay scans run at 6 Hz instead of 60 (16 parked
		# trucks cost ~1 ms of every physics step at the depot). Anything that would matter — a crate
		# thrown into the bay, a collision — wakes the body, and the full cadence resumes.
		_parked_scan_phase += 1
		if not _nav_parked or _parked_scan_phase % 10 == 0:
			_apply_surface_grip()  # grip follows the surface under each wheel (bridge deck vs terrain)
			_check_rollover_unlock()  # spill the load if the truck is tipped over
			_scan_bay_for_settled_cargo()  # lock a crate that FELL/bounced into the bay (carry-drop already locks)
		_pin_locked_cargo()  # hold the load rigidly in the bed (constant local pose) as the truck moves
		bays.pin()  # and the bolted-in parts, which drift the same way for the same reason
		_rebind_restored_components()
		# Settle & sleep an idle vehicle. Wheel-suspension micro-forces on the
		# terrain trimesh otherwise keep the body awake forever, wandering by
		# millimetres every tick — replicated to every client as endless
		# "dancing". Once quasi-still with no pilot, put the body to sleep
		# explicitly and skip the drive/brake force application (any force
		# re-wakes it). A pilot entering, or a real collision, wakes it again.
		if not is_instance_valid(_pilot) \
				and linear_velocity.length_squared() < 0.01 \
				and angular_velocity.length_squared() < 0.01 \
				and not _water.wet:
			_idle_still_ticks += 1
			# A full second quasi-still before freezing: the suspension needs
			# time to finish settling, or the pose is frozen with one side
			# still compressed (a wheel visually sunk into the ground).
			if _idle_still_ticks >= 60:
				if not sleeping:
					linear_velocity = Vector3.ZERO
					angular_velocity = Vector3.ZERO
					engine_force = 0.0
					sleeping = true
				_wind_on_doors()  # parked too: a gust slams a door left open
				_replicate_transform()  # still replicate doors/headlights/etc.
				return
		else:
			_idle_still_ticks = 0
			if sleeping and is_instance_valid(_pilot):
				sleeping = false  # pilot back on board: resume simulation
		_wind.update(self, delta)
		_water.update(self, delta)
		# A driver is aboard: they steer and brake even with a DEAD ENGINE — only the propulsion is
		# gated on the engine (handled inside _apply_drive). Start the engine with the ignition key (I).
		if is_instance_valid(_pilot):
			_apply_drive(delta)
		elif _handbrake:
			_hold_handbrake(delta)  # parked: the hand brake stays on after the driver leaves
		else:
			_coast_no_driver()  # no driver: cut the drive (or it powers on forever) + bleed speed
		# Safety net: a truck that tunneled under the planet surface (the same net the player has).
		_catch_if_below_surface()
		_wind_on_doors()  # an open door the airflow presses shut slams (replicated with the doors)
		_replicate_transform()
		return
	# Standalone (a vehicle dropped straight into a scene, with no uuid): it still holds its load
	# and rights itself, but nobody can take the wheel — driving is the server's, through a seat.
	_wind.update(self, delta)
	_water.update(self, delta)
	_track_suspension_shocks(delta)
	_apply_surface_grip()
	_check_rollover_unlock()
	_pin_locked_cargo()
	bays.pin()
	_scan_bay_for_settled_cargo()
	if _handbrake:
		_hold_handbrake(delta)
	else:
		_coast_no_driver()  # no driver: cut the drive (or it powers on forever) + bleed speed

## Give each wheel the grip of whatever it is standing on.
##
## Needed because Godot's raycast vehicle ignores the ground body's
## PhysicsMaterial entirely (see [member wheel_friction_slip_default]), so a
## bridge deck and the terrain are indistinguishable to it however they are
## authored. A body states its grip through [constant GRIP_META]; anything that
## does not simply gets the default, which is the value every wheel used to be
## given unconditionally — so this changes nothing until a surface asks it to.
func _apply_surface_grip() -> void:
	# No ray cast this frame (asleep / frozen / just woken): the contact bodies may point at freed
	# colliders, and the grip cannot have changed anyway since the wheels did not move.
	if _wheel_contacts_frame != Engine.get_physics_frames():
		return
	for wheel in _wheels:
		var slip := wheel_friction_slip_default
		if wheel.is_in_contact():
			var ground := wheel.get_contact_body()
			if ground != null and ground.has_meta(GRIP_META):
				slip = float(ground.get_meta(GRIP_META))
		wheel.wheel_friction_slip = slip
	if PropNet.prof_on:
		_log_wheel_contacts()


## Diagnostic for "the bridge feels slippery", dormant unless the server perf
## rig is armed. It distinguishes the three causes that look identical from the
## driver's seat:
##   · the contact body ALTERNATING between two colliders — overlapping bodies,
##     which is what LOD-owned bridges used to produce;
##   · is_in_contact() FLICKERING — the suspension unloading over a step or a
##     seam, which costs grip because the friction budget is proportional to
##     suspension force;
##   · a low skid factor with a stable contact — a genuine grip shortfall, the
##     only one wheel_friction_slip can fix.
func _log_wheel_contacts() -> void:
	_grip_log_ticks += 1
	if _grip_log_ticks < 30:
		return
	_grip_log_ticks = 0
	var parts: PackedStringArray = []
	for wheel in _wheels:
		var ground := wheel.get_contact_body()
		parts.append("%s:%s skid=%.2f on=%s" % [wheel.name,
				"air" if ground == null else ground.name,
				wheel.get_skidinfo(), wheel.is_in_contact()])
	print("[Vehicle grip] " + " | ".join(parts))


## Server: replicate position/rotation to clients when they change (same shape as a rock).
## Client: the replica is frozen (no physics), so roll + steer the wheels visually from
## the replicated speed (position delta) and steer angle.
func _update_wheels_visual(delta: float) -> void:
	# Position delta measured in the PARENT's frame, never in world space: a parked truck on a
	# spinning planet sweeps through world space at surface speed, which would roll the wheels of a
	# stationary vehicle (and in bursts, since the planet transform only refreshes a few times a
	# second while this runs every frame).
	var vel: Vector3 = position - _wheel_last_pos
	_wheel_last_pos = position
	var fwd_speed: float = vel.dot(-transform.basis.z) / maxf(delta, 0.0001)
	shown_speed_kmh = fwd_speed * 3.6
	var spin: float = fwd_speed / maxf(wheel_radius, 0.01) * delta
	var index: int = 0
	for wheel in _wheels:
		if wheel.use_as_steering:
			wheel.rotation.y = _net_steering
		var visual: Node3D = _wheel_visual(wheel)
		if visual != null:
			visual.position.y = _replica_wheel_height(index, wheel)
			_spin_wheel_visual(wheel, -spin)
		index += 1
	_update_steering_wheel(_net_steering)  # turn the volant on the replica too (no-op if absent)

## Client: raise the tyres' dust for this frame (see VehicleDust), and the water it goes through (BodySplash).
func _update_dust(delta: float) -> void:
	if _girth == Vector3.ZERO:
		var bounds := _body_local_aabb(self)
		_girth = bounds.size
		_foot = -bounds.position.y
	_splash.update(self, delta, _girth, _foot)
	if dust == null:
		return
	if _dust == null:
		_dust = VehicleDust.new(self)
	_dust.update(delta, _scrub_family)


## Where each DRIVEN tyre touches the ground, in world space: the bottom of its visible wheel (posed
## from the replicated suspension on a client). Only the driven wheels: they are the ones that dig.
func dust_contacts() -> Array[Vector3]:
	var out: Array[Vector3] = []
	var down: Vector3 = -global_basis.y.normalized()
	for wheel in _wheels:
		if not wheel.use_as_traction:
			continue
		var visual: Node3D = _wheel_visual(wheel)
		var centre: Vector3 = visual.global_position if visual != null else wheel.global_position
		out.append(centre + down * wheel_radius)
	return out


## The steer angle (rad) this vehicle is actually showing, whichever side we are on. The server and
## the bench have the real physics value; a replica has physics off and only knows what was sent.
func _current_steer_angle() -> float:
	if _is_networked() and not GameOrchestrator.is_server():
		return _net_steering
	return steering


## Surface family under a steered wheel, cached. The probe is a raycast plus a biome lookup: it costs
## far too much to run every physics tick, and the ground under a vehicle does not change that fast.
##
## Sampled HERE, from a physics frame, on purpose. direct_space_state is unusable outside one, so a
## probe called from _process silently reports nothing at all -- which reads as an unknown surface
## rather than as a bug.
func _scrub_surface_family() -> StringName:
	if _scrub_family_age < SCRUB_SAMPLE_S:
		return _scrub_family
	_scrub_family_age = 0.0
	# Probed from the VEHICLE, never from a wheel. SurfaceProbe excludes the node it starts from, and it
	# can only exclude a CollisionObject3D -- a VehicleWheel3D is not one, so a ray fired from a wheel
	# would not exclude the truck and MASK_OBSTACLE contains the vehicle layer: the first thing hit
	# would be the truck's own chassis, and it would confidently report the truck's material as the
	# ground. The body centre is a couple of metres from the tyres; the surface does not change over it.
	_scrub_family = SurfaceProbe.family_under(self, SurfaceProbe.down_of(self),
			SurfaceProbe.FOOT_REACH_M, Globals.MASK_OBSTACLE)
	_scrub_probed = true
	return _scrub_family


## Whether the dust needs the ground probed now. Every vehicle this client holds (replicated out to
## 200 m, parked ones included) would cast a ray every SCRUB_SAMPLE_S for it; a parked one raises no
## dust and stands on the ground it was sampled on, and one past the dust's own cull distance is not
## drawn. A first sample is always taken, so a vehicle pulling away starts with a family.
func _dust_probe_wanted() -> bool:
	if not _scrub_probed:
		return true
	if absf(get_display_speed_kmh()) < DUST_PROBE_MIN_KMH:
		return false
	var cam: Camera3D = get_viewport().get_camera_3d() if is_inside_tree() else null
	return cam == null or cam.global_position.distance_to(global_position) <= DustEmitter.CULL_DISTANCE_M


## The two tyre sounds. They are NOT two versions of one event -- they answer different questions and
## simply happen to share a threshold:
##
##   SCUFF -- the tyre shoved sideways across the ground. Driven by the steering RATE, so holding full
##     lock is silent and only TURNING makes noise. A manoeuvre sound: it belongs to parking pace, and
##     stands down once the vehicle is rolling fast enough for the roll to cover it.
##   ROLL -- the tyres simply going round. Driven by SPEED alone, turning or not, held for the whole
##     drive.
##
## Each is a single HELD loop -- never a stream of one-shots, which pile up on the tail of the one
## before until a single turn sounds like a crowd. Runs on every client and on the bench, silent on the
## game server (Sfx3D.muted): each client plays them from the replicated state rather than being told.
func _update_tyre_audio(delta: float) -> void:
	if Sfx3D.muted():
		return
	_scrub_family_age += delta
	var angle: float = _current_steer_angle()
	var rate: float = absf(angle - _scrub_last_steer) / maxf(delta, 0.0001)
	_scrub_last_steer = angle
	# Two sounds, two unrelated questions. The scuff is about the STEERING: the tyre is being shoved
	# sideways across the ground, which only happens while the wheel is actually being turned. The roll
	# is about the SPEED and nothing else: the tyres are going round, turning or not.
	var speed_kmh: float = absf(get_display_speed_kmh())
	# The roll is a RAMP, not a gate: its level is the speed as a fraction of sfx_wheel_roll_kmh. At a
	# standstill it is zero and the loop is stopped outright; it grows with the speed and holds at full
	# from that speed up.
	var roll_target: float = 0.0
	if sfx_wheel_roll != null:
		roll_target = clampf(speed_kmh / maxf(sfx_wheel_roll_kmh, 0.1), 0.0, 1.0)
	# The scuff still stands down once the roll is at full level: past that speed a manoeuvre scuff is
	# not what the tyres are doing any more.
	var turning: bool = rate >= sfx_wheel_scrub_min_rate
	# Off the ground the tyres touch nothing: no scuff at all, and the roll fades out like their dust
	# (VehicleDust.ground_share) -- after a big bump it kept rubbing all the way through the air
	# (2026-10-16). Back on the ground it is whole again at once: the landing.
	var grounded: bool = wheels_grounded if _is_networked() else _driven_wheels_grounded()
	_tyre_ground = VehicleDust.ground_share(_tyre_ground, grounded, delta)
	var want_slow: bool = turning and grounded and roll_target < 1.0 and sfx_wheel_scrub != null
	roll_target *= _tyre_ground
	# Started only from silence: a turn held for seconds keeps the sound it began with. That IS the
	# no-overlap rule -- and it is also when a fresh sample is drawn, the only moment variation is heard
	# as variation rather than as a stutter.
	if want_slow and _scrub_slow_level <= 0.0:
		_start_slow_scrub()
	if roll_target > 0.0 and _roll_level <= 0.0:
		_start_wheel_roll()
	# Both envelopes are driven every tick, including one that is winding down: pulling away then hands
	# over from scuff to roll as a crossfade instead of a cut.
	_scrub_slow_level = _drive_tyre_loop(_scrub_slow_player, _scrub_slow_level, 1.0 if want_slow else 0.0,
			0.0, sfx_wheel_scrub_fade_secs, sfx_wheel_scrub_db, delta)
	# The roll's level follows the speed, and so does its pitch: the faster the tyres turn, the louder
	# and higher (VehicleTyreSound). Under the configured sfx_wheel_roll_db, which is the top and the cap.
	var roll_db: float = sfx_wheel_roll_db + VehicleTyreSound.roll_db(speed_kmh, sfx_wheel_roll_kmh,
			sfx_wheel_roll_top_kmh, sfx_wheel_roll_db_per_doubling)
	_roll_level = _drive_tyre_loop(_roll_player, _roll_level, roll_target,
			sfx_wheel_roll_attack_secs, sfx_wheel_scrub_fade_secs, roll_db, delta)
	if _roll_level > 0.0:
		_roll_player.pitch_scale = VehicleTyreSound.roll_pitch(speed_kmh, sfx_wheel_roll_kmh,
				sfx_wheel_roll_top_kmh, sfx_wheel_roll_low_pitch, sfx_wheel_roll_high_pitch)


## Move one held loop toward `target` (0 = silent, 1 = full), no faster than `attack` going up or
## `release` coming down, and stop it once it truly reaches silence. Returns the new level for the
## caller to store -- GDScript has no by-reference, and sharing this is what keeps the two sounds from
## drifting apart as one of them gets tuned.
##
## A LEVEL rather than an on/off flag, because the roll is a ramp: it is as loud as the vehicle is
## fast. The scuff simply passes 1 or 0 and gets the fade it always had.
func _drive_tyre_loop(player: AudioStreamPlayer3D, level: float, target: float,
		attack: float, release: float, db: float, delta: float) -> float:
	var ramp: float = maxf(attack if target > level else release, 0.001)
	var next_level: float = move_toward(level, clampf(target, 0.0, 1.0), delta / ramp)
	if player == null or not is_instance_valid(player):
		# No player, so no sound, so no level -- returning the ramped value would strand it above zero
		# and the caller only ever (re)starts a loop FROM zero: the sound would go missing for good.
		return 0.0
	if next_level <= TYRE_SILENT:
		if player.playing:
			player.stop()
		return 0.0
	player.volume_db = db + linear_to_db(next_level)
	# The cap follows the level (see Sfx3D.configure). Left at the top level it was set to, the distance
	# gain lifted the driver -- a metre from the source, well inside the falloff -- straight onto it: in
	# the cab the roll sounded at full from walking pace, its speed curve and its fades flattened away.
	player.max_db = player.volume_db
	return next_level


## The node a scrub sound comes from: a steered wheel, so the noise sits where the rubber is. ONE of
## them, not both -- two players running the same loop is the overlap we are avoiding, and 1.5 m apart
## nobody could tell them apart anyway.
func _scrub_host() -> Node3D:
	for wheel in _wheels:
		if wheel.use_as_steering:
			return wheel
	return self


## Get a player parented to the current host, reusing the one we have. The parent check matters: the
## wheels are rebuilt whenever a dimension changes, which frees whatever hung under them.
func _tyre_player_on(existing: AudioStreamPlayer3D, host: Node3D) -> AudioStreamPlayer3D:
	if existing != null and is_instance_valid(existing) and existing.get_parent() == host:
		return existing
	if is_instance_valid(existing):
		existing.queue_free()
	var player := AudioStreamPlayer3D.new()
	host.add_child(player)
	return player


## Begin the manoeuvre scuff: a sample drawn from the set, never the same one twice running.
func _start_slow_scrub() -> void:
	var sample: AudioStream = sfx_wheel_scrub.pick(_scrub_surface_family(), _scrub_last_sample)
	if sample == null:
		return
	_scrub_last_sample = sample
	_scrub_slow_player = _tyre_player_on(_scrub_slow_player, _scrub_host())
	Sfx3D.configure(_scrub_slow_player, Sfx3D.as_looping(sample), sfx_wheel_scrub_db,
			sfx_wheel_scrub_falloff, sfx_wheel_scrub_distance, sfx_wheel_scrub_attenuation)
	_scrub_slow_player.pitch_scale = sfx_wheel_scrub.random_pitch()
	_scrub_slow_player.volume_db = sfx_wheel_scrub_db + linear_to_db(TYRE_SILENT)
	_scrub_slow_player.play()
	WorldSounds.stay(_scrub_slow_player)


## Begin the rolling noise: always the same loop, so no pick and no pitch jitter -- a constant noise
## whose pitch changed every time you pulled away would be heard as a different vehicle each time.
##
## Hosted on the VEHICLE, not on a steered wheel like the scuff: every wheel rolls, so the noise
## belongs to the whole machine rather than to one corner of it.
func _start_wheel_roll() -> void:
	_roll_player = _tyre_player_on(_roll_player, self)
	Sfx3D.configure(_roll_player, Sfx3D.as_looping(sfx_wheel_roll), sfx_wheel_roll_db,
			sfx_wheel_scrub_falloff, sfx_wheel_scrub_distance, sfx_wheel_scrub_attenuation)
	_roll_player.volume_db = sfx_wheel_roll_db + linear_to_db(TYRE_SILENT)
	_roll_player.play()
	WorldSounds.stay(_roll_player)

## Speed shown on the HUD: real physics speed on the server/bench; on a client replica (frozen,
## linear_velocity is 0) use the speed replicated by the server — deriving it from the
## interpolated position gave wrong/jumpy readings.
func get_display_speed_kmh() -> float:
	if _is_networked() and not GameOrchestrator.is_server():
		return _net_speed
	return linear_velocity.length() * 3.6

## SERVER: uuid of the node this vehicle's replicated (PARENT-LOCAL) position is expressed in.
##
## Unlike every other prop, a Vehicle replicates its transform here instead of through PropNet, and
## this payload never carried a parent_id — which is safe only as long as the receiver's idea of the
## parent matches ours. The origin rebase can break that tie: server.gd create_generic_object routes
## a spawn that arrives WITHOUT a parent into the owning planet's physics world, so `position`
## becomes planet-local while Horizon still has parent "" and would read those metres as universe
## coordinates (that exact mismatch teleported the player 3.3e10 m into deep space; see
## player_server._net_parent_uuid). Sending the parent alongside the position — on change, exactly
## like PropNet.server_tick does for every other prop — makes the frame explicit and self-heals a
## stale record, whichever parent the spawn actually arrived with.
func _net_parent_id() -> String:
	var parent: Node = get_parent()
	if parent != null and "uuid" in parent:
		return str(parent.uuid)
	return ""

func _replicate_transform() -> void:
	var my_pos: Vector3 = snapped(position, Vector3(0.005, 0.005, 0.005))
	var my_rot: Vector3 = snapped(rotation, Vector3(0.005, 0.005, 0.005))
	var my_parent_id: String = _net_parent_id()
	odometer.track(position, my_parent_id, _driven_wheels_grounded())  # a fall is not a drive
	if _full_resend_in > 0.0:
		_full_resend_in -= get_physics_process_delta_time()
		if _full_resend_in <= 0.0:
			_forget_sent()
	var data: Dictionary = {}
	for part in _net_parts():
		part.write_changes(data)
	# The parent goes out WITH the position it qualifies, in the same payload — never in a message of
	# its own, so the receiver can never apply a local position in the previous frame.
	if my_parent_id != _net_last_parent_id:
		data["parent_id"] = my_parent_id
		data["position"] = my_pos
		_net_last_parent_id = my_parent_id
		_net_last_position = my_pos
	if my_pos != _net_last_position:
		data["position"] = my_pos
		_net_last_position = my_pos
	if my_rot != _net_last_rotation:
		data["rotation"] = my_rot
		_net_last_rotation = my_rot
	var state: Dictionary = full_state()
	for key: String in state:
		if not _net_sent.has(key) or _net_sent[key] != state[key]:
			data[key] = state[key]
			_net_sent[key] = state[key]
	if data.is_empty():
		return
	emit_signal("hs_server_prop_update", uuid, data, type_name, has_parent)


## The vehicle's replicated state as it is now: every key, with its value even when it is the default
## (a door never opened is false, an empty seat is ""). Keys are snake_case, seats and bays by
## VehicleNetKey. The transform goes out by its own rules (_replicate_transform), and the parts' keys
## by theirs (VehicleNetPart). Every key must be whitelisted in horizonserver's vehicle_def.json.
func full_state() -> Dictionary:
	return {
		"pilot_uuid": _pilot_uuid_now(),
		"speed": snappedf(linear_velocity.length() * 3.6, 0.1),
		"wheel_kmh": snappedf(get_wheel_kmh(), 0.1),
		"grounded": _driven_wheels_grounded(),
		"power": snappedf(_power_share, POWER_STEP),
		"cargo_mass": snappedf(get_cargo_mass(), 0.1),
		"handbrake": _handbrake,
		"mass": snappedf(mass, 0.1),  # total weight (empty + cargo + seated players)
		"headlights": _headlights_on,
		"steering": snappedf(steering, 0.01),
		"horn": _horn_on,
		"horn_special": _horn_special_count,
		"engine": _engine_on,
		# Velocity in the vehicle's own axes, for a hand-over: the server taking a moving truck
		# over (server_adopt_state) gives it back its speed instead of stopping it dead. Body axes,
		# so it does not depend on the frame each server expresses world vectors in.
		"velocity_local": _velocity_local_now(),
		"doors": _door_state.duplicate(),
		"seats": _seat_occupancy_now(),
		"components": bays.occupancy(),
		"suspension": _sample_suspension(),
	}


## SERVER: forget what was sent, so the next tick sends the whole state again (the spawn resend; a
## bay table rebuilt from the database).
func _forget_sent() -> void:
	_net_sent.clear()
	for part in _net_parts():
		part.forget_sent()


## The state that replicates as parts of its own (VehicleNetPart): written by _replicate_transform,
## read back by client_channel_data_update and server_adopt_state.
func _net_parts() -> Array[VehicleNetPart]:
	return [odometer, limiter, cruise, shocks, impacts, damage, screen_mode, chart_view, spawned_by]

## CLIENT: mirror the replicated bay table onto our own bays, so the HUD and the rev counter tell
## the truth about a truck someone else has been working on.
##
## The part itself is resolved out of our OWN children: a fitted component is reparented to the
## vehicle, so if we can see the truck we can see what is in it. That hands the replica the real
## spec — and therefore the real top speed — rather than a guess. A bay whose part has not arrived
## yet stays empty and fills in on a later update, instead of inventing one.
## CLIENT: true when the table names a part we have not resolved yet, so it is worth re-applying.
func _components_pending() -> bool:
	for slot in bays.all():
		if str(slot.occupant_uuid) != "" and slot.occupant == null:
			return true
	return false

func _apply_components(table: Dictionary) -> void:
	for slot in bays.all():
		var wanted: String = str(table.get(VehicleNetKey.of(slot), ""))
		slot.occupant_uuid = wanted
		slot.occupant = null
		if wanted == "":
			continue
		for child in get_children():
			if child is VehicleComponent and str(child.uuid) == wanted:
				# Hold it, through the bay's own seating — the same call the server makes. Knowing
				# WHICH part is in a bay is not enough on a replica: the part arrives as an ordinary
				# dynamic prop, so it simply falls out of the truck while the server keeps it
				# pinned, and the server's figures and what the player sees then disagree.
				slot.seat(child)
				break
	bays.rebuild_drive_spec()
	# And re-sync the powertrain, which on a REPLICA nothing else ever does: _sync_powertrain is
	# called from _apply_drive, and that is server-only. The client was left with the helper's
	# defaults (9000 rpm, 45 km/h), so the rev counter jumped to full scale the moment the truck
	# crept forward with the hand brake off.
	_sync_powertrain()

## SERVER: pick up parts restored from the database and put them back in charge of their bay.
## Without this a fitted component comes back parented to the truck with the right pose but frozen
## by nobody, so it drops straight through the floor. Stops as soon as every part that names a bay
## has found it, or when the window runs out.
func _rebind_restored_components() -> void:
	if _rebind_frames <= 0:
		return
	_rebind_frames -= 1
	if _rebind_frames % REBIND_EVERY_FRAMES != 0:
		return
	# Restored parts FIRST, and the factory fit only once they have had time to come back. A prop
	# and its vehicle are recreated independently, so right after a spawn the bays look empty even
	# on a truck somebody equipped: fitting the factory set now would bolt a second engine on top
	# of one already on its way back.
	if _rebind_frames <= REBIND_WINDOW_FRAMES / 2:
		_fit_factory_components()
	if bays.rebind() > 0:
		_net_sent.erase("components")  # the table back onto the wire: the replicas need it too

## SERVER: turn the chassis's factory engines into REAL parts sitting in its bays — once, ever.
##
## Until they are props they are ghosts: the drive model counts them, nothing can take them out,
## and a truck with four empty bays still drives off. Spawning them means what you see in the bays
## IS what drives the truck, which is the whole point of the feature.
##
## The uuid is DERIVED from the vehicle and the bay (stable_uuid), never random. A restart therefore
## recreates the SAME uuid and upserts it, instead of adding a second set every time — the failure
## that once doubled the whole world's contents. Nothing is installed here: the parts are spawned
## parented to us, carrying their slot_id, and rebind() above adopts them on a later frame. One path
## for parts that come from the factory and parts that come back from the database.
func _fit_factory_components() -> void:
	if _factory_fitted or factory_components.is_empty() or str(uuid) == "":
		return
	var free_bays: Array = []
	for s in bays.all():
		if s.is_free():
			free_bays.append(s)
	if free_bays.is_empty():
		_factory_fitted = true  # already equipped (restored from the database): nothing to do
		return
	var i: int = 0
	for spec in factory_components:
		if spec == null or str(spec.scene_path) == "" or i >= free_bays.size():
			continue
		var slot: Node = free_bays[i]
		i += 1
		var pose: Transform3D = global_transform.affine_inverse() * slot.global_transform
		NetworkOrchestrator.spawn_prop_authoritative({
			"type": "vehicle_component",
			"uuid": PropSpawn.stable_uuid("%s:%s" % [str(uuid), VehicleNetKey.of(slot)]),
			"position": {"x": pose.origin.x, "y": pose.origin.y, "z": pose.origin.z},
			"rotation": _euler_dict(pose.basis.get_euler()),
			"scenename": str(spec.scene_path).trim_prefix("res://"),
			"parent_id": str(uuid),
			"slot_id": VehicleNetKey.of(slot),
		})
	_factory_fitted = true

## Euler angles as the dictionary the network carries.
func _euler_dict(e: Vector3) -> Dictionary:
	return {"x": e.x, "y": e.y, "z": e.z}

## SERVER: current per-seat occupancy (seat name -> occupant uuid, "" when free). Replicated so ANY
## client can tell a seat is taken (driver AND passenger, one system — see PlayerClient._seat_is_taken).
func _seat_occupancy_now() -> Dictionary:
	var occ: Dictionary = {}
	for seat in _seats():
		occ[VehicleNetKey.of(seat)] = seat.occupant_uuid
	return occ

## A wheel's mount as built (_make_wheel). See [method _restore_wheel_mounts].
const WHEEL_MOUNT_META := &"wheel_mount"
## On a CollisionShape3D built from a col_* mesh: the zone a blow there damages (charpy_zone).
const CHARPY_ZONE_META := &"charpy_zone"
## On a wheel torn off (Charpy): set when its state was applied, to tell a new tear from one already done.
const TORN_WHEEL_META := &"charpy_torn"


func _enter_tree() -> void:
	server_reparenting = false
	_restore_wheel_mounts()
	if _spawned:
		_charpy_watch(true)  # back from a reparent (a lift, the teleporter); the first time is _ready's


## Put every wheel back on its mount before the wheels enter the tree with us.
##
## A VehicleWheel3D reads its suspension mount AND the direction of its ray from its own transform
## when it enters the tree — and VehicleBody3D rewrites that transform every physics step with the
## hanging, steered, SPINNING wheel. Any reparent (onto a vehicle lift's platform, the teleporter)
## therefore re-mounted each wheel where its hub hung, its ray along whatever way the wheel had
## rolled: sideways, up into the engine bay. No ray met the ground, the truck sat on its chassis with
## the engine roaring — stuck and looking broken (2026-10-15). The parent's ENTER_TREE runs before its
## children's, so the wheels read their mount again.
func _restore_wheel_mounts() -> void:
	for wheel in _wheels:
		if is_instance_valid(wheel) and wheel.has_meta(WHEEL_MOUNT_META):
			wheel.transform = wheel.get_meta(WHEEL_MOUNT_META)


## The wheels, as VehicleFrame moves them: their mount is what they hang from.
func hung_wheels() -> Array[VehicleWheel3D]:
	return _wheels


## Where [param wheel] hangs from now (the vehicle's frame).
func wheel_mount(wheel: VehicleWheel3D) -> Transform3D:
	return wheel.get_meta(WHEEL_MOUNT_META, wheel.transform)


## Hang [param wheel] from [param mount], as low under it as it was. A wheel reads its mount when it enters the tree: it leaves
## and comes back.
func set_wheel_mount(wheel: VehicleWheel3D, mount: Transform3D) -> void:
	var ride := wheel_mount(wheel).affine_inverse() * wheel.transform
	wheel.set_meta(WHEEL_MOUNT_META, mount)
	var index := wheel.get_index()
	remove_child(wheel)
	wheel.transform = mount
	add_child(wheel)
	move_child(wheel, index)
	wheel.transform = mount * ride
	shocks.forget()


## The doors' (and hatches') own collision shapes.
func door_collisions() -> Array[CollisionShape3D]:
	var out: Array[CollisionShape3D] = []
	for entry: Array in _door_shapes.values():
		if is_instance_valid(entry[0]):
			out.append(entry[0] as CollisionShape3D)
	return out


## The steering wheel and its hub: they move with the body they are fixed to.
func steering_parts() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for part: Node3D in [_steering_wheel, _steering_hub]:  # the grips are put on the wheel every frame
		if is_instance_valid(part):
			out.append(part)
	return out


## Server: a truck leaving the tree stops blocking NPCs where it stood — whether it is gone or only
## moving (the teleporter reparents it to another body).
func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	_charpy_watch(false)
	if _dust != null:
		_dust.release()  # its cloud lives in the parent's frame, not under us
	if _is_networked() and GameOrchestrator.is_server() and _nav_parked:
		_nav_parked = false
		_nav_obstacle_set_parked(false)


## Server: tell the clients to despawn this vehicle when it is DESTROYED, not when it merely changes
## parent — a reparent takes it out of the tree and back, and used to delete it, load included, from
## Horizon and the base. Same rule as PropSync._notification.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _server_live and not server_reparenting and _is_networked():
		emit_signal("hs_server_prop_delete", uuid, type_name)

# ------------------------------------------------------------------------------
# NPC navigation: a parked vehicle is an obstacle
# ------------------------------------------------------------------------------

## SERVER: register / unregister this vehicle's footprint as a carved obstacle with the NPC navmesh
## cache and mark the boxes under it for a re-bake — both when it parks (NPCs must walk around it) and
## when it drives off (the hole must close). Only PARKED vehicles count: a moving truck would leave a
## trail of stale holes behind it, and NPCs do not path around moving things anyway.
func _nav_obstacle_set_parked(on: bool) -> void:
	var bb: AABB = _nav_footprint_get()
	if not bb.has_volume():
		return  # no collision yet (bench / not rebuilt): nothing to register
	if on:
		var lo := bb.position
		var hi := bb.end
		NpcNavCache.set_static_obstacle(self, PackedVector3Array([
			Vector3(lo.x, 0.0, lo.z), Vector3(hi.x, 0.0, lo.z), Vector3(hi.x, 0.0, hi.z), Vector3(lo.x, 0.0, hi.z),
		]), lo.y, bb.size.y, true)
	else:
		NpcNavCache.clear_static_obstacle(self)
	NpcNavCache.invalidate_around_all(global_position, Vector2(bb.size.x, bb.size.z).length() * 0.5 + 2.0)

## The body's own compound collision as one local AABB, computed once per _rebuild.
func _nav_footprint_get() -> AABB:
	if not _nav_footprint_valid:
		var shapes: Array = []
		for c in get_children():
			if c is CollisionShape3D:
				shapes.append(c)
		_nav_footprint = nav_footprint_aabb(shapes)
		_nav_footprint_valid = true
	return _nav_footprint

## Merged local AABB of a list of CollisionShape3D nodes (each corner passed through the node's own
## transform). Only the body's DIRECT CollisionShape3D children belong here — the seat / cargo / loading
## zones are Area3D grandchildren and must not fatten the footprint. Boxes and convex hulls are exact;
## anything else is measured through its debug mesh.
static func nav_footprint_aabb(shapes: Array) -> AABB:
	var out := AABB()
	var first := true
	for cs in shapes:
		if not (cs is CollisionShape3D) or (cs as CollisionShape3D).shape == null:
			continue
		var shape: Shape3D = (cs as CollisionShape3D).shape
		var corners := PackedVector3Array()
		if shape is BoxShape3D:
			var h: Vector3 = (shape as BoxShape3D).size * 0.5
			corners = _aabb_corners(AABB(-h, h * 2.0))
		elif shape is ConvexPolygonShape3D:
			corners = (shape as ConvexPolygonShape3D).points
		else:
			corners = _aabb_corners(shape.get_debug_mesh().get_aabb())
		for c: Vector3 in corners:
			var w: Vector3 = (cs as CollisionShape3D).transform * c
			if first:
				out = AABB(w, Vector3.ZERO)
				first = false
			else:
				out = out.expand(w)
	return out

static func _aabb_corners(bb: AABB) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in 8:
		out.append(bb.get_endpoint(i))
	return out

## Client: apply the replicated state (position/rotation/pilot) from the server.
func client_channel_data_update(data: Dictionary) -> void:
	# The SERVER simulates this vehicle — never apply channel updates there.
	# Horizon routes our own prop broadcasts back to us: the first echo
	# snap-teleports the body (_interp.set_target snaps on first call) and
	# every echoed property write (mass, …) re-wakes the RigidBody, so it can
	# never sleep and micro-wanders forever (the vehicle half of the "dancing"
	# bug). Replica smoothing/HUD state below is for CLIENTS only.
	# NOTE for future multi-zone: a vehicle frozen by another zone's server
	# would also be skipped here — revisit ownership then.
	if _is_networked() and GameOrchestrator.is_server():
		return
	# Below the return on purpose: a networked server must not take its own echo back (it would
	# roll the odometer back to what it sent a moment ago), while the persistence restore at boot
	# still arrives here — it runs before the uuid is set, so _is_networked() is still false.
	var before: Dictionary = CharpyRepairSound.snapshot(damage) if data.has(VehicleDamage.KEY) else {}
	for part in _net_parts():
		part.read(data)
	if not before.is_empty():
		CharpyRepairSound.play_if_struck(self, before, damage)
	if data.has(VehicleSpawnedBy.KEY):
		_update_owner_plate()
	for shot: Vector2i in shocks.take_heard():
		_play_suspension_shock(shot.x, float(shot.y) / 100.0)
	for blow: Dictionary in impacts.take_heard():
		_play_impact(float(blow.strength), blow.position, int(blow.kind))
	if data.has("position"):
		var pos := Vector3(data["position"]["x"], data["position"]["y"], data["position"]["z"])
		var rot := rotation
		if data.has("rotation"):
			rot = Vector3(data["rotation"]["x"], data["rotation"]["y"], data["rotation"]["z"])
		if _frame_trace_left > 0 and is_inside_tree():
			_frame_trace_left -= 1
			print("[VehicleFrame] %s: target %.2v in %s, %.2f m from where it is drawn" % [name, pos, get_parent().name,
					pos.distance_to(position)])
		if _stale_frame_skips > 0 and pos.distance_to(position) > STALE_FRAME_M:
			# The position delivered with a new parent is still the previous frame's: the network extension joins a
			# parent_id declared by a prop's update with the last transform it holds, measured under the old parent
			# (only a player's "move" restarts its frame there). Applied, the truck -- and its driver's view -- stood a
			# moment 6000 km away on driving onto a lift or off it (playtest 2026-11-12). The next one is right.
			_stale_frame_skips -= 1
		else:
			_stale_frame_skips = 0
			_interp.set_target(self, pos, Basis.from_euler(rot))
	if data.has("suspension"):
		_net_suspension = (data["suspension"] as Array).duplicate()
	if data.has("steering"):
		_net_steering = float(data["steering"])
	if data.has("speed"):
		_net_speed = float(data["speed"])
	if data.has("wheel_kmh"):
		_net_wheel_kmh = float(data["wheel_kmh"])
		_net_wheel_seen = true
	if data.has("grounded"):
		wheels_grounded = bool(data["grounded"])
	if data.has("power"):
		_net_power = float(data["power"])
	if data.has("cargo_mass"):
		_net_cargo_mass = float(data["cargo_mass"])
	if data.has("mass"):
		mass = float(data["mass"])  # replica: show the server's real total weight on the HUD
	if data.has("handbrake"):
		var hb := bool(data["handbrake"])
		if _spawned and hb != _net_handbrake:
			_play_handbrake_sfx(hb)  # click only on a real change (see _spawned: not on the snapshot)
		_net_handbrake = hb
	if data.has("headlights"):
		set_headlights(bool(data["headlights"]))  # mirror the head lights on this replica
	if data.has("engine"):
		# Mirror the ignition: start-up sound, then the engine loop. Before _ready this is the spawn
		# snapshot (a truck already running when we arrive must not crank up in our ears) → silent.
		if _spawned:
			set_engine(bool(data["engine"]))
		else:
			_engine_on = bool(data["engine"])
	if data.has("horn"):
		_horn_on = bool(data["horn"])
		_apply_horn(_horn_on)  # held horn: blow / stop it on this replica
	if data.has("horn_special"):
		# Shot counter (Godot sends ints as floats over the wire, hence the float→int cast). It went
		# up = the driver just hit Alt+H → fire one shot here. The FIRST value received is only
		# recorded: a player joining next to a truck that honked earlier must not hear a stale honk.
		var count := int(float(data["horn_special"]))
		if _net_horn_special_count >= 0 and count > _net_horn_special_count:
			_play_special_horn()
		_net_horn_special_count = count
	if data.has("pilot_uuid"):
		pilot_uuid = str(data["pilot_uuid"])
		_expected_pilot_until_ms = Time.get_ticks_msec() + EXPECTED_PILOT_MS
	if data.has("components"):
		_net_components = _normalized(data["components"])
		# Restored from the database (the server runs this at boot): the vehicle was equipped once
		# already, whatever is in its bays now. The factory set must not be fitted a second time.
		_factory_fitted = true
		_apply_components(_net_components)
	if data.has("doors"):
		var new_doors: Dictionary = data["doors"]
		for door_id in new_doors:  # animate only the doors whose state actually changed
			if bool(new_doors[door_id]) != bool(_net_doors.get(door_id, false)):
				_apply_door(str(door_id), bool(new_doors[door_id]))
		_net_doors = new_doors
		# The SERVER runs this too, when it rebuilds a prop from persistence -- and its own truth
		# (_door_state) is written ONLY by server_toggle_door. Without this, a truck left with a door
		# open came back with the server believing every door shut: the client showed the open door
		# and happily let you press E, the server refused the seat, and you were ejected on the spot.
		# Kept to this vehicle's own doors (_own_doors): a key that is no door here — an old mesh name
		# from before a rename — is dropped instead of living on in the database.
		if GameOrchestrator.is_server():
			_door_state = _own_doors(new_doors)
	if data.has("seats"):
		_net_seats = _normalized(data["seats"])  # for _seat_is_taken (prompt + entry gate)

## Client: reparent under the prop's parent (e.g. the planet/city) when spawned, or a ride carrier (a vehicle
## lift's platform) when it drives on.
func client_parent_change(parent: Node) -> void:
	var was := get_parent()
	var at := global_position if is_inside_tree() else Vector3.ZERO
	reparent(parent)
	has_parent = true
	if SettingsManager.debug.is_on(&"movement_debug"):
		# Settings > Debug "movement": a vehicle changing frame (onto or off a lift's platform), and where its first
		# positions in the new frame put it -- a moment watched from elsewhere as a truck drove onto a lift
		# (playtest 2026-11-12) should show here as a jump.
		print("[VehicleFrame] %s: %s -> %s, at %.2v" % [name, was.name if was != null else "-", parent.name,
				parent.to_local(at) if parent is Node3D else at])
		_frame_trace_left = 3
	# As a prop does (PropSync.client_parent_change): the local frame changed, so no glide from the old local
	# pose; and the frozen replica rides a moving carrier KINEMATIC. Left STATIC, the physics server wrote its
	# world pose back every step while the interpolator moved it every frame: the truck shook on the mine's
	# lift going down (playtest 2026-11-11).
	_interp.snap_next()
	_stale_frame_skips = STALE_FRAME_SKIPS
	PropNet.apply_ride_freeze_mode(self)

# ------------------------------------------------------------------------------
# Networked enter / exit (server-authoritative). The pilot is replicated as pilot_uuid;
# seating/camera/driving are added in the following sub-bricks.
# ------------------------------------------------------------------------------
## Server: a player takes a seat (by node name). Refuses if the seat is unknown or taken.
## The driver seat becomes the pilot (control + HUD); passengers just ride along.
## [param force] skips the free-seat and door gates: a player handed over by another server
## was already sitting there.
func server_enter(player: Node, seat_name: String = "", force: bool = false) -> void:
	var seat: Node = _find_seat(seat_name)
	if seat == null:
		return
	if not force and (not seat.is_free() or _seat_door_blocked(seat)):
		return
	# One seat at a time. Seated already (here or in the truck parked alongside, both within reach), the
	# player held two seats: leaving freed one only, and the other vehicle kept them as its pilot, driven
	# from afar by whoever sat elsewhere.
	if not force and "_seat_node" in player and is_instance_valid(player._seat_node):
		return
	# Both hands are on what you carry: put it down before you climb in. Refused here rather than
	# silently dropping the load, because dropping someone's crate for them -- possibly into the
	# scenery, or under the truck -- is not a decision the game should take on their behalf.
	if "hands_item" in player and player.hands_item != null:
		return
	seat.occupant_uuid = str(player.client_uuid) if "client_uuid" in player else ""
	seat.occupant = player  # kept so we can free the seat if the player disconnects (node freed)
	seat.occupant_mass = _player_mass(player)
	if "piloting" in player:
		player.piloting = true  # server-side walk lock
		player._seat_node = seat  # the player rides this seat each frame (server)
	if player.has_method("server_stow_tools"):
		player.server_stow_tools()  # no driving with a perforator out
	if player.has_method("set_seated"):
		player.set_seated(true)  # drop the player's collision so it can't shove the truck
	_occupant_mass += _player_mass(player)  # the seated player adds their weight to the truck
	_refresh_mass()
	if seat.is_driver_seat():
		_pilot = player
		pilot_uuid = str(player.client_uuid) if "client_uuid" in player else ""
		print("🚚 Vehicle %s: DRIVER enter (%s)" % [uuid, pilot_uuid])
	else:
		print("🚚 Vehicle %s: passenger enter (%s)" % [uuid, seat_name])

	# THE SERVER DECIDES THE FRAME. The player becomes a child of this vehicle, so its replicated
	# position is expressed in the vehicle's frame and stops changing while we drive: the network
	# carries "in the seat, unmoving" instead of re-sending the truck's motion every tick, and
	# _ride_seat rides by transform inheritance instead of fighting the vehicle's smoothing in
	# world space each frame.
	#
	# Parented to the VEHICLE, never to the seat: `position` travels local to the DIRECT parent,
	# and only a node carrying a uuid is a frame Horizon can recompose (PropSpawn.parent_frame_uuid).
	# A seat carries none — the debug HUD shows such a parent as [NO UUID].
	#
	# The client does NOT anticipate this: it applies the parent_id we announce, and applies it
	# atomically with the position measured in that frame (client.player_update). Two writers is
	# exactly what broke this the first time round.
	if player.has_method("_safe_reparent_and_sync"):
		player.call_deferred("_safe_reparent_and_sync", self)

## Server: the player leaves whatever seat it occupies; frees the seat (and the pilot if it
## was the driver seat).
func server_exit(player: Node) -> void:
	var seat: Node = _find_seat_of(player)
	if seat == null or _seat_door_blocked(seat):
		return
	seat.occupant_uuid = ""
	seat.occupant = null
	seat.occupant_mass = 0.0
	if "piloting" in player:
		player.piloting = false
		player._seat_node = null
	if player.has_method("set_seated"):
		player.set_seated(false)  # restore the player's collision
	_occupant_mass = maxf(0.0, _occupant_mass - _player_mass(player))  # they take their weight back
	_refresh_mass()
	if seat.is_driver_seat() and _pilot == player:
		_pilot = null
		pilot_uuid = ""
		# Clear the last drive input + stop powering NOW, so the empty truck can't keep driving on a
		# stale throttle (driver bailed "en marche") nor lurch when the next driver boards.
		_net_throttle = 0.0
		_net_steer = 0.0
		_net_brake = false
		_throttle = 0.0
		cruise.cancel()  # nobody at the wheel: no speed held
		engine_force = 0.0
		set_horn(false)  # a driver bailing out mid-honk must not leave the horn stuck on
		# NOTE: the hand brake stays engaged on exit (real parking brake) — _hold_handbrake keeps
		# the parked truck still even with no driver. It releases on throttle when someone drives.
	# Put the player back on the ground beside the vehicle, on the side of the seat it used.
	if player is Node3D:
		(player as Node3D).global_position = _exit_position_for_seat(seat)
		# Back to the frame the vehicle itself lives in — the planet, or the city it is parked in.
		# The world position is set on the line ABOVE on purpose: reparent() preserves it, so the
		# single move this emits already carries the spot beside the cab, not the seat we left.
		if player.has_method("_safe_reparent_and_sync"):
			player.call_deferred("_safe_reparent_and_sync", _exit_frame())
	print("🚚 Vehicle %s: seat exit" % uuid)

## Server: [param player] leaves THIS SERVER from its seat (handed over to another game server, gone
## out of our zones): the seat, the pilot and the weight are released now, with none of server_exit's
## exit move — the body is freed right after and the next server seats it again from the replicated
## seat map. Without it the frozen vehicle kept a freed _pilot and a seat whose occupant was gone:
## _release_vanished_occupants, which would clean them, runs from _physics_process, which the zone
## freeze turns off.
func server_release_seat(player: Node) -> void:
	var seat: Node = _find_seat_of(player)
	if seat == null:
		return
	seat.occupant_uuid = ""
	seat.occupant = null
	seat.occupant_mass = 0.0
	if "piloting" in player:
		player.piloting = false
	if "_seat_node" in player:
		player._seat_node = null
	_occupant_mass = maxf(0.0, _occupant_mass - _player_mass(player))
	_refresh_mass()
	if seat.is_driver_seat() and _pilot == player:
		_pilot = null
		pilot_uuid = ""
		_net_throttle = 0.0
		_net_steer = 0.0
		_net_brake = false
		_throttle = 0.0
		cruise.cancel()  # nobody at the wheel: no speed held
		engine_force = 0.0
		set_horn(false)
	print("🚚 Vehicle %s: seat released (player handed over)" % uuid)

## Server, after a hand-over adoption (pose set, velocity zeroed, body unfrozen): give a moving
## vehicle back the speed the sender replicated, instead of stopping it dead under its driver.
##
## A truck that crossed a border is often built frozen (its ground not loaded yet): a velocity set
## then is lost at the unfreeze, and the truck stopped dead under its driver. Kept, and given at
## the first dynamic physics frame — unless that comes too late to still be the truck's speed.
func server_adopt_velocity(data: Dictionary) -> void:
	var vl = data.get("velocity_local")
	if not (vl is Dictionary and vl.has("x")):
		return
	# Always at the next dynamic physics frame: the server may still freeze the body right after
	# (ground hold, zone), which zeroes a velocity set now.
	_adopted_velocity_local = Vector3(float(vl["x"]), float(vl["y"]), float(vl["z"]))
	_adopted_velocity_until_ms = Time.get_ticks_msec() + ADOPTED_VELOCITY_MS

## SERVER, each physics frame: the velocity server_adopt_velocity kept while the body was frozen.
func _apply_adopted_velocity() -> void:
	if _adopted_velocity_until_ms == 0 or freeze:
		return
	if Time.get_ticks_msec() <= _adopted_velocity_until_ms:
		linear_velocity = global_transform.basis * _adopted_velocity_local
	_adopted_velocity_until_ms = 0

## Server: the velocity in the vehicle's own axes, snapped so a parked truck replicates no noise.
func _velocity_local_now() -> Dictionary:
	# Out of the tree (a vehicle instantiated, not yet added) its own basis is the global one.
	var basis_now: Basis = global_basis if is_inside_tree() else basis
	var v: Vector3 = basis_now.inverse() * linear_velocity
	return {"x": snappedf(v.x, 0.01), "y": snappedf(v.y, 0.01), "z": snappedf(v.z, 0.01)}

## Server: the driver as it is NOW, for replication. The driver seat's occupant when someone sits in
## it; else the driver a hand-over or the database announced, while it may still be re-seated
## (EXPECTED_PILOT_MS); else nobody. A replicated pilot_uuid used to live on forever once its player
## was gone (quit or crash while driving, hand-over): restored, adopted, sent again at every update,
## and persisted — the seat looked taken to everyone else, days later.
func _pilot_uuid_now() -> String:
	if not GameOrchestrator.is_server():
		return pilot_uuid
	var seat := _driver_seat()
	if seat != null and seat.occupant_uuid != "":
		return str(seat.occupant_uuid)
	if Time.get_ticks_msec() < _expected_pilot_until_ms:
		return pilot_uuid
	return ""

## Server: the node a player leaving a seat is parented to (server_exit) -- the frame the vehicle itself
## lives in: the planet, or the city it is parked in. A vehicle one walks in (Spaceship) keeps them.
func _exit_frame() -> Node:
	var frame: Node = PropSpawn.find_net_parent(self)
	return frame if frame != null else get_parent()  # no networked ancestor: at least not left in the cab


## Drop position beside the vehicle, on the side of the given seat (left vs right, derived from
## the seat's local X so any layout works), raised so the player lands on the ground on exit.
func _exit_position_for_seat(seat: Node) -> Vector3:
	var seat_local: Vector3 = to_local((seat as Node3D).global_position)
	var side: float = -1.0 if seat_local.x <= 0.0 else 1.0
	return to_global(Vector3(side * (body_width * 0.5 + 1.0), 1.0, seat_local.z))

## Server, on a hand-over from another zone's server: the state the sender replicated that we
## need to take its players back — who sits where, who drives, which doors are open. The regular
## channel update is a no-op on the server on purpose (we simulate), hence this dedicated hook.
func server_adopt_state(data: Dictionary) -> void:
	for part in _net_parts():
		part.read(data)
	shocks.take_heard()  # the sender's past knocks: its clients heard them, the server has no audio
	impacts.take_heard()
	if data.has("engine"):
		set_engine(bool(data["engine"]))
	if data.has("headlights"):
		set_headlights(bool(data["headlights"]))
	if data.has("seats"):
		_net_seats = _normalized(data["seats"])
	if data.has("pilot_uuid"):
		pilot_uuid = str(data["pilot_uuid"])
		_expected_pilot_until_ms = Time.get_ticks_msec() + EXPECTED_PILOT_MS
	if data.has("doors"):
		_door_state = _own_doors(data["doors"])
	_handbrake = bool(data.get("handbrake", _handbrake))

## The seat the sender replicated for [param player_uuid] ("" when it was not aboard): the seat
## map first, the pilot slot as a fallback for a vehicle replicated before seats existed.
func seat_name_of(player_uuid: String) -> String:
	for seat_name in _net_seats.keys():
		if str(_net_seats[seat_name]) == player_uuid:
			return str(seat_name)
	if pilot_uuid == player_uuid:
		for seat in _seats():
			if seat.is_driver_seat():
				return VehicleNetKey.of(seat)
	return ""

## All seats of this vehicle (designer-placed VehicleSeat children).
func _seats() -> Array:
	var out: Array = []
	for c in get_children():
		if c is VehicleSeat:
			out.append(c)
	return out

## Find a seat by its key (VehicleNetKey; the client sends which box it used, the hand-over the key
## it replicated — either spelling, normalized).
## The seat a request names (its network key, or an older save's node name), or null.
func find_seat(seat_name: String) -> Node:
	return _find_seat(seat_name)


func _find_seat(seat_name: String) -> Node:
	var key: String = VehicleNetKey.normalize(seat_name)
	for seat in _seats():
		if VehicleNetKey.of(seat) == key:
			return seat
	return null


## [param table] (seats or bays, from the network or the database) with its keys as the state spells
## them, so an older save ("SeatDriver", "Slot_FL") reads the same.
static func _normalized(table: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for key in table:
		out[VehicleNetKey.normalize(str(key))] = table[key]
	return out

## The seat currently occupied by the given player (by client_uuid).
func _find_seat_of(player: Node) -> Node:
	var who: String = str(player.client_uuid) if "client_uuid" in player else ""
	if who == "":
		return null
	for seat in _seats():
		if seat.occupant_uuid == who:
			return seat
	return null

## Free any seat whose occupant vanished (a player who disconnected while seated has their node
## freed by the network layer). Without this the seat stays "taken" forever and a freed _pilot
## would crash the drive code. Cheap: a couple of seats per vehicle, checked each server tick.
func _release_vanished_occupants() -> void:
	var changed := false
	for seat in _seats():
		if seat.occupant_uuid == "" or is_instance_valid(seat.occupant):
			continue
		_occupant_mass = maxf(0.0, _occupant_mass - seat.occupant_mass)
		seat.occupant_uuid = ""
		seat.occupant = null
		seat.occupant_mass = 0.0
		changed = true
		if seat.is_driver_seat():
			_pilot = null
			pilot_uuid = ""
		print("🚚 Vehicle %s: freed a seat whose occupant disconnected" % uuid)
	# Drop bed walkers whose node was freed (disconnect) — their AreaDetector can't fire an exit.
	for player in _bed_players.keys():
		if not is_instance_valid(player):
			_bed_players.erase(player)
			changed = true
	if changed:
		_refresh_mass()

## Read WASD and apply traction / steering / brake. The forward force comes from the chosen
## powertrain (electric or thermal). Reused later by the pilot path.
## Server: store the pilot's relayed driving input (throttle/steer in [-1,1], brake).
func set_drive_input(throttle: float, steer: float, braking: bool) -> void:
	_net_throttle = clampf(throttle, -1.0, 1.0)
	_net_steer = clampf(steer, -1.0, 1.0)
	_net_brake = braking

## The torque applied this step, on its way from [param applied] to the pedal ([param wanted], both in
## [-1, 1]): it BUILDS by [param step] at most, which tempers the launch on any powertrain, and it is
## cut at once when the pedal is eased, released or reversed, and under the brake ([param braking]).
##
## The ramp used to play both ways: after a full throttle, a truck (1 s of ramp) kept pushing for a
## second with the pedal up -- and a wheel that is driven ignores its brake (VehicleBody3D), so neither
## the brake nor the coasting drag held it back all that time ("2 s before it brakes", playtest
## 2026-11-21). Static and pure.
static func ramped_throttle(applied: float, wanted: float, step: float, braking: bool) -> float:
	if braking:
		return 0.0
	var building: bool = signf(wanted) == signf(applied) and absf(wanted) > absf(applied)
	if building:
		return move_toward(applied, wanted, step)
	# Eased or released: the pedal's own value. Reversed: from rest, so the other way builds too.
	return wanted if signf(wanted) == signf(applied) or wanted == 0.0 else move_toward(0.0, wanted, step)


func _apply_drive(delta: float) -> void:
	# The axes always come off the wire: driving belongs to the server, and a seated player is the
	# only way to take the wheel. (There used to be a local-keyboard branch here for the test
	# bench; the bench is gone, and with it the second, divergent control path.)
	var throttle_in: float = _net_throttle  # forward axis sent by the pilot client
	var turn: float = _net_steer            # steer axis
	var braking: bool = _net_brake
	# Engine off: no propulsion (steering + braking below still work). Zero the throttle so pressing
	# forward does nothing — not even releasing the hand brake, which stays on until the engine runs.
	if not _engine_on:
		throttle_in = 0.0
	# The cruise control holds the speed with the pedal released (VehicleCruiseControl). Before the hand
	# brake's release below: its throttle must never let a hand brake off, so a hand brake, like the
	# brake and a dead engine, switches it off.
	if braking or _handbrake or not _engine_on:
		cruise.cancel()
	throttle_in = cruise.drive_throttle(throttle_in, _forward_speed_kmh())
	# Hand brake holds the vehicle until the pilot presses the throttle again.
	if _handbrake and absf(throttle_in) > 0.05:
		set_handbrake(false)  # goes through the setter, so the release is heard too
	# Pressed against the motion, the axis is the service brake, not a reverse gear: the engine stops
	# pushing and the wheels brake, until the vehicle has (nearly) stopped and the same key backs it up.
	var service: float = _service_brake(throttle_in, _forward_speed_kmh())
	if service > 0.0:
		throttle_in = 0.0
	_throttle = ramped_throttle(_throttle, throttle_in, torque_response * delta, braking)
	var forward_kmh: float = _forward_speed_kmh()

	_sync_powertrain()  # pick up any live inspector tweak (bench tuning)
	var force: float = _powertrain.force(_throttle, forward_kmh)
	force *= limiter.force_factor(_throttle, forward_kmh)  # past the pilot's limit, stop pushing

	# Overloaded past the hard limit, hand-braked, or engine off: no drive force. Steering + braking
	# further down are unaffected — a dead engine still rolls, steers and brakes.
	var immobilized: bool = is_immobilized()
	if immobilized or _handbrake or not _engine_on:
		force = 0.0
	_draw_energy(force, delta)

	# VehicleBody3D drives toward +Z for a positive engine_force; our cab faces -Z, so negate.
	engine_force = -force
	# The steer axis turns the wheels progressively and they STAY where the pilot leaves them (a
	# gentle caster drift back while rolling), inside a lock that shrinks with speed.
	_sync_steering()
	steering = _steering_model.step(steering, turn, forward_kmh, delta)
	# Coasting (no throttle, no brake): apply engine braking (the tyres and the air hold the truck back
	# on their own, VehicleResistance). Running over the
	# speed limiter counts as a closed throttle, exactly like lifting the foot.
	var throttle_closed: bool = absf(throttle_in) < 0.05 or limiter.overspeed(_throttle, forward_kmh)
	var coasting: bool = throttle_closed and not braking and service <= 0.0
	if immobilized or braking or _handbrake:
		brake = _full_brake(delta)
	elif service > 0.0:
		brake = _full_brake(delta) * service
	elif coasting and absf(forward_kmh) > 0.1:
		brake = _coast_brake(delta)
	else:
		brake = 0.0

	# IRL a powered wheel keeps spinning once it leaves the ground. VehicleWheel3D stops the
	# visual with no contact, so spin powered airborne wheels ourselves (about their axle).
	if absf(_throttle) > 0.01:
		for wheel in _wheels:
			if wheel.use_as_traction and not wheel.is_in_contact():
				_spin_wheel_visual(wheel, -signf(_throttle) * 25.0 * delta)
	_update_free_wheels(delta)
	_update_steering_wheel(steering)  # turn the volant (server/bench); a replica does it in _update_wheels_visual


## SERVER: on the ground the driven wheels' speed is the one Godot simulates; in the air a free wheel
## spins up with the throttle (nothing holds it back) and down without it. From the speed at take-off,
## so the gauge does not jump when the truck leaves the ground.
func _update_free_wheels(delta: float) -> void:
	if _driven_wheels_grounded():
		_free_wheel_kmh = _rolling_wheel_kmh()
		return
	var target : float = _powertrain.max_speed_kmh * _throttle
	_free_wheel_kmh = free_wheel_step(_free_wheel_kmh, target, airborne_rev_up_kmh_s,
			airborne_spin_down_kmh_s, delta)


## [param current] (km/h) towards [param target]: at [param rise] (km/h per second) when that spins the
## wheel faster, at [param fall] when it lets it slow down.
static func free_wheel_step(current: float, target: float, rise: float, fall: float, delta: float) -> float:
	var rate : float = rise if absf(target) > absf(current) else fall
	return move_toward(current, target, rate * delta)


## True while at least one driven wheel touches the ground.
func _driven_wheels_grounded() -> bool:
	for wheel in _wheels:
		if wheel.use_as_traction and wheel.is_in_contact():
			return true
	return false

## Cancel the hand-brake drift HERE (after the physics step), NOT in _physics_process — setting
## linear_velocity before the step fought the wheel suspension and made the body sink onto its
## chassis. We damp only the HORIZONTAL drift (in the body's plane) and keep the vertical, so the
## suspension keeps holding the truck up. Stays DYNAMIC: a collision impulse is far bigger than
## handbrake_hold * step, so a hit still pushes it (it then re-settles).
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	_wheel_contacts_frame = Engine.get_physics_frames()  # wheel rays re-cast in this same callback
	crumple.note_spin(state.angular_velocity)
	# Capture the real "up" from the gravity acting on us (radial on a planet, world-up on the bench,
	# zero in space). This is the ONLY place the actual gravity vector is exposed. Used by the rollover
	# check + reset_upright, which must measure tilt against the LOCAL vertical, not world Y — at
	# astronomic planet coords world Y is ~65° off local up, so a flat truck sat right on the rollover
	# threshold and spilled its cargo at random. Kept from the last non-zero reading in free fall / 0g.
	var g: Vector3 = state.total_gravity
	if g.length_squared() > 0.001:
		_gravity_up = -g.normalized()
		gravity_magnitude = g.length()  # the REAL local g: climbing is harder on a heavy world, for free
	# The air and the tyres hold the vehicle back (VehicleResistance), where the physics runs: the game
	# server, or a vehicle off the network simulating itself.
	var wind: Vector3 = _wind_now()
	if (not _is_networked() or _server_live) and (state.linear_velocity.length_squared() > 1e-6 or wind != Vector3.ZERO):
		state.apply_central_force(VehicleResistance.force(state.linear_velocity, air_density_now(),
				drag_coefficient, frontal_area_m2, mass, gravity_magnitude, rolling_coefficient * rolling_factor,
				_driven_wheels_grounded(), wind))
	if not _is_networked() or _server_live:
		_water.push(state)
	if not _handbrake or _water.wet:
		return
	var up: Vector3 = global_transform.basis.y
	var v: Vector3 = state.linear_velocity
	var v_up: Vector3 = up * v.dot(up)
	var v_flat: Vector3 = v - v_up
	# Static-friction style: a small horizontal speed (a player bump, slope creep) is killed
	# outright so the parked 2 t truck doesn't budge; a large one (a real ramming) is only damped,
	# so a genuine hit still pushes it. Vertical is kept so the suspension holds the truck up.
	if v_flat.length() < handbrake_release_speed:
		v_flat = Vector3.ZERO
	else:
		v_flat = v_flat.move_toward(Vector3.ZERO, handbrake_hold * state.step)
	state.linear_velocity = v_up + v_flat
	state.angular_velocity = state.angular_velocity.move_toward(Vector3.ZERO, handbrake_hold * state.step)

## SERVER safety net: put the truck back on the theoretical surface when it has clearly tunneled under
## the planet. Same net as PlayerServer._catch_if_below_surface, for the same reason: the terrain
## collision is a thin trimesh built chunk by chunk on worker threads, and a 2 t truck at 80 km/h can
## reach a chunk whose body does not exist yet (or fail to get one — the Jolt body pool was full on
## preprod 2026-09-20, 5 min before a driver went through tarsis_3). Only players had the net: the
## truck sank, the driver climbed out under the ground, and HIS net threw him to the surface — 200 m
## from a truck still falling towards the fallback shells.
##
## Measured against the CARVED ground (cuttings, tunnels) once the cheap raw test says "below", with
## the player's 3 m margin. The truck is DROPPED from _SURFACE_CATCH_DROP above the ground, radial
## velocity cut, the rest kept — a moving truck lands rolling. Cheap: one height sample per tick, and
## only for an awake body (the sleeping branch above returns before this point; a parked truck cannot
## fall).
##
## The drop is what breaks the ping-pong. Placing the wheels EXACTLY at ground level respawns the
## chassis inside the terrain trimesh, and the depenetration pushes it straight back under: on preprod
## (2026-09-22) an abandoned truck logged this catch 542 times in a row, every one of them at the same
## "3.1 m under", every ~1.8 s, for a quarter of an hour. Landing from above instead means the body
## arrives with its collider entirely OUTSIDE the mesh, so the contact resolves the normal way. It also
## buys margin: the truck must now sink _SURFACE_CATCH_DROP + _SURFACE_CATCH_MARGIN before the net can
## fire again, which a truck that is merely settling never does.
##
## Falling a few metres is the cheap side of this trade — the truck lands on its wheels and the
## suspension takes it. Being stuck under the ground is not recoverable at all.
const _SURFACE_CATCH_MARGIN := 3.0
## How high above the ground the caught truck is released, in metres.
const _SURFACE_CATCH_DROP := 4.0
## Under the ground this close (m) to a village mine's dug air, a truck that fell through its rock goes back on the
## mine's floor instead of the ground above.
const _MINE_RESCUE_MARGIN_M := 40.0
## How high (m) over the mine's floor such a truck's wheels are released: a gallery has a roof.
const _MINE_RESCUE_DROP_M := 0.5
var _catch_logged_ms: int = -100000

func _catch_if_below_surface() -> void:
	var planet: Node = get_parent()
	while planet != null and not (planet is Planet):
		planet = planet.get_parent()
	if planet == null:
		return  # bench, a hangar in space, the world frame: no surface to be under
	var pdata = planet.get("planet_data")
	if pdata == null:
		return
	var planet_basis: Basis = planet.global_transform.basis
	var local_body: Vector3 = planet_basis.inverse() * (global_position - planet.global_position)
	if local_body.length_squared() < 1.0:
		return
	var dir: Vector3 = local_body.normalized()
	# Ride height: the chassis origin sits this far above the wheels' contact points, so the
	# wheels are at body_dist - clearance from the centre.
	var clearance: float = _ground_clearance()
	var wheels_dist: float = local_body.length() - clearance
	# Above the ground, in a cave, down a village mine (its lift, a station, a gallery), in a cutting, or on the
	# collision under a sharp crest (a truck parked there was dropped every tick): nothing fell through.
	var surface_dist: float = SurfaceCatch.rescue_dist(get_world_3d().direct_space_state, planet, pdata, local_body,
			wheels_dist, global_position, _SURFACE_CATCH_MARGIN, [get_rid()])
	if surface_dist < 0.0:
		return
	var up_world: Vector3 = (planet_basis * dir).normalized()
	# Fell through a village mine's rock: back on the mine's floor (back from the faces), not on the ground
	# hundreds of metres above it.
	var mine := MineSite.mine_near(global_position, _MINE_RESCUE_MARGIN_M)
	if mine != null:
		var floor_at := mine.floor_near_global(global_position, clearance + _MINE_RESCUE_DROP_M)
		print("🚚 Vehicle %s fell through the rock of mine %s at %s: put back on its floor at %s"
				% [uuid, mine.name, mine.to_local(global_position), mine.to_local(floor_at)])
		global_position = floor_at
		linear_velocity = Vector3.ZERO
		angular_velocity = Vector3.ZERO
		return
	# One line a second at most: with no ground at all the net fires every tick (fall, catch, fall),
	# and a print per tick is a known server-cost trap.
	var now_ms: int = Time.get_ticks_msec()
	if now_ms - _catch_logged_ms >= 1000:
		_catch_logged_ms = now_ms
		print("🚚 Vehicle %s: %.1f m under the surface — dropped back from %.0f m above it" % [
			uuid, surface_dist - wheels_dist, _SURFACE_CATCH_DROP])
	global_position = planet.global_position \
			+ planet_basis * (dir * (surface_dist + clearance + _SURFACE_CATCH_DROP))
	# Cut whatever downward speed it had built up sinking, so it starts the drop from rest and lands
	# on its wheels instead of punching back through the mesh it was just lifted out of. Horizontal
	# and upward motion are kept: a truck caught mid-drive lands rolling.
	var radial: float = linear_velocity.dot(up_world)
	if radial < 0.0:
		linear_velocity -= up_world * radial

## How far above the wheels' contact points the chassis origin sits (m): the deepest wheel mount,
## plus its suspension at rest and the tyre. 0 for a vehicle built without wheels.
func _ground_clearance() -> float:
	var deepest: float = 0.0
	for wheel in _wheels:
		deepest = maxf(deepest, -wheel.position.y + wheel.wheel_rest_length + wheel.wheel_radius)
	return deepest

## No driver aboard (the pilot left — possibly bailing "en marche" with the throttle still held): cut
## the drive. engine_force PERSISTS from the last _apply_drive, so without this the empty truck keeps
## powering itself and rolls forever. Then bleed speed like coasting (VehicleWheel3D has no rolling
## resistance of its own). The hand-brake case is handled separately by the caller. From _physics_process.
func _coast_no_driver() -> void:
	engine_force = 0.0
	brake = _coast_brake(get_physics_process_delta_time()) if linear_velocity.length() > 0.1 else 0.0

## Parked hand brake with no driver: kill the drive + brake the wheels. The truck is held still by the
## drift cancel in _integrate_forces — we do NOT freeze the body: freezing a VehicleBody3D collapses
## the wheel suspension so the wheels sink into the ground. The brake + drift cancel hold it just fine.
func _hold_handbrake(_delta: float) -> void:
	engine_force = 0.0
	brake = _full_brake(_delta)

## Head lights — drop-in like seats: add any Light3D(s) to the group "vehicle_light" anywhere under
## the vehicle scene (no code). The driver toggles them (L); the state is replicated so every client
## sees them. Lights are found by group, filtered to this vehicle's own descendants.
func _headlights() -> Array:
	var out: Array = []
	# May be called from client_channel_data_update BEFORE the node is in the tree (spawn): no tree
	# yet -> no lights. set_headlights still records _headlights_on, applied again in _ready().
	if not is_inside_tree():
		return out
	for n in get_tree().get_nodes_in_group(LIGHT_GROUP):
		if n is Node3D and is_ancestor_of(n):
			out.append(n)
	return out

## Apply the head-light state to every vehicle_light node (runs on the server AND each client replica).
## The switch click only fires on a REAL change, once the vehicle exists here (_spawned): the _ready
## init and the spawn snapshot of a truck whose lights are already on must stay silent.
func set_headlights(on: bool) -> void:
	var flipped: bool = on != _headlights_on
	_headlights_on = on
	var lit := 0
	for light in _headlights():
		var works := not failures.is_lamp_broken(_relative_transform(light as Node3D).origin)
		(light as Node3D).visible = on and works
		lit += 1 if works else 0
	headlights_broken = lit < _headlights().size()
	if _lamp_glow == null and is_inside_tree():
		_lamp_glow = LampGlow.of(_find_model_root(), headlight_glass_materials)
	if _lamp_glow != null:
		_lamp_glow.set_lit(on and (lit > 0 or _headlights().is_empty()))  # the glass dims with the last lamp
	if not flipped or not _spawned:
		return
	if on:
		_play_sfx(sfx_lights_on, sfx_lights_on_db, sfx_lights_on_falloff,
				sfx_lights_on_distance, sfx_lights_on_attenuation)
	else:
		_play_sfx(sfx_lights_off, sfx_lights_off_db, sfx_lights_off_falloff,
				sfx_lights_off_distance, sfx_lights_off_attenuation)

## Server: flip the head lights; _replicate_transform then pushes the new state to clients.
func toggle_headlights() -> void:
	if not _headlights_on and not energy.has_energy():
		return  # the lights draw nothing, but they need a battery with some charge left
	set_headlights(not _headlights_on)

## True when the head lights are on — server state, or the replicated state on a client replica
## (the dashboard reads this). set_headlights keeps _headlights_on in sync on both sides.
func is_headlights_on() -> bool:
	return _headlights_on
## Forward speed in km/h (positive when driving toward the cab, -Z).
## The full brake, as VehicleBody3D takes it: the most impulse (N·s) each wheel may apply in one step
## of [param delta] s, so that all of them together decelerate the vehicle's CURRENT mass at
## brake_deceleration.
func _full_brake(delta: float) -> float:
	return brake_impulse(brake_deceleration, mass, delta, _wheels.size())


## The per-wheel, per-step impulse (N·s) that decelerates [param mass_kg] at [param deceleration] m/s²
## over [param wheels] braked wheels. Static and pure: tested without a vehicle.
static func brake_impulse(deceleration: float, mass_kg: float, delta: float, wheels: int) -> float:
	return maxf(deceleration, 0.0) * maxf(mass_kg, 0.0) * maxf(delta, 0.0) / float(maxi(wheels, 1))


## Throttle released: engine_brake plus the speed-proportional coast_drag, per wheel and per step.
func _coast_brake(delta: float) -> float:
	return coast_brake_impulse(engine_brake, coast_drag, linear_velocity.length(), mass, delta, _wheels.size())


## The per-wheel, per-step impulse (N·s) of a released throttle: a fixed [param fixed_impulse] plus a
## deceleration of [param drag_per_s] x [param speed_ms], the force Godot's linear damping used to
## apply (mass x damp x speed). Static and pure: tested without a vehicle.
static func coast_brake_impulse(fixed_impulse: float, drag_per_s: float, speed_ms: float, mass_kg: float,
		delta: float, wheels: int) -> float:
	return maxf(fixed_impulse, 0.0) + brake_impulse(drag_per_s * absf(speed_ms), mass_kg, delta, wheels)


## How hard (0..1) the drive axis brakes: pressed AGAINST the motion — decelerate while rolling forward,
## accelerate while rolling back — it is the service brake, by how far it is pressed. Below
## REVERSE_ENGAGE_KMH the same key drives the other way. It used to drive the other way at once: the
## decelerate key reversed the engine's push, the brake force did not enter, and raising it changed
## nothing a pilot could feel (2026-10-06). Static and pure: tested without a vehicle.
static func _service_brake(throttle: float, forward_kmh: float) -> float:
	if absf(forward_kmh) <= REVERSE_ENGAGE_KMH or throttle * forward_kmh >= 0.0:
		return 0.0
	return clampf(absf(throttle), 0.0, 1.0)


func _forward_speed_kmh() -> float:
	return -global_transform.basis.z.dot(linear_velocity) * 3.6

## Something was fitted or removed: the drive model and the weight both follow from what is bolted
## in, so both are rebuilt here — the ONE place that has to know.
func _on_bays_changed() -> void:
	bays.rebuild_drive_spec()
	_sync_powertrain()
	_refresh_mass()
	# Pulling the last motor out stops the vehicle dead: it keeps neither its idle note nor its
	# dashboard. Left alone, the ignition state would survive the part that justifies it — engine
	# running, gauges lit, nothing under the bonnet.
	if _engine_on and bays.first_engine() == null:
		set_engine(false)
	_cut_if_no_energy()

## SERVER: what the motors cost the batteries this tick, for a per-wheel drive [param force] (N).
## The torque requested is the share of the full force the throttle asked for, times the torque of
## the motors fitted — the battery follows the torque, not the speed. Nothing is drawn without
## force: no throttle, hand brake, engine off. Running dry cuts the engine and the lights.
func _draw_energy(force: float, delta: float) -> void:
	_power_share = power_share(force, _powertrain.engine_power)
	if force == 0.0 or _powertrain.engine_power <= 0.0:
		return
	var torque_nm: float = 0.0
	for motor in bays.engines():
		torque_nm += motor.torque_nm
	torque_nm *= clampf(absf(force) / _powertrain.engine_power, 0.0, 1.0)
	# The work on the road: engine_force pushes EACH driven wheel (see _apply_drive_spec), along the
	# forward speed; a heavier truck takes more of it to reach a speed or climb a slope.
	var wheel_power_w: float = force * float(_driven_wheel_count()) * _forward_speed_kmh() / 3.6
	var strain: float = drain_strain()
	if energy.draw_for_drive(wheel_power_w * strain, torque_nm * strain, delta) > 0.0:
		_cut_if_no_energy()


## SERVER: with no charge left anywhere (or no battery), stop the engine and put the lights out. The
## dashboard and the rear cameras follow the engine.
func _cut_if_no_energy() -> void:
	if (_is_networked() and not GameOrchestrator.is_server()) or energy.has_energy():
		return  # a replica gets the engine and the lights from the server
	if _engine_on:
		set_engine(false)
	if _headlights_on:
		set_headlights(false)


## How many wheels the engine actually drives. Godot applies engine_force to EACH wheel flagged
## use_as_traction, so the per-wheel figure is the total pull divided by this. Never zero.
func _driven_wheel_count() -> int:
	var n: int = 0
	for w in _wheels:
		if w.use_as_traction:
			n += 1
	return maxi(1, n)

## Engine/motor RPM for the gauge (depends on the powertrain).
## Copy the inspector powertrain settings into the helper (cheap; lets values be tuned
## live in the bench). The gearbox state (current gear) is preserved across syncs.
func _sync_powertrain() -> void:
	var spec: VehicleDriveSpec = bays.drive_spec()
	var engine: VehicleEngineSpec = bays.first_engine()
	if engine == null or not spec.is_valid():
		# Nothing fitted: the vehicle does not move. At all. Zero the REV fields too — leaving them
		# at their defaults made the gauge read 9000 rpm standing still, because engine_rpm divides
		# by max(max_speed_kmh, 0.1) and any movement then saturates the ratio at 1.
		_powertrain.engine_power = 0.0
		_powertrain.max_speed_kmh = 0.0
		_powertrain.base_speed_kmh = 0.0
		_powertrain.reverse_max_kmh = 0.0
		_powertrain.motor_max_rpm = 0.0
		return
	# engine_force is applied to EACH driven wheel, not to the body — measured, not assumed: two
	# identical rigs, four driven wheels against two, accelerated 6.995 against 3.673 m/s2, a ratio
	# of 1.904. So the sheet's TOTAL pull is divided here.
	#
	# The motors' full pull: the rolling resistance is a real force now (VehicleResistance, with the
	# air), so it is no longer taken off here in advance -- it acted only on a pushing motor that way,
	# and the batteries paid nothing for it.
	# The motor's own top speed, not the air's: drag is a real force now (VehicleResistance), and a taper
	# ending at the speed the air allows counted the air twice -- an air-limited truck settled km/h under
	# its sheet. Where the air holds it back first, that force alone stops it, below this.
	var top_kmh: float = spec.v_max_motor_ms() * 3.6
	var electric: bool = engine.propulsion == VehicleEngineSpec.Propulsion.ELECTRIC
	_powertrain.type = VehiclePowertrain.Type.ELECTRIC if electric else VehiclePowertrain.Type.THERMAL
	_powertrain.engine_power = spec.tractive_force_n() / float(_driven_wheel_count())
	_powertrain.max_speed_kmh = top_kmh
	_powertrain.base_speed_kmh = maxf(0.0, top_kmh - speed_taper_kmh)
	_powertrain.reverse_max_kmh = top_kmh * reverse_max_ratio
	_powertrain.motor_max_rpm = spec.motor_rpm_max()
	_powertrain.gear_ratios = engine.gear_ratios
	_powertrain.shift_up_rpm = engine.shift_up_rpm
	_powertrain.shift_down_rpm = engine.shift_down_rpm
	_powertrain.reverse_ratio = engine.reverse_ratio
	_powertrain.idle_rpm = engine.idle_rpm
	_powertrain.redline_rpm = engine.redline_rpm

## Copy the inspector steering settings into the model every tick, like _sync_powertrain, so
## they can be tuned live.
func _sync_steering() -> void:
	_steering_model.max_deg = max_steer_deg
	_steering_model.falloff_kmh = steer_speed_falloff_kmh
	_steering_model.min_ratio = steer_min_ratio
	_steering_model.turn_speed = steer_speed
	_steering_model.return_speed = steer_return_speed
	_steering_model.self_center_speed = steer_self_center_speed
	_steering_model.self_center_ref_kmh = steer_self_center_ref_kmh

## The share of the motors' full force being used, 0..1: the server's own, the replicated one on a client.
func get_power_share() -> float:
	if _is_networked() and not GameOrchestrator.is_server():
		return _net_power
	return _power_share


## The share of [param full_force] a drive [param force] (N, either sign) uses, 0..1; 0 with no motor.
static func power_share(force: float, full_force: float) -> float:
	if full_force <= 0.0:
		return 0.0
	return clampf(absf(force) / full_force, 0.0, 1.0)


## The motor turns with the wheels it drives (an electric motor on a fixed reduction): its revs come
## from THEIR speed, not the body's. The body's speed counted a fall, a jump or a slide as revs — the
## engine screamed in free fall with nobody on the throttle.
func get_engine_rpm() -> float:
	return _powertrain.engine_rpm(get_wheel_kmh())


## How fast the driven wheels turn, as a road speed (km/h; negative in reverse). On the server, the
## wheels Godot simulates while one touches the ground, else their free spin (_update_free_wheels). On a
## client replica (no physics), the figure the server sent — or, until one arrives, the body's speed.
func get_wheel_kmh() -> float:
	if _is_networked() and not GameOrchestrator.is_server():
		return _net_wheel_kmh if _net_wheel_seen else _net_speed
	return _rolling_wheel_kmh() if _driven_wheels_grounded() else _free_wheel_kmh


## The driven wheels' speed as Godot simulates it (km/h).
func _rolling_wheel_kmh() -> float:
	var rpms := PackedFloat32Array()
	var radii := PackedFloat32Array()
	for wheel in _wheels:
		if wheel.use_as_traction:
			rpms.append(wheel.get_rpm())
			radii.append(wheel.wheel_radius)
	# Godot's wheels turn positive rolling toward the body's +Z, and our vehicles drive toward -Z
	# (_forward_speed_kmh): negated, forward is positive and reverse negative, as get_wheel_kmh says.
	# Every reading took its absolute value until the reversing camera read the sign, and showed the
	# feed driving forwards (playtest 2026-10-19).
	return -wheel_kmh_of(rpms, radii)


## The road speed (km/h) of wheels turning at [param rpms] (rev/min) with [param radii] (m), averaged:
## one revolution covers 2π·r. 0 with no wheel.
static func wheel_kmh_of(rpms: PackedFloat32Array, radii: PackedFloat32Array) -> float:
	var count : int = mini(rpms.size(), radii.size())
	if count == 0:
		return 0.0
	var total : float = 0.0
	for i in count:
		total += rpms[i] * TAU * radii[i] * 60.0 / 1000.0
	return total / count

## HUD label: the current gear (THERMAL) or empty (ELECTRIC has no gears).
func get_gear_label() -> String:
	return _powertrain.gear_label()

## HUD label of the powertrain (electric or thermal).
func get_propulsion_name() -> String:
	return tr("%%HUD_POWERTRAIN_ELECTRIC" if _powertrain.type == VehiclePowertrain.Type.ELECTRIC
			else "%%HUD_POWERTRAIN_THERMAL")

## Human-readable label of the current drive mode (for the debug HUD).
func get_drive_mode_name() -> String:
	match drive_mode:
		DriveMode.FRONT:
			return tr("%%HUD_DRIVE_FWD")
		DriveMode.REAR:
			return tr("%%HUD_DRIVE_RWD")
		_:
			return tr("%%HUD_DRIVE_AWD")
