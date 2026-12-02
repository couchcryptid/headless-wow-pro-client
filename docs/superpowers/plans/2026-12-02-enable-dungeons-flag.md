# `hwc run --enable-dungeons` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `hwc run --enable-dungeons` plays the character with WoW-Pro's "Skip Dungeon Quests" setting turned off, and the report says so.

**Architecture:** The flag becomes `cfg.enable_dungeons`. Boot writes `EnableDungeons = false` into the saved variables it hands the addon; the addon does the rest. The driver is not touched: it already reads the setting (`Engine:skip_dungeons`) and records it (`RunLog.skip_dungeons`, `dungeon_skips`).

**Tech Stack:** Lua 5.1 on LuaJIT, busted (`~/.luarocks/bin/busted`), luacheck (`~/.luarocks/bin/luacheck .`).

**Spec:** `docs/superpowers/specs/2026-12-02-enable-dungeons-flag-design.md`

## Global Constraints

- WoW-Pro's `WoWProCharDB.EnableDungeons = true` means *skip* dungeon quests. `--enable-dungeons` sets it to `false`.
- Without the flag, a run is byte-for-byte what it is today: boot's saved variables stay `{ DebugLevel = 0 }`, and every existing spec passes unchanged except the one `dungeons_note` assertion Task 3 rewrites.
- No change to `src/hwc/driver/run.lua` or `src/hwc/driver/actions.lua`. If a task seems to need one, stop and report; that is a design change.
- No `--no-enable-dungeons` form, no generic `--set`, no flags for rares or treasures.
- Output file names are unchanged (no suffix like `-L20`).
- The report's gap line "dungeon runs and instance XP (spec §3)" stays.
- `web/report` is not changed: it renders `header.notes.dungeons` as text.
- Commits use Conventional Commits; the feature commit is `feat:`.
- The addon checkout is `../WoW-Pro-Guides`. Do not edit it.

## Review Focus

1. `--enable-dungeons=yes` (a value on a switch): refused with `--enable-dungeons takes no value`, exit 2. Test in Task 2.
2. `--enable-dungeons` given twice: the same as once. Test in Task 2.
3. Dungeons-on and dungeons-off runs of the same character on the same date: two different output stems, neither overwrites the other. Test in Task 2.
4. `config.load({ enable_dungeons = false })`: the same as leaving it out; boot's saved variables carry no `EnableDungeons` key. Tests in Task 1.
5. A dungeons-on run that reaches no `DUNGEON` accept: the note still says dungeon quests are on. Test in Task 3 (`skipped = 0`).

## File Structure

| File | Change |
|---|---|
| `src/hwc/config.lua` | `enable_dungeons` field, validated |
| `src/hwc/boot.lua` | saved variables carry `EnableDungeons = false` when set |
| `src/hwc/cli/run.lua` | the option, usage, note, and passing it to `config.load` |
| `src/hwc/findings/report.lua` | `dungeons_note` text for skip off |
| `spec/config_spec.lua`, `spec/integration/boot_spec.lua`, `spec/cli/run_spec.lua`, `spec/helpers/cli_run.lua`, `spec/findings/report_spec.lua`, `spec/integration/anchors_spec.lua` | tests |
| `README.md`, `docs/superpowers/specs/2026-11-11-headless-client-design.md`, `CLAUDE.md` | docs |

---

### Task 1: Config field and boot's saved variables

**Files:**
- Modify: `src/hwc/config.lua` (`M.load`, beside `starting_level`, about line 86)
- Modify: `src/hwc/boot.lua:210`
- Test: `spec/config_spec.lua`, `spec/integration/boot_spec.lua`

**Interfaces:**
- Produces: `config.load({ enable_dungeons = true })` returns a table with `enable_dungeons == true`. `false` and `nil` both return `enable_dungeons == nil`. `boot.run(cfg)` reads `cfg.enable_dungeons`.

- [ ] **Step 1: Write the failing config tests** in `spec/config_spec.lua`, after the starting-level tests:

```lua
it("has dungeon quests off by default and on only for true", function()
  assert.is_nil(config.load({}).enable_dungeons)
  assert.is_nil(config.load({ enable_dungeons = false }).enable_dungeons)
  assert.is_true(config.load({ enable_dungeons = true }).enable_dungeons)
end)

it("rejects an enable_dungeons that isn't a boolean", function()
  for _, v in ipairs({ "true", 1, 0, "" }) do
    assert.has_error(function() config.load({ enable_dungeons = v }) end,
      "hwc: enable_dungeons must be true or false: " .. tostring(v))
  end
end)
```

- [ ] **Step 2: Write the failing boot tests** in `spec/integration/boot_spec.lua`, inside `describe("boot", ...)`. Model the `cfg` on the existing "assigns WoWProCharDB only after WoWPro's files" test:

```lua
it("leaves Skip Dungeon Quests at the addon's default without enable_dungeons", function()
  local config = require("hwc.config")
  local cfg = config.load({ addon_path = ADDON, race = "Dwarf", class = "WARRIOR" })
  local saved
  cfg.on_phase = function(name, sb)
    if name == "after_saved_variables" then saved = rawget(sb.env, "WoWProCharDB").EnableDungeons end
  end
  local r = require("hwc.boot").run(cfg)
  assert.is_nil(saved) -- the addon's OnInitialize sets the default, not boot
  assert.is_true(r.sb.env.WoWProCharDB.EnableDungeons)
  assert.is_true(require("hwc.driver.engine").new(r):skip_dungeons())
end)

it("turns Skip Dungeon Quests off with enable_dungeons", function()
  local config = require("hwc.config")
  local cfg = config.load({ addon_path = ADDON, race = "Dwarf", class = "WARRIOR", enable_dungeons = true })
  local r = require("hwc.boot").run(cfg)
  assert.is_false(r.sb.env.WoWProCharDB.EnableDungeons)
  assert.is_false(require("hwc.driver.engine").new(r):skip_dungeons())
  assert.same({}, harness_errors(r))
end)
```

- [ ] **Step 3: Run them and see them fail**

Run: `~/.luarocks/bin/busted spec/config_spec.lua spec/integration/boot_spec.lua`
Expected: the two config tests fail (no error raised / `nil` not `true`); "turns Skip Dungeon Quests off" fails with `EnableDungeons` `true`. The "leaves ... default" test passes already; it pins today's behaviour.

- [ ] **Step 4: Implement**

  - `config.lua`: read `tbl.enable_dungeons`; if not `nil` and not a boolean, `error("hwc: enable_dungeons must be true or false: " .. tostring(v), 0)`. Return `enable_dungeons = v or nil` with a comment that `true` turns off WoW-Pro's Skip Dungeon Quests.
  - `boot.lua:210`: keep `env.WoWProCharDB = { DebugLevel = 0 }`, then when `cfg.enable_dungeons` set `env.WoWProCharDB.EnableDungeons = false`. Comment: the saved name is inverted (`true` = skip, `WoWPro_Broker.lua:2585`), and `false` survives `OnInitialize`, which only defaults a `nil` (`WoWPro.lua:559`).

- [ ] **Step 5: Run and see them pass**

Run: `~/.luarocks/bin/busted spec/config_spec.lua spec/integration/boot_spec.lua && ~/.luarocks/bin/luacheck src/hwc/config.lua src/hwc/boot.lua spec/config_spec.lua spec/integration/boot_spec.lua`
Expected: all pass, 0 warnings.

- [ ] **Step 6: Commit**

```bash
git add src/hwc/config.lua src/hwc/boot.lua spec/config_spec.lua spec/integration/boot_spec.lua
git commit -m "feat: Let a config turn off WoW-Pro's Skip Dungeon Quests"
```

---

### Task 2: The `--enable-dungeons` option

**Files:**
- Modify: `src/hwc/cli/run.lua` (`decl.usage`, `decl.options`, `decl.notes`, and the `config.load` call in `play`)
- Modify: `spec/helpers/cli_run.lua:73` (the fake run log)
- Test: `spec/cli/run_spec.lua`

**Interfaces:**
- Consumes: `config.load({ enable_dungeons = true })` from Task 1.
- Produces: `opts["enable-dungeons"] == true` when the flag is given; `play` passes `enable_dungeons = opts["enable-dungeons"]`.

- [ ] **Step 1: Make the fake runner report the setting.** In `spec/helpers/cli_run.lua`, add to the table `runner.character` returns: `skip_dungeons = not cfg.enable_dungeons, dungeon_skips = {}`. Run `~/.luarocks/bin/busted spec/cli` and fix nothing else: if an existing test now fails because `header.notes.dungeons` appeared, update that assertion to expect `report.dungeons_note({ skip = true, skipped = 0 })`.

- [ ] **Step 2: Write the failing tests** in `spec/cli/run_spec.lua`, as a new `describe("hwc run: --enable-dungeons", ...)` after the `--starting-level` block. `play`, `dw`, `only` and `read_json` are that file's helpers:

```lua
it("passes no dungeon setting when the flag is left out", function()
  local code, _, err, calls = play(dw())
  assert.equal(0, code, err)
  assert.is_nil(calls[1].cfg.enable_dungeons)
end)

it("turns dungeon quests on and keeps the plain file names", function()
  local code, _, err, calls, outdir = play(dw("--enable-dungeons"))
  assert.equal(0, code, err)
  assert.is_true(calls[1].cfg.enable_dungeons)
  local path = only(outdir, "Dwarf-WARRIOR")
  local report = require("hwc.findings.report")
  assert.equal(report.dungeons_note({ skip = false, skipped = 0 }), read_json(path).header.notes.dungeons)
end)

it("takes the flag twice as once", function()
  local code, _, err, calls = play(dw("--enable-dungeons", "--enable-dungeons"))
  assert.equal(0, code, err)
  assert.is_true(calls[1].cfg.enable_dungeons)
end)

it("refuses a value on the flag", function()
  local code, _, err = play(dw("--enable-dungeons=yes"))
  assert.equal(2, code)
  assert.truthy(err:find("--enable-dungeons takes no value", 1, true))
end)
```

  And one test that an on run and an off run on the same `--date` into the same `--out` leave two stems. Look at how `play` and `only` take the out directory in this file and write it in their style: run `dw("--date", "2026-12-02")` and `dw("--date", "2026-12-02", "--enable-dungeons")` into one directory and assert two `.json` files whose names differ.

  Add a help assertion where `spec/cli/help_spec.lua` or `run_spec.lua` checks `hwc help run` text for another option: the output contains `--enable-dungeons` and `Skip Dungeon Quests`.

- [ ] **Step 3: Run and see them fail**

Run: `~/.luarocks/bin/busted spec/cli`
Expected: the new tests fail with an unknown-option usage error (exit 2) for `--enable-dungeons`; "passes no dungeon setting" passes.

- [ ] **Step 4: Implement in `src/hwc/cli/run.lua`**

  - Option, after `starting-level`:
    `{ name = "enable-dungeons", flag = true, help = "Take the guide's dungeon quests (turns off WoW-Pro's Skip Dungeon Quests)." }`
  - `usage`: add `[--enable-dungeons]` after `[--starting-level N]`.
  - A `notes` entry, exact copy:
    `"--enable-dungeons turns off WoW-Pro's Skip Dungeon Quests option (saved as EnableDungeons, where\ntrue means skip). hwc plays the dungeon steps like any other: no dungeon run, no instance XP."`
  - `play`: add `enable_dungeons = opts["enable-dungeons"]` to the `config.load` table.

- [ ] **Step 5: Run and see them pass**

Run: `~/.luarocks/bin/busted spec/cli && ~/.luarocks/bin/luacheck src/hwc/cli spec/cli spec/helpers`
Expected: all pass, 0 warnings.

- [ ] **Step 6: Commit**

```bash
git add src/hwc/cli/run.lua spec/cli spec/helpers/cli_run.lua
git commit -m "feat: Add --enable-dungeons to hwc run"
```

---

### Task 3: The report note

**Files:**
- Modify: `src/hwc/findings/report.lua` (`report.dungeons_note`, about line 175)
- Test: `spec/findings/report_spec.lua:203-210`

**Interfaces:**
- Consumes: `d = { skip = boolean, skipped = number }`, unchanged.
- Produces: `report.dungeons_note(d)` returns, for `d.skip == false`, exactly:
  `"Dungeon quests: on (--enable-dungeons; WoWPro's EnableDungeons is off). This client plays their steps like any other: no dungeon run and no instance XP."`
  Every other case returns what it returns today.

- [ ] **Step 1: Rewrite the skip-off assertion** at `spec/findings/report_spec.lua:204` to expect the string above for both `{ skip = false, skipped = 0 }` and `{ skip = false }`. Leave the `skip = true`, `nil` and `{ skipped = 2 }` assertions as they are.

- [ ] **Step 2: Run and see it fail**

Run: `~/.luarocks/bin/busted spec/findings/report_spec.lua`
Expected: FAIL, got `"Skip dungeon quests: off (WoWPro's EnableDungeons)."`

- [ ] **Step 3: Implement.** In `dungeons_note`, return the new string early when `d.skip == false`. Update the comment above the function: with `--enable-dungeons` the accepts are shown and played, so nothing is skipped.

- [ ] **Step 4: Run and see it pass**

Run: `~/.luarocks/bin/busted spec/findings spec/cli && ~/.luarocks/bin/luacheck src/hwc/findings/report.lua spec/findings/report_spec.lua`
Expected: all pass (Task 2's note assertion compares against `dungeons_note`, so it follows), 0 warnings.

- [ ] **Step 5: Commit**

```bash
git add src/hwc/findings/report.lua spec/findings/report_spec.lua
git commit -m "feat: Say in the report when dungeon quests are on"
```

---

### Task 4: Anchor on the real guides (slow)

**Files:**
- Modify: `spec/integration/anchors_spec.lua` (`run_of` at line 62, and the `describe("anchor: dungeon accepts ...` block at line 393)

**Interfaces:**
- Consumes: `cfg.enable_dungeons` from Task 1.
- Produces: `run_of(slug, forever_dir, arrivals, enable_dungeons)`; the fourth argument joins the cache key and goes to `config.load`.

- [ ] **Step 1: Write the test** in the dungeon `describe` block, after the existing dungeon-skips test:

```lua
-- --enable-dungeons: the engine no longer completes DUNGEON accepts unshown, so the
-- run has no dungeon skips and takes at least one accept the default run skipped.
it("takes the 19_25 DUNGEON accepts with dungeon quests on", function()
  local off = run_of("main", FIXTURE_TABLES)
  local on = run_of("main", FIXTURE_TABLES, nil, true)
  assert.is_false(on.log.skip_dungeons)
  assert.same({}, on.log.dungeon_skips)
  local taken, names = {}, {}
  for _, e in ipairs(on.log.events or {}) do
    if e.kind == "quest_accept" then taken[e.qid] = true end
  end
  for _, d in ipairs(off.log.dungeon_skips) do
    if d.file == ALLIANCE_19_25 and taken[d.qid] then names[#names + 1] = d.name end
  end
  print(string.format("dungeons on: %d of %d skipped 19_25 accepts taken: %s",
    #names, #off.log.dungeon_skips, table.concat(names, "; ")))
  assert.is_true(#names > 0)
  assert.equal(0, count_signal(on, "lua-error"))
end)
```

  `driver/run.lua:984-1003` shows where the run log keeps `quest_accept` events; use that list's real field name in place of `on.log.events` and `e.qid` if they differ.

- [ ] **Step 2: Run and see it fail**

Run: `~/.luarocks/bin/busted --tags=slow spec/integration/anchors_spec.lua --filter="DUNGEON accepts with dungeon quests on"`
Expected: FAIL: `run_of` ignores its fourth argument, so `on.log.skip_dungeons` is `true`. (Pending if the `main` worktree is absent: say so in the report and carry on.)

- [ ] **Step 3: Extend `run_of`** as in Interfaces.

- [ ] **Step 4: Run the dungeon block and see it pass**

Run: `~/.luarocks/bin/busted --tags=slow spec/integration/anchors_spec.lua --filter="dungeon"` then `~/.luarocks/bin/luacheck spec/integration/anchors_spec.lua`
Expected: PASS, 0 warnings. Read the printed line and the on run's findings. If the on run stops early, loops, or raises a harness `lua-error`, do **not** patch the driver: report what happened (Global Constraints).

- [ ] **Step 5: Commit**

```bash
git add spec/integration/anchors_spec.lua
git commit -m "test: Anchor a dungeons-on run on the 19_25 DUNGEON accepts"
```

---

### Task 5: Documentation

**Files:**
- Modify: `README.md` (run options near line 182-204; anchors table near line 504)
- Modify: `docs/superpowers/specs/2026-11-11-headless-client-design.md:65`
- Modify: `CLAUDE.md` ("Next Mechanical Step")

- [ ] **Step 1: README.** Add a `### Dungeon quests` section after `### Starting level`, covering: what the flag does; that WoW-Pro's saved name is inverted; that hwc plays dungeon steps like any other with no dungeon run or instance XP; that quests the guides accept and never follow through stay in the log; one example, `hwc run --race Dwarf --class WARRIOR --enable-dungeons`. Add `--enable-dungeons` wherever the README lists `hwc run`'s options. In the anchors table, extend the Dungeons row's Red cell with "; with `--enable-dungeons` there are no `dungeon_skips` and the accepts are taken".

- [ ] **Step 2: Old design.** Under the Dungeons bullet at line 65 add one sub-bullet: "**2026-12-02:** `hwc run --enable-dungeons` now turns the setting off; see `2026-12-02-enable-dungeons-flag-design.md`. Dungeon runs and instance XP are still deferred."

- [ ] **Step 3: CLAUDE.md.** Run `Skill(claude-md-management:revise-claude-md)`. "Next Mechanical Step" is stale (PR #23 merged as 955e107); replace it with: design the simulated dungeon run (step 2 of the dungeon work), building on `--enable-dungeons`. Add `hwc run --enable-dungeons` to Project Context only if that section lists run options.

- [ ] **Step 4: Full verification**

Run: `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .`
Expected: all pass, 0 warnings.

- [ ] **Step 5: Commit**

```bash
git add README.md docs/superpowers/specs/2026-11-11-headless-client-design.md CLAUDE.md
git commit -m "docs: Document --enable-dungeons"
```

---

## After the tasks

Follow CLAUDE.md "Before every push and every pull request": `code-simplifier:code-simplifier` on the branch, re-run busted and luacheck, `superpowers:requesting-code-review` against `main`, then push and open the PR. The PR lands as a `feat:` commit.
