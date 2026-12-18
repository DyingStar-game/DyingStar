class_name LdFormat
extends RefCounted
## How the level design tools write measures: in metres, two decimals, the decimal mark of the player's
## language (2,40 in French, 2.40 in English).


## A length in metres: "2,40 m".
static func metres(value: float) -> String:
	return "%s m" % number(value)


## A grid step: "1 m", "25 cm", "1 cm".
static func step(value: float) -> String:
	if value >= 1.0:
		return metres(value)
	return "%d cm" % roundi(value * 100.0)


## A volume's size, width x height x length: "2,40 × 3,00 × 12,00 m".
static func size_text(size: Vector3) -> String:
	return "%s × %s × %s m" % [number(size.x), number(size.y), number(size.z)]


## [param value] with two decimals and the language's decimal mark.
static func number(value: float, locale: String = "") -> String:
	var text := "%.2f" % value
	var lang: String = locale if locale != "" else TranslationServer.get_locale()
	return text.replace(".", ",") if lang.begins_with("fr") else text
