# DyingStar

**DyingStar** is an open-source space MMO made by its community, for its community: a full-scale star
system, planets you can land on, mining, transport, missions and an economy shared by every player.
The client and the game server are built with **Godot**; the backend is a set of services (Horizon,
economy, missions, social…) deployed on Kubernetes.

- 🌐 Website: <https://dyingstar-game.com>
- 📚 Developer documentation: <https://developer.dyingstar-game.com>
- 💬 Discord: <https://discord.gg/K4a2mwwBAM>

## Play

The game has been live as an **alpha** since December 2026. Install the
[launcher](https://github.com/DyingStar-game/launcher/releases/latest) (Windows and Linux), log in with
Discord and pick the **Universe** environment (or **Universe Testing** for upcoming features).
Details: <https://dyingstar-game.com/en/play>.

## Contribute

Everyone is welcome: developers, 3D artists, sound designers, writers, testers…

1. Join the [Discord](https://discord.gg/K4a2mwwBAM) and introduce yourself: each team has its leads and
   its channels.
2. Read the [developer documentation](https://developer.dyingstar-game.com): the project's vision (GVD,
   GCD, GDD), the guides for each team and the tools.
3. Ask your team's leads on Discord what is needed now, and how to hand in your work. Code changes go on a
   branch from `develop`, in a pull request against `develop`.

### Open the project

- **Engine**: Godot **4.8, our double-precision .NET build** (`4.8-ds1`), from the
  [Godot releases of the project](https://github.com/DyingStar-game/godotandaddons/releases). The stock
  Godot from godotengine.org is single precision and cannot open the planets correctly.
- **C#**: [.NET SDK 10](https://dotnet.microsoft.com/download), and the user environment variable
  `GODOT_SHARP_NUPKGS` set to the `GodotSharp/Tools/nupkgs` folder of that same Godot (the NuGet.org
  packages are single precision). Press **Build** in the editor after a pull that changes `.cs` files.
- **Planet data**: nothing to prepare. The terrain is streamed tile by tile from the tile service and
  cached on disk.
- **Backend**: to run the whole stack on your machine, follow the
  [kubernetes repository's quick start](https://github.com/DyingStar-game/kubernetes#quick-start).

### Rules for a change

The conventions every change follows are in [CLAUDE.md](CLAUDE.md) (tooltips on `@export`, credits for
each asset, no `.blend` in the repository…). In short:

- Lint GDScript with `gdlint` (rules in `gdlintrc`); unit tests are [GUT](https://github.com/bitwes/Gut),
  in `test/unit/`.
- Every text a player sees is a key of `tools/localization/localisation.csv`, with its English **and**
  French columns.
- Every model, sound or texture made by someone comes with its credit file.
- The use of AI for artistic creation is forbidden.

### Documentation in this repository

Feature notes for developers live in [`docs/`](docs/): [Nova (planet tech)](docs/NOVA.md),
[level design sandbox](docs/LEVEL_DESIGN.md), [damage and deformation (Charpy)](docs/CHARPY.md),
[weather](docs/WEATHER.md), [spaceships](docs/SPACESHIP.md), [creator role](docs/CREATOR.md),
[collision layers](docs/COLLISION_LAYERS.md), [observability](docs/OBSERVABILITY.md)…
The code organization is described on the
[developer documentation](https://developer.dyingstar-game.com/docs/creativeConcept/files_structure/).

## Controls

Default keys are given for a QWERTY keyboard; they follow the key's position, so on AZERTY `W A S D`
becomes `Z Q S D`. Every key can be changed in **Settings ▸ Controls**, and a gamepad is supported.

| Action | Key |
|---|---|
| Move | `W` `A` `S` `D` |
| Sprint (hold) | `Shift` |
| Crouch, or slide while sprinting | `C` |
| Jump; hold near a ledge while falling to grab it | `Space` |

## License

The code is under the [GNU AGPL v3](LICENSE); the assets are under their own licence,
[`assets/LICENSE`](assets/LICENSE).
