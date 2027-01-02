class_name RenderSettings
extends RefCounted
## The rendering options: what is stored, what actually applies, and which preset that amounts to.
##
## Split out of SettingsManager like LanguageSettings, and for the same two reasons: the manager is
## at the linter's public-method ceiling, and "where settings are stored" and "what an option means"
## are two jobs. Same contract too — the ConfigFile and the save call are handed in, so there is
## still one settings file and one writer.
##
## It never touches the engine. It says what each option's EFFECTIVE value is — the stored one,
## unless the renderer cannot do it or another option rules it out — and emits `changed` with the
## options whose effective value moved. RenderApplier turns that into engine calls; the pages and
## the overlay redraw from it; PlanetTerrain and AtmosphereRenderer read the few they consume.

## Emitted after every write, with the options whose EFFECTIVE value changed (possibly none — a
## write can change only what is stored, e.g. MSAA picked while FSR 2.2 overrides it). Listeners
## that only redraw can ignore the list; listeners that apply must apply exactly these.
signal changed(keys: PackedStringArray)
## The in-game graphics overlay was switched on or off (Settings > General).
signal overlay_changed(on: bool)

const OVERLAY_SECTION : String = "general"
const OVERLAY_KEY : String = "graphics_overlay"
const MENU_STAGE_KEY : String = "menu_stage"
## At most this many CPU threads is a weak machine (an i3 / old i5: 1 high-priority worker thread).
const WEAK_MAX_THREADS : int = 4

## What the machine can do, measured once by current_caps() — or handed in by a test:
##   method      the rendering method ("forward_plus", "mobile", "gl_compatibility")
##   overridden  option keys a client.ini debug key currently forces
##   tier        GpuTier's guess for this GPU
##   adapter     the GPU's name, for the "Recommended for" line
##   threads     the CPU's hardware threads (OS.get_processor_count()), 0 when unknown
##   ray_query   whether the GPU can throw rays from a shader
var caps : Dictionary = {}

var _config : ConfigFile
var _save : Callable
## Last effective value of every option, to report only what really moved.
var _effective : Dictionary = {}
## The benchmark's sweep: key -> value that APPLIES without being stored. Never in the ConfigFile,
## never saved, so a crash mid-run leaves settings.ini as it was; emptied, the stored values apply again.
var _transient : Dictionary = {}


func _init(config: ConfigFile, save: Callable, capabilities: Dictionary = {}) -> void:
	_config = config
	_save = save
	caps = capabilities


## Measure this machine. Kept out of _init so the dedicated server, which constructs us but draws
## nothing, never queries a renderer it does not use.
static func current_caps() -> Dictionary:
	var overridden : PackedStringArray = []
	for option in GraphicsOptions.OPTIONS:
		for ini_key in option.get("client_ini", []):
			if ClientConfig.has_key(ini_key):
				overridden.append(option["key"])
				break
	var rd : RenderingDevice = RenderingServer.get_rendering_device()
	return {
		"method": RenderingServer.get_current_rendering_method(),
		"overridden": overridden,
		"tier": GpuTier.detect(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"threads": OS.get_processor_count(),
		"ray_query": rd != null and rd.has_feature(RenderingDevice.SUPPORTS_RAY_QUERY),
	}


## Called once the settings file is loaded. On the very first launch, start on the preset guessed
## for this GPU; otherwise write NOTHING — a missing key reads as its default, which is how the game
## looked before these options existed, so an existing player's picture does not change under them.
func ensure_initialized(first_run: bool) -> void:
	if first_run:
		for option in GraphicsOptions.OPTIONS:
			_config.set_value(GraphicsOptions.SECTION, option["key"], _preset_value(option, detected()))
	_effective = _compute_effective()


## The stored value, cleaned: of the option's type, inside its range or among its choices, else the
## default. A hand-edited or outdated file must never reach the engine as garbage.
func get_value(key: String) -> Variant:
	var option : Dictionary = GraphicsOptions.find(key)
	if option.is_empty():
		push_error("RenderSettings: unknown option '%s'" % key)
		return null
	return _clean(option, _config.get_value(GraphicsOptions.SECTION, key, option["default"]))


## What applies: the stored value, unless the renderer cannot do it or another option forces it off.
func effective(key: String) -> Variant:
	var option : Dictionary = GraphicsOptions.find(key)
	if option.is_empty():
		return null
	if _block(option).get("force", false):
		return GraphicsOptions.off_value(option)
	var value : Variant = _transient[key] if _transient.has(key) else get_value(key)
	if option["kind"] == GraphicsOptions.CHOICE and not choice_available(key, value):
		return GraphicsOptions.off_value(option)
	return value


## effective() as of the last write, the one `changed` reported (already up to date for its listeners): a
## dictionary read for what reads an option once per node, where effective() walks the option table and
## the settings file (20 us; a spawn building tracks hundreds of meshes, 2026-11-28).
func applied(key: String) -> Variant:
	return _effective[key] if _effective.has(key) else effective(key)


## "" when the option can be changed, else the translation key of why not (for the tooltip).
func availability(key: String) -> String:
	var option : Dictionary = GraphicsOptions.find(key)
	return "" if option.is_empty() else str(_block(option).get("why", ""))


## Whether one value of a CHOICE works on this renderer (FSR 2.2 needs Forward+, for instance).
func choice_available(key: String, value: Variant) -> bool:
	var option : Dictionary = GraphicsOptions.find(key)
	for choice in option.get("choices", []):
		if GraphicsOptions.same(choice[0], value):
			return choice.size() < 3 or _method() in choice[2]
	return false


## A client.ini debug key owns this option: it is shown greyed and never applied from here.
func is_overridden(key: String) -> bool:
	return key in caps.get("overridden", PackedStringArray())


## Store one option (cleaned), save, and report what that changed.
func set_value(key: String, value: Variant) -> void:
	var option : Dictionary = GraphicsOptions.find(key)
	if option.is_empty():
		push_error("RenderSettings: unknown option '%s'" % key)
		return
	_config.set_value(GraphicsOptions.SECTION, key, _clean(option, value))
	_save.call()
	_transient.erase(key)  # a deliberate choice wins over a measurement in progress
	_sync()


## Store every option's value for one of GraphicsOptions.PRESETS, with a single save.
func apply_preset(preset_name: String) -> void:
	if not preset_name in GraphicsOptions.PRESETS:
		push_error("RenderSettings: unknown preset '%s'" % preset_name)
		return
	for option in GraphicsOptions.OPTIONS:
		_config.set_value(GraphicsOptions.SECTION, option["key"], _preset_value(option, preset_name))
	_save.call()
	_transient.clear()
	_sync()


## Apply `values` (key -> value) on top of the stored ones WITHOUT storing them: the benchmark turns
## one effect down at a time this way. Replaces the previous overrides as a whole, so {} gives back
## exactly the stored values. Emits `changed` once, with exactly the options whose effective value
## moved — every listener (RenderApplier, the sun's shadows, the atmosphere, the draw ranges) follows.
## The pages and preset() keep showing the stored values: this is a measurement, not a choice.
func set_transient(values: Dictionary) -> void:
	_transient = {}
	for key in values:
		var option : Dictionary = GraphicsOptions.find(key)
		if option.is_empty():
			push_error("RenderSettings: unknown option '%s'" % key)
			continue
		_transient[key] = _clean(option, values[key])
	_sync()


func has_transient() -> bool:
	return not _transient.is_empty()


## The preset the stored values amount to, or CUSTOM. Derived, never stored: a label that is saved
## can disagree with the values beside it, one that is computed cannot.
func preset() -> String:
	for preset_name in GraphicsOptions.PRESETS:
		var all_match : bool = true
		for option in GraphicsOptions.OPTIONS:
			if not GraphicsOptions.same(get_value(option["key"]), _preset_value(option, preset_name)):
				all_match = false
				break
		if all_match:
			return preset_name
	return GraphicsOptions.CUSTOM


## GpuTier's guess for this machine (MEDIUM when it was never measured).
func detected() -> String:
	return str(caps.get("tier", GpuTier.MEDIUM))


## The main menu's live 3D stage (Settings > General). Off: the menu keeps its still image and
## loads no planet — faster to start, for development, or by taste. Read when the menu opens.
## Never chosen: on, except on a weak machine (is_weak_machine()).
func is_menu_stage_enabled() -> bool:
	return bool(_config.get_value(OVERLAY_SECTION, MENU_STAGE_KEY, not is_weak_machine()))


## A machine the menu stage would freeze. With cold shader caches (first launch, an update, a new
## driver) building the stage holds the main thread 18-26 s at a time even on 4 threads of a fast
## PC; Windows calls the game "not responding" after 5 s and closes it, the caches are only half
## written, and the next launch freezes again. A LOW GPU or at most 4 CPU threads is too slow for it.
func is_weak_machine() -> bool:
	var threads : int = int(caps.get("threads", 0))
	return detected() == GpuTier.LOW or (threads > 0 and threads <= WEAK_MAX_THREADS)


func set_menu_stage_enabled(on: bool) -> void:
	_config.set_value(OVERLAY_SECTION, MENU_STAGE_KEY, on)
	_save.call()


func is_overlay_enabled() -> bool:
	return bool(_config.get_value(OVERLAY_SECTION, OVERLAY_KEY, false))


func set_overlay_enabled(on: bool) -> void:
	_config.set_value(OVERLAY_SECTION, OVERLAY_KEY, on)
	_save.call()
	overlay_changed.emit(on)


## One line for the boot log: the derived preset, the guess, and every effective value.
func describe() -> String:
	var parts : PackedStringArray = ["preset=%s" % preset(), "detected=%s" % detected(),
		"renderer=%s" % _method(), "adapter=\"%s\"" % caps.get("adapter", "")]
	for option in GraphicsOptions.OPTIONS:
		parts.append("%s=%s" % [option["key"], effective(option["key"])])
	return " ".join(parts)


func _sync() -> void:
	var now : Dictionary = _compute_effective()
	var moved : PackedStringArray = []
	for key in now:
		if not _effective.has(key) or not GraphicsOptions.same(_effective[key], now[key]):
			moved.append(key)
	_effective = now
	changed.emit(moved)


func _compute_effective() -> Dictionary:
	var out : Dictionary = {}
	for option in GraphicsOptions.OPTIONS:
		out[option["key"]] = effective(option["key"])
	return out


## Why an option cannot be changed right now, as {why, force}; {} when it can.
func _block(option: Dictionary) -> Dictionary:
	if option.has("renderers") and not _method() in option["renderers"]:
		return {"why": GraphicsOptions.WHY_RENDERER, "force": true}
	var need : Dictionary = option.get("needs", {})
	if not need.is_empty() and not caps.get(need["cap"], false):
		return {"why": need["why"], "force": true}
	if is_overridden(option["key"]):
		return {"why": GraphicsOptions.WHY_CLIENT_INI, "force": false}
	var rule : Dictionary = option.get("blocked_by", {})
	if not rule.is_empty():
		var other : Variant = effective(rule["key"])
		for value in rule["values"]:
			if GraphicsOptions.same(other, value):
				return {"why": rule["why"], "force": rule["force"]}
	return {}


func _clean(option: Dictionary, value: Variant) -> Variant:
	match option["kind"]:
		GraphicsOptions.TOGGLE:
			return value if typeof(value) == TYPE_BOOL else option["default"]
		GraphicsOptions.CHOICE:
			for choice in option["choices"]:
				if GraphicsOptions.same(choice[0], value):
					return choice[0]
			return option["default"]
		GraphicsOptions.SLIDER:
			if not typeof(value) in [TYPE_FLOAT, TYPE_INT]:
				return option["default"]
			return clampf(float(value), option["min"], option["max"])
	return option["default"]


func _preset_value(option: Dictionary, preset_name: String) -> Variant:
	return option["presets"][GraphicsOptions.PRESETS.find(preset_name)]


func _method() -> String:
	return str(caps.get("method", "forward_plus"))
