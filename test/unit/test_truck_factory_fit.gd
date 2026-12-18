extends GutTest
## The MVP truck's factory fit, checked against the design sheet.
##
## test_vehicle_drive_spec.gd pins the MODEL; this pins the TRUCK — that its scene still carries
## the engines it leaves the works with, and that those engines plus its chassis land on the
## numbers the sheet designed. A hand edit to the .tscn, a renamed export or a tweaked chassis
## value would otherwise change how the truck drives with nothing to say so.

const TRUCK := "res://scenes/_universe/vehicles/ground/trucks/truck.tscn"
const SHEET_EMPTY_MASS := 1500.0   # mVide of the MVP column
const SANDBOX_GRAVITY := 6.867

var _truck: Vehicle = null

func before_each() -> void:
	# Instantiated but NOT added to the tree: we want the exported values, not a running vehicle
	# (_ready would build wheels, cameras, audio and a loading zone we have no use for here).
	var packed: PackedScene = load(TRUCK)
	assert_not_null(packed, "truck.tscn must load")
	_truck = packed.instantiate() as Vehicle


func after_each() -> void:
	if _truck != null:
		_truck.free()
		_truck = null


## Build the sizing model the same way the vehicle does, from the scene's own values.
func _spec() -> VehicleDriveSpec:
	var spec := VehicleDriveSpec.new()
	spec.motors.assign(_factory_motors())
	spec.wheel_radius = _truck.wheel_radius
	spec.pump_efficiency = _truck.pump_efficiency
	spec.hydraulic_efficiency = _truck.hydraulic_efficiency
	spec.torque_factor = _truck.torque_factor
	spec.drag_coefficient = _truck.drag_coefficient
	spec.frontal_area = _truck.frontal_area_m2
	spec.rolling_coefficient = _truck.rolling_coefficient
	spec.rolling_factor = _truck.rolling_factor
	spec.air_density = _truck.air_density
	spec.gravity = SANDBOX_GRAVITY
	return spec


## The factory fit's motors, batteries and other parts left out.
func _factory_motors() -> Array[VehicleEngineSpec]:
	var out: Array[VehicleEngineSpec] = []
	for c in _truck.factory_components:
		if c is VehicleEngineSpec:
			out.append(c)
	return out


func test_truck_leaves_the_works_with_two_t1_motors_and_a_battery() -> void:
	# The battery sheet's MVP column: 2 T1 motors and 1 T1 battery ("2 is pleasant, 3 is overkill").
	assert_eq(_truck.factory_components.size(), 3, "three parts for four bays")
	var motors := _factory_motors()
	assert_eq(motors.size(), 2, "two T1 motors")
	for e in motors:
		assert_eq(e.torque_nm, 600.0, "a T1 produces 600 Nm")
		assert_eq(e.power_w, 100000.0, "a T1 draws 100 kW")
		assert_eq(e.tier, 1, "a T1 is tier 1")
	var batteries := _truck.factory_components.filter(func(c): return c is VehicleBatterySpec)
	assert_eq(batteries.size(), 1, "and one T1 battery, without which it does not start")


func test_masses_close_the_sheet() -> void:
	# The sheet's mVide INCLUDES the modules (confirmed by its author), so the scene carries the
	# BARE chassis and the factory fit makes up the rest: 1425 + 3 x 25 (2 motors, 1 battery) = 1500. The payload
	# is the 1 300 kg the missions are sized on (universesimulator ADR 0015, team decision 2026-12-09), not the
	# sheet's mCharge - mVide (1 200): the simulator's truckload and the truck's limit must agree.
	assert_almost_eq(_truck.mass, 1425.0, 0.1, "bare chassis, modules excluded")
	var fitted: float = 0.0
	for c in _truck.factory_components:
		fitted += c.mass_kg
	assert_almost_eq(e_mass_of(_truck), 25.0, 0.01, "a T1 weighs 25 kg — light enough to carry")
	assert_almost_eq(_truck.mass + fitted, SHEET_EMPTY_MASS, 0.1, "chassis + modules = mVide")
	assert_almost_eq(_truck.max_payload, 1300.0, 0.1, "the payload the missions are sized on")


## Mass of one factory part.
func e_mass_of(truck: Vehicle) -> float:
	return float(truck.factory_components[0].mass_kg)


func test_chassis_matches_the_mvp_column() -> void:
	assert_almost_eq(_truck.drag_coefficient, 1.0, 0.001, "Cx")
	assert_almost_eq(_truck.frontal_area_m2, 3.0, 0.001, "frontal area (m2)")
	assert_almost_eq(_truck.pump_efficiency * _truck.hydraulic_efficiency, 0.64, 0.001,
			"transmission efficiency, which with the motor's 0.9 gives the sheet's 0.576")
	assert_almost_eq(_truck.torque_factor, 1.0, 0.001, "torque factor")
	assert_almost_eq(_truck.rolling_coefficient, 0.01, 0.0001, "ground rolling resistance")


func test_factory_fit_produces_the_sheet_figures() -> void:
	var spec := _spec()
	assert_true(spec.is_valid(), "a factory-fitted truck is drivable")
	# The battery sheet's MVP column, 2 T1 motors.
	assert_almost_eq(spec.mech_power_w() / 1000.0, 115.2, 0.1, "mech power (kW)")
	assert_almost_eq(spec.mech_torque_nm(), 1200.0, 1.0, "mech torque (Nm)")
	assert_almost_eq(spec.tractive_force_n(), 4000.0, 5.0, "tractive force (N)")
	assert_almost_eq(spec.v_max_motor_ms() * 3.6, 103.68, 0.1, "top speed (km/h)")
	assert_eq(spec.limiting_factor(SHEET_EMPTY_MASS), "MOTOR", "engine-limited, not drag-limited")
	assert_almost_eq(spec.max_acceleration(SHEET_EMPTY_MASS), 2.598, 0.02, "acceleration (m/s2)")
	assert_almost_eq(rad_to_deg(spec.max_slope_rad(SHEET_EMPTY_MASS)), 22.23, 0.05, "slope (deg)")


func test_wheel_radius_follows_the_sheet() -> void:
	# The sheet says 0.30 m and the team decided the sheet wins, so the wheel MESH is due a rescale
	# to 0.60 m diameter. Until that export lands the visible wheel overhangs the physical one by
	# 4 cm — cosmetic, and it changes no measurement. This assertion is what will catch a silent
	# revert to the old 0.34.
	assert_almost_eq(_truck.wheel_radius, 0.30, 0.001,
			"wheel radius must follow the sheet, not the current mesh")


func test_truck_has_four_generic_bays() -> void:
	# The four hatches are four identical boxes, so no bay declares what it takes. How many engines
	# the chassis will run is the CHASSIS's business (max_engines), which keeps game design out of
	# the scene and keeps a bay's node name — the key of the persisted table — a statement about
	# WHERE it is, never about what someone put in it.
	var bays: Array = _truck.bays.all()
	assert_eq(bays.size(), 4, "the mini truck model carries four hatches")
	for b in bays:
		assert_ne(b.door_id, "", "every bay names the hatch guarding it: %s" % b.name)
		assert_true(b.is_free(), "a bay starts empty: %s" % b.name)
		assert_false("Engine" in str(b.name) or "Battery" in str(b.name),
				"a bay is named for its place, not its contents: %s" % b.name)


func test_the_chassis_caps_the_engine_count_at_the_sheet_figure() -> void:
	# The sheet says "Nb moteur T1 = 3" for the MVP. With four bays available, something has to
	# refuse the fourth engine, and it has to say WHY — a refusal the player cannot read is
	# indistinguishable from a bug.
	assert_eq(_truck.max_engines, 3, "the MVP column of the sheet says 3 T1 motors")
	var bays := _truck.bays
	bays.max_engines = _truck.max_engines
	var engine := VehicleEngineSpec.new()
	engine.display_name = "T1 Electric Motor"
	assert_eq(bays.fitted_count(VehicleComponentSpec.Kind.ENGINE), 0, "nothing fitted yet")
	assert_eq(bays.refuse_reason(engine), "", "an empty chassis takes an engine")
	assert_ne(bays.refuse_reason(null), "", "and refuses something that is not a part at all")
	# A kind with no limit declared is never refused: batteries are not capped.
	var battery := VehicleBatterySpec.new()
	assert_eq(bays.limit_for(VehicleComponentSpec.Kind.BATTERY), -1, "no cap on batteries yet")
	assert_eq(bays.refuse_reason(battery), "", "so a battery is accepted")


func test_every_bay_hatch_has_a_handle_to_open_it() -> void:
	# A bay names the hatch guarding it by door_id; without a matching VehicleDoorHandle that hatch
	# can never be opened, so the bay would be sealed for good — and nothing would say why.
	var handles: Array = _truck.find_children("*", "VehicleDoorHandle", true, false)
	var by_door := {}
	for h in handles:
		by_door[h.door_id] = h
	for b in _truck.bays.all():
		assert_true(by_door.has(b.door_id),
				"%s is guarded by '%s', which needs a handle" % [b.name, b.door_id])
	# The two cab doors keep theirs, and each bay adds one: six in all.
	assert_eq(handles.size(), 6, "two cab doors plus four hatches")


func test_hatch_meshes_named_by_the_handles_exist_in_the_model() -> void:
	# door_id is resolved against the GLB by NAME. A typo fails silently: the door simply never
	# moves, and the handle still answers the player.
	#
	# Looked up directly rather than through Vehicle._door_mesh(), which goes via _find_model_root()
	# and returns null outside the tree — the truck here is instantiated but never added, on
	# purpose. Asking the scene for the names is the same question without the dependency.
	for h in _truck.find_children("*", "VehicleDoorHandle", true, false):
		assert_true(_model_has_node_named(h.door_id),
				"the model has no mesh named '%s'" % h.door_id)


## Is there a node of that name anywhere under the truck? Case-insensitive, like _door_mesh().
func _model_has_node_named(wanted: String) -> bool:
	var low := wanted.to_lower()
	for n in _truck.find_children("*", "Node3D", true, false):
		if str(n.name).to_lower() == low:
			return true
	return false


func test_a_bay_behind_a_shut_hatch_refuses_the_part() -> void:
	# Every bay names a hatch, and nothing is open on a freshly loaded scene, so nothing can be
	# fitted yet. This is what stops a part being posted through closed bodywork — the same rule
	# VehicleSeat uses to keep you out of a seat behind a shut door.
	#
	# Checked through install() rather than slot_for_point(): the latter needs global_position,
	# which errors on a truck that was instantiated but never added to the tree. install() refuses
	# on the hatch before it touches any transform, which is exactly the rule under test.
	var bays := _truck.bays
	var packed: PackedScene = load("res://scenes/_universe/props/vehicles/engine_t1.tscn")
	var part := packed.instantiate()
	for b in bays.all():
		assert_ne(b.door_id, "", "%s is gated by a hatch" % b.name)
		assert_false(_truck.is_door_open(b.door_id), "%s starts shut" % b.door_id)
		assert_eq(bays.install(b, part), "Open the hatch first",
				"%s must refuse a part while its hatch is shut" % b.name)
	part.free()


func test_fitting_refuses_nonsense_before_it_touches_anything() -> void:
	var bays := _truck.bays
	assert_eq(bays.install(null, null), "Nothing to fit", "no bay, no part")
	assert_eq(bays.install(bays.all()[0], null), "Nothing to fit", "a bay but nothing to put in it")
	assert_null(bays.remove(null), "removing from no bay yields nothing")
	assert_null(bays.remove(bays.all()[0]), "removing from an empty bay yields nothing")
