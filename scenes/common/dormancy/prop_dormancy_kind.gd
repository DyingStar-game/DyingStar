class_name PropDormancyKind
extends Resource
## How a kind of networked prop sleeps on the client when the camera is far from it (PropDormancy):
## out of the physics space, its meshes drawn by a MultiMesh shared with its neighbours, its id labels
## hidden. Given to a prop through its PropSync (dormancy). One resource per kind, shared by every
## prop of that kind, tuned in the Inspector.

## Distance (m) from the camera under which the prop is woken: its own nodes drawn, back in the physics
## space (aimed at, carried). Keep it above the interact reach (3 m) and the plate's text range (6 m):
## lower = fewer awake props, but the hand-over is seen closer.
@export var near_m: float = 8.0
## Extra distance (m) past near_m before an awake prop is put back to sleep, so a camera standing at the
## border does not flip it every check. Higher = steadier, more props awake.
@export var margin_m: float = 2.0
## Draw the sleeping prop's meshes through a shared MultiMesh (true) and hide its own ones. False: its
## own meshes keep drawing it (a mine rock: every block is its own mesh) and it only leaves physics.
@export var batch_meshes: bool = true
