# Removed Objectives and Kill-Credit Labels Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a counts-file entry with `count: 0` drop a QuestieDB objective that Forever removed, and label kill-credit objectives with a `credit` field.

**Architecture:** Both changes live in the catalog (`src/hwc/catalog/init.lua`):
- `counts_entry_problem` accepts 0.
- `build_quest` drops count-0 objectives after applying the counts file.
- `questie_objectives` adds `credit = { npc, npcs }` to kill-credit objectives.

Nothing else reads these fields, so runs only change where the counts file holds a 0.

**Tech Stack:** LuaJIT, busted (`~/.luarocks/bin/busted`), luacheck (`~/.luarocks/bin/luacheck src spec`).

**Spec:** `docs/superpowers/specs/2026-12-02-removed-objectives-and-credit-labels-design.md`

## Global Constraints

- The objective's `text`, `kind` (`npc`), `ids` and count matching stay unchanged for kill-credit objectives; `credit` is added alongside them.
- The emulated quest log (`src/hwc/stubs/questlog.lua`) and `Catalog.count_from_text` are not touched.
- The removal note's shape is `<kind> <id> removed: not in Forever per the counts file (<source>)`.
- No new report notice; the note goes only in `quest.notes`.
- A removed objective never makes a quest unverified.
- Commits follow Conventional Commits; this work releases, so it uses `feat:`. Commit only on a feature branch, never on main.
- Leave the unrelated uncommitted changes in `src/hwc/frames.lua` and `spec/frames_spec.lua` alone: don't stage, commit or revert them.

## Review Focus

- **Every objective of a quest is count 0:** the quest ends with `objectives = {}`, without errors, and its confidence follows the other inputs.
- **Two count-0 entries in one quest:** both objectives are removed. Removing while iterating must not skip the second one. Pinned in Task 1 by a fixture with two adjacent removals.
- **A count-0 entry whose id is in a kill-credit group** (matched through `ids`): the whole credit objective is removed.
- **A count-0 entry for an objective the text reader had counted:** the counts file wins and the objective is removed, not left at the text count.
- **`hwc doctor` on a counts file with 0:** it reports "ok", not "fail".

---

### Task 1: Count 0 removes an objective

**Files:**
- Modify: `src/hwc/catalog/init.lua`:
  - `Catalog.counts_entry_problem`, around lines 79-91;
  - the counts-file block and the assumed/guessed scan in `build_quest`, around lines 436-462.
- Modify: `spec/fixtures/catalog/questie_source.lua`, adding quests 1014 and 1016 and XP rows.
- Modify: `spec/fixtures/catalog/counts.json`.
- Modify: `catalog/counts.example.json`.
- Test: `spec/catalog/catalog_spec.lua`, `spec/doctor_spec.lua`.

**Interfaces:**
- Consumes: none.
- Produces: the `Catalog.counts_entry_problem(entry)` contract, where a whole count ≥ 0 is valid. `quest.objectives` never contains a count-0 objective.

- [ ] **Step 1: Add fixtures**

  In `spec/fixtures/catalog/questie_source.lua`, after QUESTS[1012]:
  ```lua
  -- Objectives the counts file marks absent from Forever (count 0): 1014 drops the first of two
  -- (the second shifts to index 1); 1016 drops two adjacent ones and keeps the last.
  QUESTS[1014] = { name = "Fixture Removed Objective", requiredLevel = 1, questLevel = 5,
    objectives = { nil, nil, { { 5002, "Fixture Fang" }, { 5001, "Fixture Pelt" } } },
    objectivesText = { "Bring 3 Fixture Pelts and Fixture Fang." } }
  QUESTS[1016] = { name = "Fixture Two Removed", requiredLevel = 1, questLevel = 5,
    objectives = { nil, nil, { { 5002, "Fixture Fang" }, { 5020, "Fixture Note" }, { 5001, "Fixture Pelt" } } },
    objectivesText = { "Bring 3 Fixture Pelts." } }
  ```
  Add `[1014] = { 5, 100 }` and `[1016] = { 5, 100 }` to the `XP` table.

  In `spec/fixtures/catalog/counts.json`, add:
  ```json
  "1014": {"source": "fixture: removed in Forever", "objectives": [{"kind": "item", "id": 5002, "count": 0}]},
  "1016": {"source": "fixture: removed in Forever", "objectives": [{"kind": "item", "id": 5002, "count": 0}, {"kind": "item", "id": 5020, "count": 0}, {"kind": "item", "id": 9998, "count": 0}]}
  ```

- [ ] **Step 2: Write the failing tests**

  In `spec/catalog/catalog_spec.lua`:
  - Change the count-0 body in "rejects a counts entry without a source or with a bad count" to `"count": -1`.
  - Add a body with `"count": 1.5`.
  - Add:
  ```lua
  it("drops an objective the counts file marks absent (count 0) and renumbers the rest", function()
    local q = cat:quest(1014)
    assert.are.equal(1, #q.objectives)
    assert.are.same({ 5001 }, q.objectives[1].ids)
    assert.are.equal(3, q.objectives[1].count)
    assert.are.equal("verified", q.confidence)
    assert.is_true(has_note(q, "item 5002 removed: not in Forever per the counts file (fixture: removed in Forever)"))
  end)

  it("drops two adjacent count-0 objectives and notes a count-0 entry that matches nothing", function()
    local q = cat:quest(1016)
    assert.are.equal(1, #q.objectives)
    assert.are.same({ 5001 }, q.objectives[1].ids)
    assert.is_true(has_note(q, "item 5020 removed: not in Forever per the counts file"))
    assert.is_true(has_note(q, "counts file: item 9998 matches no objective of this quest"))
  end)
  ```
  In `spec/doctor_spec.lua` "validates the objective counts file", add a count-0 entry with a source, and assert `"ok"`.

- [ ] **Step 3: Run the tests to watch them fail**

  Run: `~/.luarocks/bin/busted spec/catalog/catalog_spec.lua spec/doctor_spec.lua`

  Expected: FAIL. The count-0 load is rejected ("whole count of at least 1"), so the new quest tests and the doctor assertion fail.

- [ ] **Step 4: Implement**

  - `counts_entry_problem` accepts `count >= 0`. Its message becomes `"objective " .. i .. " needs kind npc, object or item, a numeric id and a whole count of at least 0 (0: the objective is not in Forever)"`.
  - In `build_quest`, as the counts file is applied, a count-0 match marks the objective with `o.removed = true`. Note it as `<kind> <id> removed: not in Forever per the counts file (<source>)` in place of the "count N from the counts file" note.
  - After the counts-file loop and before the assumed/guessed scan, rebuild `quest.objectives` without the removed ones, using a new array rather than `table.remove` inside `ipairs`.
  - Update the comment above `load_counts` to mention 0.

  In `catalog/counts.example.json`, add a second quest showing count 0:
  ```json
  "90": { "source": "in game: removed in Forever (quest log shows only the flanks), 2026-11-24",
          "objectives": [ { "kind": "item", "id": 2665, "count": 0 } ] }
  ```

- [ ] **Step 5: Run the tests to watch them pass**

  Run: `~/.luarocks/bin/busted spec/catalog/catalog_spec.lua spec/doctor_spec.lua`

  Expected: PASS.

- [ ] **Step 6: Run the full fast suite and luacheck**

  Run: `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck src spec`

  Expected: 0 failures and 0 errors; 0 warnings and 0 errors.

- [ ] **Step 7: Commit**

  ```bash
  git add src/hwc/catalog/init.lua spec/catalog/catalog_spec.lua spec/doctor_spec.lua spec/fixtures/catalog/questie_source.lua spec/fixtures/catalog/counts.json catalog/counts.example.json
  git commit -m "feat: Let a counts-file count of 0 drop an objective Forever removed"
  ```

### Task 2: Label kill-credit objectives

**Files:**
- Modify: `src/hwc/catalog/init.lua`, the group-5 loop in `questie_objectives` (around line 230).
- Modify: `spec/fixtures/catalog/questie_source.lua`, adding quest 1015.
- Test: `spec/catalog/catalog_spec.lua`.

**Interfaces:**
- Consumes: none from Task 1.
- Produces: kill-credit objectives carry `credit = { npc = <credit npc id>, npcs = <size of the NPC group> }`. Other objectives have no `credit`.

- [ ] **Step 1: Add the fixture**

  ```lua
  -- A kill-credit objective (QuestieDB group 5: { {npc ids}, credit npc, text? }) with no text.
  QUESTS[1015] = { name = "Fixture Kill Credit", requiredLevel = 1, questLevel = 5,
    objectives = { nil, nil, nil, nil, { { { 2001, 2003 }, 2003 } } } }
  ```

- [ ] **Step 2: Write the failing test**

  ```lua
  it("labels a kill-credit objective with its credit NPC and group size, keeping its text", function()
    local o = cat:quest(1015).objectives[1]
    assert.are.same({ npc = 2003, npcs = 2 }, o.credit)
    assert.are.equal("Fixture Boss", o.text)
    assert.are.same({ 2001, 2003 }, o.ids)
    assert.are.equal("npc", o.kind)
    assert.is_nil(cat:quest(1013).objectives[1].credit)
  end)
  ```

- [ ] **Step 3: Run the test to watch it fail**

  Run: `~/.luarocks/bin/busted spec/catalog/catalog_spec.lua`

  Expected: FAIL, because `credit` is nil.

- [ ] **Step 4: Implement**

  In the group-5 loop, add `credit = { npc = e[2], npcs = #e[1] }` to the objective table. Add a one-line comment saying it labels the objective as a credit, since `text` falls back to the credit NPC's name.

- [ ] **Step 5: Run the test to watch it pass**

  Run: `~/.luarocks/bin/busted spec/catalog/catalog_spec.lua`

  Expected: PASS.

- [ ] **Step 6: Check the real catalog output and the full suite**

  Run: `bin/hwc quest 94489 --race NightElf --class WARRIOR | grep -A3 credit`

  Expected: `"npc": 258134` and `"npcs": 7` appear. If `hwc quest` takes different options, use `bin/hwc help quest`.

  Run: `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck src spec`

  Expected: green, and luacheck clean.

- [ ] **Step 7: Commit**

  ```bash
  git add src/hwc/catalog/init.lua spec/catalog/catalog_spec.lua spec/fixtures/catalog/questie_source.lua
  git commit -m "feat: Label kill-credit objectives with their credit NPC and group size"
  ```

### After both tasks (data, not code; not committed)

- Add `{ "kind": "item", "id": 2665, "count": 0 }` under quest 90 in `local/catalog/counts.json`, with a source citing the user's in-game check of 2026-11-24.
- Remove the Stormwind Seasoning Herbs row from `local/catalog/counts-todo.md`.
- Check with `bin/hwc quest 90 --race Human --class WARRIOR`: one objective (1015) and the removal note.
