class_name RockBlow
extends Resource
## What one blow throws off a rock: how many chips and how big, how much dust, how many sparks. RockSpray draws it.
## Data, not code: tuning a blow is a number in the Inspector.

@export_group("Chips")
## Chips thrown by one blow (0 = none).
@export_range(0, 200) var chips: int = 3
## Longest side (m) of the smallest chips. Most of them are near this size, a few near chip_max_m, as rock breaks.
@export_range(0.001, 0.5, 0.001, "suffix:m") var chip_min_m: float = 0.006
## Longest side (m) of the biggest chips.
@export_range(0.001, 0.5, 0.001, "suffix:m") var chip_max_m: float = 0.035
## Speed (m/s) of the fastest chips. Higher = they fly further from the rock.
@export_range(0.0, 20.0, 0.05, "suffix:m/s") var chip_speed_m_s: float = 3.0
## How far from straight out of the rock the chips and the dust may go: 0 = a jet, 1 = every way in front of it.
@export_range(0.0, 1.0, 0.01) var spread: float = 0.6

@export_group("Dust")
## Puffs of dust raised by one blow (0 = none).
@export_range(0, 60) var puffs: int = 1
## Size (m) of a puff as it is raised; it swells to about three times that.
@export_range(0.01, 4.0, 0.01, "suffix:m") var puff_m: float = 0.12
## Speed (m/s) the dust is blown out at; the air stops it within half a second.
@export_range(0.0, 10.0, 0.05, "suffix:m/s") var puff_speed_m_s: float = 0.8
## How thick a puff is, 0 (nothing to be seen) to 1.
@export_range(0.0, 1.0, 0.01) var puff_density: float = 0.5

@export_group("Sparks")
## Chance (0..1) that a blow strikes sparks: only steel on hard rock does.
@export_range(0.0, 1.0, 0.01) var spark_chance: float = 0.0
## Most sparks struck at once.
@export_range(0, 40) var sparks: int = 6


## The longest side (m) of a chip for a draw [param r] (0..1): broken rock is many small pieces for each big one.
func chip_size(r: float) -> float:
    return chip_min_m * pow(maxf(chip_max_m, chip_min_m) / maxf(chip_min_m, 1.0e-4), pow(clampf(r, 0.0, 1.0), 1.6))
