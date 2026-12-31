class_name TrafficRun
extends RefCounted

## A truck's round: where it is on its track at any time of the shared clock (Globals.reference_time), from nothing else. It
## leaves its stop, speeds up, slows down before each turn, comes back to its stop, waits, and again. The speeds are worked
## out once along the track, then a time is only looked up. It stops for nobody: that needs a word from the server (docs/
## CROWD_NEXT_STEPS.md, step 5). Pure, any thread.

## Its fastest (m/s: 30 km/h), and how hard it speeds up, brakes and turns (m/s2).
const SPEED_M_S := 8.3
const GAIN_M_S2 := 1.2
const BRAKE_M_S2 := 1.8
const ASIDE_M_S2 := 1.6
## How long it waits at its stop (s).
const WAIT_S := 20.0
## The front wheels follow the track's turn eased over this (m) each way: nobody turns a wheel at once.
const STEER_EASE_M := 1.4

var track: TrafficTrack = null
## One round (s), the wait included.
var period_s := 0.0
var _speeds := PackedFloat64Array()
var _times := PackedFloat64Array()


## The round of a closed [param on], whose start is the stop.
static func of(on: TrafficTrack, wait_s: float = WAIT_S) -> TrafficRun:
	var out := TrafficRun.new()
	out.track = on
	var n := on.cum.size()
	out._speeds.resize(n)
	for i in n:
		var turn := absf(on.turns[i])
		out._speeds[i] = minf(SPEED_M_S, sqrt(ASIDE_M_S2 / turn)) if turn > 0.0 else SPEED_M_S
	out._speeds[0] = 0.0
	out._speeds[n - 1] = 0.0
	for i in range(1, n):
		out._speeds[i] = minf(out._speeds[i], sqrt(out._speeds[i - 1] * out._speeds[i - 1] + 2.0 * GAIN_M_S2 * (on.cum[i] - on.cum[i - 1])))
	for i in range(n - 2, -1, -1):
		out._speeds[i] = minf(out._speeds[i], sqrt(out._speeds[i + 1] * out._speeds[i + 1] + 2.0 * BRAKE_M_S2 * (on.cum[i + 1] - on.cum[i])))
	out._times.append(0.0)
	for i in range(1, n):
		out._times.append(out._times[i - 1] + 2.0 * (on.cum[i] - on.cum[i - 1]) / maxf(out._speeds[i] + out._speeds[i - 1], 1e-6))
	out.period_s = out._times[n - 1] + wait_s
	return out


## `{ "s": metres along the track, "rear": Vector2, "way": Vector2, "speed": m/s, "turn": 1/m }` at [param time] (s, shared
## clock): the middle of its rear axle, where its nose looks, and the turn its front wheels show.
func at(time: float) -> Dictionary:
	var t := fposmod(time, period_s)
	var last := _times.size() - 1
	var s := track.length()
	var speed := 0.0
	if t < _times[last]:
		var k := clampi(_times.bsearch(t, false), 1, last)
		var span := _times[k] - _times[k - 1]
		var u := t - _times[k - 1]
		var gain := (_speeds[k] - _speeds[k - 1]) / span
		s = track.cum[k - 1] + _speeds[k - 1] * u + 0.5 * gain * u * u
		speed = _speeds[k - 1] + gain * u
	var on := track.at(s)
	var turn := 0.0
	for i in 5:
		turn += float(track.at(s + STEER_EASE_M * (i - 2) * 0.5)[2])
	return { "s": s, "rear": on[0], "way": on[1], "speed": speed, "turn": turn / 5.0 }
