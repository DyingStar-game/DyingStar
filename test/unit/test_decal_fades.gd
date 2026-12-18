extends GutTest
## No decal in a scene has a fade of zero. The engine raises "1 - depth" to the power of the fade: on the
## face of the decal's box that is zero to the power zero, which has no defined result and gives an invalid
## pixel on some graphics cards. Glow turns that one pixel into a white blob that flickers as the view
## turns (the ARES logo of the skip container). For a hard edge, write a small fade instead (0.001).

const ROOTS := ["res://scenes/", "res://assets/"]


func _zero_fades(dir: String, out: Array[String]) -> void:
	for file: String in DirAccess.get_files_at(dir):
		if not (file.ends_with(".tscn") or file.ends_with(".tres")):
			continue
		for line: String in FileAccess.get_file_as_string(dir + file).split("\n"):
			if _is_zero_fade(line):
				out.append("%s: %s" % [dir + file, line.strip_edges()])
	for sub: String in DirAccess.get_directories_at(dir):
		_zero_fades(dir + sub + "/", out)


## Whether [param line] of a scene file sets a decal's upper or lower fade to zero or less.
func _is_zero_fade(line: String) -> bool:
	if not (line.begins_with("upper_fade = ") or line.begins_with("lower_fade = ")):
		return false
	return line.get_slice(" = ", 1).strip_edges().to_float() <= 0.0


func test_reads_a_fade_line() -> void:
	assert_true(_is_zero_fade("upper_fade = 0.0"), "zero")
	assert_true(_is_zero_fade("lower_fade = 0\r"), "zero, Windows line end")
	assert_false(_is_zero_fade("upper_fade = 0.001"), "a hard edge that is safe")
	assert_false(_is_zero_fade("distance_fade_begin = 0.0"), "another fade")


func test_no_decal_has_a_zero_fade() -> void:
	var found: Array[String] = []
	for root: String in ROOTS:
		_zero_fades(root, found)
	assert_eq(found.size(), 0, "decals with a zero fade (write 0.001 for a hard edge):\n%s" % "\n".join(found))
