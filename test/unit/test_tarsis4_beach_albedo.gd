extends GutTest
## Tarsis 4's beach and sea foam stay in their physical ranges (2026-11-29, the team's AgX look, #577): dry quartz
## sand 0.35-0.5, wet sand about half of it, fresh sea foam 0.6-0.85 and brighter than the sand. Before, the beach's
## gains (2.75 / 3.1 on grey textures of mean 0.47) put the dry sand over 1 (clipped, grey-white and without ripples
## under AgX), and the foam's source_color default (0.7, written in sRGB) was a linear 0.45, darker than the beach:
## its line vanished at the ankle.

const BEACH := "res://nova/bodies/tarsis_4/maritime_river-beach.tres"
const SEA_COMMON := "res://assets/_universe/environment/terrain/sea_common.gdshaderinc"
const LUM := Vector3(0.2126, 0.7152, 0.0722)


func _v(values: Dictionary, key: String, fallback: Variant) -> Variant:
	return values.get(key, fallback)


## The mean albedo a beach layer shows (the shader's rule on the images' means, NovaBody.layer_factor): its texture x
## gain mixed by the texture strength, its occlusion, its tint. [param prefix] "ground/" or "ground/layer3_".
func _layer(values: Dictionary, prefix: String) -> Color:
	var albedo_key := "ground/albedo_texture" if prefix == "ground/" else prefix + "albedo"
	var orh_key := "ground/orh_texture" if prefix == "ground/" else prefix + "orh"
	var gain_key := "ground/texture_gain" if prefix == "ground/" else prefix + "gain"
	var look := {"layers": [{"tex": load(str(values[albedo_key])), "orh": load(str(values[orh_key])),
			"gain": float(values[gain_key]), "tint": _v(values, prefix + "tint", Color.WHITE)}],
			"strength": float(_v(values, "ground/texture_strength", 1.0))}
	return NovaBody.layer_factor(look, 0)


func _lum(c: Color) -> float:
	return Vector3(c.r, c.g, c.b).dot(LUM)


func test_dry_and_wet_sand_are_physical() -> void:
	var values: Dictionary = (load(BEACH) as NovaProfile).values
	var dry := _layer(values, "ground/")
	var ripples := _layer(values, "ground/layer3_")
	assert_between(_lum(dry), 0.35, 0.5, "dry quartz sand, the first material: %s" % dry)
	assert_between(_lum(ripples), 0.35, 0.5, "the ripples seen from the air, the third material: %s" % ripples)
	assert_true(dry.b < 0.95 * dry.r, "warm (blue under red), not grey: %s" % dry)
	assert_true(dry.r <= 1.0 and dry.g <= 1.0 and dry.b <= 1.0, "never clipped: the ripples keep their shading")
	var wet := _lum(dry) * float(values["ground/wet_darkening"])
	assert_between(wet, 0.15, 0.3, "soaked sand about half the dry (Lekner and Dorf 1988)")


func test_the_foam_is_fresh_foam_and_brighter_than_the_beach() -> void:
	var values: Dictionary = (load(BEACH) as NovaProfile).values
	var dry := _lum(_layer(values, "ground/"))
	# Read in the source: without a renderer a shader's defaults cannot be asked for.
	var found := RegEx.create_from_string("uniform vec3 foam_albedo : source_color = vec3\\(([^)]+)\\);").search(
			(load(SEA_COMMON) as ShaderInclude).code)
	assert_not_null(found, "sea_common declares foam_albedo")
	if found == null:
		return
	var rgb := found.get_string(1).split_floats(",")
	# A source_color default is written in sRGB: the linear albedo is its decoding.
	var lin := Color(rgb[0], rgb[1], rgb[2]).srgb_to_linear()
	assert_between(_lum(lin), 0.6, 0.85, "fresh foam, linear %s" % lin)
	assert_gt(_lum(lin), dry + 0.15, "the foam line stands out of the dry sand")
	assert_almost_eq(_lum(lin), SeaWaves.FOAM_FRESH_ALBEDO, 0.03, "the albedo SeaWaves' coverage assumes")
