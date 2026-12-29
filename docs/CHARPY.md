# Charpy — damage and deformation

Charpy (after Georges Charpy and his impact test) makes the world's objects take blows and weather: dents, scraped
paint, cracked glass, failures, sand wear, and their repair. The server measures every blow in joules and keeps a
small damage **state**; every client redraws the same dents from it. Nothing is simulated per vertex on the server.

## How a blow travels

1. **CharpyWatch** (server, one per tree) watches the moving bodies registered with it (vehicles, crates) through
   **CharpyContacts** (C# twin `CharpyContactsNative`). A pair of bodies that lose kinetic energy opens one impact;
   the energy is the kinetic energy lost, shared between the two bodies in inverse proportion to their stiffness.
   A slow squeeze (a lift coming down) is measured by **CharpyCrush** (force × distance).
2. The share goes to the body's receiver: the `Vehicle` itself, or the **CharpyBody** of a prop.
3. **VehicleDamage** turns it into zone health and at most 16 dents (11 integers each), the `damage` key.
   **VehicleImpacts** records the blow as an event for its sound and sparks, the `impacts` key.
4. Clients read the keys: **CharpyDents** rebuilds a dented copy of the touched meshes (LODs kept), and adds the
   scrape and crack passes (`charpy_scrape.gdshader`, `charpy_cracks.gdshader`); **CharpySandView** draws the sand
   wear. The blow's sound comes from **CharpyImpactSounds**.

Materials: **CharpyMaterial** gives every library material six physical numbers from its family
(`mat_<family>_<what>`), refined by an optional `physical` block of its `material.json`.

## A body crushed by a hard blow

Under 5 kJ (10 km/h for a truck) a blow leaves a dent, as above. Past it the vehicle's body itself gives way:

1. **CharpyWatch** calls `charpy_struck` at the first tick of the contact, not once the blow is over.
2. **CharpyCrash** (server) looks at what stands in front of the body with rays, and has **CharpyFrameSim** (C#, a worker
   thread, 12 to 16 ms) work the blow out **once**, on a lattice of points over the body. Each sheet resists as its
   material says (**CharpyMaterial**), and what is hit gives way as its own says.
3. The shape found (**CharpyFrame**, whole millimetres, about 2 KB) goes into the `damage` key, version 5: it is
   replicated and saved with the rest. **No client works a crash out, it reads the shape.** `damage` has a channel of its
   own in `vehicle_def.json`, here and in horizonserver: Horizon sends a channel whole each time one of its keys changes,
   so beside the odometer the wreck waits up to a second, and beside the bumps its 2 KB go out with every one.
4. **VehicleFrame** moves what belongs to the body, with the same code on both sides: collisions (cut where the metal goes
   hollow), wheels, seats, lamps, doors. A door pulled too far leaves its hinges.
5. **CharpyMetal** (clients, worker threads) folds, creases and tears the drawn sheet; **VehicleScraps** throws the torn
   doors and the glass. Those are scenery of each client: nobody can pick them up.

Without the C# assembly, a hard blow leaves a dent as before.

A ship's crash (`scenes/planet/nova/nova_crash*.gd`) is a set piece, not a player's ship: its way is known from where it
touches down, so every blow is worked out during the approach (**CharpyReel**) and only played after. Nothing in the game
starts one yet: `test/charpy/ship_film.tscn` and `test/water/water_bench.tscn` do.

## Making a prop damageable

1. Add a `Node` named exactly `CharpyBody` with `scenes/common/charpy/charpy_body.gd` under the prop's root, beside
   its `PropSync`. Tune its exports in the Inspector (crush force, deepest dent, energy to no health, sand wear,
   blow sound thresholds). A body that does not move (a shipping container) takes its share of what hits it.
2. List `"damage"` and `"impacts"` in the prop's network definition, **in both repositories**:
   `items_def/<type>_def.json` here and `ds_genericprops/props/<type>_def.json` in horizonserver. Horizon drops an
   unlisted key in silence. `test_charpy_body` fails on a CharpyBody scene whose def misses one.
3. Its meshes are dented as they are; denser panels dent more smoothly.

## Sounds

One shared set, `scenes/common/charpy/charpy_impacts.tres`, by material family, each family's samples listed from
the softest to the hardest blow. A body's family is the one most of its meshes' materials say
(`SurfaceProbe.dominant_family`), or its `impact_family` export. A family with no samples plays the default, metal. Adding a
family is filling a slot of the resource in the Inspector.

## Weather

**CharpyWeathering** (server, every 10 s, real time, no time compression) wears what stands in the wind's sand:
the local saltation (**CharpySand**, Owen's flux over the ground's threshold) plus the dust the air carries
(`dust_tau`, a dust wall), less what a shelter holds back (`ShelterProbe`). Two hours of a clear full storm wear
the windward side out; one crossing of a dust wall's thick part takes about a third.

## Failures and repair

**VehicleFailures** decides discrete states from zone health: stuck doors, dead headlights, cracked then broken
glass, torn-off wheels (a `loose_wheel` prop), parts knocked out of their bays with their hatch, smoke, a wreck
that no longer starts. **VehicleRepair** and the repair wrench mend a zone up to 80 % and flatten its dents; the
paint keeps its scars. A wheel put down on its hub is bolted back on. The wrench mends a damageable prop too
(its one zone), and its readout says how many of a vehicle's parts are still to repair.

## Repair missions (ARES Infra)

The universe simulator turns real damage into missions (services `docs/adr/0022-infra-repairs.md`):

1. **Report.** A body whose worst zone falls under 60 % (`CharpyHealth`: a vehicle's wheels and doors left out) is
   noted by the game server at the blow (`InfraDamages.on_impact`) with the player who caused it (`CharpyBlame`:
   the driver of the damaged vehicle, else the driver of what hit it, else whoever set what hit it moving in the
   last 15 s). It is sent to the simulator within 5 s, then listed again every minute (`MissionHeartbeat`,
   `PUT /api/internal/damages`). A sleeping prop keeps its report: only a repair, a deletion or a long silence
   closes it.
2. **Mission.** The simulator offers it from the nearest village, paid by ARES (`manual` objective, `machineId` =
   the object's uuid, so the star map's "Locate" frames it). A vehicle is offered only once nobody has driven it
   for 10 minutes.
3. **Repair.** The wrench brings the body back to 80 %. If the repairer holds the mission, its objective is
   confirmed (`RepairMission.confirm`) and the mission service pays. If another player holds it, the mission is
   cancelled and that player is paid a compensation for the trip; the repairer is not paid.
4. **Fine.** The culprit pays what ARES actually paid (the reward or the compensation): what their wallet lacks
   lowers their standing. No culprit (weather, an admin's hammer): no fine.

A prop names itself in the missions by its `CharpyBody.repair_kind` (crate, pallet, container, pallet_transporter,
lamppost; `test_infra_damages` fails on a damageable prop scene without one). Parts to bring are for later: the
detachable parts left out of the health are the room kept for them.

## Admin and debug tools

- Settings ▸ Debug ▸ damage: dent rings and zone health over each damaged body.
- Alt+T ▸ Admin: the Charpy hammer (key 3: click = a blow on the aimed body, wheel = km/h, Shift+wheel = shape),
  repair the nearest vehicle or object, sandblast the nearest vehicle or object (+10 %).
- `test/charpy/crash_test.tscn`: the crash-test bench (wall, ramp, launcher, measurement log).
- `test/charpy/crash_film.tscn`: the same eight crashes of a truck, filmed; `crash_cost.tscn` times them;
  `ship_film.tscn`: a ship on flat ground, or in the trees (`SHIP_FOREST=1`).
