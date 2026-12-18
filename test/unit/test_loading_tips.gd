extends GutTest
## The tips along the bottom of the loading splash (LoadingTips): each one translated in English and French,
## its key asked of the InputMap, faded in and out.

const CSV := "res://tools/localization/localisation.csv"


func _translations() -> Dictionary:
	var out := {}
	var file := FileAccess.open(CSV, FileAccess.READ)
	var header: PackedStringArray = file.get_csv_line()
	var en: int = header.find("en")
	var fr: int = header.find("fr")
	while not file.eof_reached():
		var row: PackedStringArray = file.get_csv_line()
		if row.size() > maxi(en, fr):
			out[row[0]] = [row[en], row[fr]]
	return out


func test_every_tip_is_translated_and_names_its_key_when_it_has_one() -> void:
	var translations := _translations()
	for tip: Array in LoadingTips.TIPS:
		var key: String = tip[0]
		assert_true(translations.has(key), "%s is in the localisation" % key)
		if not translations.has(key):
			continue
		for text: String in translations[key]:
			assert_ne(text, "", "%s: en and fr filled" % key)
			var action: StringName = tip[1]
			assert_eq("%s" in text, action != &"", "%s: a %%s exactly when it names a key" % key)
		if tip[1] != &"":
			assert_true(InputMap.has_action(tip[1]), "%s: its action %s exists" % [key, tip[1]])


func test_a_tip_fades_in_and_out() -> void:
	assert_almost_eq(LoadingTips.fade(0.0, 7.0, 0.6), 0.0, 1.0e-6)
	assert_almost_eq(LoadingTips.fade(0.3, 7.0, 0.6), 0.5, 1.0e-6)
	assert_almost_eq(LoadingTips.fade(3.5, 7.0, 0.6), 1.0, 1.0e-6)
	assert_almost_eq(LoadingTips.fade(7.0, 7.0, 0.6), 0.0, 1.0e-6)


func test_a_tip_without_a_key_is_shown_as_it_is() -> void:
	assert_eq(LoadingTips.text_of(["no such key", &""]), "no such key")


## The splash's step line: the figures in the key's %s, or the text cut before it when there are none.
func test_a_step_line_takes_its_figures_or_stops_before_them() -> void:
	assert_eq(LoadingSplash.fill("Building the ground… %s pieces", "412 / 1550"), "Building the ground… 412 / 1550 pieces")
	assert_eq(LoadingSplash.fill("Building the ground… %s pieces", ""), "Building the ground…")
	assert_eq(LoadingSplash.fill("Connecting…", "3"), "Connecting…")
