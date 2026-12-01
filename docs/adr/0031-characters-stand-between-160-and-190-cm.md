# 0031. Keep every character between 1.60 m and 1.90 m tall

- **Status:** Accepted
- **Date:** 2026-12-01 · **Recorded:** 2026-12-01 · **Updated:** —
- **Deciders:** the team (relayed by WarpZone, 2026-12-01)
- **Evidence:** team decision, no commit yet. When recorded, the character creator allowed 1.57 m to 1.92 m
  (`MIN_STATURE` 0.9 and `MAX_STATURE` 1.1 of a 1.75 m base body)

## Context

The character creator lets each player choose a height. Level design, vehicles, seats and props are built around
a human body: a door, a ceiling, a counter, a cab or a crawl passage is sized against the people who use it.
Without a fixed range, every built volume has to be checked against a body nobody can name.

## Decision

- A character stands between **1.60 m and 1.90 m**, whatever the creator's sliders are set to.
- Anything dimensioned for a person is dimensioned for that range, and for nothing outside it.

## Consequences

- Where a player is meant to walk, the tallest character (1.90 m) passes; what a player is meant to reach, read
  or sit at works for the shortest (1.60 m).
- The creator's height slider is narrowed to the range in its own pull request (`MIN_HEIGHT_M` and
  `MAX_HEIGHT_M` of `HumanMacros`). A look saved before keeps its slider value and is rebuilt inside the
  range: the shortest gains 2.5 cm, the tallest loses 2.5 cm.
- The player's collision capsule is one size for everyone (1.8 m): this ADR does not change it.
- A change must not add a body option (a morph, a scale, a species) that takes a character out of the range
  without a new ADR.

## Rejected alternatives

None was recorded with the decision.

## In the code

- `scenes/player/player.tscn`: the player's collision capsule (1.8 m)
- The creator's height range lives in `HumanMacros` (the human character's macros), which is on develop and
  not on this branch yet.

## Enforced by

The height test of `HumanMacros` (test_human_macros.gd), which arrives with the pull request above.
