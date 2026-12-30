# The sea of a planet

A planet whose map has a real shoreline (Tarsis 4: the coast at 0 m, a sea floor that goes down) draws a **level sea**: a surface at
one altitude laid over the terrain. The shore is where the drawn ground passes under it. This page says how the pieces fit; the
numbers and their sources are beside them in the code. What floats, swims and sinks in it is in [WATER.md](WATER.md).

## Surface

- **Switch:** `PlanetData.sea_surface` (group "Water"), off by default. A body that leaves it off builds the same meshes and keeps the
  same chunk cache key, byte for byte. It has nothing to do with `has_ocean` (the old water sphere).
- **Level:** `PlanetData.sea_level()`: `water_level`, or Nova's `body/sea_level_m` for the session.
- **Geometry** (`PlanetChunk.add_sea_surface`): the chunk's own grid at the sea's level, where a corner of a quad is under water or
  less than `sea_shore_band_m` above it. Per vertex: the depth (`UV.x`, and `UV.y` on the parent's shape for the LOD fade) and the
  depth's gradient (`CUSTOM1`). Same stitching and same fade as the ground. `SEA_BAKE_VERSION` and the level are in the cache key.
- **Its own node** (`PlanetSea.split_from`): no shadow, its own material, the chunk's instance uniforms copied onto it.
- **Near and far:** past `body/sea_far_distance_m` a chunk takes the far material, always the opaque one.

## Optics

`sea_common.gdshaderinc` is the water itself, whatever draws it: exact Fresnel (n = 1.333), absorption per channel along the refracted
paths, the water's own colour, the sun's glint by the slopes of the wind (Cox and Munk), the atmosphere's own sky mirrored
(`SeaSkyLut`, blurred by the slopes). The air between the eye and the water comes from the aerial pass
(`AtmosphereRenderer.share_aerial`, `aerial_lut.gdshaderinc`). Three ways to draw it:

| | Material | What it does |
|---|---|---|
| A | `sea_refraction` | The near sea. Reads the ground already drawn and its depth: the bed seen through the water, bent by the ripples. |
| B | `sea_coverage` | No screen read (Compatibility renderer): the ground tints itself under the water (`sea_bed_optics`), the sea adds its reflection. |
| C | `sea_surface` | Opaque. The far sea of every technique, and the near one of a body that names no other. |

## Waves

- **One sea state** (`SeaWaves`, `SeaState`): a JONSWAP spectrum from the wind over the camera's stretch of sea, the same seed everywhere.
  Its time is the shared clock (`Globals.reference_time`), its waves are whole numbers of turns over the 8,192 m the shaders wrap
  positions at: the same sea on every machine, on the processor (doubles) and on the graphics card (floats).
- **Techniques** (`body/sea_waves`): Gerstner waves, a precomputed FFT (`SeaFftNative`), an FFT on the graphics card (`SeaGpuFft`), or the
  waves summed once a frame into a sheet every pixel then reads (`SeaSheet`). Each falls back on Gerstner where it cannot run.
- **Near mesh** (`SeaNearPatch`): nested square rings that follow the camera and carry the displaced waves; the chunks' sea gives way to it.
  A small map of the depth round the camera keeps every wave under the height it breaks at.
- **What a mesh or a pixel no longer holds is not drawn**: its slopes go to the glint's roughness, its foam to a mean. The brightness is
  the same from 2 m to orbit.
- **Foam**: where the drawn waves fold, the share of the sea Monahan's law gives for the wind, at Koepke's albedo.

## Shore

- **Shallow water** (`body/sea_shallow_waves`): each wave is slowed, shortened and limited by the depth.
- **Shore waves** (`body/sea_shore`, `sea_shore.gdshaderinc`): the bores that come in along the distance to the shore. `SeaShore` is the
  processor's twin.
- **Swash** (`body/sea_swash`, technique A): the front runs up the beach and drains back. The ground (`terrain_biome`, `shore_swash`) works out
  the same front at the same place and time: wet sand, its film of water, the foam lines it leaves.
- **Wet band**: past the swash's reach, a ground's `ground/wet_*` settings darken and smooth it near the sea's level.

## Computed beach

The exported maps are too coarse for a beach. `ShoreProfile` (`PlanetData.shore_profile`, off by default) corrects the height within a
few hundred metres of the shoreline: a beach face, a berm, dunes behind it, and a bed that deepens as on a real sandy shore. It is a
pure function of the exported height and slope, applied in `PlanetData.sample_height_for_direction` and in its C# twin
(`TileFrameNative`), so the drawn ground, the collision and the scatter agree on the server and on every player's machine. Its
constants are in the chunk cache key (`beach_signature`). Chunks that hold the shoreline are drawn one level finer
(`shore_fine_mesh`), with the same collision. The surf over it is irregular (`body/sea_surf_irregular`): waves of uneven heights and
lengths, sand stirred up behind each break.

## Settings

Every `body/sea_*` setting is in Nova's body panel (`NovaSchema`) with its unit and its effect. All are live except the level and the
beach profile, which are baked into the terrain.

## Limits

One level for the whole body. No persistence of the foam from one wave to the next, but for what floats or falls into the water
(`sea_wake.gdshaderinc`).
