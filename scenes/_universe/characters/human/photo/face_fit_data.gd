class_name FaceFitData
extends Resource

## Where MediaPipe's 478 face landmarks lie on our head, for fitting a face to photos in the game (FaceFit):
## each landmark is a point of one triangle of the bank's mesh (three vertices and their barycentric weights).
## Measured on renders of random people of ours (tools/character/real_heads/reader_marks.py: rays cast on them); and what a
## smile does to them, learnt over FFHQ's adults (tools/character/face_survey/smile_learn.py). Packed by
## tools/character/face_survey/pack_face_fit.tscn -- no person's data. Never edit by hand.

const PATH: String = "res://assets/_universe/characters/human/face_fit.res"
const LANDMARKS: int = 478
## The smiles of [member smiles]: an ordinary one, and what showing the teeth adds to it.
const SMILES: Array[String] = ["Smile_Shut", "Smile_Teeth"]

## Per landmark, the three bank vertices (indices into HumanBank.base) of its triangle.
@export var vertices: PackedInt32Array
## Per landmark, the barycentric weights of those three vertices.
@export var bary: PackedFloat32Array
## Per landmark, 1 when it found our head (a few, deep in the mouth, did not).
@export var valid: PackedByteArray
## Per landmark, how much it counts in the fit, 1 for a middling one inside the face: more where the detector always
## sees it at the same place of our heads (the lids, the lips: 0.7 mm), less where it wanders from a picture to the
## next (the forehead, the jaw, the cheeks' outline: 3 mm).
@export var sureness: PackedFloat32Array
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
