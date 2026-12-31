extends GutTest

## MineCrowd: where the miners stand down a mine.


func test_the_posts_are_in_the_air_of_the_mine_clear_of_the_faces_and_the_same_everywhere() -> void:
	var total := 0
	for mine in range(1, 13):
		var layout := MineLayout.generate(mine)
		var dug := MineLayout.dug(layout, {}, {})
		var posts := MineCrowd.posts(layout, dug)
		assert_eq(posts, MineCrowd.posts(MineLayout.generate(mine), dug))
		total += posts.size()
		assert_gte(posts.size(), 4 * (layout["levels"] as Array).size() * 0.9, "two pairs a station")
		for post: Dictionary in posts:
			assert_true(MineLayout.contains(layout, dug, (post["at"] as Vector3) + Vector3.UP))
			for gallery: Dictionary in layout["galleries"]:
				if dug.has(int(gallery["id"])):
					var face := MineLayout.point_at(gallery, float(dug[int(gallery["id"])]))
					if float(dug[int(gallery["id"])]) > 40.0:
						assert_gt(face.distance_to(post["at"]), 3.0, "not where players dig")
	gut.p("%d posts in 12 mines" % total)
	assert_eq(MineCrowd.posts({}, {}), [])


func test_a_gallery_dug_further_has_more_posts_and_keeps_the_others() -> void:
	var layout := MineLayout.generate(3)
	var before := MineCrowd.posts(layout, MineLayout.dug(layout, {}, {}))
	var further := {}
	for gallery: Dictionary in layout["galleries"]:
		further[str(gallery["id"])] = 60.0
	var after := MineCrowd.posts(layout, MineLayout.dug(layout, further, {}))
	assert_gt(after.size(), before.size())
	for post: Dictionary in before:
		assert_has(after, post)


func test_a_village_has_people_dressed_for_the_mine_and_others() -> void:
	var fit := range(200).filter(func(c: int) -> bool: return CrowdLooks.fit_for_mine(4242, c)).size()
	assert_between(fit, 60, 199)
	assert_false(CrowdLooks.fit_for_mine(4242, 7), "barefoot, in shorts")
