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
## A voice is asked for within the reach its speaker gives it (VoiceReach) and this share more, to be there when
## one steps into it, and let go past a second share: the gap keeps a player walking along the edge from being
## subscribed and dropped over and over.
const HEAR_WITHIN: float = 1.1
const HEAR_UNTIL: float = 1.25
## Voices received at once: in a crowd, the nearest ones. One already heard counts as HEARD_BONUS_M nearer,
## so two players at the same distance do not take each other's place over and over.
const MAX_VOICES: int = 16
## What a radio channel takes to open (s): the others ask for our voice only then.
const RADIO_OPENS_S: float = 0.3
## Sent once to the whole room, this long (s) after we joined it. The library can miss somebody who joins while it
## does: neither they nor their voice exist for it, until it hears this from nobody it knows (_on_data_received).
const HERE_TOPIC: String = "here"
const HERE_AFTER_S: float = 5.0
const RADIO_BLIP: AudioStream = preload("res://assets/_universe/audio/sfx/ui/screen-button-blip.ogg")
const HEARD_BONUS_M: float = 3.0
## Each voice's way through the world is looked at again this often (s), one voice per physics step.
const ACOUSTICS_INTERVAL_S: float = 0.2
## Kept sending after the push-to-talk key is let go (s): the finger is quicker than the last word.
const RELEASE_TAIL_S: float = 0.25
## Longest stall of the game that loses nothing of what is said in the microphone (s).
const MIC_BUFFER_S: float = 0.3
## Microphones' rumble, breath and desk knocks are under this (Hz).
const MIC_HIGH_PASS_HZ: float = 90.0
## Wait before joining the room again after losing it (s): doubled at each failure, up to the maximum.
const REJOIN_FIRST_S: float = 2.0
const REJOIN_MAX_S: float = 30.0
## A room that held this long (s) before it was lost is joined again after the first wait.
const REJOIN_STABLE_S: float = 30.0
## A room that has been resuming for this long (s) is lost. LiveKit gives up without a word: its ten tries are over
## within a second when its server is down for a moment, and the room says "reconnecting" for ever after.
const RESUME_MAX_S: float = 30.0
## System libraries LiveKit's library loads by itself when it joins a room (Linux, VA-API video
## encoding). Its loader stubs abort the whole game when one is missing -- the client closed as the
## player entered the game on NixOS through appimage-run (2026-10-25) -- so voice is left off instead.
const SYSTEM_LIBRARIES: Array[String] = ["libva.so.2", "libva-drm.so.2"]
const NATIVE_LIBRARY_PROBE_SCRIPT := "res://tools/native/NativeLibraryProbe.cs"

var livekit_url: String = ""
var livekit_token: String = ""
## False while a sanction takes our voice away. Our microphone must not even be offered then: refused by the room, it
## makes the extension close the game.
var may_speak: bool = true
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

## Players Horizon forbade us to hear (livekit_unsubscribe): uuid -> true. Everybody else in the room whose
## body is near us is heard, without a word from Horizon: a participant's identity IS the player's uuid.
## Waiting for its livekit_subscribe left two players who were close at login deaf to each other: it comes
## before our room exists for the one who arrives, and never for the one already there (seen in game).
var _forbidden: Dictionary = {}

# Voices received: track sid -> { "participant_id", "lk_stream": LiveKitAudioStream, "mix_rate",
# "player": its VoiceSpeaker or null while its body is not there, "probed_ms" }
var _audio_bridges: Dictionary = {}
# Participants whose tracks we asked the room for: identity -> true.
var _subscribed: Dictionary = {}
var _hearing_in: float = 0.0
## Whether anybody is within reach of our own voice. With nobody there it does not leave this machine.
var _someone_near: bool = true
## Those heard in our DataPad, being too far to be heard by themselves: id -> the ear they come to (-1 left .. 1), for
## the one we are on a call with and those who speak on a radio channel of ours.
var _lines: Dictionary = {}
var _rejoin_after: float = REJOIN_FIRST_S
var _connected_ms: int = -1
var _said_here: bool = false
var _resuming_ms: int = -1  # since when the room has been resuming, -1 when it is not
var _blip: AudioStreamPlayer = null
var _mic: VoiceMic = null
var _talk_tail_s: float = 0.0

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
	_duck_music()
	_join_room()
	PlayerServices.changed.connect(_on_services_changed)
	VoiceMutes.refresh_blocked()
	VoiceRadio.current().say = _say_on_radio
	VoiceRadio.current().refresh()


## Somebody was blocked, or no longer is, in the contacts.
func _on_services_changed(area: String) -> void:
	if area == "friends":
		VoiceMutes.refresh_blocked()
	elif area in ["groups", "corporations"]:
		VoiceRadio.current().refresh()


## The music steps back while someone speaks (a compressor on its bus, driven by the voices).
static func _duck_music() -> void:
	var at: int = AudioServer.get_bus_index(&"Music")
	if at == -1:
		return
	for i in AudioServer.get_bus_effect_count(at):
		if AudioServer.get_bus_effect(at, i) is AudioEffectCompressor:
			return
	var duck := AudioEffectCompressor.new()
	duck.sidechain = &"VoIP"
	# About 10 dB off for someone 5 m away. Measured in the game's town hall: with 2 dB the voice was level with
	# the music (300-4000 Hz); with these it stands 13 to 17 dB over the rest.
	duck.threshold = -45.0
	duck.ratio = 2.5
	duck.attack_us = 2000.0
	duck.release_ms = 900.0
	AudioServer.add_bus_effect(at, duck)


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
	_connected_ms = Time.get_ticks_msec()
	_said_here = false
	_refresh_identities()  # those already in the room never fire participant_connected
	if may_speak:
		_start_microphone_publish()

func _on_connection_failed(reason: String) -> void:
	_set_link_state(LinkState.FAILED, reason)
	push_warning("[livekit] Connection failed: " + reason)
	_rejoin_later()

## The extension declares a reason and emits none.
func _on_disconnected(reason: String = "") -> void:
	_set_link_state(LinkState.DISCONNECTED, reason)
	push_warning("[livekit] Disconnected: " + reason)
	_rejoin_later()


## Seen from the room's own state too: `disconnected` is not emitted each time the server puts us out.
func _check_room_lost() -> void:
	if room == null or link_state != LinkState.CONNECTED:
		_resuming_ms = -1
		return
	var state: int = room.get_connection_state()
	if state != LiveKitRoom.STATE_RECONNECTING:
		_resuming_ms = -1
	elif _resuming_ms < 0:
		_resuming_ms = Time.get_ticks_msec()
	if is_lost(state, (Time.get_ticks_msec() - _resuming_ms) / 1000.0 if _resuming_ms >= 0 else 0.0):
		_on_disconnected("room lost")


## Whether a room in [param state], resuming for [param resuming_s] seconds, will not come back by itself.
static func is_lost(state: int, resuming_s: float) -> bool:
	return state == LiveKitRoom.STATE_DISCONNECTED \
			or (state == LiveKitRoom.STATE_RECONNECTING and resuming_s > RESUME_MAX_S)


## The room is gone for good (LiveKit has already tried to resume it): drop what came from it and join
## again in a while. Without this a player stayed without voice until they restarted the game.
func _rejoin_later() -> void:
	if _shut_down or room == null:
		return
	if _connected_ms >= 0 and Time.get_ticks_msec() - _connected_ms > REJOIN_STABLE_S * 1000.0:
		_rejoin_after = REJOIN_FIRST_S  # it had held: not a room that throws us out each time we come in
	_connected_ms = -1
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

## Horizon gave us another token: our voice was taken away, or given back ([param speak]). Join again with it. False when
## nothing changed.
func use_token(token: String, speak: bool) -> bool:
	livekit_token = token
	if speak == may_speak:
		return false
	may_speak = speak
	VoiceMeter.own_level = 0.0
	if room != null:
		_leave_and_rejoin()
	return true


## We leave the room ourselves: what it says of it later is not about the next.
func _leave_and_rejoin() -> void:
	room.disconnected.disconnect(_on_disconnected)
	room.connection_failed.disconnect(_on_connection_failed)
	_set_link_state(LinkState.CONNECTING, "")
	_rejoin_later()


func _say_here() -> void:
	if _said_here or Time.get_ticks_msec() - _connected_ms < HERE_AFTER_S * 1000.0:
		return
	_said_here = true
	room.get_local_participant().publish_data(HERE_TOPIC.to_ascii_buffer(), true, PackedStringArray(), HERE_TOPIC)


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
	if link_state == LinkState.CONNECTED:  # not when it is we who leave
		VoiceCall.current().left(identity)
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


## Horizon says we may hear [param participant_id] again (everybody may be, until it forbids them).
func allow_participant(participant_id: String) -> void:
	_forbidden.erase(participant_id)


## Horizon says we may no longer hear [param participant_id].
func forbid_participant(participant_id: String) -> void:
	if _subscribed.has(participant_id):
		_set_subscribed(participant_id, false)
	_forbidden[participant_id] = true


## Whether a voice [param distance_m] away that carries [param range_m] is wanted, given whether it is heard now.
static func wants_voice(distance_m: float, range_m: float, heard: bool) -> bool:
	return distance_m <= range_m * (HEAR_UNTIL if heard else HEAR_WITHIN)


## Ask the room for the voices of the players near us, and let go of the others.
##
## Looked at again and again rather than on events: a voice needs our room joined, the other one's too,
## their microphone published, and their body in our world. These come in any order and any of them can go
## away and come back, and each order missed was somebody nobody heard.
func _update_hearing(delta: float = HEARING_INTERVAL_S) -> void:
	var caller: String = VoiceCall.on_the_line()
	VoiceCall.current().tick(delta, _identity_by_participant.values().has(caller))
	if room == null or link_state != LinkState.CONNECTED:
		return
	if may_speak:
		_say_here()
	var camera: Camera3D = get_viewport().get_camera_3d()
	var distances: Dictionary = {}  # those in range: participant -> metres
	var own: Player = Player.of(camera)
	var own_range_m: float = VoiceReach.range_of(own) if own != null else VoiceReach.MAX_M
	_someone_near = own == null
	for participant_id: String in _identity_by_participant.values():
		var body: Node3D = _find_player_node(participant_id)
		if body != null and camera != null:
			var distance_m: float = camera.global_position.distance_to(body.global_position)
			_someone_near = _someone_near or distance_m <= own_range_m * HEAR_UNTIL
			if not VoiceMutes.is_muted(participant_id) \
					and wants_voice(distance_m, VoiceReach.range_of(body),
					_subscribed.has(participant_id) and not _lines.has(participant_id)):
				distances[participant_id] = distance_m
	var lines: Dictionary = {}
	var speakers: Dictionary = VoiceRadio.current().speakers()
	for id: String in speakers:
		lines[id] = float(VoiceRadio.RADIOS[speakers[id]].pan)
	if caller != "":
		lines[caller] = 0.0
	for id: String in lines.keys():
		if distances.has(id) or _forbidden.has(id) or VoiceMutes.is_muted(id):
			lines.erase(id)
	var before: Dictionary = _lines
	_lines = lines
	for id: String in before.keys() + lines.keys():
		if before.get(id) != lines.get(id):
			_free_speakers_of(id)
	if caller != "" or VoiceRadio.current().on_air():
		_someone_near = true
	for id: String in _identity_by_participant.values():
		if lines.has(id):
			distances[id] = -HEARD_BONUS_M  # before all those around us
	var wanted: Dictionary = nearest(distances, _subscribed, MAX_VOICES)
	for participant_id: String in _subscribed.keys():
		if not wanted.has(participant_id):
			_set_subscribed(participant_id, false)
	for participant_id: String in wanted:
		if not _subscribed.has(participant_id):
			_set_subscribed(participant_id, true)


## The [param most] nearest of [param distances] (id -> metres), as a set; those in [param heard] first at
## about the same distance.
static func nearest(distances: Dictionary, heard: Dictionary, most: int) -> Dictionary:
	var ids: Array = distances.keys()
	if ids.size() > most:
		var rank := func(id: Variant) -> float: return distances[id] - (HEARD_BONUS_M if heard.has(id) else 0.0)
		ids.sort_custom(func(a: Variant, b: Variant) -> bool: return rank.call(a) < rank.call(b))
		ids.resize(most)
	var out: Dictionary = {}
	for id: Variant in ids:
		out[id] = true
	return out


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
		"probed_ms": 0,
	}
	_attach_speaker(key)


## The voice of [param participant_id] changes place, from their body to our DataPad or back: another speaker is
## made for it at the next frame.
func _free_speakers_of(participant_id: String) -> void:
	for bridge: Dictionary in _audio_bridges.values():
		if bridge["participant_id"] == participant_id and is_instance_valid(bridge["player"]):
			bridge["player"].free()


## Give the voice [param key] a speaker on its player's body, or on ours for one of _lines. False while there is no
## such body: a voice is never played from nowhere.
func _attach_speaker(key: String) -> bool:
	var bridge: Dictionary = _audio_bridges[key]
	var on_line: bool = _lines.has(bridge["participant_id"])
	var body: Node3D = Player.of(get_viewport().get_camera_3d()) if on_line \
			else _find_player_node(bridge["participant_id"])
	if body == null:
		return false
	var speaker := VoiceSpeaker.new(bridge["mix_rate"], VoiceCall.delay_s, _lines[bridge["participant_id"]]) if on_line \
			else VoiceSpeaker.new(bridge["mix_rate"])
	# FaceLife finds a voice by its prefix: that of a call or a radio must not move our own mouth.
	speaker.name = ("LKLine_" if on_line else "LKAudio_") + key
	body.add_child(speaker)
	if on_line:
		var line := SoundPath.new()
		line.carried = false
		speaker.hear_as(line)
	bridge["player"] = speaker
	bridge["probed_ms"] = 0  # before the others: it starts as a voice in the open
	return true


## The voice looked at the longest ago is asked its way through the world again (VoiceAcoustics: rays, so
## from the physics step), one per step.
func _physics_process(_delta: float) -> void:
	var due: Dictionary = {}
	for bridge: Dictionary in _audio_bridges.values():
		if not _lines.has(bridge["participant_id"]) and is_instance_valid(bridge["player"]) \
				and bridge["player"].is_inside_tree() and (due.is_empty() or bridge["probed_ms"] < due["probed_ms"]):
			due = bridge
	var now: int = Time.get_ticks_msec()
	var camera: Camera3D = get_viewport().get_camera_3d()
	if due.is_empty() or camera == null or now - int(due["probed_ms"]) < ACOUSTICS_INTERVAL_S * 1000.0:
		return
	due["probed_ms"] = now
	var speaker: VoiceSpeaker = due["player"]
	speaker.reach_as(VoiceReach.of(speaker.get_parent()))
	speaker.position.y = VoiceAcoustics.mouth_height(speaker.get_parent())
	speaker.hear_as(VoiceAcoustics.probe(speaker.get_parent(), speaker.global_position, Player.of(camera),
			camera.global_position, speaker.on_air()))


## The body of the player behind [param participant_id], or null while it is not in our world.
func _find_player_node(participant_id: String) -> Node3D:
	var agent = NetworkOrchestrator.network_agent
	if agent == null or not ("players_list" in agent) or _forbidden.has(participant_id):
		return null
	var body = agent.players_list.get(participant_id, null)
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
		bridge["player"].receive(bridge["lk_stream"])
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
	var frames := PackedVector2Array()
	if available > 0:
		frames = _mic_capture.get_buffer(available)
	if not _sending(delta):
		VoiceMeter.own_level = 0.0
		_mic_pending.clear()  # let go of the key: what was not sent yet goes with it
		_mic.reset()
		ClientPerf.scope_end("livekit_mic", _mic_token)
		return  # nothing accumulated, and above all no capture_frame() -> we emit nothing at all
	if available > 0:
		# Someone holding the key wants to be heard whatever the noise; an open microphone does not.
		_mic_pending.append_array(_mic.feed(frames, SettingsManager.voice_mode() == SettingsManager.VOICE_OPEN_MIC))
		VoiceMeter.own_level = _mic.peak  # what moves our own face's mouth (FaceLife) and lights the HUD

	# Drain in fixed 10ms chunks (LiveKit/WebRTC requirement).
	while _mic_pending.size() >= _mic_chunk_samples:
		var chunk := _mic_pending.slice(0, _mic_chunk_samples)
		_mic_pending = _mic_pending.slice(_mic_chunk_samples)
		# capture_frame(data, sample_rate, num_channels, samples_per_channel)
		if _someone_near:
			_mic_source.capture_frame(chunk, _mic_sample_rate, MIC_CHANNELS, _mic_chunk_samples)
	ClientPerf.scope_end("livekit_mic", _mic_token)

func _on_data_received(data: PackedByteArray, participant: Object, _kind: int, topic: String) -> void:
	if topic == HERE_TOPIC and participant == null and link_state == LinkState.CONNECTED:
		push_warning("[livekit] Somebody is here that the room did not tell us of: joining again")
		_leave_and_rejoin()
	elif topic == VoiceRadio.TOPIC and data.size() <= VoiceRadio.WORD_MAX \
			and VoiceRadio.current().hear(_identity_of(participant), data.get_string_from_ascii()):
		_update_hearing(0.0)  # now: the first word is on its way


func _say_on_radio(word: String, to: PackedStringArray) -> void:
	if room == null or link_state != LinkState.CONNECTED or not may_speak:
		return
	var there := PackedStringArray()  # with nobody named it would go to the whole room
	for id: String in to:
		if _identity_by_participant.values().has(id):
			there.append(id)
	if not there.is_empty():
		room.get_local_participant().publish_data(word.to_ascii_buffer(), true, there, VoiceRadio.TOPIC)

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
	VoiceCall.current().hang_up()
	VoiceRadio.current().forget()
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
	_forbidden.clear()
	_subscribed.clear()
	_identity_by_participant.clear()

	# Leave the room. disconnect_from_room() is ASYNCHRONOUS (the extension does it on its own
	# thread), so we drop our reference right after and let it finish on its own.
	if room != null:
		if room.has_method("disconnect_from_room"):
			# Quitting waits until it has left (GameOrchestrator.voice_rooms_leaving).
			var leaving: LiveKitRoom = room
			GameOrchestrator.voice_rooms_leaving.append(leaving)
			leaving.disconnected.connect(func(_reason: String = "") -> void:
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
		_mic_capture.buffer_length = MIC_BUFFER_S
		var high_pass := AudioEffectHighPassFilter.new()
		high_pass.cutoff_hz = MIC_HIGH_PASS_HZ
		AudioServer.add_bus_effect(bus_idx, high_pass)
		AudioServer.add_bus_effect(bus_idx, _mic_capture)  # last: it hears what the others change

	# Use Godot's actual mix rate as our LiveKit source rate so we don't need to resample.
	_mic_sample_rate = int(AudioServer.get_mix_rate())
	_mic_chunk_samples = int(_mic_sample_rate / 100)  # 10ms
	_mic = VoiceMic.new(_mic_sample_rate)

	_mic_source = LiveKitAudioSource.create(_mic_sample_rate, MIC_CHANNELS, MIC_QUEUE_SIZE)
	if _mic_source == null:
		push_warning("[livekit] Failed to create LiveKitAudioSource")
		return

	_mic_track = LiveKitLocalAudioTrack.create("microphone", _mic_source)
	if _mic_track == null:
		push_warning("[livekit] Failed to create LiveKitLocalAudioTrack")
		return

	_mic_publication = room.get_local_participant().publish_track(_mic_track,
			{"source": LiveKitTrack.SOURCE_MICROPHONE})
	# print("[livekit] Microphone track published")
	# Honour a mute chosen before the room existed (HUD button, previous session).
	_apply_microphone_state()

## Local microphone on/off. Called by the HUD button through SettingsManager, and on publish.
func set_microphone_enabled(enabled: bool) -> void:
	_mic_enabled = enabled
	_apply_microphone_state()

func is_microphone_enabled() -> bool:
	return _mic_enabled


## Whether the microphone sends now: not muted, and in push-to-talk while its key is held, and
## RELEASE_TAIL_S more -- never while a text field has the keyboard (typing a V in the chat is no talking).
func _sending(delta: float) -> bool:
	var focus: Control = get_viewport().gui_get_focus_owner()
	var typing: bool = focus is LineEdit or focus is TextEdit
	var radio: int = VoiceRadio.NONE
	if _mic_enabled and may_speak and not typing:
		for i: int in VoiceRadio.RADIOS.size():
			if InputMap.has_action(VoiceRadio.RADIOS[i].key) and Input.is_action_pressed(VoiceRadio.RADIOS[i].key):
				radio = i
	_radio_key(delta, radio)
	if not _mic_enabled:
		_talk_tail_s = 0.0
		return false
	if SettingsManager.voice_mode() == SettingsManager.VOICE_OPEN_MIC or VoiceRadio.current().on_air():
		return true
	if typing:
		_talk_tail_s = 0.0
		return false
	if InputMap.has_action(PUSH_TO_TALK_ACTION) and Input.is_action_pressed(PUSH_TO_TALK_ACTION):
		_talk_tail_s = RELEASE_TAIL_S
		return true
	_talk_tail_s -= delta
	return _talk_tail_s > 0.0


## The key of a radio, held or not. The blip as it opens is the sign to speak: before it, the others were
## not listening yet.
func _radio_key(delta: float, held: int) -> void:
	var radio: VoiceRadio = VoiceRadio.current()
	var before: int = radio.held if radio.on_air() else VoiceRadio.NONE
	radio.tick(delta, held)
	if not radio.on_air() or radio.held == before:
		return
	_someone_near = true
	await get_tree().create_timer(RADIO_OPENS_S).timeout
	if not radio.on_air():
		return
	if _blip == null:
		_blip = AudioStreamPlayer.new()
		_blip.stream = RADIO_BLIP
		_blip.bus = &"SFX"
		_blip.volume_db = -12.0
		add_child(_blip)
	_blip.play()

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
