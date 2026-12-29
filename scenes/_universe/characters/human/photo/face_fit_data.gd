class_name FaceFitData
extends Resource

## Where MediaPipe's 478 face landmarks lie on our head, for fitting a face to photos in the game (FaceFit):
## each landmark is a point of one triangle of the bank's mesh (three vertices and their barycentric weights), measured on
## renders of random people of ours (tools/character/real_heads/reader_marks.py: rays cast on them); how a detector errs from there on
## photos, learnt over 256 people whose heads are known (tools/character/real_heads/misread.py); and what a smile does to them, learnt
## over FFHQ's adults and over those 256 (tools/character/face_survey/smile_learn.py, then smile_seen.py). Packed by
## tools/character/face_survey/pack_face_fit.tscn -- no person's data. Never edit by hand.

const PATH: String = "res://assets/_universe/characters/human/face_fit.res"
const LANDMARKS: int = 478
## The smiles of [member smiles]: an ordinary one, and what showing the teeth adds to it.
const SMILES: Array[String] = ["Smile_Shut", "Smile_Teeth"]
## What is read, each with errors of its own: a photo of a face; one turned aside, the nose to the picture's right (the errors of one turned
## the other way are its mirror's); one of a face that smiles (everyone has a smile of their own, which [member smiles] cannot be); one
## turned a little, the same way (FaceFit.TURNS).
enum Reading { PHOTO, ASIDE, SMILING, TURNED }
## The ways a reading errs from one photo to the next that are told.
const WAYS: int = 40

## Per landmark, the three bank vertices (indices into HumanBank.base) of its triangle.
@export var vertices: PackedInt32Array
## Per landmark, the barycentric weights of those three vertices.
@export var bary: PackedFloat32Array
## Per landmark, 1 when it found our head (a few, deep in the mouth, did not).
@export var valid: PackedByteArray
## Per landmark, the one it is in a mirror.
@export var mirror: PackedInt32Array
## Per reading, how far off its place each landmark is read as a rule (x, y, z: m on the head, across it, up and forward).
@export var usual: PackedFloat32Array
## Per reading, the WAYS main ways it errs from a photo to the next, each one deviation: per landmark, by how much it is moved (as above).
@export var ways: PackedFloat32Array
## Per reading, how far each landmark still is from where both say (m), 0 where no photo of the kind tells it.
@export var unsure: PackedFloat32Array
## Per smile of SMILES and per landmark, by how much it moves (x, y, z: across the face, up, forward), in distances between the
## eyes' centres.
@export var smiles: PackedFloat32Array


static func load_shared() -> FaceFitData:
	return load(PATH) as FaceFitData if ResourceLoader.exists(PATH) else null


## Per landmark, the normal of its triangle on a body of [param points] (outward: facing the camera on the face).
func normals(points: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(LANDMARKS)
	for i in LANDMARKS:
		var a: Vector3 = points[vertices[i * 3]]
		var n: Vector3 = (points[vertices[i * 3 + 1]] - a).cross(points[vertices[i * 3 + 2]] - a).normalized()
		out[i] = n
	if out[1].z < 0.0:  # the bank's triangles turn clockwise: the nose's tip must face forward (+Z)
		for i in LANDMARKS:
			out[i] = -out[i]
	return out


## The landmarks on a body of [param points] (the bank's vertex positions, HumanMorph.morph's).
func landmarks(points: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(LANDMARKS)
	for i in LANDMARKS:
		var p := Vector3.ZERO
		for j in 3:
			p += points[vertices[i * 3 + j]] * bary[i * 3 + j]
		out[i] = p
	return out


## What the smiles of [param expression] ({ SMILES' name: weight }; its other keys are left alone) do to the landmarks [param marks] of a
## head at rest: per landmark, by how much it moves.
func smile_moves(marks: PackedVector3Array, expression: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(LANDMARKS)
	var apart: Vector3 = (marks[33] + marks[133] - marks[263] - marks[362]) * 0.5
	var unit: float = Vector2(apart.x, apart.y).length()
	for s in SMILES.size():
		var weight: float = unit * float(expression.get(SMILES[s], 0.0))
		if is_zero_approx(weight) or smiles.is_empty():
			continue
		var from: int = s * LANDMARKS * 3
		for i in LANDMARKS:
			var at: int = from + i * 3
			out[i] += Vector3(smiles[at], smiles[at + 1], smiles[at + 2]) * weight
	return out


## [member usual] of [param reading], for a head turned the other way where [param mirrored].
func usual_of(reading: Reading, mirrored: bool = false) -> PackedVector3Array:
	var from: int = reading * LANDMARKS * 3
	var flat: PackedFloat32Array = usual.slice(from, from + LANDMARKS * 3)
	if mirrored:
		flat = _in_a_mirror(flat)
	var out := PackedVector3Array()
	out.resize(LANDMARKS)
	for i in LANDMARKS:
		out[i] = Vector3(flat[i * 3], flat[i * 3 + 1], flat[i * 3 + 2])
	return out


## [member ways] of [param reading]: WAYS x LANDMARKS x 3.
func ways_of(reading: Reading, mirrored: bool = false) -> PackedFloat32Array:
	var size: int = WAYS * LANDMARKS * 3
	var out: PackedFloat32Array = ways.slice(reading * size, (reading + 1) * size)
	return _in_a_mirror(out) if mirrored else out


## How surely each landmark is read on [param reading]: 1 over the square of how far off it is (m), 0 for one that no photo tells or that
## found no place on our head.
func sureness(reading: Reading, mirrored: bool = false) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(LANDMARKS)
	for i in LANDMARKS:
		var off: float = unsure[reading * LANDMARKS + (mirror[i] if mirrored else i)]
		out[i] = 1.0 / (off * off) if off > 0.0 and valid[i] else 0.0
	return out


## Moves of the landmarks (any number of sets, LANDMARKS x 3 each), as a mirror shows them.
func _in_a_mirror(moves: PackedFloat32Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(moves.size())
	for from in range(0, moves.size(), LANDMARKS * 3):
		for i in LANDMARKS:
			var to: int = from + i * 3
			var at: int = from + mirror[i] * 3
			out[to] = -moves[at]
			out[to + 1] = moves[at + 1]
			out[to + 2] = moves[at + 2]
	return out
