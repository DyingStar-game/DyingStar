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


func _ready() -> void:
	if Globals.is_stargrot_explorer():
		return
	if OS.has_feature("dedicated_server"):
		print("[Obs] dedicated server: observability bridge disabled")
		return
	otel_manager = load("res://tools/observability/OpenTelemetryManager.cs").new()
	otel_manager._ready()
	# Off unless asked: `enabled=true` in client.ini (developers) or Settings > Debug > Telemetry (a player
	# asked to help, switched on and off while the game runs). Off, nothing is built, no socket is open,
	# no line is forwarded: every call below returns at once.
	if otel_manager.GDS_IsConfiguredOn():
		set_enabled(true)
	SettingsManager.debug.watch(&"telemetry", set_enabled)
	if SettingsManager.debug.is_on(&"telemetry"):
		set_enabled(true)


## True while logs, metrics and traces are being exported.
func is_enabled() -> bool:
	return otel_manager != null and bool(otel_manager.GDS_IsEnabled())


## Switch the export on or off WHILE THE GAME RUNS. Never blocks: the exporters are built (or flushed and
## disposed) on worker threads' time, and the game only ever hands them a measurement.
func set_enabled(on: bool) -> void:
	if otel_manager == null or on == is_enabled():
		return
	if on:
		if not otel_manager.GDS_Enable(machine_attributes()):
			return
		# The logger hands every printed line to the bridge: a bounded, non-blocking queue write.
		_logger = CustomLogger.new()
		OS.add_logger(_logger)
		_sampler = load("res://tools/observability/client_telemetry.gd").new()
		add_child(_sampler)
		logs_info("engine", "telemetry on")
	else:
		logs_info("engine", "telemetry off")
		if _sampler != null:
			_sampler.queue_free()
			_sampler = null
		if _logger != null:
			OS.remove_logger(_logger)
			_logger = null
		otel_manager.GDS_Disable()


## What identifies the machine and the build, attached to every log, metric and span. The same facts as
## the boot dump of ClientPerf. Nothing that identifies the player: no name, no account id, no path, no
## command line (it carries the login token) -- only a random id for this session.
func machine_attributes() -> Dictionary:
	var mem: Dictionary = OS.get_memory_info()
	var drv: PackedStringArray = OS.get_video_adapter_driver_info()
	return {
		"session.id": str(randi()) + "-" + str(Time.get_ticks_usec()),
		"build.version": BuildInfo.version_text(),
		"godot.version": str(Engine.get_version_info().get("string", "?")),
		"os.name": OS.get_name(),
		"os.version": OS.get_version(),
		"os.arch": Engine.get_architecture_name(),
		"cpu.name": OS.get_processor_name(),
		"cpu.count": OS.get_processor_count(),
		"ram.physical_mb": int(float(mem.get("physical", 0)) / 1048576.0),
		"gpu.name": RenderingServer.get_video_adapter_name(),
		"gpu.vendor": RenderingServer.get_video_adapter_vendor(),
		"gpu.driver": " ".join(drv),
		"gpu.api": RenderingServer.get_video_adapter_api_version(),
		"gpu.type": int(RenderingServer.get_video_adapter_type()),
		"render.method": RenderingServer.get_current_rendering_method(),
		"screen.size": str(DisplayServer.screen_get_size()),
		"screen.refresh_hz": int(DisplayServer.screen_get_refresh_rate()),
	}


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

func add_to_record(metric_name: String, value: float,tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_RecordHistogram(metric_name,value,tags)

# Traces

func start_trace(trace_name: String,tags: Dictionary = {}) -> String:
	if otel_manager == null:
		return ""
	return otel_manager.GDS_StartActivity(trace_name,tags)

func stop_trace(trace_id: String) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_StopActivity(trace_id)

func add_tags_to_trace(trace_id: String,tags: Dictionary = {}) -> void:
	if otel_manager == null:
		return
	otel_manager.GDS_AddTagsToActivity(trace_id,tags)
