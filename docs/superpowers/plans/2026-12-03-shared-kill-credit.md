# Shared Kill Credit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A kill hwc pays XP for also progresses every other quest in the log that wants that mob or its drops, and an open sticky row's kills count for quests accepted before its `US` line.

**Also:** the counts file can give an item's drop rate and stack size per mob (Task 6).

**Architecture:** A new `world/kill_share.lua` (one instance per World, `world.kill_share`) keeps per-objective kill tallies and the open sticky records, and does the sharing over the quest log, catalog and bags. `kills.lua` gains the kills↔items conversions. `actions.lua` reports each credited kill to it and draws on the tallies; `run.lua` opens a record around a sticky row and closes records as the guide passes their `US` index.

**Tech Stack:** Lua 5.1 on LuaJIT, busted (`~/.luarocks/bin/busted`), luacheck (`~/.luarocks/bin/luacheck .`).

**Spec:** `docs/superpowers/specs/2026-12-03-shared-kill-credit-design.md`

## Global Constraints

- TDD: a failing spec before each implementation step. `~/.luarocks/bin/busted` and `~/.luarocks/bin/luacheck .` pass at the end of every task.
- Every existing spec passes unchanged. Where no two quests share a mob, a run's kills and XP are what they are today.
- `Driver:sticky_row` and the order of `Driver:iterate` do not change. `run.lua` gains hooks only.
- The driver specs use a fake world with no `kill_share`; every `run.lua` use of it is guarded (`local ks = self.W.kill_share; if ks then …`).
- A talk-to NPC (`kills.objective_kills` returns nil for it) is never progressed by a shared kill.
- Kills are never shared with a quest that was not in the log when they were made, except through an open record at its accept.
- `item_kills`' choice of mob is unchanged (ordinary first, then highest rate, then first listed).
- Level grinds (`kills.grind_to`, `kills.grind_to_point`) are not shared.
- The 90% rule (`kills.for_drop`) stays the rule for every rated drop. With no rate, 3 kills an item, whatever the stack.
- The counts file is optional. Without an `items` section every result is what it is with one absent.
- Mobs, droppers and counts come from the catalog, never from guide text.
- Conventional Commits; at least one commit is `fix:`.
- The addon checkout is `../WoW-Pro-Guides`. Do not edit it.

## Review Focus

1. Two quests in the log want the same item id: a shared kill must not add that item twice. The objective a step is working, and any other objective with the same item id, is skipped. Test in Task 3.
2. A shared kill finishes another quest before its own `C` step: that step then pays no kills and its outcome has no `kills` field. Test in Task 3.
3. A talk-to NPC named by an npc objective is not progressed. Test in Task 2.
4. A quest abandoned and accepted again starts with an empty tally. Test in Task 2.
5. A row tagged `S!US` leaves no record and is never another row's `US` step; a quest accepted after a record closed gets nothing from it. Tests in Task 5.

## File Structure

| File | Change |
|---|---|
| `src/hwc/world/kills.lua` | Add `kills.cost`, `kills.items_from`, `kills.dropper_rate`; `objective_kills` results carry `rate`, `stack`, `rate_from`. |
| `src/hwc/catalog/init.lua` | Counts file `items` section: validation, merge into `Catalog:item` drops, quest note. |
| `catalog/counts.example.json`, `spec/fixtures/catalog/counts.json` | An `items` example / fixture entries. |
| `src/hwc/world/kill_share.lua` | New. Tallies, sharing, open records. |
| `src/hwc/world/init.lua` | `World.new` sets `self.kill_share`. |
| `src/hwc/world/questlog.lua` | `turn_in` and `abandon` forget the quest's tallies. |
| `src/hwc/driver/actions.lua` | `credit_objective`, `credit_loot_kills`, `perform_accept`: report kills, use tallies, fire events, fill `out.kills` / `out.shared`. |
| `src/hwc/driver/run.lua` | `Driver:unsticky_index`; record around a sticky row; close records; snapshot and off-guide entries carry `kills` / `shared`. |
| `spec/fixtures/catalog/questie_source.lua`, `actions_quests.lua` | Fixture mobs, items, quests (below). |
| `spec/helpers/driver_fixtures.lua` | Scripted engine: a step's `after = i` hides its row until index `i` is completed. |

### Fixture data (added in Task 2, used by Tasks 2–5)

If an id is taken, use the next free one and keep the names.

`questie_source.lua`:
- `NPCS[2101]` "Fixture Raider", `[2102]` "Fixture Shadowmancer", `[2103]` "Fixture Neophyte": `minLevel = 1, maxLevel = 1, rank = 0`.
- `NPCS[2104]` "Fixture Envoy": `minLevel = 1, maxLevel = 1, rank = 0, npcFlags = 3` (talk-to).
- `ITEMS[5101]` "Fixture Charm", `npcDrops = { 2102, 2103 }`.
- `ITEMS[5102]` "Fixture Bone", `npcDrops = { 2102, 2103, 2101 }`.
- `ITEMS[5103]` "Fixture Sigil"; `DROPS[5103] = { { npc = 2102, rate = 0.5 }, { npc = 2103, rate = 0.25 } }`.

`actions_quests.lua` (all `questLevel = 1, requiredLevel = 1`, XP `{ 1, 50 }`):
- `92101` "Fixture Saving": npc objectives 2101, 2102, 2103; text `"Get 8 Fixture Raider, 8 Fixture Shadowmancer, 8 Fixture Neophyte."`
- `92102` "Fixture Trinkets": item 5101; `"Get 25 Fixture Charm."`
- `92103` "Fixture Biting": item 5102; `"Get 20 Fixture Bone."`
- `92104` "Fixture Sigils": item 5103; `"Get 4 Fixture Sigil."`
- `92105` "Fixture Parley": npc objective 2104; `"Get 1 Fixture Envoy."`
- `92106` "Fixture More Charms": item 5101; `"Get 30 Fixture Charm."`

---

### Task 1: Baseline runs and the drop conversions in `kills.lua`

**Files:**
- Modify: `src/hwc/world/kills.lua`
- Test: `spec/world/kills_spec.lua`

**Interfaces:**
- Produces:
  - `kills.cost(rate, items, stack) -> integer`: kills for `items` items. `stack` defaults to 1. `items <= 0` → 0. `rate` nil or ≤ 0 → `items * 3`; else `kills.for_drop(rate, math.ceil(items / stack))`.
  - `kills.items_from(rate, n, stack) -> items, used`: with no rate, `floor(n / 3)` items using `items * 3` kills. With a rate, the most drops `d` with `kills.for_drop(rate, d) <= n`; `floor(d * stack)` items, `kills.for_drop(rate, d)` kills used (0 when `d` is 0).
  - `kills.dropper_rate(catalog, item_id, npc_id) -> drops:boolean, rate|nil, stack, from|nil`: whether the catalog item lists the mob; its effective rate (1 for an elite, `rank` 1 or 2, with one or two spawns; else the listed entry for that mob with the highest `rate * (stack or 1)`; nil when none is > 0); that entry's `stack` (default 1); and its `from` field (set by Task 6, nil until then). Returns only `false` for a mob the item does not list.
  - `kills.objective_kills` result for an item objective carries `rate`, `stack` and `rate_from` (what it used; `rate` nil when unknown). `item_kills` ranks rated droppers by `rate * stack` and uses `kills.cost`; with no `stack` in the data its counts do not change.

- [ ] **Step 1: Save the baseline runs** (before any code change; they are compared in Task 7)

```bash
B=<scratchpad>/before
cd ../WoW-Pro-Guides/WoWPro_Leveling/Forever/Alliance
<repo>/bin/hwc run --race Dwarf --class PRIEST --exclude "*" --include "*Riverglades*" --date 2026-12-03 --out $B
cd ../../.. && <repo>/bin/hwc run --race Dwarf --class WARRIOR --date 2026-12-03 --out $B
```
Expected: both write an `.html`, a `.json` and a run-log folder under `$B`.

- [ ] **Step 2: Write the failing tests** in `spec/world/kills_spec.lua`, using the file's existing `npcs` / `items` / `catalog` stubs

```lua
describe("kills.cost and kills.items_from", function()
  it("costs 3 kills an item with no rate", function()
    assert.equal(60, kills.cost(nil, 20))
    assert.equal(0, kills.cost(nil, 0))
  end)
  it("uses for_drop with a rate", function()
    assert.equal(4, kills.cost(0.5, 1))
    assert.equal(7, kills.cost(0.5, 2))
  end)
  it("turns kills back into items and the kills they used", function()
    assert.same({ 5, 15 }, { kills.items_from(nil, 16) })
    assert.same({ 2, 7 }, { kills.items_from(0.5, 8) })
    assert.same({ 0, 0 }, { kills.items_from(0.25, 8) })
    assert.same({ 8, 8 }, { kills.items_from(1, 8) })
  end)
  it("counts a stack as several items a drop", function()
    assert.equal(kills.for_drop(0.224, 13), kills.cost(0.224, 25, 2))   -- 25 items = 13 drops
    assert.equal(4, kills.cost(0.5, 2, 2))                               -- one drop
    assert.same({ 4, 7 }, { kills.items_from(0.5, 8, 2) })               -- 2 drops of 2
    assert.same({ 3, 4 }, { kills.items_from(0.5, 4, 3.5) })             -- floor(1 * 3.5)
    assert.equal(60, kills.cost(nil, 20, 2))                             -- no rate: stack ignored
  end)
end)

describe("kills.dropper_rate", function()
  it("gives a lister's highest rate", function()
    assert.same({ true, 0.4, 1 }, { kills.dropper_rate(catalog, 105, 10) })
  end)
  it("always drops from a named elite", function()
    assert.same({ true, 1, 1 }, { kills.dropper_rate(catalog, 102, 11) })
  end)
  it("has no rate when none is known", function()
    assert.same({ true, nil, 1 }, { kills.dropper_rate(catalog, 103, 12) })
  end)
  it("says no for a mob the item does not list", function()
    assert.same({ false }, { kills.dropper_rate(catalog, 100, 12) })
  end)
  it("ranks a mob's entries, and an item's droppers, by rate times stack", function()
    local cat = { npc = catalog.npc, item = function() return { drops = {
      { npc = 10, rate = 0.4 }, { npc = 10, rate = 0.3, stack = 2, from = "counts file" } } } end }
    assert.same({ true, 0.3, 2, "counts file" }, { kills.dropper_rate(cat, 1, 10) })
    local k = kills.objective_kills(cat, { kind = "item", ids = { 1 }, count = 4 })
    assert.same({ 0.3, 2, "counts file", kills.for_drop(0.3, 2) }, { k.rate, k.stack, k.rate_from, k.count })
  end)
end)

it("objective_kills reports the rate it used", function()
  assert.equal(0.5, kills.objective_kills(catalog, { kind = "item", ids = { 100 }, count = 1 }).rate)
  assert.is_nil(kills.objective_kills(catalog, { kind = "item", ids = { 103 }, count = 1 }).rate)
  assert.equal(1, kills.objective_kills(catalog, { kind = "item", ids = { 102 }, count = 1 }).rate)
end)
```

- [ ] **Step 3: Run** `~/.luarocks/bin/busted spec/world/kills_spec.lua` — Expected: the new tests fail (nil functions / nil `rate`).
- [ ] **Step 4: Implement** the four interfaces in `kills.lua`; `item_kills` calls `kills.cost`.
- [ ] **Step 5: Run** `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .` — Expected: all pass, 0 warnings.
- [ ] **Step 6: Commit** `refactor: Expose the drop-rate conversions in the kill model`

---

### Task 2: `world/kill_share.lua` — tallies and sharing

**Files:**
- Create: `src/hwc/world/kill_share.lua`, `spec/world/kill_share_spec.lua`
- Modify: `src/hwc/world/init.lua`, `src/hwc/world/questlog.lua`, the two fixture files (data above)

**Interfaces:**
- Consumes: Task 1's `kills.cost`, `kills.items_from`, `kills.dropper_rate`, `kills.objective_kills`.
- Produces:
  - `KillShare.new(world) -> ks`; `World.new` sets `self.kill_share` after `self.log`.
  - `ks:killed(npc_id, n, skip) -> shared, bags_changed`. `skip` is `{ qid, index }` or nil. For every objective of every quest in the log except `skip` and except an item objective whose item id is `skip`'s objective's item id:
    - npc objective for which `kills.objective_kills(catalog, obj, quest)` is non-nil and whose `ids` contain `npc_id`: `log:progress` by `n`; entry `{ qid, index, kills = n, progress = <actual rise> }` when the rise is > 0.
    - item objective (`obj.ids[1]`) with `kills.dropper_rate(catalog, obj.ids[1], npc_id)` true: add `n` to the tally keyed by `(qid, index, rate or "none", stack)`; convert with `kills.items_from(rate, tally, stack)`; add `min(items, obj.count - log:have(qid, index))` to the bags with `player:add_item`; subtract the used kills from the tally; entry `{ qid, index, kills = n, items = <added> }` when items were added.
    - `shared` is a list ordered by quest log order, then objective index. `bags_changed` is true when any item was added.
  - `ks:take(qid, index, rate, n, stack) -> taken`: removes and returns `min(n, unused kills in that tally)`; `stack` defaults to 1.
  - `ks:forget(qid)`: drops the quest's tallies. `QuestLog:turn_in` (on success) and `QuestLog:abandon` call it when `self.world.kill_share` exists.

- [ ] **Step 1: Add the fixture data** listed under File Structure.
- [ ] **Step 2: Write the failing spec** `spec/world/kill_share_spec.lua` with `local F = dofile("spec/helpers/driver_fixtures.lua")` and `local _, _, w = F.setup()`; quests enter the log with `w.log:accept(id)`.

```lua
it("progresses another quest's kill objective, capped at its count", function()
  w.log:accept(92101)
  local shared = w.kill_share:killed(2102, 10)
  assert.same({ { qid = 92101, index = 2, kills = 10, progress = 8 } }, shared)
  assert.equal(8, w.log:have(92101, 2))
end)

it("pools no-rate droppers of one item into one tally: 3 kills an item", function()
  w.log:accept(92102)
  w.kill_share:killed(2102, 8)   -- 2 charms, 2 kills left
  local shared, bags = w.kill_share:killed(2103, 8)  -- tally 10: 3 charms, 1 left
  assert.equal(5, w.player:item_count(5101))
  assert.same({ { qid = 92102, index = 1, kills = 8, items = 3 } }, shared)
  assert.is_true(bags)
  assert.equal(1, w.kill_share:take(92102, 1, nil, 60))
  assert.equal(0, w.kill_share:take(92102, 1, nil, 60))
end)

it("keeps mobs with different rates for one item in separate tallies", function()
  w.log:accept(92104)
  w.kill_share:killed(2102, 8)   -- rate 0.5: 2 sigils use 7, 1 left
  w.kill_share:killed(2103, 8)   -- rate 0.25: 1 sigil costs 9, none
  assert.equal(2, w.player:item_count(5103))
  assert.equal(1, w.kill_share:take(92104, 1, 0.5, 99))
  assert.equal(8, w.kill_share:take(92104, 1, 0.25, 99))
end)

it("adds one kill to every item objective that mob serves", function()
  w.log:accept(92102); w.log:accept(92103)
  w.kill_share:killed(2102, 6)
  assert.equal(2, w.player:item_count(5101))
  assert.equal(2, w.player:item_count(5102))
end)

it("does not share with the skipped objective or a mob that serves nothing", function()
  w.log:accept(92102)
  assert.same({}, (w.kill_share:killed(2102, 9, { qid = 92102, index = 1 })))
  assert.same({}, (w.kill_share:killed(2101, 9)))   -- Raiders drop no charms
  assert.equal(0, w.player:item_count(5101))
end)

it("skips another objective for the same item id as the skipped one", function()
  w.log:accept(92102); w.log:accept(92106)
  assert.same({}, (w.kill_share:killed(2102, 9, { qid = 92102, index = 1 })))
end)

it("never progresses a talk-to NPC", function()
  w.log:accept(92105)
  assert.same({}, (w.kill_share:killed(2104, 5)))
  assert.equal(0, w.log:have(92105, 1))
end)

it("shares nothing with a quest that is not in the log", function()
  w.kill_share:killed(2102, 30)
  w.log:accept(92102)
  assert.equal(0, w.player:item_count(5101))
end)

it("forgets a quest's tallies when it leaves the log", function()
  w.log:accept(92102)
  w.kill_share:killed(2102, 2)
  w.log:abandon(92102); w.log:accept(92102)
  assert.equal(0, w.kill_share:take(92102, 1, nil, 9))
end)

it("caps shared items at the objective's count", function()
  w.log:accept(92103)
  w.kill_share:killed(2101, 300)
  assert.equal(20, w.player:item_count(5102))
end)
```

- [ ] **Step 3: Run** `~/.luarocks/bin/busted spec/world/kill_share_spec.lua` — Expected: FAIL, `kill_share` is nil.
- [ ] **Step 4: Implement** `kill_share.lua`, the `World.new` line and the two `QuestLog` calls.
- [ ] **Step 5: Run** `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .` — Expected: all pass.
- [ ] **Step 6: Commit** `feat: Add the shared kill tallies to the world`

---

### Task 3: `actions.lua` — report kills, use tallies, log them

**Files:**
- Modify: `src/hwc/driver/actions.lua` (`credit_kills`, `credit_objective`, `perform_objectives`, `credit_loot_kills`, `actions.perform`)
- Test: `spec/driver/actions_quest_spec.lua`

**Interfaces:**
- Consumes: `ks:killed`, `ks:take` (Task 2); `k.rate`, `k.npc_id` on `kills.objective_kills` results.
- Produces on the outcome table (`new_outcome` leaves both nil):
  - `out.kills`: `{ { npc = <id>, count = <n>, rate = …, stack = …, rate_from = … } }`, one entry per mob, sorted by `npc`; nil when the step paid no kills. `rate`, `stack` and `rate_from` are set only for a drop with a known rate, so the no-rate fixtures compare equal to `{ npc, count }`.
  - `out.shared`: `{ { qid, index, kills, progress | items } }`, one entry per `(qid, index)` with `kills`, `progress` and `items` summed over the step, in first-seen order; nil when empty.
- Behaviour:
  - `credit_objective` (now given the qid and objective index): for an item objective, `k.count = k.count - ks:take(qid, index, k.rate, k.count, k.stack)`. XP is paid for `k.count` kills only; the items are added as today. Then `ks:killed(k.npc_id, k.count, { qid, index })` when `k.count > 0`.
  - `credit_loot_kills`: after paying, `ks:killed(k.npc_id, k.count, nil)`. If anything was shared, fire `QUEST_LOG_UPDATE`. If shared items were added and the step has fired no `BAG_UPDATE` once `apply_item_tag` has run, fire one.
  - `perform_objectives` fires `BAG_UPDATE` when shared items were added, as for its own items.

- [ ] **Step 1: Write the failing tests** (`setup`, `step` from the fixtures helper; accept with `actions.perform(ctx, step("A", { id }))`)

```lua
describe("shared kill credit", function()
  it("one step's kills give another in-log quest its drops", function()
    local ctx, _, w = setup()
    actions.perform(ctx, step("A", { 92101 })); actions.perform(ctx, step("A", { 92102 }))
    local o = actions.perform(ctx, step("C", { 92101 }))
    assert.same({ { npc = 2101, count = 8 }, { npc = 2102, count = 8 }, { npc = 2103, count = 8 } }, o.kills)
    assert.same({ { qid = 92102, index = 1, kills = 16, items = 5 } }, o.shared)
    assert.equal(5, w.player:item_count(5101))
    local o2 = actions.perform(ctx, step("C", { 92102 }))
    assert.same({ { npc = 2102, count = 59 } }, o2.kills)   -- 60 for 20 charms, less 1 unused
    assert.equal(25, w.player:item_count(5101))
  end)

  it("drop kills count toward another quest's kill objective", function()
    local ctx, _, w = setup()
    actions.perform(ctx, step("A", { 92102 })); actions.perform(ctx, step("A", { 92101 }))
    local o = actions.perform(ctx, step("C", { 92102 }))
    assert.same({ { npc = 2102, count = 75 } }, o.kills)
    assert.same({ { qid = 92101, index = 2, kills = 75, progress = 8 } }, o.shared)
    local o2 = actions.perform(ctx, step("C", { 92101 }))
    assert.same({ { npc = 2101, count = 8 }, { npc = 2103, count = 8 } }, o2.kills)
  end)

  it("a quest finished by shared kills pays none on its own step", function()
    local ctx, _, w = setup()
    actions.perform(ctx, step("A", { 92102 })); actions.perform(ctx, step("A", { 92103 }))
    actions.perform(ctx, step("C", { 92102 }))             -- 75 kills: 25 bones, capped at 20
    assert.equal(20, w.player:item_count(5102))
    local o = actions.perform(ctx, step("C", { 92103 }))
    assert.is_nil(o.kills)
    assert.is_nil(o.shared)
  end)

  it("does not add an item twice when two quests want the same item", function()
    local ctx, _, w = setup()
    actions.perform(ctx, step("A", { 92102 })); actions.perform(ctx, step("A", { 92106 }))
    local o = actions.perform(ctx, step("C", { 92102 }))
    assert.equal(25, w.player:item_count(5101))
    assert.is_nil(o.shared)
  end)

  it("pays XP for 59 kills where a run with nothing shared pays 75", function()
    local a, _, wa = setup()
    local b, _, wb = setup()
    actions.perform(a, step("A", { 92102 })); actions.perform(b, step("A", { 92102 }))
    actions.perform(a, step("A", { 92101 })); actions.perform(a, step("C", { 92101 }))
    local function gained(ctx, w)
      local n = 0
      local before = #w.events
      local o = actions.perform(ctx, step("C", { 92102 }))
      for i = before + 1, #w.events do
        if w.events[i].kind == "xp" then n = n + 1 end
      end
      return o.kills[1].count, n
    end
    assert.same({ 59, 59 }, { gained(a, wa) })   -- one xp event a kill
    assert.same({ 75, 75 }, { gained(b, wb) })
  end)

  it("fires BAG_UPDATE when only shared items changed the bags", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92101 })); actions.perform(ctx, step("A", { 92102 }))
    E.fired = {}
    actions.perform(ctx, step("C", { 92101 }))
    assert.same({ "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
  end)

  it("a questless loot step's kills are shared too", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92103 }))
    E.fired = {}
    local o = actions.perform(ctx, step("K", {}, { lootitem = "5101 2" }))   -- 6 Shadowmancer kills
    assert.same({ { npc = 2102, count = 6 } }, o.kills)
    assert.same({ { qid = 92103, index = 1, kills = 6, items = 2 } }, o.shared)
    assert.same({ "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
  end)
end)
```

- [ ] **Step 2: Run** `~/.luarocks/bin/busted spec/driver/actions_quest_spec.lua` — Expected: the new tests fail.
- [ ] **Step 3: Implement** the behaviour above. One local helper adds to `out.kills` and merges a `shared` list into `out.shared`.
- [ ] **Step 4: Run** `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .` — Expected: all pass, the existing action specs unchanged.
- [ ] **Step 5: Commit** `fix: Share a step's kills with every in-log quest that wants them`

---

### Task 4: Open records and the accept

**Files:**
- Modify: `src/hwc/world/kill_share.lua`, `src/hwc/driver/actions.lua` (`perform_accept`)
- Test: `spec/world/kill_share_spec.lua`, `spec/driver/actions_quest_spec.lua`

**Interfaces:**
- Produces:
  - `ks:begin_record(us_index)`: kills passed to `ks:killed` from now on are also added, by mob, to a new open record with that `us_index`.
  - `ks:end_record()`: stops adding. A record with no kills is discarded.
  - `ks:close_through(index)`: closes every open record whose `us_index <= index`.
  - `ks:close_all()`.
  - `ks:on_accept(qid) -> shared, bags_changed`: shares each open record's kills, mob by mob in ascending mob id, with the objectives of `qid` only, by the rules of `ks:killed`. Entries for the same objective are summed.
- `perform_accept`: after the accept events and the source-item block, calls `ks:on_accept(qid)`; a non-empty result goes into `out.shared`, fires `QUEST_LOG_UPDATE`, and `BAG_UPDATE` when items were added.

- [ ] **Step 1: Write the failing tests**

`kill_share_spec.lua`:
```lua
it("a quest accepted while a record is open is credited from it", function()
  w.kill_share:begin_record(9)
  w.kill_share:killed(2101, 8); w.kill_share:killed(2102, 67); w.kill_share:killed(2103, 8)
  w.kill_share:end_record()
  w.log:accept(92103)
  local shared, bags = w.kill_share:on_accept(92103)
  assert.same({ { qid = 92103, index = 1, kills = 83, items = 20 } }, shared)
  assert.is_true(bags)
end)

it("kills made outside begin/end are not recorded", function()
  w.kill_share:killed(2102, 30)
  w.log:accept(92103)
  assert.same({}, (w.kill_share:on_accept(92103)))
end)

it("a closed record gives nothing", function()
  w.kill_share:begin_record(9); w.kill_share:killed(2102, 30); w.kill_share:end_record()
  w.kill_share:close_through(8)
  w.log:accept(92102)
  assert.equal(10, (w.kill_share:on_accept(92102))[1].items)
  w.kill_share:close_through(9)
  w.log:accept(92103)
  assert.same({}, (w.kill_share:on_accept(92103)))
end)

it("close_all closes every record", function()
  w.kill_share:begin_record(99); w.kill_share:killed(2102, 30); w.kill_share:end_record()
  w.kill_share:close_all()
  w.log:accept(92103)
  assert.same({}, (w.kill_share:on_accept(92103)))
end)
```

`actions_quest_spec.lua`:
```lua
it("an accept inside an open record's span gets its kills and fires the events", function()
  local ctx, E, w = setup()
  actions.perform(ctx, step("A", { 92102 }))
  w.kill_share:begin_record(9)
  actions.perform(ctx, step("C", { 92102 }))    -- 75 Shadowmancer kills
  w.kill_share:end_record()
  E.fired = {}
  local o = actions.perform(ctx, step("A", { 92103 }))
  assert.same({ { qid = 92103, index = 1, kills = 75, items = 20 } }, o.shared)
  assert.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
  assert.is_nil(actions.perform(ctx, step("C", { 92103 })).kills)
end)

it("an accept with no open record is unchanged", function()
  local ctx, E = setup()
  local o = actions.perform(ctx, step("A", { 92103 }))
  assert.is_nil(o.shared)
  assert.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, names(E))
end)
```

- [ ] **Step 2: Run** both spec files — Expected: the new tests fail.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .` — Expected: all pass.
- [ ] **Step 5: Commit** `feat: Credit a new quest from the kills of open sticky rows`

---

### Task 5: `run.lua` hooks and the run log

**Files:**
- Modify: `src/hwc/driver/run.lua` (`Driver:act`, `Driver:iterate`'s sticky branch, `Driver:open`, `Driver:snapshot`, `Driver:perform_offguide`), `spec/helpers/driver_fixtures.lua`
- Test: `spec/driver/run_spec.lua`

**Interfaces:**
- Consumes: Task 4's record functions; `out.kills`, `out.shared`.
- Produces:
  - `Driver:unsticky_index(row) -> index|nil`: nil when `row.tags.unsticky` is set (`S!US`). Otherwise the first step after `row.index` in the current guide (`E:step(i)` up to `E:num_steps()`) with `tags.unsticky` set, `tags.sticky` unset, the same `action`, and the same `qids` list (when the row has no qids, the same `name`).
  - In `iterate`'s sticky branch only: `ks:begin_record(us)` before `self:act(sticky, …)` when `us` is non-nil, `ks:end_record()` after.
  - `Driver:act` calls `ks:close_through(step.index)` before `self.perform`, except for the sticky row being recorded.
  - `Driver:open` calls `ks:close_all()`.
  - `Driver:snapshot` copies `out.kills` and `out.shared` into `outcome`; `perform_offguide`'s entry carries `kills` and `shared`.
  - Scripted engine: a step with `after = i` is left out of `rows()` and `current()` until index `i` is completed.

- [ ] **Step 1: Write the failing tests.** Add a `drive_real(guides, script)` helper to `run_spec.lua`: `fx.setup()` for a real World, `fx.scripted_engine(guides, script, "G1", w)`, and `opts.perform = function(c, s) E.pending = { gid = E.cur_gid, index = s.index }; return actions.perform(c, s) end`. Returns `log, E, w`.

```lua
describe("shared kills across a sticky group (40_44_Riverglades 180-196)", function()
  local S, US = { sticky = true }, { unsticky = true }
  local function sunnyglade()
    return one_guide({
      { action = "A", name = "Saving", qids = { 92101 } },
      { action = "A", name = "Trinkets", qids = { 92102 } },
      { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 2 },
      { action = "C", name = "Trinkets", qids = { 92102 }, sticky = true, tags = S, after = 2 },
      { action = "A", name = "Biting", qids = { 92103 } },
      { action = "C", name = "Biting", qids = { 92103 }, sticky = true, tags = S, after = 5 },
      { action = "C", name = "Biting", qids = { 92103 }, tags = US },
      { action = "C", name = "Trinkets", qids = { 92102 }, tags = US },
      { action = "C", name = "Saving", qids = { 92101 }, tags = US },
    })
  end
  local script = { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3, 9 } },
    { complete = { 4, 8 } }, { complete = { 5 } }, { complete = { 6, 7 } } } }

  local function by_index(log, i)
    for _, s in ipairs(log.steps) do if s.index == i then return s end end
  end
  local function total_kills(log)
    local n = 0
    for _, s in ipairs(log.steps) do
      for _, k in ipairs(s.outcome.kills or {}) do n = n + k.count end
    end
    return n
  end

  it("costs 83 kills, not 159", function()
    local log = drive_real(sunnyglade(), script)
    assert.same({ { npc = 2101, count = 8 }, { npc = 2102, count = 8 }, { npc = 2103, count = 8 } },
      by_index(log, 3).outcome.kills)
    assert.same({ { npc = 2102, count = 59 } }, by_index(log, 4).outcome.kills)
    assert.same({ { qid = 92103, index = 1, kills = 83, items = 20 } }, by_index(log, 5).outcome.shared)
    assert.is_nil(by_index(log, 6).outcome.kills)
    assert.equal(83, total_kills(log))
  end)

  it("gives nothing to a quest accepted after the US lines", function()
    local g = one_guide({
      { action = "A", name = "Saving", qids = { 92101 } },
      { action = "A", name = "Trinkets", qids = { 92102 } },
      { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 2 },
      { action = "C", name = "Trinkets", qids = { 92102 }, sticky = true, tags = S, after = 2 },
      { action = "C", name = "Trinkets", qids = { 92102 }, tags = US },
      { action = "C", name = "Saving", qids = { 92101 }, tags = US },
      { action = "A", name = "Biting", qids = { 92103 } },
      { action = "C", name = "Biting", qids = { 92103 } },
    })
    local log = drive_real(g, { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3, 6 } },
      { complete = { 4, 5 } }, nil, nil, { complete = { 7 } }, { complete = { 8 } } } })
    assert.is_nil(by_index(log, 7).outcome.shared)
    assert.same({ { npc = 2102, count = 60 } }, by_index(log, 8).outcome.kills)
  end)

  it("leaves no record for a row tagged S!US", function()
    local g = one_guide({
      { action = "A", name = "Trinkets", qids = { 92102 } },
      { action = "C", name = "Trinkets", qids = { 92102 }, sticky = true, tags = { sticky = true, unsticky = true }, after = 1 },
      { action = "A", name = "Biting", qids = { 92103 } },
      { action = "C", name = "Biting", qids = { 92103 } },
      { action = "C", name = "Trinkets", qids = { 92102 }, tags = US },
    })
    local log = drive_real(g, { G1 = { { complete = { 1 } }, { complete = { 2, 5 } }, { complete = { 3 } }, { complete = { 4 } } } })
    assert.is_nil(by_index(log, 3).outcome.shared)
  end)

  it("matches a questless sticky row to its US step by action and name", function()
    -- K "Boss" S with L|5101 2| (6 kills), a different K "Other" US first, K "Boss" US last:
    -- the record must stay open past "Other", so the accept between them is credited.
    local g = one_guide({
      { action = "K", name = "Boss", sticky = true, tags = { sticky = true, lootitem = "5101 2" } },
      { action = "K", name = "Other", tags = { unsticky = true, lootitem = "5101 2" } },
      { action = "A", name = "Biting", qids = { 92103 } },
      { action = "K", name = "Boss", tags = { unsticky = true, lootitem = "5101 2" } },
    })
    local log = drive_real(g, { G1 = { { complete = { 1, 4 } }, { complete = { 2 } }, { complete = { 3 } } } })
    assert.same({ { qid = 92103, index = 1, kills = 6, items = 2 } }, by_index(log, 3).outcome.shared)
  end)
end)

it("copies an outcome's kills and shared into the step snapshot and the off-guide entry", function()
  -- Scripted perform: pass `kills` and `shared` through from a step's scripted `outcome`
  -- (spec/helpers/driver_fixtures.lua E.perform), then:
  local k, sh = { { npc = 1, count = 2 } }, { { qid = 9, index = 1, kills = 2, progress = 2 } }
  local log = drive(one_guide({ { action = "C", name = "x", qids = { 183 }, outcome = { kind = "acted", kills = k, shared = sh } } }),
    { G1 = completes(1) })
  assert.same(k, log.steps[1].outcome.kills)
  assert.same(sh, log.steps[1].outcome.shared)
end)
```
Also extend the file's existing hidden-use (off-guide `U`) test: give its `U` step the same scripted `kills` and assert `log.offguide[1].kills` equals it.

- [ ] **Step 2: Run** `~/.luarocks/bin/busted spec/driver/run_spec.lua` — Expected: the new tests fail (no `after` support, no `kills` in snapshots, 143 kills).
- [ ] **Step 3: Implement** the fixture's `after`, then the `run.lua` interfaces.
- [ ] **Step 4: Run** `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .` — Expected: all pass; every existing `run_spec` test unchanged.
- [ ] **Step 5: Commit** `fix: Share an open sticky row's kills with quests accepted before its US line`

---

### Task 6: Hand-checked drop rates in the counts file

**Files:**
- Modify: `src/hwc/catalog/init.lua` (`load_counts`, `Catalog:item`, `build_quest` notes), `catalog/counts.example.json`, `spec/fixtures/catalog/counts.json`, `spec/helpers/driver_fixtures.lua`
- Test: `spec/catalog/catalog_spec.lua`, `spec/driver/actions_quest_spec.lua`

**Interfaces:**
- Consumes: Task 1's `stack` / `from` handling in `kills.lua`.
- Produces:
  - `Catalog.counts_item_problem(entry) -> string|nil`: nil when `entry` is `{ source = <non-empty string>, drops = { { npc = <number>, rate = <number above 0, at most 1>, stack = <number, at least 1, optional> }, … } }` with at least one drop. Messages: `"is not an object"`, `"has no source"`, `"has no drops"`, `"drop <i> needs a numeric npc, a rate above 0 and at most 1, and a stack of at least 1 when given"`.
  - `load_counts` checks `obj.items` and errors with `hwc: catalog: <path>: item <id> <problem>`; `self.item_rates` holds the section (`{}` when absent). `self.counts` is unchanged.
  - `Catalog:item(id)`: for an item in `item_rates`, each file drop replaces the QuestieDB drop for the same mob or is appended, as `{ npc, rate, stack, from = "counts file" }`; drops stay sorted by mob. A file mob with no `Catalog:npc` is left out and noted in `item.notes` as `"counts file: npc <id> is not in the catalog"`. An item QuestieDB lacks is still nil.
  - `build_quest`: for each item objective whose first item id is in `item_rates`, the note `"item <id> drop rates from the counts file (<source>)"`.

Fixture `counts.json` gains:
```json
"items": {
  "5103": {"source": "fixture hand check", "drops": [{"npc": 2102, "rate": 0.5, "stack": 2}, {"npc": 9999, "rate": 0.1}]},
  "5102": {"source": "fixture hand check", "drops": [{"npc": 2104, "rate": 0.25}]}
}
```
`new_catalog` in `spec/helpers/driver_fixtures.lua` loads no counts file, so the numbers in Tasks 2–5 do not move. Add an `opts.counts` pass-through there (`counts = FIX .. "/counts.json"` when set) for the action spec below.

- [ ] **Step 1: Write the failing tests.** In `catalog_spec.lua`, `cat` is the file's fixture catalog loaded with `counts = FIX .. "/counts.json"`, and `load_with(path)` loads one with that counts path (use the file's existing helpers, including `counts_file(body)` and `has_note`).

```lua
describe("counts file item drop rates", function()
  it("replaces a QuestieDB rate, keeps the others, and marks where it came from", function()
    assert.same({ { npc = 2102, rate = 0.5, stack = 2, from = "counts file" }, { npc = 2103, rate = 0.25 } },
      cat:item(5103).drops)
  end)
  it("adds a dropper QuestieDB does not list", function()
    local d = cat:item(5102).drops
    assert.same({ npc = 2104, rate = 0.25, from = "counts file" }, d[#d])
  end)
  it("leaves out and notes a mob the catalog does not know", function()
    assert.same({ "counts file: npc 9999 is not in the catalog" }, cat:item(5103).notes)
  end)
  it("notes the source on a quest whose item uses a file rate", function()
    assert.is_true(has_note(cat:quest(1133), "item 5103 drop rates from the counts file (fixture hand check)"))
  end)
  it("leaves an item with no entry as QuestieDB has it", function()
    assert.same({ { npc = 2001, rate = 0.5 }, { npc = 2003, rate = 0.25 } }, cat:item(5001).drops)
  end)
  it("refuses a malformed entry by item id", function()
    for body, problem in pairs({
      ['{"items":{"5103":{"drops":[{"npc":1,"rate":0.5}]}}}'] = "item 5103 has no source",
      ['{"items":{"5103":{"source":"x","drops":[]}}}'] = "item 5103 has no drops",
      ['{"items":{"5103":{"source":"x","drops":[{"npc":1,"rate":0}]}}}'] = "item 5103 drop 1 needs",
      ['{"items":{"5103":{"source":"x","drops":[{"npc":1,"rate":1.5}]}}}'] = "item 5103 drop 1 needs",
      ['{"items":{"5103":{"source":"x","drops":[{"npc":1,"rate":0.5,"stack":0.5}]}}}'] = "item 5103 drop 1 needs",
    }) do
      local ok, err = pcall(load_with, counts_file(body))
      assert.is_false(ok)
      assert.matches(problem, err, 1, true)
    end
  end)
  it("loads a file with no items section as before", function()
    assert.same({}, load_with(counts_file('{"quests":{}}')).item_rates)
  end)
end)
```
Quest 1133 is new in `questie_source.lua`: "Fixture Sigils Catalog", item objective 5103, text `"Get 4 Fixture Sigil."` (`catalog_spec.lua`'s catalog does not read `actions_quests.lua`).

In `actions_quest_spec.lua`:

```lua
it("a file rate with a stack sets the kills and is named in the outcome", function()
  local ctx = setup(nil, nil, { counts = true })
  actions.perform(ctx, step("A", { 92104 }))                 -- 4 sigils: 2 drops of 2 at 0.5
  local o = actions.perform(ctx, step("C", { 92104 }))
  assert.same({ { npc = 2102, count = 7, rate = 0.5, stack = 2, rate_from = "counts file" } }, o.kills)
end)
```

- [ ] **Step 2: Run** `~/.luarocks/bin/busted spec/catalog spec/driver/actions_quest_spec.lua` — Expected: the new tests fail.
- [ ] **Step 3: Implement**, and add an `items` example to `catalog/counts.example.json` (the design's JSON shape, with a `source` that says how it was checked).
- [ ] **Step 4: Run** `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .` — Expected: all pass.
- [ ] **Step 5: Commit** `feat: Take hand-checked drop rates and stack sizes from the counts file`

---

### Task 7: Check against real guides, then document

**Files:**
- Modify: `README.md` ("World and catalog"), `CLAUDE.md` (module map and Active Entropy, through `Skill(claude-md-management:revise-claude-md)`)

- [ ] **Step 1: Run the slow specs** `~/.luarocks/bin/busted --tags=slow` — Expected: pass. A failure here is a real-engine difference: use `superpowers:systematic-debugging`, no patching of the spec.
- [ ] **Step 2: Riverglades run, no rates** (same command as Task 1 Step 1, `--out <scratchpad>/after`). From the run log, for guide lines 180–196 print each step's `line`, `name`, `outcome.kills`, `outcome.shared`.
  Expected: line 180 pays 24 kills, line 181 pays 59, the accept at line 191 shares 20 Twilight Finger Bones (item 267073) to quest 94961, kills over lines 180–196 sum to 83. Line 192 has no entry or no `kills`.
- [ ] **Step 2b: Add the two Sunnyglade items to `local/catalog/counts.json`** (Brendan's local file, git-ignored; keep every existing entry). Source text for both: `"Wowhead Forever item page, read 2026-12-03 (drops/kills); stack 1-3 in equal thirds; lower bound: kills include players without the quest; progressive loot not modelled"`.
  - `266425` Twilight Charm: `256798` rate 0.224, `254560` rate 0.1725; stack 2.
  - `267073` Twilight Finger Bone: `256798` rate 0.1773, `256952` rate 0.1551, `254560` rate 0.1518, stack 2; `260969` rate 0.0064, stack 1.8.

  Run Riverglades again to `<scratchpad>/after-rates`.
  Expected: line 180 pays 24 (8 kills of one mob are fewer than a drop needs, so no charms are shared); line 181 pays 69 Twilight Neophyte kills (`for_drop(0.224, 13)` = 77, less the 8 unused); each `kills` entry for the two items shows `rate_from = "counts file"`; the total over lines 180–196 is about 100. Work each number out by hand from the rule and put the arithmetic in the PR description; a number the rule does not give is a bug.
- [ ] **Step 3: Full Dwarf Warrior chain** to `<scratchpad>/after`, then:
  - `hwc diff` (see `hwc diff --help`) of the before and after findings.
  - List every after-run step with a non-empty `shared`.
  - Compare the before and after step sequences (`gid`, `index`, `action`, `outcome.kind`) and list the first difference in each guide.
  Expected: every changed finding and every sequence difference traces to a step in the `shared` list (a quest progressed early, or less XP). Write the list into the PR description. Anything that does not trace is a bug: stop and debug it.
- [ ] **Step 4: README.** In "World and catalog", add a short "Shared kills" subsection: the rule; the sticky-row span; what stays unshared (quests never held together, level grinds); the two unverified facts from the spec; the run log's `kills` and `shared` fields. In "Objective counts", describe the `items` section: `rate`, `stack`, precedence over QuestieDB, the 90% rule applied to drops needed, and that progressive loot is not modelled.
- [ ] **Step 5: CLAUDE.md.** Add `kill_share` to the `world/` row's role and, under Active Entropy item 2, one sentence that `credit_objective` and `perform_accept` now also move other quests' progress.
- [ ] **Step 6: Run** `~/.luarocks/bin/busted && ~/.luarocks/bin/luacheck .` — Expected: pass.
- [ ] **Step 7: Commit** `docs: Describe shared kill credit`
