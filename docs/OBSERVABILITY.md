# Observability of the game (client and dedicated server)

Logs, metrics and traces leave the game over OTLP/gRPC to the cluster's Alloy receiver (see `kubernetes/OBSERVABILITY.md` for what
happens next). One rule above all the others: **observability must never cost the game anything it can feel.**

## How that rule is kept

| | Off (the default) | On |
|---|---|---|
| Work | none: nothing is built, no socket is open, every `Obs` call returns at once | per frame: one float appended to a buffer and one comparison. Everything else once per window (5 s client, 10 s server) |
| Logs | none | a bounded queue (2048); a full queue **drops** the line and counts it (`dropped_logs`); a worker thread formats and sends |
| Metrics | none | aggregated in memory, sent in a batch every 15 s by the SDK's own thread (delta temporality) |
| Traces | none | sampled (`traceSampleRatio`, 0.1 by default): an unsampled span is one failed `StartActivity` |
| Network | none | a few KiB/s at most for the basic tier |

Never put a high-cardinality value in a **label**: one value per machine, session or player is one new series for each of them.

## Client

Switched **while the game runs**: *Settings > Debug > Send diagnostics* (and *Detailed diagnostics* for every printed line).
`[observability] enabled=true` in `client.ini` only decides the state at boot. It needs `collectorHost` in `client.ini`.

```ini
[observability]
enabled=true
collectorHost="http://otlp.dyingstar.local"   ; gRPC, through Traefik
environnement="dev"
level="information"
traceSampleRatio=1.0                           ; keep every trace locally (players: 0.1)
```

What is sent (`tools/observability/`):

- **A machine report**, once: one log event `client.machine` with the exact GPU, driver, CPU, RAM, screens and settings.
- **Resource attributes** (they become labels): `build.version`, `os.name`, `gpu.vendor`, `gpu.tier`, `gpu.integrated`,
  `render.method`, `ram.class`, `cpu.class`, `screen.class`. **Bounded classes only.** `test/unit/test_obs_cardinality.gd` guards it.
- **Window metrics** (`ClientTelemetry`, `dyingstar.client.*`): frame time p50/p95/p99/max, fps, hitches, VRAM, memory, nodes,
  orphans, draw calls, physics load, all labelled with the game `state`; `state_changes` (CONNEXION_ERROR rate), `loading_seconds`,
  `auth_seconds`, `connect_seconds`; and the link to Horizon: `rtt_ms` (QUIC's smoothed round trip), `net_in_kbps` / `net_out_kbps`, and
  `net_dropped{reason}` (the frames the link dropped). They come from `HorizonLink.get_rtt_ms()` / `get_stats()`: atomic counters read in Rust, once per window.
- **Spans**: `client.auth_token`, `client.service_call` (every call to a service, from `HttpClient`), `client.horizon_connect` (result, close kind and code), `client.loading`, `client.scene_load`.
  The two HTTP spans put their W3C `traceparent` in the request header, so that Traefik and Keycloak record theirs under it (see `kubernetes/OBSERVABILITY.md`); `dyingstar.client.service_seconds{service,result}` is the same call as a latency metric (a fixed list of services).
- **Logs**: basic tier = stderr and the engine's errors and warnings (max 20/s, with file, line and function); detailed tier = every print.
- **The account id** (`player.id`, the Keycloak `sub`) on **logs and spans only**, never on a metric or a resource attribute. No name,
  no path, no command line (it carries the token). The switch's label says so.

## Dedicated server

The bridge never forwards the server's prints (it would cost tick time). It exports **metrics and traces only**, and only when
`DS_OBS_COLLECTOR` is set (`server.ini` is ignored on purpose: it ships `enabled=true` with a localhost collector).

- `ServerPerf` (`dyingstar.server.*`): frame p50/p95/p99/max and physics step as histograms; TPS, fps, nodes, orphans, memory,
  physics bodies / pairs / islands as gauges; hitches as a counter. `service.instance.id` is the pod name.
- `Server.create_player` is a `server.player_spawn` span and the `player_spawn_seconds` histogram, both tagged `is_npc` so NPCs do not hide
  what humans cost.
- Without a collector, `ServerPerf` prints one `[ServerPerf] {json}` line per window instead.

## Adding a metric or a span

1. Create the metric in `ClientTelemetry._ready` (or `ServerPerf._ready`), record it once per window, never per frame.
2. Add a bucket `AddView` for it in `OpenTelemetryManager.cs`: the SDK's defaults (0 to 10000) are made for request latencies.
3. A label may only take a **small, fixed set of values**. If in doubt, put it in the log event, not in a label.
4. A span costs nothing when the export is off; give it a few attributes, not the payload.

## Known limits

- The first value of a counter series cannot be counted by Prometheus' `increase`: the very first failure of each cause is lost.
- `ClientPerf` (`debug_perf`) is the deep, local-only profiler; telemetry is its cheap, always-allowed sibling.
- The C# and GDScript here were written without a .NET SDK or a Godot runtime in reach: build and run the tests before trusting a change.
