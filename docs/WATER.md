# Water that carries, pushes and drowns

What is in the water of a planet (its sea, its rivers) floats, drifts, slams, fills and sinks, the same on the server and on every
screen. This page says who does what; the numbers are in the code.

## One water for everyone

- `PlanetWater.of(node)` is the water of the planet a node is on. `look(at)` says where the water is there (`Place`: its level, depth,
  current, whether it is a river, its sea), `wave_at(place, at)` how high the wave is there now and how the water moves in it.
- The sea's state is a pure function of the stretch of sea and of the shared clock (`SeaState`, 20 s slots): the server, which draws
  nothing, and each client, which draws it, have the same waves without a byte sent. `SeaWaveDriver` draws that very state.
- The waves are the drawn ones (Gerstner), in C# for the physics (`SeaSwell`), and die with depth and near the shore as they do on screen.
- Where a river's bed runs under the sea's level, the river still holds what floats as long as its water stands over the sea.

## What floats

- `WaterFloat`, one per body, where its physics runs. `update` from its physics frame, `push` from its `_integrate_forces`.
- `FloatHull` reads a hull once per model: its cells (what it takes the place of), its skin (what the water slams on), its rooms (what fills).
- `FloatSim` each tick: the lift of the cells under the waves, the drag and the slam on the skin, the waves it sends
  away as it heaves and rolls (what keeps a hull from swinging ever wider), the water that comes in by the holes, its
  weight and its slosh. A hull that fills goes down by the end that is hit.
- Vehicles have theirs (`Vehicle._water`). Props awake on the server get one from `PropSync` (`WaterProp`): away from any water it costs a
  look at the planet every second and a half. On the waves a prop does not sleep: it would stay hung in the air.
- Clients simulate nothing: they glide between the poses told by the server.

## Who swims

- `Swimmer` (server): one wades, loses one's footing, floats with the chin just out, swims at 1.4 m/s (2.2 hard), dives where one looks,
  and always comes back up. As heavy as the water, one is moved by all that moves it: that is what keeps the head out in short waves.
  `Player.swimming` (0, 1 still, 2 swimming) is replicated for the clips.
- `CharacterAnimator._swim` puts the swimming clips at the waterline.

## What one sees

- `UnderwaterView`, on the camera: while the eye is in the water, `underwater.gdshader` puts the water between it and the rest (what it takes of
  each colour, what it lights itself, sunbeams, the light the waves focus), and `sea_underside.gdshader` draws the sea from below: the sky in a
  circle, a mirror past it. Out of the water: one test a frame.
- `BodySplash` (client) tells `WaterSplashes`, one spray per planet, what a moving body throws up. `WaterSpray` is that spray, the crash's too.

## A ship that comes down in the sea

- `NovaCrashSea`: the fall is worked out once, ahead, from the seed and the moment (`FloatReel`), then played: skips, plates that buckle
  (Charpy's own cage), engines torn off, spray, foam, water coming aboard, the wreck afloat then sinking.
- One can stand on the wreck: it is a moving floor for the server (`take_along` tells it how fast it goes and turns).
