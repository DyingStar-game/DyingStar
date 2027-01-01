extends GutTest

const PlayerMoves := preload("res://server/player_moves.gd")


func test_orders_read_from_the_answer() -> void:
	var orders: Array = PlayerMoves.orders_of({"items": [
		{"playerId": "a", "planet": "tarsis_3", "x": 0.0, "y": 2.0, "z": 0.0},
		{"playerId": "b", "planet": "tarsis_3", "x": 0.0, "y": 0.0, "z": 0.0},
		{"playerId": "", "planet": "tarsis_3", "x": 1.0},
	]})
	assert_eq(orders.size(), 1)
	assert_eq(orders[0]["direction"], Vector3.UP)
	assert_eq(PlayerMoves.orders_of(null), [])


func test_they_arrive_just_over_the_ground() -> void:
	assert_almost_eq(PlayerMoves.above(Vector3(0, 100, 0)), Vector3(0, 101, 0), Vector3.ONE * 0.001)
