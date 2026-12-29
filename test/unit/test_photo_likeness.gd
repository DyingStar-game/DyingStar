extends GutTest

## What makes a character look like its photo beyond its face's shape: the haircut, the beard and the colours the photo's network reads
## (PhotoLook), the cut laid over the photo's hair (PhotoHairFit), and the character looked at as the photo looks at its person, then
## put right (PhotoMirror).

const FACE := "res://test/data/face/npc_face.png"


## What the network would say of a photo of loose hair, every other output nought but [param values] ({ output: value }).
func _outputs(values: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(PhotoLook.OUTPUTS)
	out[PhotoLook.TIED] = -4.0
	for i: int in values:
		out[i] = values[i]
	return out


func test_what_the_network_reads_becomes_settings() -> void:
	assert_true(PhotoLook.of_outputs(PackedFloat32Array([1.0]), PackedFloat32Array([1.0])).is_empty(), "too few outputs tell nothing")
	# Parted on the left of the face, so on the right of its mirror image.
	var left: int = PhotoLook.PART + HairCut.Part.LEFT
	var right: int = PhotoLook.PART + HairCut.Part.RIGHT
	var length: int = PhotoLook.CUT + PhotoLook.CUT_SETTINGS.find(&"length")
	var beard_length: int = PhotoLook.BEARD_CUT + PhotoLook.BEARD_SETTINGS.find(&"length")
	var read: Dictionary = PhotoLook.of_outputs(_outputs({PhotoLook.HAIR: 3.0, left: 4.0, length: 0.3, beard_length: 0.5}),
			_outputs({PhotoLook.HAIR: 5.0, right: 4.0, length: 0.5, beard_length: 0.5}))
	assert_gt(float(read["hair"]), 0.95, "there is hair")
	assert_almost_eq(float(read["cut"][&"length"]), 0.4, 1e-5, "the mean of the photo and its mirror image")
	assert_eq(PhotoLook.likeliest(read["parts"]), HairCut.Part.LEFT, "the mirror's right is the face's left")
	assert_lt(float(read["parts"][HairCut.Part.RIGHT]), 0.1)
	var sum: float = 0.0
	for odds: float in read["parts"]:
		sum += odds
	assert_almost_eq(sum, 1.0, 1e-5, "odds")
	assert_almost_eq(float(read["beard_cut"][&"length"]), 0.25, 1e-5, "a beard's length was learnt as its square root")


func test_the_cuts_tried_are_the_likely_ways_of_combing_it() -> void:
	var read: Dictionary = PhotoLook.of_outputs(_outputs({}), _outputs({}))
	read["cut"][&"curl"] = 0.5
	read["cut"][&"volume"] = 0.9
	var odds := PackedFloat32Array()
	odds.resize(PhotoLook.PARTS)
	odds[HairCut.Part.BACK] = 0.7
	odds[HairCut.Part.UP] = 0.28
	odds[HairCut.Part.CENTRE] = 0.5 * PhotoLook.WAY_ODDS
	read["parts"] = odds
	var cuts: Array[HairCut] = PhotoLook.cuts_of(read)
	assert_eq(cuts.map(func(cut: HairCut) -> int: return cut.part), [HairCut.Part.BACK, HairCut.Part.BACK, HairCut.Part.UP, HairCut.Part.UP],
			"the likeliest first, each as full as it reads and fuller, none for a doubt")
	assert_almost_eq(cuts[0].volume, 0.9, 1e-5)
	assert_almost_eq(cuts[1].volume, 1.0, 1e-5, "no fuller than full")
	assert_almost_eq(cuts[0].curl, 0.5 - PhotoLook.CURL_OVER, 1e-5, "less the curl it reads on straight hair")


# Was (2026-12-26): hair tied behind the head read as short, and the woman came out in a man's cut.
func test_tied_hair_is_worn_tied() -> void:
	var says: Dictionary = {PhotoLook.HAIR: 4.0, PhotoLook.TIE: 8.0, PhotoLook.PART + HairCut.Part.BACK: 3.0, PhotoLook.CUT: 0.3,
			PhotoLook.TIED: 2.0}
	var read: Dictionary = PhotoLook.of_outputs(_outputs(says), _outputs(says))
	assert_gt(PhotoLook.tied(read, true), 0.8, "a woman's, as the photos taught it")
	assert_lt(PhotoLook.tied(read, false), 0.05, "a man's, as our own characters did: that output learnt on women alone")
	var bald: Dictionary = read.duplicate()
	bald["hair"] = 0.1
	assert_eq(PhotoLook.tied(bald, true), 0.0, "no hair, none tied")
	assert_eq(PhotoLook.tied(read, true, 0.9), 0.0, "nor what a hat hides")
	assert_almost_eq(PhotoLook.tied(read, true, 0.0, NAN), PhotoLook.tied(read, true), 1e-5, "as the network reads it, without its amount")
	var cuts: Array[HairCut] = PhotoLook.cuts_of(read)
	assert_eq(cuts.map(func(cut: HairCut) -> int: return cut.tie), PhotoLook.TIED_WAYS as Array, "every way of tying it, none loose")
	assert_almost_eq(PhotoHairFit.against(cuts[1], read), 0.0, 1e-5, "what a ponytail hides is not held against it")
	read["tied"] = PhotoLook.tied(read, false)
	for cut: HairCut in PhotoLook.cuts_of(read):
		assert_eq(cut.tie, int(HairCut.Tie.LOOSE), "loose hair is never tied")


# Was (2026-12-27): every photo's tied hair lay as flat on the head as a bathing cap.
func test_tied_hair_stands_as_high_as_the_photo_s() -> void:
	if not FaceFromPhoto.available() or not PhotoHairFit.available():
		fail_test("PhotoHairFit needs its C# (rebuild it)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var says: Dictionary = {PhotoLook.HAIR: 4.0, PhotoLook.TIED: 2.0, PhotoLook.CUT + PhotoLook.CUT_SETTINGS.find(&"volume"): 0.4}
	var read: Dictionary = PhotoLook.of_outputs(_outputs(says), _outputs(says))
	var asked: HairCut = PhotoLook.cuts_of(read)[0]
	assert_almost_eq(asked.volume, 0.4, 1e-5, "as the network reads it, to begin with")
	assert_gt(asked.flyaways, 0.3, "a few hairs escape from it")
	var found: Array[float] = []
	for volume: float in [0.1, 0.8]:
		var worn: HairCut = HairCut.from_bytes(asked.to_bytes())
		worn.round_line = asked.round_line
		worn.volume = volume
		var photo: Dictionary = _haired(look, worn)
		assert_false(photo.is_empty(), "the head laid on the photo")
		if photo.is_empty():
			return
		var none := PackedFloat32Array()
		none.resize((photo["laid"] as PhotoHairFit).seen()["hair"].size())  # its hair is what a cut covers laid, no more
		var laid := PhotoHairFit.new()
		assert_true(laid.add(look, photo["image"], photo["detection"], {}, none))
		found.append(laid.best([asked] as Array[HairCut], read)["cut"].volume)
	assert_gt(found[1], found[0] + 0.2, "then as the photo shows it: %.2f and %.2f" % [found[0], found[1]])


# Was (2026-12-26): one woman in eight whose hair is loose was given a bun, which bares the forehead and the ears, and ages.
func test_hair_that_shows_in_plenty_is_not_tied() -> void:
	var unsure: Dictionary = {PhotoLook.HAIR: 4.0, PhotoLook.TIED: 0.3}
	var read: Dictionary = PhotoLook.of_outputs(_outputs(unsure), _outputs(unsure))
	assert_gt(PhotoLook.tied(read, true, 0.0, 1.6), PhotoLook.TIED_FROM, "half of the women whose hair is tied show no more")
	assert_lt(PhotoLook.tied(read, true, 0.0, 3.7), PhotoLook.TIED_FROM, "half of those whose hair is loose show more")
	var sure: Dictionary = {PhotoLook.HAIR: 4.0, PhotoLook.TIED: 3.0}
	read = PhotoLook.of_outputs(_outputs(sure), _outputs(sure))
	assert_gt(PhotoLook.tied(read, true, 0.0, 3.7), PhotoLook.TIED_FROM, "a full head of it may be tied all the same")


func test_a_beard_is_told_by_where_it_grows() -> void:
	var read: Dictionary = PhotoLook.of_outputs(_outputs({PhotoLook.BEARD: -2.0}), _outputs({PhotoLook.BEARD: -2.0}))
	assert_eq(PhotoLook.beard_of(read), {"slot": 0, "cut": null}, "none")
	read["beard"] = 0.9
	var styles: Array = CharacterAppearance.catalogue()["assets"]["beard"]
	var kinds: Dictionary = {
		"full": {&"moustache": 0.8, &"chin": 0.9, &"cheeks": 0.7, &"length": 0.3},
		"goatee": {&"moustache": 0.8, &"chin": 0.9, &"cheeks": 0.1, &"length": 0.3},
		"moustache": {&"moustache": 0.8, &"chin": 0.1, &"cheeks": 0.0, &"length": 0.2},
		"stubble": {&"moustache": 0.8, &"chin": 0.9, &"cheeks": 0.7, &"length": 0.02},
	}
	for id: String in kinds:
		read["beard_cut"] = kinds[id]
		var beard: Dictionary = PhotoLook.beard_of(read)
		assert_eq(String(styles[beard["slot"]]["id"]), id)
		var chin: float = float(kinds[id][&"chin"])
		assert_almost_eq((beard["cut"] as BeardCut).chin, 0.0 if chin < PhotoLook.BARE_UNDER.x else chin, 1e-5, "%s: what it reads" % id)
	var worn: BeardCut = PhotoLook.beard_of(read)["cut"]
	assert_almost_eq(worn.density, BeardCut.preset("stubble").density, 1e-5, "a stubble is as thick as the catalogue's")


# Was (2026-12-28): six goatees out of ten were full beards, and a moustache alone came with a beard on the chin: the network that reads the
# cut is unsure of bare cheeks; the one that tells the sideburns is not.
func test_a_goatee_is_no_full_beard_and_a_moustache_may_be_alone() -> void:
	var read: Dictionary = PhotoLook.of_outputs(_outputs({PhotoLook.BEARD: 4.0}), _outputs({PhotoLook.BEARD: 4.0}))
	var unsure := {&"moustache": 0.9, &"chin": 0.7, &"cheeks": 0.42, &"neck": 0.3, &"connect": 0.5, &"length": 0.3}
	read["beard_cut"] = unsure
	var goatee: BeardCut = FaceFromPhoto._beard_of({"look": read, "moustache": 0.4, "beard": 0.5, "sideburns": 0.16})["cut"]
	assert_eq(goatee.cheeks + goatee.neck, 0.0, "no sideburns: a goatee")
	assert_almost_eq(goatee.chin, 0.7, 1e-5)
	var full: BeardCut = FaceFromPhoto._beard_of({"look": read, "moustache": 0.5, "beard": 0.55, "sideburns": 0.5})["cut"]
	assert_almost_eq(full.cheeks, 0.42, 1e-5, "sideburns: a full beard")
	read["beard_cut"] = unsure.merged({&"chin": 0.3, &"cheeks": 0.2}, true)
	var alone: BeardCut = FaceFromPhoto._beard_of({"look": read, "moustache": 0.25, "beard": 0.3, "sideburns": 0.08})["cut"]
	assert_eq(alone.chin + alone.cheeks + alone.neck + alone.connect, 0.0, "a moustache alone")
	assert_almost_eq(alone.moustache, 0.9, 1e-5)
	# Was (2026-12-29): a thin beard on the chin of a man with no moustache was taken for a moustache alone, and nothing was left of either.
	read["beard_cut"] = unsure.merged({&"moustache": 0.14, &"chin": 0.73, &"cheeks": 0.0}, true)
	var chin: Dictionary = FaceFromPhoto._beard_of({"look": read, "moustache": 0.2, "beard": 0.21, "sideburns": 0.1})
	assert_almost_eq((chin["cut"] as BeardCut).chin, 0.73, 1e-5, "a beard on the chin alone")
	assert_eq((chin["cut"] as BeardCut).moustache, 0.0)
	read["beard_cut"] = unsure.merged({&"length": 0.02}, true)
	var stubble: BeardCut = FaceFromPhoto._beard_of({"look": read, "moustache": 0.4, "beard": 0.4, "sideburns": 0.1})["cut"]
	assert_almost_eq(stubble.cheeks, 0.42, 1e-5, "a stubble's sideburns hardly show: it goes by its own reading")


func test_a_beard_is_worn_no_longer_than_beards_read_so_are() -> void:
	var before: float = 0.0
	for k in range(1, 21):
		var worn: float = PhotoLook._worn(PhotoLook.BEARD_LENGTH_WORN, 0.05 * k)
		assert_gt(worn, before, "longer when it is read longer")
		assert_lt(worn, 0.05 * k + 1e-6)
		before = worn


# Was (2026-12-28): a day's growth in a studio's even light was told as a moustache of 8 mm, and drawn as one.
func test_hairs_told_where_the_photo_hardly_shows_any_are_a_stubble() -> void:
	var read: Dictionary = {"beard": 0.99, "beard_cut": {&"moustache": 0.69, &"chin": 0.3, &"cheeks": 0.3, &"neck": 0.0, &"length": 0.18,
			&"density": 0.8, &"connect": 0.0}}
	var faint := {"look": read, "moustache": 0.17, "beard": 0.2, "sideburns": 0.07}
	var beard: Dictionary = FaceFromPhoto._beard_of(faint, -0.6)
	assert_true((beard["cut"] as BeardCut).is_stubble(), "a stubble")
	assert_eq(beard["slot"], CharacterAppearance.slot_of("beard", "stubble"))
	assert_true(beard["days"], "a day's growth, which shows no white hairs")
	assert_false((FaceFromPhoto._beard_of(faint, -1.6)["cut"] as BeardCut).is_stubble(), "a dark moustache keeps its hairs")
	assert_false(FaceFromPhoto._beard_of(faint, -1.6)["days"])
	read["beard_cut"][&"length"] = 0.4
	assert_false((FaceFromPhoto._beard_of(faint, -0.6)["cut"] as BeardCut).is_stubble(), "nor is a long one under the chin a day's growth")
	read["beard_cut"][&"length"] = 0.18
	faint["beard"] = 0.42
	assert_false((FaceFromPhoto._beard_of(faint, -0.6)["cut"] as BeardCut).is_stubble(), "a plain beard, light as it is, keeps its own")


# Was (2026-12-25): the shadow of a shaven man's beard, which the network reads as a stubble, was drawn as one.
func test_a_stubble_is_worn_only_where_the_photo_shows_facial_hair() -> void:
	var read: Dictionary = PhotoLook.of_outputs(_outputs({PhotoLook.BEARD: 4.0}), _outputs({PhotoLook.BEARD: 4.0}))
	read["beard_cut"] = {&"moustache": 0.8, &"chin": 0.8, &"cheeks": 0.6, &"length": 0.01}
	var shaven := {"look": read, "moustache": 0.15, "beard": 0.16, "sideburns": 0.10}
	assert_true(FaceFromPhoto._beard_of(shaven)["cut"] == null, "the shadow of a shaven beard")
	var stubbled := {"look": read, "moustache": 0.30, "beard": 0.29, "sideburns": 0.17}
	assert_true(FaceFromPhoto._beard_of(stubbled)["cut"] != null, "a stubble")
	shaven["look"] = read.duplicate(true)
	shaven["look"]["beard_cut"][&"length"] = 0.4
	assert_true(FaceFromPhoto._beard_of(shaven)["cut"] != null, "a beard long enough to have hairs is the other reading's alone to tell")


# Was (2026-12-26, 49 photos): hair worn as the network reads it came out twice as light as its photo's, and black hair auburn.
func test_hair_is_worn_as_dark_as_it_shows() -> void:
	var read: Dictionary = PhotoLook.of_outputs(_outputs({}), _outputs({}))
	var worn := func(eumelanin: float, pheomelanin: float, grey: float, odds: float) -> Dictionary:
		read["colours"].merge({&"hair_eumelanin": eumelanin, &"hair_pheomelanin": pheomelanin, &"hair_grey": grey}, true)
		return PhotoLook.colours_of(read, odds)
	var before: float = -1.0
	for step in 21:
		var dark: float = worn.call(step / 20.0, 0.0, 0.0, 0.0)[&"hair_eumelanin"]
		assert_gte(dark, step / 20.0, "darker than it reads")
		assert_gte(dark, before, "and the darker it reads the darker it is")
		before = dark
	assert_almost_eq(before, 1.0, 1e-5, "the blackest is black")
	assert_almost_eq(float(worn.call(0.5, 0.12, 0.0, 0.0)[&"hair_pheomelanin"]), 0.0, 1e-5, "the little red read on everybody is none")
	assert_between(float(worn.call(0.4, 0.8, 0.0, 0.0)[&"hair_pheomelanin"]), 0.75, 0.8, "red hair keeps its own")
	assert_almost_eq(float(worn.call(0.4, 0.0, 0.3, 0.3)[&"hair_grey"]), 0.0, 1e-5, "no grey where both readings doubt of it")
	assert_almost_eq(float(worn.call(0.4, 0.0, 0.5, 0.95)[&"hair_grey"]), 0.5 * PhotoLook.GREY_WORN, 1e-5, "and some where neither does")


# Was (2026-12-28): one threshold, set on nine photos, told grey hair: a man of 60's stayed brown, a girl's in the cold light was grey.
func test_grey_hair_is_told_by_the_age_too() -> void:
	var read: Dictionary = PhotoLook.of_outputs(_outputs({}), _outputs({}))
	read["colours"][&"hair_grey"] = 0.4
	var before: float = -1.0
	for years: float in [20.0, 40.0, 60.0, 75.0]:
		var likely: float = PhotoLook.greying(0.4, 0.6, years)
		assert_gt(likely, before, "the older the likelier")
		before = likely
	var groups := PackedFloat32Array()
	assert_almost_eq(float(PhotoLook.colours_of(read, 0.6, groups, 22.0)[&"hair_grey"]), 0.0, 1e-5, "a girl's hair in a cold light")
	assert_almost_eq(float(PhotoLook.colours_of(read, 0.6, groups, 65.0)[&"hair_grey"]), 0.4 * PhotoLook.GREY_WORN, 1e-5, "a man's of 65")


# Was (2026-12-28): a beard was as grey as its hair; half of it is white eight years before.
func test_a_beard_turns_grey_by_itself() -> void:
	var before: float = -1.0
	for years: float in [25.0, 40.0, 50.0, 60.0, 75.0]:
		var grey: float = PhotoLook.beard_grey(years)
		assert_gt(grey, before, "the older the greyer")
		before = grey
	assert_lt(PhotoLook.beard_grey(28.0), 0.03, "not a young man's")
	assert_gt(PhotoLook.beard_grey(60.0), 0.7, "most of one of 60")
	assert_gt(PhotoLook.beard_grey(48.0, Vector2(0.3, 0.5)), PhotoLook.beard_grey(48.0, Vector2(-1.4, -0.3)) + 0.3,
			"light and bluish over the skin: white; dark: not")
	var over := Vector2(-0.6, 0.2)
	assert_almost_eq(PhotoLook.beard_grey(60.0, over, 0.05), PhotoLook.STUBBLE_GREY.z * PhotoLook.beard_grey(60.0, over), 0.01,
			"white hairs a day old do not show")
	assert_eq(PhotoLook.beard_grey(60.0, over, 0.6), PhotoLook.beard_grey(60.0, over), "those of a stubble that shows do")


# What tells it on a photo: white hairs are lighter than those beside them, and bluer than the skin.
func test_a_beard_is_told_over_the_skin_beside_it() -> void:
	var points := PackedVector3Array()
	points.resize(478)
	# A face of 400 pixels between its eyes, its mouth under them.
	for eye in 2:
		points[PhotoAppearance.EYES[eye][1]] = Vector3(300.0 + 400.0 * eye, 300.0, 0.0)
	points[PhotoAppearance.NOSE_FOOT] = Vector3(500.0, 600.0, 0.0)
	points[PhotoAppearance.LIP_TOP] = Vector3(500.0, 680.0, 0.0)
	points[PhotoAppearance.LIP_BOTTOM] = Vector3(500.0, 760.0, 0.0)
	points[PhotoAppearance.CHIN] = Vector3(500.0, 940.0, 0.0)
	points[PhotoAppearance.MOUTH_CORNERS[0]] = Vector3(400.0, 720.0, 0.0)
	points[PhotoAppearance.MOUTH_CORNERS[1]] = Vector3(600.0, 720.0, 0.0)
	for k: int in PhotoAppearance.BEARD_BESIDE:
		points[k] = Vector3(300.0, 480.0, 0.0)
	var over := func(hair: Color) -> Vector2:
		var image := Image.create(1000, 1000, false, Image.FORMAT_RGB8)
		image.fill(Color(0.8, 0.6, 0.5))
		image.fill_rect(Rect2i(360, 610, 280, 380), hair)
		return PhotoAppearance.beard_over_skin(image, points, [true, true, false] as Array[bool])
	var dark: Vector2 = over.call(Color(0.25, 0.18, 0.14))
	var white: Vector2 = over.call(Color(0.75, 0.74, 0.73))
	assert_lt(dark.x, -1.0, "a dark beard is darker than the skin")
	assert_gt(white.x, dark.x + 1.0, "a white one is not")
	assert_gt(white.y, dark.y + 0.2, "and is bluer")
	var none: Array[bool] = [false, false, false]
	assert_true(is_nan(PhotoAppearance.beard_over_skin(Image.create(8, 8, false, Image.FORMAT_RGB8), points, none).x), "none worn, none told")
	# Was (2026-12-29): nothing was told of it on a small face, under 50 pixels between the eyes: its grey was then the age's.
	for i in points.size():
		points[i] *= 0.08
	var small := Image.create(80, 80, false, Image.FORMAT_RGB8)
	small.fill(Color(0.8, 0.6, 0.5))
	small.fill_rect(Rect2i(29, 49, 22, 30), Color(0.25, 0.18, 0.14))
	var little: Vector2 = PhotoAppearance.beard_over_skin(small, points, [true, true, false] as Array[bool])
	assert_almost_eq(little.x, dark.x, 0.15, "as much on a small photo")


# Was (2026-12-28): the white hairs of a brow were taken for a blond's: an old man's grey brows came out ginger.
func test_brows_of_grey_hair_are_grey_not_fair() -> void:
	var look := CharacterAppearance.new()
	look.hair_eumelanin = 0.7
	look.hair_grey = 0.6
	look.canonicalise()
	var fair: Dictionary = {"shade": 3, "grey": 0.0}
	var worn: Dictionary = PhotoBrows.greyed(fair, look)
	assert_gt(int(worn["shade"]), 3, "of the hair's own pigment")
	assert_gt(float(worn["grey"]), 0.3, "with white hairs among it")
	look.brow_shade = int(worn["shade"])
	look.brow_grey = float(worn["grey"])
	look.canonicalise()
	assert_almost_eq(float(PhotoBrows.shade_shown(look)), 3.0, 1.0, "and they show as light as they were read")
	look.hair_grey = 0.0
	assert_eq(int(PhotoBrows.greyed(fair, look)["shade"]), 3, "fair ones where the hair has none")


func test_hair_is_made_lighter_by_its_grey_then_its_pigment() -> void:
	var look := CharacterAppearance.new()
	look.hair_eumelanin = 0.5
	look.hair_grey = 0.0
	PhotoLook.lighten_hair(look, 0.45)
	assert_almost_eq(look.hair_eumelanin, 0.5 - 0.45 / PhotoLook.EUMELANIN_DARKER, 1e-5, "no grey: less pigment")
	assert_eq(look.hair_grey, 0.0)
	look.hair_eumelanin = 0.5
	look.hair_grey = 0.08
	PhotoLook.lighten_hair(look, 0.45)
	assert_almost_eq(Vector2(look.hair_grey, look.hair_eumelanin), Vector2(0.08, 0.4), Vector2.ONE * 1e-5, "a doubtful grey is not added to")
	look.hair_eumelanin = 0.5
	look.hair_grey = 0.4
	PhotoLook.lighten_hair(look, -0.36)
	assert_almost_eq(look.hair_grey, 0.4 - 0.36 / PhotoLook.GREY_LIGHTER, 1e-5, "grey hair too light: less of it is grey")
	assert_almost_eq(look.hair_eumelanin, 0.5, 1e-5)
	PhotoLook.lighten_hair(look, -10.0)
	assert_eq(Vector2(look.hair_grey, look.hair_eumelanin), Vector2(0.0, 1.0), "no darker than black")


func test_the_distance_to_the_hairs_edge() -> void:
	var script: Script = NativeScript.load_usable(PhotoHairFit.NATIVE_PATH, ["Edge"])
	assert_true(script != null, "PhotoHairNative.cs must load, or this tests nothing (rebuild the C#)")
	if script == null:
		return
	# A band of hair, columns 10 to 19 of 40, over every row.
	var hair := PackedFloat32Array()
	hair.resize(40 * 12)
	for i in hair.size():
		hair[i] = 1.0 if i % 40 >= 10 and i % 40 < 20 else 0.0
	var edge: PackedFloat32Array = script.new().call("Edge", 40, 12, hair, 6.0)
	var row: int = 6 * 40
	assert_almost_eq(edge[row + 10], 0.5, 1e-4, "the first cell of the hair is half a cell inside")
	assert_almost_eq(edge[row + 9], -0.5, 1e-4, "and the one before it half a cell out")
	assert_almost_eq(edge[row + 6], -3.5, 1e-4)
	assert_almost_eq(edge[row + 14], 4.5, 1e-4)
	assert_almost_eq(edge[row + 35], -6.0, 1e-4, "no further than asked")


## The photo of a face whose hair is [param cut]: { "image", "detection" (its mask repainted), "laid": the fit it was drawn by }.
func _haired(look: CharacterAppearance, cut: HairCut) -> Dictionary:
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var detection: Dictionary = FaceFromPhoto.detector().call("Detect", image, true)
	var laid := PhotoHairFit.new()
	if not laid.add(look, image, detection):
		return {}
	var drawn: Image = laid.drawn(cut)
	var view: Dictionary = laid.seen()
	var mask: Image = detection["mask"]
	for y in mask.get_height():
		for x in mask.get_width():
			var at := Vector2i(((Vector2(x + 0.5, y + 0.5) - (view["corner"] as Vector2)) / float(view["cell"])).floor())
			var hair: bool = Rect2i(Vector2i.ZERO, view["size"]).has_point(at) and drawn.get_pixelv(at).r8 == 2
			if hair or mask.get_pixel(x, y).r8 == PhotoHairFit.CLASS_HAIR:
				mask.set_pixel(x, y, Color8(PhotoHairFit.CLASS_HAIR if hair else 0, 0, 0))
	return {"image": image, "detection": detection, "laid": laid}


func test_a_cut_is_moved_until_it_covers_the_photos_hair() -> void:
	if not FaceFromPhoto.available() or not PhotoHairFit.available():
		fail_test("PhotoHairFit needs its C# (rebuild it)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var worn := HairCut.new()
	worn.part = HairCut.Part.CENTRE
	worn.length = 0.5
	var photo: Dictionary = _haired(look, worn)
	assert_false(photo.is_empty(), "the head laid on the photo")
	if photo.is_empty():
		return
	var laid := PhotoHairFit.new()
	var none := PackedFloat32Array()
	none.resize((photo["laid"] as PhotoHairFit).seen()["hair"].size())  # its hair is what a cut covers laid, no more
	assert_true(laid.add(look, photo["image"], photo["detection"], {}, none))
	var short: HairCut = HairCut.from_bytes(worn.to_bytes())
	short.length = 0.35
	var found: Dictionary = laid.best([short] as Array[HairCut])
	gut.p("hair of length 0.50, tried from 0.35: %.2f, gap %.2f for %.2f, its own %.2f" % [
			(found["cut"] as HairCut).length, found["gap"], found["start"], laid.gap_of(worn)])
	assert_lt(float(found["gap"]), 0.75 * float(found["start"]), "it covers the photo's hair better than what it started from")
	assert_almost_eq((found["cut"] as HairCut).length, 0.5, 0.08, "by growing")
	# What a cut shows once drawn is not where it is laid: how far it goes past, about each cell.
	var view: Dictionary = laid.seen()
	var size: Vector2i = view["size"]
	var drawn: PackedByteArray = laid.drawn(worn).get_data()
	var shown := PackedFloat32Array()
	for cell in drawn:
		shown.append(1.0 if cell == 2 else 0.0)
	assert_almost_eq(_mean(laid.over(worn, shown)), 0.0, 0.05, "a character that shows its hair where it was laid")
	var edge: PackedFloat32Array = view["native"].call("Edge", size.x, size.y, shown, 8.0)
	for i in shown.size():
		shown[i] = 1.0 if edge[i] > 2.0 else 0.0
	assert_between(_mean(laid.over(worn, shown)), 0.5, 3.0, "one whose hair shows two cells short of it, about its edge")
	assert_almost_eq(laid.gap_shown(view), 0.0, 1e-5, "the photo's own hair is no way from it")
	var turned: Dictionary = {"hair": view["hair"], "across": PackedFloat32Array(), "lean": PackedFloat32Array()}
	for key: String in ["across", "lean"]:
		for value: float in view[key]:
			turned[key].append(-value)
	assert_gt(laid.gap_shown(turned), 0.1, "the same hair combed across it is")


func test_a_second_way_of_combing_hair_is_proposed_when_laid_nearly_as_near() -> void:
	if not FaceFromPhoto.available() or not PhotoHairFit.available():
		fail_test("PhotoHairFit needs its C# (rebuild it)")
		return
	var look: CharacterAppearance = CharacterAppearance.preset("default_female")
	var worn := HairCut.new()
	worn.part = HairCut.Part.CENTRE
	worn.length = 0.5
	var photo: Dictionary = _haired(look, worn)
	assert_false(photo.is_empty(), "the head laid on the photo")
	if photo.is_empty():
		return
	var laid: PhotoHairFit = photo["laid"]
	var least: float = INF
	for part: int in PhotoHairFit.PARTS:
		if part != worn.part:
			least = minf(least, laid.gap_of(PhotoHairFit._combed(worn, part)))
	var rival: HairCut = laid.rival_of({"cut": worn, "gap": least})
	assert_not_null(rival, "another way of combing it is laid as near")
	if rival != null:
		assert_ne(rival.part, worn.part, "it is combed another way")
		assert_lt(laid.gap_of(rival), least, "and its settings were moved")
	assert_null(laid.rival_of({"cut": worn, "gap": -1.0}), "none is near enough to the one that is much nearer")
	var tied: HairCut = HairCut.from_bytes(worn.to_bytes())
	tied.tie = HairCut.Tie.BUN
	assert_null(laid.rival_of({"cut": tied, "gap": 10.0}), "how tied hair is combed does not show")
	var beaten: Array[int] = [HairCut.Part.LEFT, HairCut.Part.BACK]
	var ways: Dictionary = {}
	for cut: HairCut in PhotoHairFit._moves(worn, PhotoHairFit.STEPS[0], beaten):
		ways[cut.part] = true
	assert_false(ways.has(HairCut.Part.LEFT) or ways.has(HairCut.Part.BACK), "a way that was drawn and beaten is not tried again")
	assert_true(ways.has(HairCut.Part.RIGHT) and ways.has(HairCut.Part.UP), "the others are")


func _mean(values: PackedFloat32Array) -> float:
	var sum: float = 0.0
	for v in values:
		sum += v
	return sum / maxi(values.size(), 1)


# Was (2026-12-26): what a cut goes past its place was told up to six cells (2 cm) beside where it does.
func test_the_means_of_a_grid_stay_in_their_place() -> void:
	var size := Vector2i(134, 179)
	var across := PackedFloat32Array()
	var down := PackedFloat32Array()
	for y in size.y:
		for x in size.x:
			across.append(x)
			down.append(y)
	across = PhotoHairFit._around(across, size, 134.0)
	down = PhotoHairFit._around(down, size, 179.0)
	assert_eq(across.size(), size.x * size.y, "as many cells")
	for cell: Vector2i in [Vector2i(20, 20), Vector2i(67, 90), Vector2i(110, 160)]:
		assert_almost_eq(across[cell.y * size.x + cell.x], float(cell.x), 1.0, "%s, across" % cell)
		assert_almost_eq(down[cell.y * size.x + cell.x], float(cell.y), 1.0, "%s, down" % cell)


# Was (2026-12-26): a woman whose long hair the wind blew about had it stand a forearm high.
func test_long_hair_is_read_as_no_crest() -> void:
	var odds: Dictionary = {}
	for part in PhotoLook.PARTS:
		odds[PhotoLook.PART + part] = 3.0 if part == HairCut.Part.CREST else (1.0 if part == HairCut.Part.UP else 0.0)
	for length: float in [0.3, 0.85]:
		var outputs: PackedFloat32Array = _outputs(odds.merged({PhotoLook.CUT: length}))
		var read: Dictionary = PhotoLook.of_outputs(outputs, outputs)
		var sum: float = 0.0
		for share: float in read["parts"]:
			sum += share
		assert_almost_eq(sum, 1.0, 1e-4, "shares")
		assert_eq(PhotoLook.likeliest(read["parts"]), HairCut.Part.CREST if length < 0.5 else HairCut.Part.UP, "%.2f long" % length)
		var crests: Array = PhotoLook.cuts_of(read).filter(func(cut: HairCut) -> bool: return cut.part == HairCut.Part.CREST)
		assert_eq(crests.is_empty(), length > 0.5, "%.2f long: a crest is tried on short hair only" % length)


func test_going_against_the_network_costs() -> void:
	var told: Dictionary = PhotoLook.of_outputs(_outputs({}), _outputs({}))
	told["cut"][&"length"] = 0.4
	told["cut"][&"fringe"] = 0.3
	var odds := PackedFloat32Array([0.02, 0.0, 0.8, 0.1, 0.05, 0.0, 0.03])
	told["parts"] = odds
	var own: HairCut = PhotoLook.cuts_of(told)[0]
	assert_almost_eq(PhotoHairFit.against(own, told), 0.0, 1e-5, "its own cut costs nothing")
	assert_eq(PhotoHairFit.against(own, {}), 0.0, "nor any where nothing was read")
	var other: HairCut = HairCut.from_bytes(own.to_bytes())
	other.length = 0.45
	var near: float = PhotoHairFit.against(other, told)
	other.length = 0.6
	assert_gt(PhotoHairFit.against(other, told), 4.0 * near, "further costs more, more than in proportion")
	other = HairCut.from_bytes(own.to_bytes())
	other.part = HairCut.Part.RIGHT
	var likely: float = PhotoHairFit.against(other, told)
	other.part = HairCut.Part.UP
	assert_gt(PhotoHairFit.against(other, told), likely, "a way of combing it costs as it is unlikely")


## The photo of [param image] seen as the mirror sees a character ([param from]: PhotoMirror.stand's), [param wide] times as wide.
func _as_seen(image: Image, from: Dictionary, wide: float = 1.0) -> Image:
	var corner: Vector2 = PhotoMirror.corner(from)
	var side: float = 2.0 * PhotoMirror.HALF_SIDE * float(from["unit"])
	var square: Image = Image.create_empty(ceili(side), ceili(side), false, Image.FORMAT_RGB8)
	square.fill(Color(0.1, 0.1, 0.12))
	square.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), -Vector2i(corner.round()))
	square.resize(roundi(PhotoMirror.SIZE * wide), PhotoMirror.SIZE, Image.INTERPOLATE_CUBIC)
	var out: Image = Image.create_empty(PhotoMirror.SIZE, PhotoMirror.SIZE, false, Image.FORMAT_RGB8)
	out.blit_rect(square, Rect2i((square.get_width() - PhotoMirror.SIZE) / 2, 0, PhotoMirror.SIZE, PhotoMirror.SIZE), Vector2i.ZERO)
	return out


func test_a_character_is_put_right_by_what_it_shows() -> void:
	if not FaceFromPhoto.available() or not PhotoHairFit.available():
		fail_test("PhotoMirror needs the C# detector and solver (rebuild the C#)")
		return
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var made: Dictionary = FaceFromPhoto.make([image] as Array[Image])
	var mirror := PhotoMirror.new(made)
	var from: Dictionary = mirror.view()
	assert_almost_eq((from["towards"] as Vector3).length(), 1.0, 1e-4, "how the photo looks at the head")
	# A picture of the character that would be the photo itself, then one of a face a tenth wider.
	var same: Image = _as_seen(image, from)
	var wide: Image = _as_seen(image, from, 1.1)
	var first: CharacterAppearance = mirror.look()
	var again: CharacterAppearance = mirror.put_right(wide, from)
	assert_ne(again.encode(), first.encode(), "a face shown too wide is built again")
	var from_again: Dictionary = mirror.view()
	mirror.put_right(_as_seen(image, from_again), from_again)
	gut.p("gaps %s, of the hair %s, of the brows %s" % [mirror.gaps, mirror.hair_gaps, mirror.brow_gaps])
	assert_lt(mirror.gaps[1], 0.2, "the photo itself is no way from it, but for the little it smiles and looks down, which is taken off")
	assert_gt(mirror.gaps[0], 2.0 * mirror.gaps[1], "the wide face was")
	assert_lt(mirror.hair_gaps[1], mirror.hair_gaps[0], "and its hair")
	assert_lt(mirror.brow_gaps[1], 0.8, "the photo's brows are the photo's (seen a tenth wider, they were a little lower)")
	# Whatever comes after, the character that showed the nearest is the one kept.
	var last: Dictionary = mirror.view()
	var kept: CharacterAppearance = mirror.settle(_as_seen(image, last, 1.1), last)
	for key in PhotoBrows.SLIDERS:  # (what was seen of its brows since counts too)
		var id: int = CharacterAppearance.modifier_id(key)
		assert_almost_eq(float(kept.modifiers.get(id, 0.0)), float(again.modifiers.get(id, 0.0)), 0.1, "its brows where they were: %s" % key)
		kept.modifiers.erase(id)
		again.modifiers.erase(id)
	assert_eq(kept.modifiers, again.modifiers, "the second was the nearest: its face")
	assert_eq(mirror.gaps.size(), 3, "each picture judged once")
	assert_eq(same.get_size(), Vector2i(PhotoMirror.SIZE, PhotoMirror.SIZE))


# Was (2026-12-26): the character breathed as it was drawn, a frame before its camera, and what its whole head was off by was taken for its
# lids' and its brows' own: the photo of wide open eyes had them closed a little more each round.
func test_a_sway_of_the_whole_head_is_not_its_lids_own() -> void:
	if not FaceFromPhoto.available():
		fail_test("PhotoMirror needs the C# detector and solver (rebuild the C#)")
		return
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var mirror := PhotoMirror.new(FaceFromPhoto.make([image] as Array[Image]))
	var from: Dictionary = mirror.view()
	var picture: Image = Image.create_empty(PhotoMirror.SIZE, PhotoMirror.SIZE, false, Image.FORMAT_RGB8)
	var wanted: PackedVector2Array = mirror._wanted(from)
	# What the reader would find on a picture of the photo's own face, moved [way], its lids and its brows [higher] (px of the photo).
	var read := func(way: Transform2D, higher: float) -> PackedVector3Array:
		var points := PackedVector3Array()
		for i in wanted.size():
			var at: Vector2 = way * (wanted[i] - Vector2(0.0, higher if FaceFit.REST_MARKS.has(i) else 0.0))
			at = (at - PhotoMirror.corner(from)) / PhotoMirror.pixel(picture, from)
			points.append(Vector3(at.x, at.y, 0.0))
		return mirror.lean({"points": points}, picture, from)["drawn"]
	var still: PackedVector3Array = read.call(Transform2D.IDENTITY, 0.0)
	var swayed: PackedVector3Array = read.call(Transform2D(0.02, Vector2.ONE * 1.02, 0.0, Vector2(6.0, -4.0)), 0.0)
	var higher: PackedVector3Array = read.call(Transform2D(0.02, Vector2.ONE * 1.02, 0.0, Vector2(6.0, -4.0)), 2.0)
	var off: float = 0.0
	var least: float = INF
	for i: int in FaceFit.REST_MARKS:
		off = maxf(off, swayed[i].distance_to(still[i]))
		least = minf(least, higher[i].y - still[i].y)
	assert_lt(off, 1e-5, "a head shifted, turned and larger asks nothing of its lids (m)")
	assert_gt(least, 2e-4, "lids and brows shown higher than the rest are told so (m)")


## The character of the test's photo, a second haircut nearly as near: the first's combed back. { "mirror", "image", "first", "second" }.
func _with_a_second_haircut() -> Dictionary:
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var made: Dictionary = FaceFromPhoto.make([image] as Array[Image])
	var first: HairCut = (made["look"] as CharacterAppearance).cut
	var second: HairCut = PhotoHairFit._combed(first, HairCut.Part.UP if first.part == HairCut.Part.BACK else HairCut.Part.BACK)
	made["rival"] = second
	return {"mirror": PhotoMirror.new(made), "image": image, "first": first, "second": second}


func test_of_two_haircuts_the_one_that_shows_the_nearer_is_kept() -> void:
	if not FaceFromPhoto.available() or not PhotoHairFit.available():
		fail_test("PhotoMirror needs the C# detector and solver (rebuild the C#)")
		return
	assert_eq(PhotoMirror.new({"seen": {}, "look": null, "weights": {}, "read": PackedVector3Array()}).rounds, PhotoMirror.ROUNDS)
	# The picture of each: the photo itself (its hair is the photo's), or one a tenth wider (it is not).
	for second_is_nearer: bool in [true, false]:
		var tried: Dictionary = _with_a_second_haircut()
		var mirror: PhotoMirror = tried["mirror"]
		var wide: Array = [1.1, 1.0] if second_is_nearer else [1.0, 1.1]
		var kept: HairCut = tried["second"] if second_is_nearer else tried["first"]
		var beaten: HairCut = tried["first"] if second_is_nearer else tried["second"]
		assert_eq(mirror.rounds, PhotoMirror.ROUNDS + 1, "a round for the second haircut")
		var from: Dictionary = mirror.view()
		mirror.put_right(_as_seen(tried["image"], from, wide[0]), from)
		assert_eq(mirror.look().cut.to_bytes(), (tried["second"] as HairCut).to_bytes(), "the second is worn next, as it was laid")
		from = mirror.view()
		mirror.put_right(_as_seen(tried["image"], from, wide[1]), from)
		assert_ne(mirror.look().cut.part, beaten.part, "then none is combed as the one that showed further")
		from = mirror.view()
		mirror.settle(_as_seen(tried["image"], from, 1.2), from)
		gut.p("gaps of the hair %s: combed %s" % [mirror.hair_gaps, HairCut.Part.keys()[mirror.look().cut.part]])
		assert_eq(mirror.look().cut.to_bytes(), kept.to_bytes(), "the one that showed the nearest is kept")


func test_hair_that_shows_too_light_is_made_darker() -> void:
	if not FaceFromPhoto.available() or not PhotoHairFit.available():
		fail_test("PhotoMirror needs the C# detector and solver (rebuild the C#)")
		return
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var made: Dictionary = FaceFromPhoto.make([image] as Array[Image])
	# Read as brown: the photo's own is as dark as hair gets.
	made["seen"]["traits"]["look"]["colours"]["hair_eumelanin"] = 0.6
	FaceFromPhoto.wear_colours(made["look"], made["seen"])
	var mirror := PhotoMirror.new(made)
	var from: Dictionary = mirror.view()
	var pale: Image = _as_seen(image, from)
	var seen: Dictionary = FaceFromPhoto.detector().call("Detect", pale, true)
	for y in pale.get_height():
		for x in pale.get_width():
			if (seen["mask"] as Image).get_pixel(x, y).r8 == PhotoHairFit.CLASS_HAIR:
				pale.set_pixel(x, y, pale.get_pixel(x, y).lerp(Color.WHITE, 0.25))
	var first: float = mirror.look().hair_eumelanin
	var again: CharacterAppearance = mirror.put_right(pale, from)
	gut.p("eumelanin %.2f, then %.2f" % [first, again.hair_eumelanin])
	assert_gt(again.hair_eumelanin, first + 0.05, "hair drawn lighter than the photo's is made darker")


# Was (2026-12-27): black hair shines, and came out auburn: how light it shows over the skin was taken for its pigment's.
func test_black_hair_that_shines_stays_black() -> void:
	var told := func(eumelanin: float, grey: float) -> float:
		return PhotoLook.light_told({&"hair_eumelanin": eumelanin, &"hair_grey": grey})
	assert_eq(told.call(1.0, 0.0), 0.0, "black hair's light is no pigment's")
	assert_eq(told.call(0.6, 0.0), 1.0, "brown hair's is")
	assert_eq(told.call(1.0, 0.3), 1.0, "and greying hair's")
	if not FaceFromPhoto.available():
		fail_test("PhotoMirror needs the C# detector and solver (rebuild the C#)")
		return
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var made: Dictionary = FaceFromPhoto.make([image] as Array[Image])
	made["seen"]["traits"]["hair"][&"grey"] = 0.0
	for eumelanin: float in [0.95, 0.6]:
		made["seen"]["traits"]["look"]["colours"][&"hair_eumelanin"] = eumelanin
		made["seen"]["colours"]["hair"] = 0.6 * (made["seen"]["colours"]["skin"] as Vector3)  # (hair shining in the sun)
		FaceFromPhoto.wear_colours(made["look"], made["seen"])
		var first: float = made["look"].hair_eumelanin
		var mirror := PhotoMirror.new(made)
		var from: Dictionary = mirror.view()
		var again: float = mirror.put_right(_as_seen(image, from), from).hair_eumelanin
		gut.p("eumelanin read %.2f: worn %.2f, then %.2f" % [eumelanin, first, again])
		if eumelanin > 0.9:
			assert_almost_eq(again, first, 0.01, "black hair stays so")
		else:
			assert_lt(again, first - 0.05, "brown hair is made as light as the photo's")


# Was (2026-12-27): the brows of the round that read the nearest were kept, and one reading in small is off by as much as two
# styles are: the same photo gave whole brows, then others a quarter of whose hairs were missing.
func test_brows_are_asked_what_they_lacked() -> void:
	for female: bool in [true, false]:
		for style in PhotoBrows.STYLE_LINES.size():
			for worn: Dictionary in [{"shade": 0, "density": 1.0, "thickness": 0.5}, {"shade": 8, "density": 0.75, "thickness": 0.25}]:
				worn["style"] = style
				var told: Dictionary = PhotoBrows.expected(worn, female, 0.9)
				var found: Dictionary = PhotoBrows.look_for(told, female, 0.9)
				# (Within what one style's brows read of from one face to the next: 1. A whole brow is preferred to one that lacks hairs.)
				assert_almost_eq(PhotoBrows.gap_of(told, PhotoBrows.expected(found, female, 0.9)), 0.0, 0.7, "read so, worn so: %s" % worn)
				if worn["density"] == 1.0:
					assert_eq(found, worn, "the usual brows of a style are told by what they read")
	var mirror := PhotoMirror.new({"seen": {"brows": {"head": 0.10, "body": 0.09, "tail": 0.05, "depth": 0.7}}, "look": null, "weights": {},
			"read": PackedVector3Array()})
	assert_eq(mirror._brows_asked(), mirror._photo["brows"], "nothing drawn yet: the photo's")
	# (0.02 heavier than told, both; the one paler by 0.2.)
	mirror._brows_over = {3: {"head": Vector2(0.02, 1.0), "depth": Vector2(-0.2, 1.0)},
			5: {"head": Vector2(0.02, 1.0), "body": Vector2(0.01, 1.0)}}
	var next: Dictionary = mirror._brows_asked()
	assert_almost_eq(float(next["head"]), 0.08, 1e-5, "too heavy at the head on this face: less is asked")
	assert_almost_eq(float(next["tail"]), 0.05, 1e-5, "one that was not read is left")
	assert_almost_eq(float(next["depth"]), 0.9, 1e-5, "too pale: darker")
	assert_almost_eq(float(next["drawn"][3]["body"]), 0.09, 1e-5, "one drawn is asked what it lacked itself")
	assert_almost_eq(float(next["drawn"][5]["depth"]), 0.7, 1e-5)
	var want: Dictionary = {"head": 0.10, "body": 0.09, "tail": 0.05, "depth": 0.7}
	var shown: Dictionary = {"head": 0.12, "body": 0.09, "tail": -1.0, "depth": 0.9}
	assert_almost_eq(PhotoBrows.gap_of(want, want), 0.0, 1e-6)
	assert_gt(PhotoBrows.gap_of(want, shown), 1.0, "further than one spread of what a style reads")
	assert_eq(PhotoBrows.gap_of({}, shown), 0.0, "nothing read on the photo, nothing to judge")
	# Was (2026-12-26): a character whose fringe hid its brows was the nearest of all, and they were never put right.
	var hidden: Dictionary = {"head": -1.0, "body": -1.0, "tail": -1.0, "depth": -1.0}
	assert_almost_eq(PhotoBrows.gap_of(want, hidden), PhotoBrows.HIDDEN, 1e-5, "brows that do not show are no match")
	assert_gt(PhotoBrows.gap_of(want, hidden), PhotoBrows.gap_of(want, shown), "worse than some a little too heavy")


# Was (2026-12-29): a man's thick black brows came out thin and pale at the tail: by the tables, of other faces, that style read the
# nearest, and what it showed once drawn was only counted against all twelve alike.
func test_a_style_is_judged_by_what_it_showed() -> void:
	for female: bool in [true, false]:
		var want: Dictionary = PhotoBrows.expected({"style": 3, "shade": 0, "density": 1.0, "thickness": 0.5}, female, 0.9)
		assert_eq(int(PhotoBrows.look_for(want, female, 0.9)["style"]), 3)
		var lighter: Dictionary = want.merged({"tail": float(want["tail"]) + 0.05, "depth": float(want["depth"]) + 0.2}, true)
		var drawn: Dictionary = want.merged({"drawn": {3: lighter}})
		assert_ne(int(PhotoBrows.look_for(drawn, female, 0.9)["style"]), 3, "thin and pale at the tail there: another")
		assert_eq(int(PhotoBrows.look_for(drawn.merged({"settled": true}), female, 0.9)["style"]), 3, "of those that were drawn only")
		assert_eq(PhotoBrows.style_for(want.merged({"drawn": {4: want}, "settled": true}), female), 4)


# Was (2026-12-26): a brow was put where its landmarks were on the photo, and those follow its curve by half: arched ones came out flat.
func test_a_brows_hairs_are_put_where_the_photos_are() -> void:
	if not FaceFromPhoto.available():
		fail_test("PhotoMirror needs the C# detector and solver (rebuild the C#)")
		return
	var image: Image = load(FACE).get_image()
	image.convert(Image.FORMAT_RGB8)
	var made: Dictionary = FaceFromPhoto.make([image] as Array[Image])
	var from: Dictionary = PhotoMirror.new(made).view()
	var picture: Image = _as_seen(image, from)
	var seen: Dictionary = FaceFromPhoto.detector().call("Detect", picture, true)
	var points: PackedVector3Array = seen["points"]
	var pupils: float = points[468].distance_to(points[473])
	# The same face, the strip its brows are in laid lower, its landmarks where they were.
	var lower: int = roundi(0.03 * pupils)
	var low: Image = picture.duplicate()
	var strip := Rect2i(0, roundi(minf(points[105].y, points[334].y) - 0.16 * pupils), picture.get_width(), roundi(0.3 * pupils))
	low.blit_rect(picture, strip, strip.position + Vector2i(0, lower))
	var asked: Array[PackedFloat32Array] = []
	for shown: Image in [picture, low]:
		var mirror := PhotoMirror.new(made)
		mirror._judge_brows(seen, shown)
		asked.append(mirror._line_lacks())
	var worn: PackedFloat32Array = PhotoBrows.added(CreatorLimits.limit(made["look"]))
	for k in worn.size():
		if is_nan(asked[0][k]):
			continue
		assert_almost_eq(asked[0][k], worn[k], 0.02, "a face that shows its photo's brows asks for those it wears")
		assert_almost_eq(asked[1][k] - asked[0][k], lower / pupils, 0.012, "hairs that show lower are to be higher by as much")
	assert_false(is_nan(asked[0][2]), "(they are read)")
	# What a face's brows would be with none is its own: a second picture tells it better, whatever the brows worn then.
	var mirror := PhotoMirror.new(made)
	mirror._judge_brows(seen, picture)
	(mirror.look() as CharacterAppearance).eyebrows = (mirror.look().eyebrows + 1) % PhotoBrows.STYLE_LINES.size()
	mirror._judge_brows(seen, picture)
	var next: PackedFloat32Array = PhotoBrows.added(CreatorLimits.limit(mirror.look()))
	assert_almost_eq(mirror._line_lacks()[2], 0.5 * (worn[2] + next[2]), 0.02)
