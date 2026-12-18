extends GutTest
## RendererFallback: the "the game could not start on Vulkan" warning of the main menu.

## wanted driver, running driver, command line, vendor -> warned?
const CASES : Array = [
	# The RTX 3090 whose Vulkan did not start: Godot fell back to Direct3D 12.
	["vulkan", "d3d12", [], "NVIDIA", true],
	# The Compatibility fallback (no Vulkan, no D3D12).
	["vulkan", "opengl3", [], "Intel", true],
	# Running on what the game is built for.
	["vulkan", "vulkan", [], "NVIDIA", false],
	["metal", "metal", [], "Apple", false],
	# Chosen on purpose on the command line.
	["vulkan", "d3d12", ["--rendering-driver", "d3d12"], "NVIDIA", false],
	["vulkan", "d3d12", ["--rendering-driver=d3d12"], "NVIDIA", false],
	["vulkan", "opengl3", ["--rendering-method", "gl_compatibility"], "AMD", false],
	# Nothing to judge: headless, no renderer yet, an unknown setting.
	["vulkan", "dummy", [], "", false],
	["vulkan", "", [], "", false],
	["", "d3d12", [], "NVIDIA", false],
]


func test_cases() -> void:
	for c: Array in CASES:
		var found : Dictionary = RendererFallback.fallback(c[0], c[1], PackedStringArray(c[2]), c[3])
		assert_eq(not found.is_empty(), c[4], "%s / %s / %s / %s" % [c[0], c[1], c[2], c[3]])


func test_finding_names_both_drivers_and_the_download_page() -> void:
	var found : Dictionary = RendererFallback.fallback("vulkan", "d3d12", PackedStringArray(), "NVIDIA Corporation")
	assert_eq(found.get("wanted"), "Vulkan")
	assert_eq(found.get("found"), "Direct3D 12")
	assert_eq(found.get("vendor"), "NVIDIA")
	assert_true(String(found.get("url", "")).begins_with("https://"))


func test_unknown_vendor_is_warned_without_a_link() -> void:
	var found : Dictionary = RendererFallback.fallback("vulkan", "d3d12", PackedStringArray(), "Qualcomm")
	assert_false(found.is_empty())
	assert_eq(found.get("vendor"), "")
	assert_eq(found.get("url"), "")
