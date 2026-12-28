class_name SoundPath
extends RefCounted
## How a sound reaches an ear: what AcousticProbe found and AcousticBus plays. The defaults are a sound in
## front of us in the open.

## 0 = nothing in the way .. 1 = behind a wall.
var muffle: float = 0.0
## Share of the sound that comes back from the walls, 0..1.
var wet: float = 0.0
## Size of the place it rings in, 0 (a cupboard) .. 1 (a cavern).
var room: float = 0.0
## Bare rock around, 0 .. 1: it sends a sound back whole (an echo).
var hard: float = 0.0
## Colour of the place, from what its walls are made of: -1 (dull: wood, cloth) .. 1 (bright: sheet metal).
var bright: float = 0.0
## Metal around, 0 .. 1: the sound flutters between the sheets.
var ring: float = 0.0
## What the air takes off, or whoever plays the sound (dB, usually <= 0).
var gain_db: float = 0.0
## Whether there is air at both ends to carry it. False: nothing is heard but by other means (a radio).
var carried: bool = true
