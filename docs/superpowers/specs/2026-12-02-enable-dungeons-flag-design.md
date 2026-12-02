# `hwc run --enable-dungeons` design

Date: 2026-12-02. Size: a small change. It is step 1 of two; step 2 (simulated
dungeon runs) gets its own design after this lands.

## Intent

hwc models the WoW-Pro addon. "Skip Dungeon Quests" is a setting a player can
change, so a run should be able to change it too. The setting can also change
routing: where a dungeon quest stands alone in a guide, the path through the
guide differs with dungeons on or off, and hwc should be able to show both.

## Today

- WoW-Pro saves the setting as `WoWProCharDB.EnableDungeons`, default `true`
  (`WoWPro.lua:559`). Despite the name, `true` means *skip*: the options panel
  labels it "Skip Dungeon Quests", and while it is on the engine completes every
  `|DUNGEON|` accept unshown (`WoWPro_Broker.lua:2585`).
- hwc boots with `WoWProCharDB = { DebugLevel = 0 }` (`boot.lua:210`), so every
  run uses that default. The skipped accepts are run info
  (`RunLog.skip_dungeons`, `RunLog.dungeon_skips`), not findings.
- The 2026-11-11 design left out a dungeon flag, dungeon runs and instance XP.
  This design adds the flag only.

## Goals

- `hwc run --enable-dungeons` plays the character with dungeon quests on.
- Without the flag, a run is byte-for-byte what it is today.
- The report says which way the setting was.

## Non-goals

- No dungeon run, group or instance XP. That is step 2.
- No generic `--set NAME=VALUE` for addon settings.
- No flags for the addon's other toggles (rares, treasures).

## Anti-goal

A new driver rule for dungeon steps. If this change needs one in
`driver/run.lua` or `driver/actions.lua`, stop and step up to a full design.

## Approaches

1. **Flip the setting only (picked).** The flag sets
   `WoWProCharDB.EnableDungeons = false` before the addon loads. The driver plays
   whatever the addon then shows, like any other step. Picked because it models
   exactly the setting the user can change and adds no driver behaviour.
2. **Flip the setting, never enter a dungeon.** Tagged completes and kills are
   left undone. Rejected: a new driver rule in the two entropy hot spots, and it
   only catches steps the guide tagged.
3. **Simulate the dungeon run.** Five-person clear, split elite XP, all of the
   dungeon's quests in one visit. Deferred to step 2, built on top of 1.

## Design

- **CLI** (`cli/run.lua`): a boolean option `{ name = "enable-dungeons", flag =
  true }`. Help text names the inversion: it turns off WoW-Pro's "Skip Dungeon
  Quests" (saved as `EnableDungeons`). Add it to `usage` and a note.
- **Config** (`config.lua`): `enable_dungeons`, a boolean or nil; anything else
  is an error, as `starting_level` is checked today.
- **Boot** (`boot.lua`): when `cfg.enable_dungeons` is true, the saved variables
  are `{ DebugLevel = 0, EnableDungeons = false }`. Otherwise unchanged, so the
  addon's own `OnInitialize` still applies its default.
- **Driver**: no change. `Engine:skip_dungeons()` already reads the setting, and
  `RunLog.skip_dungeons` already records it; with the flag it reads `false` and
  `dungeon_skips` stays empty.
- **Report** (`findings/report.lua` `dungeons_note`): with skip off, the note
  says dungeon quests are on (`--enable-dungeons`) and that hwc plays their
  steps like any other, with no dungeon run and no instance XP. The existing
  "dungeon runs and instance XP" gap line stays. If the web report renders the
  note from fields instead of this text, update it and commit the rebuilt
  `report.html`.
- **Docs**: README (the `hwc run` options and the Dungeons row), the wiki page
  that covers run options, and the 2026-11-11 design's Dungeons bullet gets a
  pointer to this document.

## Known consequences (accepted)

- Leveling guides mostly accept dungeon quests and never follow through (53 of
  the 70 tagged lines in the Forever guides are accepts). Those quests stay in
  the log to the end of the run and may appear in the carried-over note.
- `40_44_Riverglades` has a tagged Krol'dok Stronghold block (completes, a kill,
  turn-ins). The character plays it as ordinary steps and is paid the quest XP
  without a dungeon run. Step 2 corrects this.
- New findings may appear in dungeons-on runs (for example a dungeon accept the
  catalog says is unavailable). They are real output, not something to suppress.

## Tests (red first)

- `args`/`run` spec: the flag parses, shows in help, and reaches the config.
- `config` spec: a non-boolean `enable_dungeons` is refused.
- Boot/engine spec: with the flag, `Engine:skip_dungeons()` is `false`; without
  it, `true`.
- Driver spec on a guide with a `DUNGEON` accept: without the flag the accept is
  in `dungeon_skips`; with it the accept is shown and taken and `dungeon_skips`
  is empty.
- `report` spec: the note text for skip off.

## Left to the builder

- Exact help and note wording.
- Whether the driver spec uses a fixture guide or a real Forever guide.
- Which wiki page holds the run options.

## Calls made by Claude (not decided by the user)

- The flag name stays `--enable-dungeons` although it sets WoW-Pro's
  `EnableDungeons` to `false`; the name matches what a player means.
- The flag is a plain switch with no `--no-enable-dungeons` form.
- Output file names are unchanged: the stem is a hash of the findings, so a
  dungeons-on run does not overwrite a dungeons-off one unless their findings
  are identical.
