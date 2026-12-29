class_name PhotoFile
extends RefCounted

## A photo read from a player's file, the right way up. A phone writes its pictures as its sensor lies and says in the file how to turn
## them (EXIF's orientation); Godot's Image does not read that, and a portrait held upright came in lying on its side, where no face is
## found. What a file is, is told by its first bytes, not by its name: pictures saved from the web often have another's.

const JPEG: PackedByteArray = [0xFF, 0xD8, 0xFF]
const PNG: PackedByteArray = [0x89, 0x50, 0x4E, 0x47]
const RIFF: PackedByteArray = [0x52, 0x49, 0x46, 0x46]
const EXIF: PackedByteArray = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]
## JPEG's segments: the one EXIF is in, and the one the picture itself starts at.
const APP1: int = 0xE1
const SCAN: int = 0xDA
const ORIENTATION: int = 0x0112
const UPRIGHT: int = 1


## The picture in the file [param path], as it was seen when it was taken; null when it is none we read (JPEG, PNG, WebP).
static func read(path: String) -> Image:
	return of_bytes(FileAccess.get_file_as_bytes(path))


static func of_bytes(bytes: PackedByteArray) -> Image:
	var image := Image.new()
	var error: Error = ERR_FILE_UNRECOGNIZED
	if bytes.slice(0, JPEG.size()) == JPEG:
		error = image.load_jpg_from_buffer(bytes)
	elif bytes.slice(0, PNG.size()) == PNG:
		error = image.load_png_from_buffer(bytes)
	elif bytes.slice(0, RIFF.size()) == RIFF:
		error = image.load_webp_from_buffer(bytes)
	if error != OK or image.is_empty():
		return null
	_turn(image, orientation_of(bytes))
	return image


## How the picture in the JPEG [param bytes] is laid (EXIF's 1 to 8), UPRIGHT when it does not say.
static func orientation_of(bytes: PackedByteArray) -> int:
	if bytes.slice(0, JPEG.size()) != JPEG:
		return UPRIGHT
	var at: int = 2
	while at + 4 <= bytes.size() and bytes[at] == 0xFF and bytes[at + 1] != SCAN:
		var length: int = _number(bytes, at + 2, 2, true)  # (its own two bytes among them)
		if bytes[at + 1] == APP1 and bytes.slice(at + 4, at + 4 + EXIF.size()) == EXIF:
			return _orientation_in(bytes.slice(at + 4 + EXIF.size(), at + 2 + length))
		at += 2 + maxi(length, 2)
	return UPRIGHT


## The same in the TIFF header [param tiff] EXIF is made of: the byte order, then the first table of tags, twelve bytes each.
static func _orientation_in(tiff: PackedByteArray) -> int:
	if tiff.size() < 10:
		return UPRIGHT
	var big: bool = tiff[0] == 0x4D
	var table: int = _number(tiff, 4, 4, big)
	for k in _number(tiff, table, 2, big):
		var tag: int = table + 2 + 12 * k
		if _number(tiff, tag, 2, big) == ORIENTATION:
			var laid: int = _number(tiff, tag + 8, 2, big)
			return laid if laid >= 1 and laid <= 8 else UPRIGHT
	return UPRIGHT


## The number of [param count] bytes at [param at] ([param big]: the largest first); 0 past the end.
static func _number(bytes: PackedByteArray, at: int, count: int, big: bool) -> int:
	if at < 0 or at + count > bytes.size():
		return 0
	var out: int = 0
	for i in count:
		out = (out << 8) | bytes[at + (i if big else count - 1 - i)]
	return out


static func _turn(image: Image, laid: int) -> void:
	if laid == 3:
		image.rotate_180()
	elif laid == 8:
		image.rotate_90(COUNTERCLOCKWISE)
	elif laid >= 5:
		image.rotate_90(CLOCKWISE)
	if laid == 2 or laid == 5:
		image.flip_x()
	elif laid == 4 or laid == 7:
		image.flip_y()
