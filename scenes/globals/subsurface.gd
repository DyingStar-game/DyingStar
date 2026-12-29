extends RefCounted
## Subsurface scattering (SSS), the light that spreads under the skin: on or off for the whole session, from the
## player's graphics option (OPTION), decided at boot by SettingsManager before anything is drawn.
##
## Turning it off is about MEMORY, not frames. One SSS material in a scene and the engine loads the "advanced"
## variants of EVERY 3D shader in the game, 17 more besides the 5 each has, and keeps them: 7.4 to 7.8 GiB of RAM
## against 4.7 to 4.8 with no SSS material at all, at the same frame rate (village, Godot 4.8, 2026-12-22). The engine's own SSS
## quality at "disabled" does not avoid it: a material that asks is enough. TAA and FSR 2.2 load the same variants.
##
## So no material may ask: the shaders below lose their SSS line in memory (start), and the scripts that build a
## StandardMaterial3D read `on`. test_subsurface.gd finds whatever asks without going through here. What is loaded
## stays loaded, so a change of the option waits for the next start.

## The graphics option it follows (GraphicsOptions).
const OPTION: String = "skin_sss"
## Every shader of the game that writes SSS_STRENGTH.
const SHADERS: Array[String] = [
	"res://assets/_universe/characters/human/shaders/human_skin.gdshader",
	"res://assets/_universe/characters/human/shaders/human_skin_far.gdshader",
	"res://assets/_universe/characters/human/shaders/human_eye.gdshader",
	"res://assets/_universe/characters/human/shaders/sss_primer.gdshader",
	"res://scenes/planet/cave/cave_corundum_rock.gdshader",
]

## Whether materials may ask for it this session.
static var on: bool = true
## The shaders changed, held for the session: let go of, they would be read again from the disk, SSS and all.
static var _kept: Array[Shader] = []


## Once, at boot: [param wanted] is the option's value.
static func start(wanted: bool) -> void:
	on = wanted
	if on:
		return
	for path: String in SHADERS:
		var shader := load(path) as Shader
		if shader == null:
			continue
		shader.code = without_sss(shader.code)
		_kept.append(shader)


## [param code] without the statements that write SSS_STRENGTH, the only thing the engine calls SSS by, each left as so many
## empty lines (an error still tells the right one). The light through thin parts (SSS_TRANSMITTANCE_*) stays: it needs none
## of those variants. Static and pure.
static func without_sss(code: String) -> String:
	var out: String = code
	for found: RegExMatch in RegEx.create_from_string("(?m)^[ \\t]*SSS_STRENGTH\\s*=[^;]*;.*$").search_all(code):
		out = out.replace(found.get_string(), "\n".repeat(found.get_string().count("\n")))
	return out
