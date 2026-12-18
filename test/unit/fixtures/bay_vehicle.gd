extends Node3D
## A stand-in vehicle for CarryPlacement's bay snap: just its bays (VehicleComponentBays reads the
## VehicleComponentSlot children), in the "vehicle" group like a real one.

## The bays, as Vehicle.bays.
var bays: VehicleComponentBays = VehicleComponentBays.new(self)


func _ready() -> void:
	add_to_group(&"vehicle")
