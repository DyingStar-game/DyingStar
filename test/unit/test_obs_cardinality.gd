extends GutTest
## What the telemetry attaches to EVERY metric, log and span (the resource attributes) must come from a small
## set of values: Prometheus and Loki index by it, and one value per machine, session or driver is one more
## series for each of them. The exact machine goes into a single log event instead.

const ALLOWED_VALUES: Dictionary = {
	"gpu.vendor": ["nvidia", "amd", "intel", "apple", "other"],
	"ram.class": ["<8", "8-16", "16-32", "32+"],
	"cpu.class": ["<=4", "5-8", "9-16", "17+"],
	"screen.class": ["<=800p", "1080p", "1440p", "4k+"],
}


func test_resource_attributes_are_a_bounded_set() -> void:
	if Obs.otel_manager == null:
		pass_test("dedicated server: no bridge at all")
		return
	var attrs: Dictionary = Obs.machine_attributes()
	for key: String in ALLOWED_VALUES:
		assert_true(attrs.has(key), "%s is attached" % key)
		assert_has(ALLOWED_VALUES[key], attrs[key], "%s=%s is one of the known classes" % [key, attrs[key]])
	for key: String in ["session.id", "gpu.name", "gpu.driver", "screen.size", "cpu.name", "os.version"]:
		assert_false(attrs.has(key), "%s would make one series per machine or session: it belongs in machine_report()" % key)


func test_the_machine_report_carries_the_detail_and_no_secret() -> void:
	if Obs.otel_manager == null:
		pass_test("dedicated server: no bridge at all")
		return
	var report: Dictionary = Obs.machine_report()
	for key: String in ["session.id", "gpu.name", "gpu.driver", "cpu.name", "screen.size"]:
		assert_true(report.has(key), "%s is in the report" % key)
	for value: Variant in report.values():
		assert_false(str(value).contains("--token"), "the command line (it carries the login token) is never reported")


func test_classes_sit_on_their_boundaries() -> void:
	assert_eq(Obs._ram_class(7.4), "<8")
	assert_eq(Obs._ram_class(15.9), "16-32")
	assert_eq(Obs._cpu_class(8), "5-8")
	assert_eq(Obs._cpu_class(9), "9-16")
	assert_eq(Obs._screen_class(Vector2i(1920, 1080)), "1080p")
	assert_eq(Obs._screen_class(Vector2i(3840, 2160)), "4k+")
	assert_eq(Obs._vendor_class("NVIDIA Corporation"), "nvidia")
	assert_eq(Obs._vendor_class("Mesa"), "other")
