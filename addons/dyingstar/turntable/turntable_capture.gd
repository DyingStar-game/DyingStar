@tool
extends RefCounted

## A clean capture of the TurnTable's view, sent with the asset's next review message: the guides are hidden for
## one frame (the floor stays, it is what the asset stands on), the view is read back, scaled down and saved as a
## light JPEG in the folder of captures waiting (review_service.captures_dir). The asset itself is never touched.

## Longest side of a capture, pixels (like the previews already in the repository).
const MAX_SIDE := 1280
## JPEG quality, 0 to 1.
const QUALITY := 0.85


## Capture [param stage]'s view without [param gizmos]' guides into [param folder]. Returns the file's name
## ("" when it failed). Waits for a drawn frame: call with await.
static func take(stage: SubViewport, gizmos: Node, folder: String) -> String:
	gizmos.call(&"hide_all")
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw  # the first may have been drawn before the guides were hidden
	var image := stage.get_texture().get_image()
	gizmos.call(&"show_again")
	if image == null or image.is_empty():
		return ""
	var image_scale := minf(1.0, float(MAX_SIDE) / float(maxi(image.get_width(), image.get_height())))
	if image_scale < 1.0:
		image.resize(roundi(image.get_width() * image_scale), roundi(image.get_height() * image_scale),
				Image.INTERPOLATE_LANCZOS)
	image.convert(Image.FORMAT_RGB8)
	DirAccess.make_dir_recursive_absolute(folder)
	var file_name := "%s.jpg" % Time.get_datetime_string_from_system(false, false).replace(":", "-").replace("T", "_")
	return file_name if image.save_jpg(folder.path_join(file_name), QUALITY) == OK else ""
