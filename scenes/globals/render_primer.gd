class_name RenderPrimer
extends RefCounted
## Turns on, one at a time, what the game's picture asks of the renderer -- its sky, its screen effects, its
## anti-aliasing, a lamp, a reflection probe -- in the warm-up's small viewport, BEFORE the game's scenes are loaded.
##
## Two things are paid the first time one of them is drawn, in that frame: its own shaders, and for some (motion
## vectors, normals written with the depth, omni lights, reflection probes) the pipelines of EVERY surface in memory, which
## Godot makes again with them (RenderForwardClustered::_update_dirty_geometry_pipelines). With the village loaded
## that was the first frames of the intro: 3.7 s on 16 threads after a warm-up run to its end (2026-12-16). Done
## while nothing is loaded, it is a few pipelines, and every surface loaded later is made with them at once.

## Size (px) of the viewport meanwhile: the effects work on halves and quarters of it.
const SIZE := Vector2i(256, 256)
## Frames each step is drawn: a probe draws its six faces one a frame, then filters them.
const FRAMES := 8
## How far (m) around the probe its camera turns it on: wherever the warm-up's stands.
const PROBE_REACH_M := 100.0
## What of the game's viewport changes its pipelines or runs a pass of its own.
const VIEWPORT_OPTIONS: Array[StringName] = [&"scaling_3d_mode", &"scaling_3d_scale", &"msaa_3d", &"screen_space_aa",
		&"use_taa", &"use_debanding", &"use_hdr_2d"]
## By path, not by class name: a class added without a re-import is not known by its name yet.
const GameLook := preload("res://scenes/common/game_look.gd")
const SKY_SHADER := "res://scenes/_universe/environment/sky.gdshader"

var _viewport: SubViewport = null
var _camera: Camera3D = null
var _probe: InteriorProbe = null
var _lamp: OmniLight3D = null
var _steps: Array[StringName] = []
var _left: int = 0
var _before: Dictionary = {}


## [param viewport] draws [param camera]'s picture, as the game's [param root] viewport does; [param effects] are the
## player's screen effects (Environment property -> on), as RenderApplier gives them to the game's Environment.
func _init(viewport: SubViewport, camera: Camera3D, root: Viewport, effects: Dictionary) -> void:
	_viewport = viewport
	_camera = camera
	_before["size"] = viewport.size
	for option in VIEWPORT_OPTIONS:
		_before[option] = viewport.get(option)
	viewport.size = SIZE
	_steps = steps_for(effects)
	for option in VIEWPORT_OPTIONS:
		_before["root:" + option] = root.get(option)


## The steps of a picture with [param effects], in order. Pure.
static func steps_for(effects: Dictionary) -> Array[StringName]:
	var out: Array[StringName] = [&"sky"]
	for effect: StringName in effects:
		if effects[effect]:
			out.append(effect)
	out.append(&"viewport")
	out.append(&"lamp")
	out.append(&"probe")
	return out


## The player's screen effects, by the Environment property that switches each (RenderApplier does the same).
static func effects_of(settings: RenderSettings) -> Dictionary:
	return {
		&"glow_enabled": int(settings.effective("glow")) > 0, &"ssao_enabled": int(settings.effective("ssao")) > 0,
		&"ssil_enabled": int(settings.effective("ssil")) > 0, &"ssr_enabled": int(settings.effective("ssr")) > 0,
	}


## One frame on: the next step when the last was drawn enough. False once all are, the viewport as it was.
func advance() -> bool:
	_left -= 1
	if _left > 0:
		return true
	if _steps.is_empty():
		_restore()
		return false
	var step: StringName = _steps.pop_front()
	BootTrace.step("warmup: the picture's %s" % step)
	_left = FRAMES
	match step:
		&"sky":
			_camera.environment = _environment()
		&"viewport":
			for option in VIEWPORT_OPTIONS:
				_viewport.set(option, _before["root:" + option])
		&"lamp":
			# The first omni light made, lit or not, brings the cube shadows' pipelines of every surface: the glow of the
			# first volcano met, 15 s in one frame on 4 threads, behind the chunks being built (2026-12-17).
			_lamp = OmniLight3D.new()
			_lamp.visible = false
			_viewport.add_child(_lamp)
		&"probe":
			_probe = InteriorProbe.new()  # counted with the game's: the renderer's places are few
			_probe.margin_m = PROBE_REACH_M
			_probe.size = Vector3(4.0, 4.0, 4.0)
			_probe.update_mode = ReflectionProbe.UPDATE_ONCE
			_viewport.add_child(_probe)
			_probe.refresh(_camera.global_position)  # on at once: the step lasts a few frames
		_:
			_camera.environment.set(step, true)
	return true


func _restore() -> void:
	_camera.environment = null
	if _lamp != null:
		_lamp.queue_free()
		_lamp = null
	if _probe != null:
		_probe.queue_free()
		_probe = null
	for option in VIEWPORT_OPTIONS:
		_viewport.set(option, _before[option])
	_viewport.size = _before["size"]


## The game's Environment as AtmosphereRenderer builds it, its effects still off.
static func _environment() -> Environment:
	var material := ShaderMaterial.new()
	material.shader = load(SKY_SHADER)
	var sky := Sky.new()
	sky.sky_material = material
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	GameLook.apply_look(env)
	return env
