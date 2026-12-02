# Run chosen guide files: each `--include` names one guide, played in order

## Problem

`hwc run` reaches a guide only by walking the race's chain from its start guide
(`GuideNextGuide` links) and jumping over excluded guides. A guide no chain
links to, or one on another race's chain, can't be played at all:
`--exclude "*" --include "*Riverglades*"` exits 2 with "reaches no included
guide", because nothing links to `ClassicRiverglades4044`. Testing a guide by
itself needs a way to play exactly that file, wherever it sits.

## Scope (this change)

- No `--include`: unchanged. The run plays the race's chain; `--exclude` on its
  own jumps over the guides it matches, as today.
- `--include` given (repeatable): the run plays the guides the flags name, one
  guide file per flag, in the order given, and nothing else.
  - Each listed guide is clicked in the guide list (`WoWPro:LoadGuide`), as a
    player would, whether or not the race's chain reaches it. When a listed
    guide ends and the addon itself switches to the next listed guide (its
    `GuideNextGuide` link), the run keeps that switch instead of clicking.
  - After the last listed guide ends, the run stops (`no-next-guide`). It
    doesn't follow links past the list.
  - The addon switching away from a listed guide before it's done (e.g. a `J`
    step) is a `stuck` `left-listed-guide` finding; the guide closes as
    unfinished and the run goes on to the next listed guide.
  - A click that doesn't load the guide is a `stuck` `load-guide-failed`
    finding and stops the run. The findings are written even when no guide
    played (no "reaches no included guide" usage error in this mode).
  - Level: the first guide is raised to its `startlevel` through the simulated
    XP path, unless `--starting-level` is given (then the character enters at
    exactly that level). Later guides keep the level earned, so a gap between
    guides shows in the level findings.
- At most one `--exclude`. It may match many files (`"*"`); with an include it
  has nothing left to remove.

Why a list and not a single guide: a guide tester plays the prior guide first
so the target starts with a realistic quest log and level (fewer prerequisite
findings that are only noise), plays target + next to check the handoff, and
rehearses a chain order (prior -> new -> next) before editing
`GuideNextGuide` links. None of these needs links followed past the list.

Out of scope for now: ranges ("A through C"), starting partway into a guide,
guides the addon doesn't load, moving the character to the guide's zone first.

## Usage errors (exit 2)

| Case | Message |
|---|---|
| `--exclude` given twice | `--exclude can be given once` |
| An `--include` matches more than one file | `--include "P" matches N guide files: a.lua, b.lua; name one file` |
| An `--include` matches no file | unchanged: `--include "P" matches no guide` |
| Two `--include`s name the same guide | `--include "P" names GID again; list each guide once` |
| The file registers only guides for the other faction | `--include "P" is a Horde guide; a Dwarf is Alliance` |
| The file registers more than one guide for the faction | `--include "P" registers several guides (A, B); hwc plays one` |

A guide's faction is `RegisterGuide`'s fifth argument; `Neutral` or absent
plays for either faction (the engine's own rule, `WoWPro_GuideRegistry.lua`).

## Output

- The run log records each click in `clicks` (gids, in order). No jump is recorded.
- The stem keeps `-filtered`; the header keeps `filters` and `played`.
  `unreached` lists the listed guides the run never played (a click that
  failed stops the run, so later ones too), in `--include` order.
- Breaking: `--include` no longer combines with `--exclude` by last-match-wins,
  and an `--include` matching several files is an error.
