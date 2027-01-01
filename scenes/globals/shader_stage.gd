extends Node
## The shaders' stage: at the first launch, and after an update of the game or of the graphics driver, the warm-up
## (Warmup) runs to its end behind the loading splash, with a bar, before the menu. Later launches go straight to
## the menu, and the warm-up runs behind it as before: the driver has kept what was compiled.
##
## Without it a player who clicked at once compiled the same shaders in frozen frames, in the intro: 39-50 s of them
## on 16 threads, 116-166 s on 4 (2026-12-16). Skippable (button or Escape): the warm-up then goes on behind the menu,
## and the next launch asks again.
##
## Light on purpose: GameOrchestrator, an autoload, preloads it. The warm-up is named by its path.

## The stage is over: done, or skipped.
signal over

const WARMUP_SCRIPT := "res://scenes/globals/warmup.gd"
## What the shaders were last compiled for (signature), on this machine.
const RECORD := "user://shaders_ready.cfg"
const VERSION_FILE := "version.json"
## The button and its line, under the splash's status: px under the splash's middle.
const PANEL_TOP_PX := 345.0
const PANEL_WIDTH_PX := 900.0

## Asked for once a run: skipped, the way back to the menu must not ask again.
static var _asked: bool = false

var _warmup: Node = null
var _over: bool = false


## Whether the shaders must be compiled before the menu: never finished for this game on this driver.
static func needed() -> bool:
	if _asked or DisplayServer.get_name() == "headless" or OS.has_feature("dedicated_server"):
		return false
	return recorded() != signature()


## The last signature the stage finished with, "" when none.
static func recorded() -> String:
	var record := ConfigFile.new()
	return str(record.get_value("shaders", "signature", "")) if record.load(RECORD) == OK else ""


static func remember(value: String) -> void:
	var record := ConfigFile.new()
	record.set_value("shaders", "signature", value)
	record.save(RECORD)


## [param count] as shown: what is done, out of how much; nothing before the warm-up knows (Warmup.count). Pure.
static func count_text(count: Vector2i) -> String:
	return "%d / %d" % [count.x, count.y] if count.y > 0 else ""


## The game's version and the graphics card with its driver (the identity Vulkan and Direct3D give their own pipeline
## caches: another card or another driver, and what was compiled is lost).
static func signature() -> String:
	var device: RenderingDevice = RenderingServer.get_rendering_device()
	var driver: String = device.get_device_pipeline_cache_uuid() if device != null else "-"
	var version: String = FileAccess.get_file_as_string(OS.get_executable_path().get_base_dir().path_join(VERSION_FILE)) \
			if not OS.has_feature("editor") else "editor"
	return ("%s|%s|%s" % [version, RenderingServer.get_video_adapter_name(), driver]).md5_text()


func _ready() -> void:
	name = "ShaderStage"
	_asked = true
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_panel()
	(load(WARMUP_SCRIPT) as GDScript).call("start", get_tree(), true)


func _process(_delta: float) -> void:
	if _warmup == null:
		_warmup = get_tree().root.get_node_or_null(^"Warmup")
		return
	var count: Vector2i = _warmup.call("count")
	LoadingSplash.progress(get_tree(), float(count.x) / maxi(count.y, 1))
	LoadingSplash.status(get_tree(), "%%SHADERS_STAGE", count_text(count))
	if _warmup.call("is_done"):
		remember(signature())
		_finish("done")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"ui_cancel"):
		get_viewport().set_input_as_handled()
		_finish("skipped")


func _finish(how: String) -> void:
	if _over:
		return
	_over = true
	print("[Boot] %.1f s  shaders' stage %s" % [Time.get_ticks_msec() / 1000.0, how])
	over.emit()
	queue_free()


## Over the splash: why it waits, and the way out.
func _build_panel() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 101
	add_child(layer)
	var box := VBoxContainer.new()
	box.anchor_left = 0.5
	box.anchor_right = 0.5
	box.anchor_top = 0.5
	box.anchor_bottom = 0.5
	box.offset_left = -PANEL_WIDTH_PX / 2.0
	box.offset_right = PANEL_WIDTH_PX / 2.0
	box.offset_top = PANEL_TOP_PX
	box.add_theme_constant_override("separation", 10)
	layer.add_child(box)
	var why := Label.new()
	why.text = "%%SHADERS_STAGE_WHY"
	why.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	why.add_theme_font_size_override("font_size", 16)
	why.add_theme_color_override("font_color", LoadingSplash.STATUS_COLOUR)
	box.add_child(why)
	var skip := Button.new()
	skip.text = "%%SHADERS_STAGE_SKIP"
	skip.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	skip.focus_mode = Control.FOCUS_NONE  # no key meant for the menu skips it
	skip.pressed.connect(_finish.bind("skipped"))
	box.add_child(skip)
