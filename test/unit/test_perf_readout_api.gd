extends GutTest
## PerfReadout: the graphics API named after the frame rate, so a screenshot tells what drew it.


func test_api_label_names_each_driver() -> void:
	assert_eq(PerfReadout.api_label("vulkan", "1.3.280"), "Vulkan 1.3")
	assert_eq(PerfReadout.api_label("vulkan", ""), "Vulkan", "no version, no dangling dot")
	assert_eq(PerfReadout.api_label("d3d12", "12_1"), "Direct3D 12")
	assert_eq(PerfReadout.api_label("metal", "3.1"), "Metal")
	assert_eq(PerfReadout.api_label("opengl3", "3.3.0 NVIDIA 560.94"), "OpenGL 3.3")
	assert_eq(PerfReadout.api_label("something_new", "9"), "something_new", "an unknown driver as it comes")


func test_the_line_ends_with_the_api() -> void:
	var line : String = PerfReadout.lines()[0]
	assert_true(line.ends_with(PerfReadout.api()), "the API closes the line: " + line)
	assert_false(PerfReadout.api().is_empty())
