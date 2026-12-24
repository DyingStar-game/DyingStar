extends GutTest
## TileResidency.prefetch_due: the tiles of a zone that is loading are asked for at once, then again every second, not at every sweep.

const A := Vector2i(8192, 1)
const B := Vector2i(8192, 2)
const C := Vector2i(4096, 1)


func test_each_chunk_is_asked_for_at_once_then_every_second() -> void:
	var asked := {}
	assert_eq(TileResidency.prefetch_due(asked, [A, B], 0), [A, B], "at the first sweep, even at the game's first instant")
	assert_eq(TileResidency.prefetch_due(asked, [A, B], 125), [], "their tiles are on their way")
	assert_eq(TileResidency.prefetch_due(asked, [A, B, C], 250), [C], "a new one at once")
	assert_eq(TileResidency.prefetch_due(asked, [A, B, C], TileResidency.PREFETCH_AGAIN_MS), [A, B], "again, should a download have failed")
	assert_eq(TileResidency.prefetch_due(asked, [C], TileResidency.PREFETCH_AGAIN_MS + 125), [])
	assert_eq(asked.keys(), [C], "a chunk that came, or that no one wants any more, is forgotten")
	assert_eq(TileResidency.prefetch_due(asked, [A, C], TileResidency.PREFETCH_AGAIN_MS + 250), [A, C], "and asked for anew when it is wanted")
