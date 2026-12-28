extends Node

const RECORD_BUS_NAME := "Record"
const MIC_CHANNELS := 1
## Third argument of LiveKitAudioSource.create: `queue_size_ms`, MILLISECONDS — not samples. The
## previous value, 9600 "~200ms @ 48kHz mono", therefore asked for a 9.6-second buffered queue, and
## the SDK's buffered mode makes capture_frame() BLOCK until the native side has consumed the frame,
## i.e. paced at real time (livekit-sdk/include/livekit/audio_source.h, "Blocking semantics"). The mic
## pump below pushes everything captured since the last frame in 10 ms chunks: a 165 ms frame pushes
## 16 chunks that block ~10 ms each, the frame gets longer, so the next one pushes more — a lock that
## settled at 6.0 fps on every client with the microphone unmuted, and touched nobody with it muted.
## Measured at 151-157 ms per frame in livekit.gd's _process (ClientPerf [CPerf%], 2026-09-10).
## 0 is the SDK's real-time capture mode, recommended for a microphone: frames are forwarded
## synchronously and the call returns at once. The audio thread already paces the capture ring.
const MIC_QUEUE_SIZE := 0
## How often who we hear is brought in line with who is near (s).
const HEARING_INTERVAL_S: float = 0.25
## A voice is asked for under the first distance (m) and let go past the second: the gap keeps a player
## walking along the edge from being subscribed and dropped over and over. The first is the range the
## speaker fades to silence at (SPEAKER_RANGE_M).
const HEAR_WITHIN_M: float = 150.0
const HEAR_UNTIL_M: float = 165.0
const SPEAKER_RANGE_M: float = 150.0
## Height of the mouth above a player's origin, its feet (m).
const MOUTH_HEIGHT_M: float = 1.6
## Longest voice kept waiting in a speaker (s): a stall of the game shorter than this loses nothing.
const SPEAKER_BUFFER_S: float = 0.3
## Silence a speaker starts with (s): the delay every voice is heard with, and the longest frame that
## leaves no hole in it.
const SPEAKER_LEAD_S: float = 0.1
## A speaker with more than its lead waiting plays a little faster until it has caught up, or each stall
## would leave the voice later than before: the most it speeds up (4 % is not heard as a change of voice),
## and the voice waiting beyond the lead (s) that calls for it.
const CATCH_UP_MAX: float = 0.04
const CATCH_UP_OVER_S: float = 0.1
## Wait before joining the room again after losing it (s): doubled at each failure, up to the maximum.
const REJOIN_FIRST_S: float = 2.0
const REJOIN_MAX_S: float = 30.0
## System libraries LiveKit's library loads by itself when it joins a room (Linux, VA-API video
## encoding). Its loader stubs abort the whole game when one is missing -- the client closed as the
## player entered the game on NixOS through appimage-run (2026-10-25) -- so voice is left off instead.
const SYSTEM_LIBRARIES: Array[String] = ["libva.so.2", "libva-drm.so.2"]
const NATIVE_LIBRARY_PROBE_SCRIPT := "res://tools/native/NativeLibraryProbe.cs"

var livekit_url: String = ""
var livekit_token: String = ""
var room: LiveKitRoom

## Room connection state, kept HERE rather than read off the extension (a native binary whose
## API can't be asked cheaply or safely — see _identity_by_participant): every transition is
## already handed to us on a room signal, so this only records them. The Diagnostics app in the
## tablet shows it, so "nobody hears me" has one obvious place to look first.
## CONNECTING — connect_to_room() was called, no answer yet;
## CONNECTED — joined, publishing our mic;
## FAILED — connection_failed: bad url/token, SFU unreachable (reason kept);
## DISCONNECTED — left after having been connected (remote close, network drop).
enum LinkState { CONNECTING, CONNECTED, FAILED, DISCONNECTED }
signal link_state_changed(link_state: int, detail: String)

var link_state: int = LinkState.CONNECTING
## Human reason of the last failure/loss (empty while healthy). The token/url are deliberately
## NOT logged here — this is the one string the UI may show.
var link_error: String = ""

## What the Diagnostics app shows for one link state, without having to name this script as a
## global class (the panel calls this through a plain preload()): the state's translation key, a
## tone for its colour (2 = up, 1 = dialing, 0 = down) and whether the room is actually joined
## (the row then shows the participant count).
static func link_state_view(state: int) -> Dictionary:
	match state:
		LinkState.CONNECTED:
			return {"key": "%%SVC_STATE_LINK_CONNECTED", "tone": 2, "joined": true}
		LinkState.CONNECTING:
			return {"key": "%%SVC_STATE_LINK_CONNECTING", "tone": 1, "joined": false}
		LinkState.FAILED:
			return {"key": "%%SVC_STATE_LINK_FAILED", "tone": 0, "joined": false}
		LinkState.DISCONNECTED:
			return {"key": "%%SVC_STATE_LINK_DISCONNECTED", "tone": 0, "joined": false}
	return {"key": "%%SVC_STATE_LINK_NONE", "tone": 0, "joined": false}

## The libraries of [param names] the system's loader does not find, on Linux: joining a room
## without them would abort the game (see SYSTEM_LIBRARIES). Empty elsewhere, and when the probe is
## not in the assembly (voice then tries as before).
static func missing_system_libraries(names: Array[String] = SYSTEM_LIBRARIES) -> Array[String]:
	var missing: Array[String] = []
	if OS.get_name() != "Linux":
		return missing
	var script: Script = NativeScript.load_usable(NATIVE_LIBRARY_PROBE_SCRIPT, ["CanLoad"])
	if script == null:
		return missing
	var probe: Object = script.new()
	for library: String in names:
		if not probe.CanLoad(library):
			missing.append(library)
	return missing

## Who we may hear: participant identity -> player uuid, as told by Horizon (livekit_subscribe). Kept when
## the participant leaves the room: one that lost its connection comes back, and Horizon, which saw
## nothing, does not tell us again.
var mapping_participant_player: Dictionary = {}

# Voices received: track sid -> { "participant_id", "lk_stream": LiveKitAudioStream, "mix_rate",
# "player": its AudioStreamPlayer3D or null while its body is not there, "playback" }
var _audio_bridges: Dictionary = {}
# Participants whose tracks we asked the room for: identity -> true.
var _subscribed: Dictionary = {}
var _hearing_in: float = 0.0
var _rejoin_after: float = REJOIN_FIRST_S

# Mic publishing state
var _mic_capture: AudioEffectCapture = null
var _mic_source: LiveKitAudioSource = null
var _mic_track: LiveKitLocalAudioTrack = null
var _mic_publication = null
var _mic_sample_rate: int = 48000
var _mic_chunk_samples: int = 480  # 10ms worth of samples at _mic_sample_rate
var _mic_pending: PackedFloat32Array = PackedFloat32Array()
# Local mic on/off. THE switch that decides whether our voice leaves the machine: muting the Record
# bus does not, because a bus mute is applied after the effect chain, so AudioEffectCapture keeps
# producing frames and _process keeps pushing them to LiveKit.
var _mic_enabled: bool = true
## The key held to talk in push-to-talk (SettingsManager.voice_mode).
const PUSH_TO_TALK_ACTION := &"voice_push_to_talk"
# Set by shutdown() so it stays idempotent (reachable from _exit_tree AND from the network client).
var _shut_down: bool = false

# participant instance id -> identity, read from the KEYS of room.get_remote_participants(). Never
# ask the participant itself: the extension's wrapper holds a raw pointer to the SDK participant, and
# events are emitted later on the main thread, by which time a participant who left has been destroyed
# — get_identity() on it then reads freed memory (client SIGSEGV 2026-10-05, in participant_disconnected).
var _identity_by_participant: Dictionary = {}

func _ready():
	add_to_group(GameOrchestrator.VOICE_GROUP)  # quitting leaves this room first (GameOrchestrator.quit_game)
	# print("[livekit] Starting connection to ", livekit_url, "...")
	# SettingsManager owns the mute state, so it survives this node being destroyed and recreated
	# (back to menu -> new game): a player who muted stays muted, with no restore code here.
	_mic_enabled = not SettingsManager.is_microphone_muted()
	SettingsManager.microphone_muted_changed.connect(_on_microphone_muted_changed)
	_join_room()


## Join the room: at start, and again each time it is lost.
func _join_room() -> void:
	room = LiveKitRoom.new()
	room.connected.connect(_on_connected)
	room.participant_connected.connect(_on_participant_connected)
	room.participant_disconnected.connect(_on_participant_disconnected)
	room.track_published.connect(_on_track_published)
	room.track_subscribed.connect(_on_track_subscribed)
	room.track_unsubscribed.connect(_on_track_unsubscribed)
	room.data_received.connect(_on_data_received)
	room.connection_failed.connect(_on_connection_failed)
	room.disconnected.connect(_on_disconnected)
	# auto_subscribe=false → server (Horizon) controls who subscribes to whom
	# via RoomService.UpdateSubscriptions (zone-based audio).
	room.connect_to_room(livekit_url, livekit_token, {"auto_subscribe": false})
	_set_link_state(LinkState.CONNECTING, "")

func _on_connected():
	# print("[livekit] Connected as: ", room.get_local_participant().get_identity())
	_set_link_state(LinkState.CONNECTED, "")
	_rejoin_after = REJOIN_FIRST_S
	_refresh_identities()  # those already in the room never fire participant_connected
	_start_microphone_publish()

func _on_connection_failed(reason: String) -> void:
	_set_link_state(LinkState.FAILED, reason)
	push_warning("[livekit] Connection failed: " + reason)
	_rejoin_later()

func _on_disconnected(reason: String) -> void:
	_set_link_state(LinkState.DISCONNECTED, reason)
	push_warning("[livekit] Disconnected: " + reason)
	_rejoin_later()


## Seen from the room's own state: the extension does not emit `disconnected` when the server puts us out.
func _check_room_lost() -> void:
	if room != null and link_state == LinkState.CONNECTED \
			and room.get_connection_state() == LiveKitRoom.STATE_DISCONNECTED:
		_on_disconnected("room lost")


## The room is gone for good (LiveKit has already tried to resume it): drop what came from it and join
## again in a while. Without this a player stayed without voice until they restarted the game.
func _rejoin_later() -> void:
	if _shut_down or room == null:
		return
	_free_all_bridges()
	_subscribed.clear()
	_identity_by_participant.clear()
	_mic_publication = null
	_mic_track = null
	_mic_source = null
	# The lost room is held until the next one is joined: this runs inside one of its own signals, and its
	# connection thread may still be at work after it gave up. Freed here, it crashed the game.
	var lost: LiveKitRoom = room
	room = null
	get_tree().create_timer(_rejoin_after).timeout.connect(_rejoin.bind(lost))
	_rejoin_after = minf(_rejoin_after * 2.0, REJOIN_MAX_S)


## Record (and announce) a room link transition. Emitted only on a real change: the Diagnostics
## app polls this same value once a second.
func _set_link_state(next: int, detail: String) -> void:
	if link_state == next and link_error == detail:
		return
	link_state = next
	link_error = detail
	link_state_changed.emit(next, detail)

func _rejoin(lost: LiveKitRoom) -> void:
	lost.disconnect_from_room()
	if not _shut_down and room == null:
		_join_room()

func _on_participant_connected(participant):
	_identity_of(participant)  # learnt now, while it can be asked

func _on_participant_disconnected(participant):
	# print("[livekit] Left: ", participant.get_identity())
	var identity: String = _identity_of(participant)
	if participant != null:
		_identity_by_participant.erase(participant.get_instance_id())
	if identity == "":
		return
	# The SFU does not always send track_unsubscribed when someone leaves, so this is the ONLY thing
	# that silences a departed player and frees their speaker. It used to be an empty handler, which
	# is why a player who left was still heard.
	_free_bridges_of(identity)
	_subscribed.erase(identity)

## Identity of a participant handed over by a room signal, WITHOUT calling into it (see
## _identity_by_participant). "" when the room does not know it.
func _identity_of(participant) -> String:
	if participant == null:
		return ""
	var id: int = participant.get_instance_id()
	if not _identity_by_participant.has(id):
		_refresh_identities()
	return _identity_by_participant.get(id, "")

## Must run while a participant is still in the room: by the time participant_disconnected fires, the
## extension has already dropped it from get_remote_participants().
func _refresh_identities() -> void:
	if room == null:
		return
	var remotes: Dictionary = room.get_remote_participants()
	for identity in remotes:
		_identity_by_participant[remotes[identity].get_instance_id()] = str(identity)

## A new track of someone we hear is not covered by what we asked for: ask again.
func _on_track_published(_publication, participant):
	_subscribed.erase(_identity_of(participant))


## Horizon says we may hear [param participant_id], who plays [param player_uuid].
func allow_participant(participant_id: String, player_uuid: String) -> void:
	mapping_participant_player[participant_id] = player_uuid


## Horizon says we may no longer hear [param participant_id].
func forbid_participant(participant_id: String) -> void:
	if _subscribed.has(participant_id):
		_set_subscribed(participant_id, false)
	mapping_participant_player.erase(participant_id)


## Whether a voice [param distance_m] away is wanted, given whether it is heard now.
static func wants_voice(distance_m: float, heard: bool) -> bool:
	return distance_m <= (HEAR_UNTIL_M if heard else HEAR_WITHIN_M)


## Ask the room for the voices of the players near us, and let go of the others.
##
## Looked at again and again rather than on events: a voice needs our room joined, the other one's too,
## their microphone published, Horizon's word and their body in our world. These come in any order and
## any of them can go away and come back, and each order missed was somebody nobody heard.
func _update_hearing() -> void:
	if room == null or link_state != LinkState.CONNECTED:
		return
	var camera: Camera3D = get_viewport().get_camera_3d()
	for participant_id: String in mapping_participant_player:
		var body: Node3D = _find_player_node(participant_id)
		var heard: bool = _subscribed.has(participant_id)
		var wanted: bool = body != null and camera != null \
				and wants_voice(camera.global_position.distance_to(body.global_position), heard)
		if wanted != heard:
			_set_subscribed(participant_id, wanted)


## The speed a speaker with [param waiting_s] seconds of voice waiting plays at.
static func catch_up(waiting_s: float) -> float:
	return 1.0 + CATCH_UP_MAX * clampf((waiting_s - SPEAKER_LEAD_S) / CATCH_UP_OVER_S, 0.0, 1.0)


func _set_subscribed(participant_id: String, on: bool) -> void:
	if not on:
		_subscribed.erase(participant_id)
		_free_bridges_of(participant_id)
	if room == null:
		return
	var participant = room.get_remote_participants().get(participant_id, null)
	if participant == null:
		return  # not in the room yet: asked again at the next look
	for publication in participant.get_track_publications().values():
		if publication != null:
			publication.set_subscribed(on)
			if on:
				_subscribed[participant_id] = true

## Unique key for one subscribed audio track. The SID is unique room-wide, unlike get_name(), which
## is "microphone" for EVERYONE — that collision made two remote voices overwrite each other in
## _audio_bridges (one speaker left orphaned and silent), and unsubscribing A freed B's speaker.
func _bridge_key(track, participant) -> String:
	if track != null and track.has_method("get_sid"):
		var sid: String = str(track.get_sid())
		if sid != "":
			return sid
	# Fallback when the SID is missing: identity + track name is still unique per participant.
	var identity: String = _identity_of(participant)
	var track_name: String = str(track.get_name()) if track != null and track.has_method("get_name") else "track"
	return "%s_%s" % [identity, track_name]

## Tear ONE bridge down: stop the LiveKit reader, free the speaker, drop the debug counter. THE
## single teardown point — unsubscribe, participant leaving, despawned speaker and session shutdown
## all go through it, so none of them can forget a step.
func _free_bridge(key: String) -> void:
	if not _audio_bridges.has(key):
		return
	var bridge: Dictionary = _audio_bridges[key]
	_audio_bridges.erase(key)
	var lk_stream = bridge.get("lk_stream", null)
	if lk_stream != null and lk_stream.has_method("close"):
		lk_stream.close()  # stops the extension's reader thread for this track
	var speaker = bridge.get("player", null)
	if is_instance_valid(speaker):
		speaker.stop()
		speaker.queue_free()

## Everything a given participant was making us hear. keys() returns a COPY, so erasing while
## iterating is safe.
func _free_bridges_of(participant_id: String) -> void:
	for key in _audio_bridges.keys():
		if str(_audio_bridges[key].get("participant_id", "")) == participant_id:
			_free_bridge(key)

func _free_all_bridges() -> void:
	for key in _audio_bridges.keys():
		_free_bridge(key)
	_audio_bridges.clear()

func _on_track_unsubscribed(track, _publication, participant):
	# print("[livekit] Track unsubscribed from ", participant.get_identity())
	_free_bridge(_bridge_key(track, participant))

func _on_track_subscribed(track, _publication, participant):
	if track.get_kind() != LiveKitTrack.KIND_AUDIO:
		return
	var participant_id: String = _identity_of(participant)
	if not _subscribed.has(participant_id):
		return  # let go of meanwhile
	var lk_stream := LiveKitAudioStream.from_track(track)
	if lk_stream == null:
		push_warning("[livekit] Failed to create audio stream for track: " + track.get_name())
		return
	var key: String = _bridge_key(track, participant)
	# Re-subscribed with no unsubscribe in between: never leave two speakers on one track.
	_free_bridge(key)
	var sample_rate: float = float(lk_stream.get_sample_rate())
	_audio_bridges[key] = {
		"participant_id": participant_id,  # so a leaving participant's bridges can be found
		"lk_stream": lk_stream,
		"mix_rate": sample_rate if sample_rate > 0.0 else 48000.0,
		"player": null,
		"playback": null,
		"capacity": 0,
	}
	_attach_speaker(key)


## Give the voice [param key] a speaker on its player's body. False while there is no such body: a voice
## is never played from nowhere.
func _attach_speaker(key: String) -> bool:
	var bridge: Dictionary = _audio_bridges[key]
	var body: Node3D = _find_player_node(bridge["participant_id"])
	if body == null:
		return false
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = bridge["mix_rate"]
	generator.buffer_length = SPEAKER_BUFFER_S
	var speaker := AudioStreamPlayer3D.new()
	speaker.name = "LKAudio_" + key  # FaceLife finds it by this prefix
	speaker.stream = generator
	speaker.bus = "VoIP"  # so the Audio settings VoIP slider controls voice-chat volume
	# Inverse-distance model: volume = unit_size / max(distance, unit_size)
	# Full volume within ~2 m, half at 4 m, barely audible at ~80 m, silent at SPEAKER_RANGE_M.
	speaker.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	speaker.unit_size = 2.0
	speaker.max_distance = SPEAKER_RANGE_M
	speaker.max_db = 0.0
	speaker.position = Vector3(0.0, MOUTH_HEIGHT_M, 0.0)
	body.add_child(speaker)
	speaker.play()
	var playback: AudioStreamGeneratorPlayback = speaker.get_stream_playback()
	if playback == null:
		speaker.queue_free()
		return false
	bridge["capacity"] = playback.get_frames_available()
	var silence := PackedVector2Array()
	silence.resize(mini(int(generator.mix_rate * SPEAKER_LEAD_S), playback.get_frames_available()))
	playback.push_buffer(silence)
	bridge["player"] = speaker
	bridge["playback"] = playback
	return true


## The body of the player behind [param participant_id], or null while it is not in our world.
func _find_player_node(participant_id: String) -> Node3D:
	var agent = NetworkOrchestrator.network_agent
	if agent == null or not ("players_list" in agent):
		return null
	var body = agent.players_list.get(mapping_participant_player.get(participant_id, ""), null)
	# Checked before any cast: a freed node held by the list would abort it.
	return body if is_instance_valid(body) and body is Node3D and body.is_inside_tree() else null


func _process(delta: float) -> void:
	var _poll_token: int = ClientPerf.scope_begin()
	_hearing_in -= delta
	if _hearing_in <= 0.0:
		_hearing_in = HEARING_INTERVAL_S
		_check_room_lost()
		_update_hearing()
	for key in _audio_bridges.keys():
		var bridge: Dictionary = _audio_bridges[key]
		# Its speaker goes with the body it hangs on; the voice goes on from the next body.
		if not is_instance_valid(bridge["player"]) and not _attach_speaker(key):
			continue
		var playback: AudioStreamGeneratorPlayback = bridge["playback"]
		bridge["lk_stream"].poll(playback)
		var waiting_s: float = (bridge["capacity"] - playback.get_frames_available()) / float(bridge["mix_rate"])
		bridge["player"].pitch_scale = catch_up(waiting_s)
	ClientPerf.scope_end("livekit_poll", _poll_token)

	# Pump local mic frames from the Record bus → LiveKit.
	if _mic_capture == null or _mic_source == null:
		return
	# Timed, because this is where the 6 fps lock lived and no log could say so until it was
	# measured: [CPerf+] reports it as livekit_mic=<ms/s>.
	var _mic_token: int = ClientPerf.scope_begin()
	# ALWAYS drain the capture ring, even while muted: the audio thread fills it no matter what, and
	# a full buffer would replay ~100 ms of what was said during the mute as soon as we unmute.
	var available := _mic_capture.get_frames_available()
	var mic_peak: float = 0.0  # of this frame, while sending: what moves our own face's mouth (FaceLife)
	if available > 0:
		var frames: PackedVector2Array = _mic_capture.get_buffer(available)
		if _sending():
			# Mix down stereo to mono float32 PCM and accumulate.
			var base := _mic_pending.size()
			_mic_pending.resize(base + frames.size())
			for i in frames.size():
				var f := frames[i]
				var mono: float = (f.x + f.y) * 0.5
				_mic_pending[base + i] = mono
				mic_peak = maxf(mic_peak, absf(mono))
		VoiceMeter.own_level = mic_peak

	if not _sending():
		VoiceMeter.own_level = 0.0
		_mic_pending.clear()  # let go of the key: what was not sent yet goes with it
		ClientPerf.scope_end("livekit_mic", _mic_token)
		return  # nothing accumulated, and above all no capture_frame() -> we emit nothing at all

	# Drain in fixed 10ms chunks (LiveKit/WebRTC requirement).
	while _mic_pending.size() >= _mic_chunk_samples:
		var chunk := _mic_pending.slice(0, _mic_chunk_samples)
		_mic_pending = _mic_pending.slice(_mic_chunk_samples)
		# capture_frame(data, sample_rate, num_channels, samples_per_channel)
		_mic_source.capture_frame(chunk, _mic_sample_rate, MIC_CHANNELS, _mic_chunk_samples)
	ClientPerf.scope_end("livekit_mic", _mic_token)

func _on_data_received(_data, _participant, _kind, _topic):
	# print("[livekit] Data from ", _participant.get_identity(), ": ", _data.get_string_from_utf8())
	pass

# ------------------------------------------------------------------------ teardown

## Leave the room and release every LiveKit handle, NOW rather than at the end of the frame.
## Idempotent. Called by the network client when the session ends, and by _exit_tree as a safety net
## for every other way this node can die. Whoever opens the room closes it — without this the room
## stayed open after going back to the menu, and LiveKit refuses a second participant carrying an
## identity that is already connected.
func shutdown() -> void:
	if _shut_down:
		return
	_shut_down = true
	set_process(false)  # FIRST: our _process must not run again this frame

	# Deliberately minimal. Leaving the room already stops publishing AND receiving, so muting or
	# unpublishing the mic track first is pure ceremony — and a risky one: it touches the room while
	# it may still be connecting, and unpublish_track triggers an SDP renegotiation at the worst
	# possible moment. Only drop what WE own, then leave.
	_mic_pending = PackedFloat32Array()
	if _mic_capture != null:
		_mic_capture.clear_buffer()
	# The AudioEffectCapture stays on the bus on purpose: removing it races the audio thread, and
	# _start_microphone_publish reuses it cleanly next session.
	_mic_publication = null
	_mic_track = null
	VoiceMeter.own_level = 0.0
	_mic_source = null

	# Stop receiving: close each reader thread and free each speaker.
	_free_all_bridges()
	mapping_participant_player.clear()
	_subscribed.clear()
	_identity_by_participant.clear()

	# Leave the room. disconnect_from_room() is ASYNCHRONOUS (the extension does it on its own
	# thread), so we drop our reference right after and let it finish on its own.
	if room != null:
		if room.has_method("disconnect_from_room"):
			# Quitting waits until it has left (GameOrchestrator.voice_rooms_leaving).
			var leaving: LiveKitRoom = room
			GameOrchestrator.voice_rooms_leaving.append(leaving)
			leaving.disconnected.connect(func(_reason: String) -> void:
				GameOrchestrator.voice_rooms_leaving.erase(leaving), CONNECT_ONE_SHOT)
			room.disconnect_from_room()
		room = null

func _exit_tree() -> void:
	shutdown()

# ---------------------------------------------------------------- mic publish

func _start_microphone_publish() -> void:
	# Create (or reuse) a silent capture bus that has NO send destination.
	# This means mic audio is captured by AudioEffectCapture but never routed
	# to the Master bus, so the local player never hears themselves.
	var bus_idx := AudioServer.get_bus_index(RECORD_BUS_NAME)
	if bus_idx < 0:
		AudioServer.add_bus()
		bus_idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(bus_idx, RECORD_BUS_NAME)
		# Send to nothing and mute — mic audio goes nowhere locally.
		AudioServer.set_bus_send(bus_idx, "")
		AudioServer.set_bus_mute(bus_idx, true)
		# print("[livekit] Created silent capture bus '%s' (no send)" % RECORD_BUS_NAME)

	# Ensure the bus send is silent even if it pre-existed (e.g. in the .tres layout).
	# set_bus_send with "" is unreliable (may fall back to Master); muting is the
	# guaranteed way to stop local playback while AudioEffectCapture still works.
	AudioServer.set_bus_send(bus_idx, "")
	AudioServer.set_bus_mute(bus_idx, true)

	var mic_player: AudioStreamPlayer = get_node_or_null("_MicPlayer")
	if mic_player == null:
		mic_player = AudioStreamPlayer.new()
		mic_player.name = "_MicPlayer"
		mic_player.stream = AudioStreamMicrophone.new()
		mic_player.bus = RECORD_BUS_NAME
		add_child(mic_player)
		mic_player.play()
		# print("[livekit] Capture source player started on bus '%s'" % RECORD_BUS_NAME)

	for i in AudioServer.get_bus_effect_count(bus_idx):
		var fx := AudioServer.get_bus_effect(bus_idx, i)
		if fx is AudioEffectCapture:
			_mic_capture = fx
			break
	if _mic_capture == null:
		_mic_capture = AudioEffectCapture.new()
		AudioServer.add_bus_effect(bus_idx, _mic_capture)

	# Use Godot's actual mix rate as our LiveKit source rate so we don't need to resample.
	_mic_sample_rate = int(AudioServer.get_mix_rate())
	_mic_chunk_samples = int(_mic_sample_rate / 100)  # 10ms

	_mic_source = LiveKitAudioSource.create(_mic_sample_rate, MIC_CHANNELS, MIC_QUEUE_SIZE)
	if _mic_source == null:
		push_warning("[livekit] Failed to create LiveKitAudioSource")
		return

	_mic_track = LiveKitLocalAudioTrack.create("microphone", _mic_source)
	if _mic_track == null:
		push_warning("[livekit] Failed to create LiveKitLocalAudioTrack")
		return

	_mic_publication = room.get_local_participant().publish_track(_mic_track, {})
	# print("[livekit] Microphone track published")
	# Honour a mute chosen before the room existed (HUD button, previous session).
	_apply_microphone_state()

## Local microphone on/off. Called by the HUD button through SettingsManager, and on publish.
func set_microphone_enabled(enabled: bool) -> void:
	_mic_enabled = enabled
	_apply_microphone_state()

func is_microphone_enabled() -> bool:
	return _mic_enabled


## Whether the microphone sends now: not muted, and in push-to-talk only while its key is held -- never
## while a text field has the keyboard (typing a V in the chat is no talking).
func _sending() -> bool:
	if not _mic_enabled:
		return false
	if SettingsManager.voice_mode() == SettingsManager.VOICE_OPEN_MIC:
		return true
	var focus: Control = get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return false
	return InputMap.has_action(PUSH_TO_TALK_ACTION) and Input.is_action_pressed(PUSH_TO_TALK_ACTION)

func _on_microphone_muted_changed(muted: bool) -> void:
	set_microphone_enabled(not muted)

## Idempotent. Tells the SFU to stop relaying us when it can, and — the part that actually
## guarantees silence — drops everything already captured or queued, so unmuting never replays what
## was said during the mute (~100 ms sitting in AudioEffectCapture, ~200 ms in the LiveKit source).
## Deliberately NOT unpublish_track(): the room uses auto_subscribe=false with subscriptions driven
## by Horizon, so nothing guarantees we would be re-subscribed after a republish.
func _apply_microphone_state() -> void:
	if _mic_track != null:
		if _mic_enabled:
			if _mic_track.has_method("unmute"):
				_mic_track.unmute()
		elif _mic_track.has_method("mute"):
			_mic_track.mute()
	_mic_pending = PackedFloat32Array()
	if _mic_capture != null:
		_mic_capture.clear_buffer()
	if _mic_source != null and _mic_source.has_method("clear_queue"):
		_mic_source.clear_queue()
