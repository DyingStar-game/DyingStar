extends GutTest
## The Nova grounds' normal maps are OpenGL (+Y = image top) and the triplanar planes read them with v
## running down the image: every read must flip the green, or the stones of the ground read as hollows
## under a lamp (playtest 2026-11-29). planet_surface.gdshader has done it from the start.

const SHADER := "res://assets/_universe/environment/terrain/terrain_biome.gdshaderinc"


func test_every_normal_read_flips_the_green() -> void:
	var text: String = FileAccess.get_file_as_string(SHADER)
	assert_ne(text, "", "the ground shader is readable")
	# One hex read (three taps blended, flipped once), three plain triplanar reads and the wind ripples' (nova_ripples).
	var reads: int = 0
	var flipped: int = 0
	for line: String in text.split("\n"):
		if line.contains("textureGrad(nova_normal"):
			reads += 1
		if line.contains("NOVA_FLIP_V") and not line.contains("const "):
			flipped += 1
	assert_eq(reads, 7, "the normal taps the test knows of (update it with the shader)")
	assert_eq(flipped, 5, "the hex read, the three triplanar reads and the ripples flip the green")
