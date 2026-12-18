class_name RendererFallback
extends RefCounted
## Did the game start on another graphics API than the one it is built for, and why does it matter?
##
## On Windows, when Vulkan cannot start (a player's RTX 3090 log: "Required Vulkan instance extension
## VK_KHR_surface not found", a broken driver install), Godot falls back to Direct3D 12 without a
## word to the player. There, every uniform set takes room in ONE descriptor heap of fixed size
## (rendering/rendering_device/d3d12/max_resource_descriptors): in a busy village, next to a truck,
## it filled up, millions of draws were dropped ("uniform_set" is null), only the sky was left on
## screen and the game crawled under the error flood. Vulkan grows its pools as needed and never shows
## it. The fix on the player's side is a clean reinstall of the graphics driver, so the menu says so.
##
## fallback() is pure — wanted driver, running driver, command line and vendor in — so the cases are
## unit-tested without a GPU.

## The drivers the game can run on, and how a player knows them. Anything else ("dummy" when headless,
## "" before the renderer exists) is not judged.
const _NAMES : Dictionary = {
	"vulkan": "Vulkan",
	"d3d12": "Direct3D 12",
	"metal": "Metal",
	"opengl3": "OpenGL",
}

## Per vendor (lower case, matched inside the adapter's vendor name): the page that gives the right
## driver for the player's card. Another vendor gets the warning without a link.
const _DRIVER_PAGES : Dictionary = {
	"nvidia": {"name": "NVIDIA", "url": "https://www.nvidia.com/drivers/"},
	"amd": {"name": "AMD", "url": "https://www.amd.com/en/support/download/drivers.html"},
	"intel": {"name": "Intel", "url": "https://www.intel.com/content/www/us/en/support/detect.html"},
}

## Command-line options that pick the renderer on purpose: a fallback asked for is not one.
const _CHOSEN_ARGS : PackedStringArray = ["--rendering-driver", "--rendering-method"]


## The finding for THIS machine, read from the live renderer: {} when the game runs on the driver it
## is built for (or on one chosen on the command line), else {wanted, found, vendor, url}.
static func detect() -> Dictionary:
	return fallback(String(ProjectSettings.get_setting_with_override("rendering/rendering_device/driver")),
		RenderingServer.get_current_rendering_driver_name(), OS.get_cmdline_args(),
		RenderingServer.get_video_adapter_vendor())


## `wanted` is the project's driver for this platform, `current` get_current_rendering_driver_name();
## `vendor` only chooses the download page (vendor and url are "" when none is known).
static func fallback(wanted: String, current: String, args: PackedStringArray, vendor: String) -> Dictionary:
	if not _NAMES.has(wanted) or not _NAMES.has(current) or current == wanted:
		return {}
	for arg: String in args:
		for chosen: String in _CHOSEN_ARGS:
			if arg == chosen or arg.begins_with(chosen + "="):
				return {}
	var found : Dictionary = {"wanted": _NAMES[wanted], "found": _NAMES[current], "vendor": "", "url": ""}
	var low : String = vendor.to_lower()
	for key: String in _DRIVER_PAGES:
		if low.contains(key):
			found["vendor"] = _DRIVER_PAGES[key]["name"]
			found["url"] = _DRIVER_PAGES[key]["url"]
			break
	return found
