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
paint keeps its scars. A wheel put down on its hub is bolted back on.

## Admin and debug tools

- Settings ▸ Debug ▸ damage: dent rings and zone health over each damaged body.
- Alt+T ▸ Admin: the Charpy hammer (key 3: click = a blow on the aimed body, wheel = km/h, Shift+wheel = shape),
  repair the nearest vehicle or object, sandblast the nearest vehicle or object (+10 %).
- `test/charpy/crash_test.tscn`: the crash-test bench (wall, ramp, launcher, measurement log).
