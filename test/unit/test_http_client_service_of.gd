extends GutTest
## HttpClient.service_of is the `service` label of the client's latency metric: a fixed list, so a URL can never make a new series.


func test_the_service_is_found_behind_the_gateway_and_on_its_own_host() -> void:
	assert_eq(HttpClient.service_of("http://service.dyingstar.local/social/api/me/profile"), "social")
	assert_eq(HttpClient.service_of("http://service.dyingstar.local/mission/api/missions?x=1"), "mission")
	assert_eq(HttpClient.service_of("https://economie:3000/api/me/wallet"), "economie")
	assert_eq(HttpClient.service_of("HTTP://SERVICE.DYINGSTAR.LOCAL/Market/api/items"), "market")


func test_anything_else_is_other_never_the_url() -> void:
	assert_eq(HttpClient.service_of("http://auth.dyingstar.local/realms/dyingstar/protocol/openid-connect/token"), "other")
	assert_eq(HttpClient.service_of(""), "other")
	assert_eq(HttpClient.service_of("http://example.com/" + "x".repeat(500)), "other")


## Measured in the game, never in the editor (HttpClient.traced): the Obs autoload has no methods there,
## and the Asset TurnTable's review calls died on the first one (2026-12-23). The tests run as the game.
func test_a_call_is_measured_in_the_game() -> void:
	assert_true(HttpClient.traced(), "outside the editor the call is traced")
