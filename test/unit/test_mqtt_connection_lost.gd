extends GutTest
## A broker that drops the websocket must be reported by the MQTT addon: ChatNetwork only reconnects on its
## signals. In prod a chat whose login timed out stayed dead, silently, for the whole session.
##
## Run with:
##     godot --headless -s addons/gut/gut_cmdln.gd \
##         -gtest=res://test/unit/test_mqtt_connection_lost.gd -gexit

const MQTT := preload("res://addons/mqtt/mqtt.gd")
const CONNACK_ACCEPTED: Array[int] = [0x20, 0x02, 0x00, 0x00]
const CONNACK_REFUSED: Array[int] = [0x20, 0x02, 0x00, 0x05]
const TIMEOUT_S: float = 5.0

var _server: TCPServer
var _peer: WebSocketPeer
var _client: Node


func before_each() -> void:
	_server = TCPServer.new()
	assert_eq(_server.listen(0, "127.0.0.1"), OK)
	_peer = null
	_client = MQTT.new()
	_client.verbose_level = 0
	add_child_autofree(_client)
	watch_signals(_client)
	_client.connect_to_broker("ws://", "127.0.0.1", _server.get_local_port())


func after_each() -> void:
	_server.stop()


## Runs the fake broker until [param done] holds (true) or the timeout passes (false).
func _serve_until(done: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + int(TIMEOUT_S * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _peer == null and _server.is_connection_available():
			_peer = WebSocketPeer.new()
			_peer.supported_protocols = PackedStringArray(["mqttv3.1"])
			_peer.accept_stream(_server.take_connection())
		if _peer != null:
			_peer.poll()
		if done.call():
			return true
		await get_tree().process_frame
	return false


## The client's CONNECT packet reached the fake broker.
func _login_received() -> bool:
	return _peer != null and _peer.get_available_packet_count() > 0


func test_closed_before_connack_is_a_failed_connection() -> void:
	assert_true(await _serve_until(_login_received), "the client logs in")
	_peer.close()
	assert_true(await _serve_until(func() -> bool: return get_signal_emit_count(_client, "broker_connection_failed") > 0))
	await wait_process_frames(5)
	assert_signal_emit_count(_client, "broker_connection_failed", 1)
	assert_signal_emit_count(_client, "broker_disconnected", 0)


func test_closed_once_connected_is_a_disconnection() -> void:
	assert_true(await _serve_until(_login_received), "the client logs in")
	_peer.put_packet(PackedByteArray(CONNACK_ACCEPTED))
	assert_true(await _serve_until(func() -> bool: return get_signal_emit_count(_client, "broker_connected") > 0))
	_peer.close()
	assert_true(await _serve_until(func() -> bool: return get_signal_emit_count(_client, "broker_disconnected") > 0))
	await wait_process_frames(5)
	assert_signal_emit_count(_client, "broker_disconnected", 1)
	assert_signal_emit_count(_client, "broker_connection_failed", 0)


func test_refused_login_fails_once() -> void:
	assert_true(await _serve_until(_login_received), "the client logs in")
	_peer.put_packet(PackedByteArray(CONNACK_REFUSED))
	_peer.close()
	assert_true(await _serve_until(func() -> bool: return get_signal_emit_count(_client, "broker_connection_failed") > 0))
	await wait_process_frames(5)
	assert_signal_emit_count(_client, "broker_connection_failed", 1)
