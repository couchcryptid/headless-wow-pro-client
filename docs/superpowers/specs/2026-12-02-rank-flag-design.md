# `hwc run --rank` design

Date: 2026-12-02. Size: a small change.

## Intent

hwc models the WoW-Pro addon. Guide rank is a setting a player can change, and
it measurably alters the route: the addon shows or hides every `|RANK|` step by
it. A guide tester should be able to set it, so each rank's route can be played
and checked.

## Today

- The addon resolves a guide's rank in `WoWPro.GuideRank`
  (`WoWPro_Broker.lua:602-618`): per-guide, then per-guide-type, then the
  per-character default `WoWProCharDB.Rank[1]`, then the global
  `WoWProDB.profile.rank`, which defaults to 2 (`WoWPro.lua:345`). The in-game
  rank slider writes `WoWProCharDB.Rank[1]` (`WoWPro_Config.lua:2056`).
- hwc boots with `WoWProCharDB = { DebugLevel = 0 }` (`boot.lua`), so every run
  plays rank 2. `OnInitialize` only defaults a nil `Rank` table
  (`WoWPro.lua:527`), so a saved one survives.
- The run already records the rank: `Engine:rank()` → `RunLog.rank` → the
  report's "Guide rank: N" note (`findings/report.lua` `rank_note`).
- The Forever leveling guides carry 43 `|RANK|2|` steps, 37 `|RANK|3|` and one
  `|RANK|-3|` (shown at rank 3 only); none is rank 1. So rank 3 adds up to 38
  steps and rank 1 hides 43. (Across every flavor in `WoWPro_Leveling` the
  counts are 5,691 / 1,196 / 410 / 49; an earlier draft quoted those.) A step
  whose rank is above the setting is skipped; a negative rank shows only at
  exactly that rank (`WoWPro_Broker.lua:3594-3610`).

## Goals

- `hwc run --rank N` (N = 1, 2 or 3) plays the character at that guide rank.
- Without the flag, a run is byte-for-byte what it is today.
- A rank-1 or rank-3 run does not overwrite a rank-2 run's files.

## Non-goals

- No per-guide or per-guide-type rank.
- No playing all three ranks in one run.
- No generic `--set NAME=VALUE` for addon settings.

## Anti-goal

A new driver rule for rank. The addon decides which steps show; if this change
needs a rule in `driver/run.lua` or `driver/actions.lua`, stop and step up to a
full design.

## Approaches

1. **Seed the per-character rank (picked).** Set `WoWProCharDB.Rank = { [1] = N }`
   in the saved variables before `ADDON_LOADED`. It is the slot the in-game
   slider writes, it is a plain saved variable hwc already assigns, and it
   follows the `--enable-dungeons` path exactly.
2. **Write the global `WoWProDB.profile.rank`.** Rejected: AceDB builds that
   table during init, so hwc would have to reach into it after the addon starts
   rather than seed a saved variable before.
3. **Filter `|RANK|` steps in the driver.** Rejected: it re-implements the
   addon's rule in hwc, which is the anti-goal.

## Design

- **CLI** (`cli/run.lua`): option `{ name = "rank", metavar = "N", validate =
  valid_rank, default_text = "2" }`. `valid_rank` accepts the whole numbers 1 to
  3 and returns the number; anything else is the usage error
  `--rank needs 1, 2 or 3`. Add it to `usage` and a note. Pass `rank =
  opts.rank` to `config.load`.
- **Config** (`config.lua`): `rank`, nil or a whole number 1 to 3; anything else
  is an error, as `starting_level` is checked. nil keeps the addon's default.
- **Boot** (`boot.lua`): when `cfg.rank` is set, the saved variables also carry
  `Rank = { [1] = cfg.rank }`. Otherwise unchanged. An explicit `--rank 2` seeds
  2, which plays the same route as the default.
- **Driver**: no change. `Engine:rank()` already reads the resolved rank.
- **File names** (`cli/run.lua`): a rank other than 2 adds `-R<N>` to the name,
  after the `-L<level>` part: `Dwarf-WARRIOR-L20-R3`. Rank 2, given or not,
  keeps the plain name. The default lives in one named constant beside the
  option.
- **Report**: no change. The existing "Guide rank: N" note shows the value.
- **Docs**: README (`hwc run` options). The 2026-11-11 design's rank bullet, if
  it has one, gets a pointer to this document.

## Tests

- `spec/cli/run_spec.lua`: `--rank 3` reaches the config and names the output
  `...-R3`; `--rank 2` and no flag keep the plain name; `--rank 0`, `4`, `x` and
  `1.5` are usage errors.
- `spec/config_spec.lua`: accepts 1–3 and nil; rejects other values.
- `spec/integration/boot_spec.lua`: with `rank = 3`, `WoWPro.GuideRank` of a
  leveling guide returns 3 from "Toon"; without it, 2 from "Global".
- An integration run at rank 1 or 3 shows `RunLog.rank` at that value.

## Known consequences (accepted)

- Ranks 1 and 3 have never been played by hwc. Expect new findings from those
  routes; they are the point of the flag, not regressions.

## Addendum (2026-12-02): rank-hidden accepts

The final review found that `Driver:close` reported every accept the rank hid
as `never-shown-accept` (at rank 1 the `|RANK|2|` accepts; at rank 2, already on
`main`, the `|RANK|3|` ones). That is the setting working, not a guide defect.
The user chose to fix it on this branch, which lifts the anti-goal above for
this one rule.

- **Rule** (`driver/run.lua`): `run.hidden_by_rank(step_rank, rank)` mirrors
  NextStep (`WoWPro_Broker.lua:3594-3610`). An unshown accept it is true for goes
  to `RunLog.rank_skips` (`{ gid, file, line, qid, name, rank }`) and raises no
  signal. It is checked before the dungeon rule. Only accepts are covered, as
  only accepts raise `never-shown-accept`.
- **Report**: the header carries `rank_skipped` (distinct guide lines) and the
  rank note adds "The N accepts it hides aren't listed as findings."
- **Misranked follow-ons stay findings and name the cause**: an accept the rank
  doesn't hide whose unmet prerequisite's accept it does hide (Eastern Kingdom's
  "Vyrin's Revenge" 2/2 at rank 1: line 404 has no `RANK`, its prerequisite's
  accept on line 348 is `RANK|2`). `Driver:rank_hidden_prerequisite` looks the
  prerequisite (the id in the engine's "not met: N" reason) up in
  `RunLog.rank_skips`, this guide's and earlier guides', and sets
  `pre_rank = { rank, played, file, line }` on the signal. The finding's title
  ends "its prerequisite is hidden by the guide rank" and its sentence names the
  line, the `RANK` and the rank played.
- **When the cause is not named**: the prerequisite quest was taken since (a
  later accept gave it), or the engine reports no rank.
- **Known limits** (from the pre-push review, not fixed here):
  - A `PRE|a^b|` follow-on never gets the cause: the addon's reason for that form
    ("None of possible prereqs was met.", `WoWPro_Broker.lua:2276`) names no id.
  - Only the first QID of a rank-hidden accept is recorded, so a multi-QID
    accept whose second id is the prerequisite is not matched.
  - If the prerequisite has a second accept that is hidden for another reason,
    the title still blames the rank while `caused_by` points at that accept.
  - A prerequisite `accept-refused` whose prerequisite is rank-hidden names no
    rank and has no parent finding.
  - A `|DUNGEON|` accept the rank also hides counts as a rank skip, not a
    dungeon skip (the addon checks dungeon first, `WoWPro_Broker.lua:2585`).
- **Effect on default runs**: rank-2 runs lose the `never-shown-accept` findings
  for `|RANK|3|` accepts (Elwynn's "The Big Picture").

## Left to the builder

- Where the rank note in the CLI help sits, and its wording.
