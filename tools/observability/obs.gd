extends  Node

var sections :Dictionary= {
	"network" : "blue",
	"audio" : "green"
}

var levels :Dictionary= {
	"trace" : "grey",
	"debug" : "blue",
	"information" : "green",
	"warning" : "yellow",
	"error" : "red",
	"critical" : "purple"
}


## The C# OpenTelemetry bridge — null on the DEDICATED SERVER, where this
## autoload is inert: no bridge, no CustomLogger, every logs_* / metric /
## trace call below returns at once. The server logs to stdout only, which is
## what Loki collects; routing its every print through C# would cost the tick
## (see the note in server/client.gd). An autoload cannot be dropped per
## export preset (a feature override on "autoload/Obs" registers a second,
## bogus autoload instead), so the switch lives here rather than in
## project.godot — which is also why tools/observability/ must stay in the
## server image: for eight months it was excluded from the Docker context and
## every server boot printed "Failed to instantiate an autoload ... obs.gd".
var otel_manager = null
## The engine logger that hands every printed line to the bridge, while it is plugged in.
var _logger: CustomLogger = null
## The metrics sampler, a child node that exists only while the export is on.
var _sampler: Node = null
## The account id sent with logs and spans (the Keycloak `sub`, the same id Horizon and the services know the player
## by), "" until the login token is readable. Never sent as a metric label.
var _player_id: String = ""


func _ready() -> void:
	if Globals.is_stargrot_explorer():
		return
	if OS.has_feature("dedicated_server"):
		_start_server_observability()
		return
	otel_manager = _new_manager()
	# Off unless asked: `enabled=true` in client.ini (developers) or Settings > Debug > Telemetry (a player
	# asked to help, switched on and off while the game runs). Off, nothing is built, no socket is open,
	# no line is forwarded: every call below returns at once.
	if otel_manager.GDS_IsConfiguredOn():
		set_enabled(true)
	SettingsManager.debug.watch(&"telemetry", set_enabled)
	SettingsManager.debug.watch(&"telemetry_verbose", set_verbose)
	if SettingsManager.debug.is_on(&"telemetry"):
		set_enabled(true)


## The dedicated server exports METRICS (and later traces) only, never its logs: the bridge is kept off the server's prints
## because forwarding them costs tick time, whereas a metric is a number aggregated in memory and sent in a batch from another
## thread. Off unless the environment says where to send (DS_OBS_COLLECTOR, set by the chart per environment).
## ServerPerf is always there: it records the metrics when the export runs, and prints its `[ServerPerf]` line when it does not.
func _start_server_observability() -> void:
	otel_manager = _new_manager()
	if otel_manager.GDS_IsConfiguredOn() and otel_manager.GDS_Enable({"build.version": BuildInfo.version_text()}, false):
		print("[Obs] dedicated server: exporting metrics, no logs")
	else:
		print("[Obs] dedicated server: no collector (DS_OBS_COLLECTOR unset): metrics off, logs on stdout only")
	add_child(load("res://tools/observability/server_perf.gd").new())


## The C# bridge, read from its config (client.ini, or the environment on a server): it starts nothing by itself.
func _new_manager() -> Variant:
	var manager: Variant = load("res://tools/observability/OpenTelemetryManager.cs").new()
	manager._ready()
	return manager


## True while logs, metrics and traces are being exported.
func is_enabled() -> bool:
	return otel_manager != null and bool(otel_manager.GDS_IsEnabled())


## Switch the export on or off WHILE THE GAME RUNS. Never blocks: the exporters are built (or flushed and
## disposed) on worker threads' time, and the game only ever hands them a measurement.
func set_enabled(on: bool) -> void:
	if otel_manager == null or on == is_enabled():
		return
	if on:
		# Both arguments, always: a C# method's default values do not exist for GDScript, which must give them all.
		if not otel_manager.GDS_Enable(machine_attributes(), true):
			return
		refresh_player()
		# The logger hands every printed line to the bridge: a bounded, non-blocking queue write.
		_logger = CustomLogger.new()
		_logger.verbose = SettingsManager.debug.is_on(&"telemetry_verbose")
		OS.add_logger(_logger)
		_sampler = load("res://tools/observability/client_telemetry.gd").new()
		add_child(_sampler)
		# The one place the exact machine is written down: a single event, found again by session id.
		forward_event("client.machine", "machine and settings", machine_report())
	else:
		logs_info("engine", "telemetry off")
		if _sampler != null:
			_sampler.queue_free()
			_sampler = null
		if _logger != null:
			OS.remove_logger(_logger)
			_logger = null
		otel_manager.GDS_Disable()


## Pick the account id up from the login token (called when the export starts, then until it is found: the token
## may not be readable at boot). Cheap once found: one string test.
func refresh_player() -> void:
	if _player_id != "" or otel_manager == null:
		return
	_player_id = PlayerServices.token_subject()
	if _player_id != "":
		otel_manager.GDS_SetPlayer(_player_id)


## The detailed tier: also forward every printed line, not only the errors. Live, like the switch itself.
func set_verbose(on: bool) -> void:
	if _logger != null:
		_logger.verbose = on


## RESOURCE attributes: attached to every log, metric and span, and so what Prometheus and Loki index by.
## Every value here comes from a SMALL SET (a few dozen combinations across all players): the exact GPU,
## the driver and the resolution would each add series for every distinct machine, and the session id one
## per session. Those live in machine_report(), a log, where detail costs nothing.
func machine_attributes() -> Dictionary:
	var mem: Dictionary = OS.get_memory_info()
	var ram_gb: float = float(mem.get("physical", 0)) / 1073741824.0
	return {
		"build.version": BuildInfo.version_text(),
		"os.name": OS.get_name(),
		"gpu.vendor": _vendor_class(RenderingServer.get_video_adapter_vendor()),
		"gpu.tier": GpuTier.detect(),
		"gpu.integrated": int(RenderingServer.get_video_adapter_type()) == RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU,
		"render.method": RenderingServer.get_current_rendering_method(),
		"ram.class": _ram_class(ram_gb),
		"cpu.class": _cpu_class(OS.get_processor_count()),
		"screen.class": _screen_class(DisplayServer.screen_get_size()),
	}


## Everything else about this machine, as ONE log event: the same facts as the boot dump of ClientPerf and
## the bug report. Nothing that identifies the player: no name, no account id, no path, no command line
## (it carries the login token). `session.id` is random and only here, to join this event to the
## session's other logs.
func machine_report() -> Dictionary:
	var mem: Dictionary = OS.get_memory_info()
	var drv: PackedStringArray = OS.get_video_adapter_driver_info()
	var vp: Viewport = get_viewport()
	var report: Dictionary = {
		"session.id": "%x-%x" % [randi(), Time.get_ticks_usec()],
		"godot.version": str(Engine.get_version_info().get("string", "?")),
		"os.version": OS.get_version(),
		"os.distribution": OS.get_distribution_name(),
		"os.arch": Engine.get_architecture_name(),
		"cpu.name": OS.get_processor_name(),
		"cpu.count": OS.get_processor_count(),
		"ram.physical_mb": int(float(mem.get("physical", 0)) / 1048576.0),
		"ram.available_mb": int(float(mem.get("available", 0)) / 1048576.0),
		"gpu.name": RenderingServer.get_video_adapter_name(),
		"gpu.driver": " ".join(drv),
		"gpu.api": RenderingServer.get_video_adapter_api_version(),
		"screen.count": DisplayServer.get_screen_count(),
		"screen.size": str(DisplayServer.screen_get_size()),
		"screen.refresh_hz": int(DisplayServer.screen_get_refresh_rate()),
		"window.size": str(DisplayServer.window_get_size()),
		"window.mode": int(DisplayServer.window_get_mode()),
		"vsync": int(DisplayServer.window_get_vsync_mode()),
		"max_fps": Engine.max_fps,
		"physics.ticks": Engine.physics_ticks_per_second,
		"graphics": str(SettingsManager.render.describe()),
		"settings": str(SettingsManager.load_settings()),
	}
	if vp != null:
		report["viewport.scale3d"] = vp.scaling_3d_scale
		report["viewport.msaa3d"] = int(vp.msaa_3d)
	return report


static func _vendor_class(vendor: String) -> String:
	var v: String = vendor.to_lower()
	if v.contains("nvidia"):
		return "nvidia"
	if v.contains("amd") or v.contains("ati") or v.contains("advanced micro"):
		return "amd"
	if v.contains("intel"):
		return "intel"
	if v.contains("apple"):
		return "apple"
	return "other"


static func _ram_class(gb: float) -> String:
	if gb < 7.5:
		return "<8"
	if gb < 15.5:
		return "8-16"
	if gb < 31.5:
		return "16-32"
	return "32+"


static func _cpu_class(cores: int) -> String:
	if cores <= 4:
		return "<=4"
	if cores <= 8:
		return "5-8"
	if cores <= 16:
		return "9-16"
	return "17+"


static func _screen_class(size: Vector2i) -> String:
	var h: int = size.y
	if h <= 800:
		return "<=800p"
	if h <= 1080:
		return "1080p"
	if h <= 1440:
		return "1440p"
	return "4k+"


## A one-off structured event (machine report, periodic summary): sent whatever the log level, still only
## while the export is on.
func forward_event(section: String, message: String, tags: Dictionary = {}) -> void:
	if otel_manager != null:
		otel_manager.GDS_LogEvent(section, message, tags)


## An engine error or warning with where it happened (CustomLogger, which has the file and line).
func forward_error(message: String, warning: bool, tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	if warning:
		otel_manager.GDS_LogWarning("engine", message, tags)
	else:
		otel_manager.GDS_LogError("engine", message, tags)


## Quitting: unplug the logger while the scripts still run. Left in, the engine kept a script object
## until after the scripting was gone -- the same trap as the network monitors that crashed the game on
## quit (Client._exit_tree) -- and it was still handed what the engine printed as it tore down. The bridge
## goes with it (never in the tree, it was leaked at exit).
func _exit_tree() -> void:
	if _logger != null:
		OS.remove_logger(_logger)
		_logger = null
	if otel_manager != null:
		otel_manager.GDS_Disable()
		otel_manager.free()
		otel_manager = null
# LOG

func print_colored(level: String, section: String, message: String) -> void:
	var section_color = sections.get(section,"white")
	var level_color = levels.get(level,"white")
	var owner_color = "white"
	if OS.has_feature("dedicated_server"):
		owner_color = "white"
	else :
		owner_color = "brown"
	print_rich(
		"OBS.[color="+section_color+"][b]["+section+\
		"][/b][/color] [color="+level_color+"]"+\
		level+"[/color] [color="+owner_color+"] "+message+" [/color]"
	)

## A line the engine printed, to the bridge only: printed once already, it is not echoed.
func forward(message: String, error: bool) -> void:
	if otel_manager == null:
		return
	if error:
		otel_manager.GDS_LogError("", message, {})
	else:
		otel_manager.GDS_LogInformation("", message, {})

func logs_trace(section: String, message: String, tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	if 0 >= otel_manager.GDS_GetLogLevelType() :
		otel_manager.GDS_LogTrace(section,message,tags)
		print_colored("trace",section,message)

func logs_debug(section: String, message: String, tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	if 1 >= otel_manager.GDS_GetLogLevelType() :
		otel_manager.GDS_LogDebug(section,message,tags)
		print_colored("debug",section,message)

func logs_info(section: String, message: String, tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	if 2 >= otel_manager.GDS_GetLogLevelType() :
		otel_manager.GDS_LogInformation(section,message,tags)
		print_colored("information",section,message)

func logs_warn(section: String, message: String, tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	if 3 >= otel_manager.GDS_GetLogLevelType() :
		otel_manager.GDS_LogWarning(section,message,tags)
		print_colored("warning",section,message)

func logs_error(section: String, message: String, tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	if 4 >= otel_manager.GDS_GetLogLevelType() :
		otel_manager.GDS_LogError(section,message,tags)
		print_colored("error",section,message)

func logs_crit(section: String, message: String, tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	if 5 >= otel_manager.GDS_GetLogLevelType() :
		otel_manager.GDS_LogCritical(section,message,tags)
		print_colored("critical",section,message)

# Metric
func create_metric(metric_name: String, type: String) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_CreateMetric(metric_name,type)

func add_to_metric(metric_name: String, value: int,tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_AddToMetric(metric_name,value,tags)

## A value that goes up and down (nodes, memory, tick rate). Stored for the exporter, which reads it from its own thread.
func set_gauge(metric_name: String, value: float) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_SetGauge(metric_name, value)

func add_to_record(metric_name: String, value: float,tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_RecordHistogram(metric_name,value,tags)

# Traces

func start_trace(trace_name: String,tags: Dictionary = {}) -> String:
	if otel_manager == null:
		return ""
	return otel_manager.GDS_StartActivity(trace_name,tags)

## The W3C `traceparent` header value of an open span, "" when there is none (export off, span not sampled).
func traceparent(trace_id: String) -> String:
	if otel_manager == null or trace_id == "":
		return ""
	return str(otel_manager.GDS_GetTraceparent(trace_id))

func stop_trace(trace_id: String) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_StopActivity(trace_id)

func add_tags_to_trace(trace_id: String,tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_AddTagsToActivity(trace_id,tags)
