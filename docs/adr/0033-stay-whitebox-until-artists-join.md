# 0033. Stay whitebox until artists join, with Satisfactory's art direction in mind

- **Status:** Accepted
- **Date:** 2026-12-01 · **Recorded:** 2026-12-01 · **Updated:** —
- **Deciders:** the team (relayed by WarpZone, 2026-12-01)
- **Evidence:** team decision. The same reference was already retained for StarGrotte on 2026-10-15
  (`assets_blender/stargrot/README.md`, on develop)

## Context

The team has no artists today: the people building the world are programmers and level designers. Final art
made without someone to own the art direction gets redone once that person arrives, and it hides the questions
that can be settled now: layout, scale, readability, gameplay.

## Decision

- As long as the team has no artists, what is built stays **whitebox**: volumes, proportions and gameplay, with
  no final art pass.
- Whitebox work is made with the target in mind: the art direction of **Satisfactory**, stylised, with large
  readable shapes rather than small detail.

## Consequences

- Time goes to layout, scale and gameplay; a pull request is not held back because a whitebox looks like one.
- Satisfactory is a reference for the look, never a source: nothing is extracted or copied from that game.
- This ADR does not remove art that is already in the game.
- It ends when artists join: the art direction is then theirs to state, in a new ADR that supersedes this one.
- A change must not start a final art pass on environments or structures before that.

## Rejected alternatives

None was recorded with the decision.

## In the code

Nothing on this branch yet: the level designers' sandbox and its whitebox material are on develop.

## Enforced by

Nothing yet.
