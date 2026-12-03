# 0032. Build and judge level design at a vertical field of view of 75

- **Status:** Accepted
- **Date:** 2026-12-03 · **Recorded:** 2026-12-03 · **Updated:** —
- **Deciders:** the team (Discord, 2026-12-03: raised by The_Moye, discussed with WarpZone and ddurieux)
- **Evidence:** team decision. A first reference of "90" (2026-12-01) was given without saying which angle:
  the setting is the camera's VERTICAL angle, so 90 was about 121 degrees across on a 16:9 screen and 135 on a
  21:9 one, and the sides of the picture stretched. When recorded, the game's default was 100 (about 129
  across on 16:9)

## Context

How large a room, a corridor or a distance feels depends on the camera's field of view: the same volume reads
tighter at a narrow one and deeper at a wide one. Players choose theirs in Settings > Graphics, so level
designers need one reference to build at and to judge a space by, or two people disagree about the same room
without knowing why.

A field of view is an angle, and "90" says nothing until it says across what. Godot's cameras read theirs
VERTICALLY (`Camera3D.fov` with the default `keep_aspect`, KEEP_HEIGHT): every screen shows the same height of
the scene and a wider screen shows more on its sides. Most games quote the horizontal angle instead, which
is where the first "90" came from.

## Decision

- Level design is built at a **vertical field of view of 75**, the value of the Field of View setting (the
  camera's `fov`). It is the engine's own default: about **107 degrees across on a 16:9 screen, 123 on a
  21:9 one**.
- The feel of a space in game (scale, distances, readability) is judged at 75 too. A remark made at another
  value is checked again at 75 before the space is changed.
- 75 is the default of the setting, so a new player sees the game as it was built.
- The tools show the same lens: the Asset TurnTable looks at an asset through it, and the editor's 3D view
  starts on it (a project-level editor override), so nobody sizes a thing through another one without
  meaning to.
- A field of view is always written with its axis: "75 vertical", never a bare number.

## Consequences

- The default moves from 100 to 75 in its own pull request (`DEFAULT_FOV` of `SettingsManager`; the player's
  camera then carries the engine's default). A player who already has a saved value keeps it: whoever played
  before the change has to set 75 by hand.
- Players keep their own choice of field of view: a space validated at 75 will read a little tighter or wider
  for them, and that is accepted.
- What was judged at the old values (100, or the "90" of the first reference) was seen through a much wider
  lens: it reads tighter at 75 and is worth another look.
- A change must not tune a space for another field of view, nor make a tool for level designers force a
  different one.
- The asset library's thumbnails keep their own long lens (35): they are pictures of a shape, not a view of
  the game.

## Rejected alternatives

- **90 vertical**, the first reference as the setting read it: too wide, the sides of the picture stretch
  (121 degrees across on 16:9).
- **90 horizontal** (about 59 vertical on 16:9): the usual reading of "90", not retained; the engine's
  default was preferred, which every Godot user already knows.
- **Another projection (Panini)** to see wide without the stretch: an idea of The_Moye's, kept for later —
  the engine has none built in, it is a full-screen pass with its own cost.

## In the code

- `scenes/globals/settings_manager.gd`: the field of view setting and its default
- `scenes/player/player.tscn`: the player's camera (the engine's default)
- `addons/dyingstar/turntable/turntable_stage.gd`: the TurnTable's lens
- `project.godot`: the editor's 3D view, in its `[editor_overrides]`

## Enforced by

The default field of view test of the graphics settings page (test_graphical_settings_page.gd) and the
TurnTable's (test_turntable_stage.gd), which arrive with the pull request above.
