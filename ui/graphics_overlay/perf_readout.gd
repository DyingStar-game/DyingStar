class_name PerfReadout
extends RefCounted
## The frame rate and the GPU time of the game view, the line that tells what an option costs:
## green from 60 FPS (16.7 ms), yellow from 30 (33.3 ms), red below. Then the graphics API the game
## draws with (Vulkan, Direct3D 12...), which changes what an option costs and what a bug report means.

const FPS_GOOD : float = 60.0
const FPS_FAIR : float = 30.0


static func lines() -> PackedStringArray:
	var rid : RID = (Engine.get_main_loop() as SceneTree).root.get_viewport_rid()
	# Harmless to repeat: a timestamp query per frame, which ClientPerf may have switched on already.
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var gpu_ms : float = RenderingServer.viewport_get_measured_render_time_gpu(rid)
	return [ReadoutFormat.graded(Engine.get_frames_per_second(), FPS_GOOD, FPS_FAIR, "FPS")
		+ "  ·  GPU " + ReadoutFormat.graded(gpu_ms, 1000.0 / FPS_GOOD, 1000.0 / FPS_FAIR, "ms", true, 1)
		+ "  ·  " + api()]


## The graphics API of this run, read once (it cannot change while the game runs).
static func api() -> String:
	if _api.is_empty():
		_api = api_label(RenderingServer.get_current_rendering_driver_name(),
				RenderingServer.get_video_adapter_api_version())
	return _api


static var _api : String = ""


## [param driver] as Godot names it ("vulkan", "d3d12", "metal", "opengl3"...) with the major.minor of
## [param version] where it says something ("Vulkan 1.3"); an unknown driver is shown as it comes.
## Pure, for the tests.
static func api_label(driver: String, version: String) -> String:
	var parts : PackedStringArray = version.strip_edges().get_slice(" ", 0).split(".")
	var short : String = ".".join(parts.slice(0, 2)) if parts.size() >= 2 else ""
	match driver:
		"vulkan":
			return "Vulkan " + short if not short.is_empty() else "Vulkan"
		"d3d12":
			return "Direct3D 12"
		"metal":
			return "Metal"
		"opengl3", "opengl3_angle", "opengl3_es":
			return "OpenGL " + short if not short.is_empty() else "OpenGL"
	return driver
