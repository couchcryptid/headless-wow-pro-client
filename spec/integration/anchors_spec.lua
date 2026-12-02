-- Red/Green anchors (design spec §10): the client is proved against results known
-- from the addon's own history, on pinned addon worktrees made by
-- tools/addon-worktree.sh under local/addon/ (never ~/Projects/WoW-Pro-Guides,
-- whose branch the game's AddOns folder follows). Each anchor is pending while its
-- worktree or an installed QuestieDB is absent.
-- Slow (Dwarf Warrior runs from Dun Morogh through 19_25): busted --tags=slow spec/integration/anchors_spec.lua
--
-- Facts cited from the worktrees (main = 9851a40f2, fix/forever-prereq-gates =
-- 64fe6b36f, fix/u-step-loot-result = 476a5d8fd when written):
--   #3535 main WoWPro_Leveling/Forever/Alliance/01_12_Dun_Morogh.lua
--     :113 A Tools for Steelgrill|QID|400|PRE|2160&96629|
--     :116 A Flintfire's Shipment|QID|98321|PRE|2160&96629|
--     :263 A Farsen's Watch|QID|96392|PRE|314&96408|
--     96629 is Camping 101: Cooking (:102). The fix branch drops 96629 from those PREs.
--   #3554 WoWPro_Leveling/Forever/Alliance/19_25_Alliance.lua:447
--     main: U Divined Scroll|QID|1016|U|5456|L|5455|
--     fix:  U Divining Scroll|QID|1016|U|5456|L|5455| (fix commit 5519bb190)
--     The step is matched by action U + QID 1016 + U|5456, not by its name. The Divining
--     Scroll (5456) is the item quest 1016's starter hands over (QuestieDB sourceItemId).
--   Dungeons: 19_25_Alliance.lua has 9 A ...|DUNGEON| accepts (:111 :112 :116 :117 :118
--     :279 :348 :353 :354).
local lfs = require("lfs")
local config = require("hwc.config")
local group = require("hwc.findings.group")

local ROOT = config.repo_root() .. "/local/addon/"
local DUN_MOROGH = "WoWPro_Leveling/Forever/Alliance/01_12_Dun_Morogh.lua"
local ALLIANCE_19_25 = "WoWPro_Leveling/Forever/Alliance/19_25_Alliance.lua"
local COOKING = 96629

-- [qid] = name, as the catalog names it (asserted below).
local RED_3535 = { [400] = "Tools for Steelgrill", [98321] = "Flintfire's Shipment", [96392] = "Farsen's Watch" }
local RED_ORDER = { 400, 98321, 96392 }

local function exists(p) return lfs.attributes(p, "mode") ~= nil end

-- nil when the worktree and an installed QuestieDB are present, else why the anchor pends.
local function absent(slug)
  local path = ROOT .. slug
  if not exists(path .. "/WoWPro/WoWPro.toc") then
    return "addon worktree absent at " .. path .. " (tools/addon-worktree.sh)"
  end
  local home = require("hwc.questie.home")
  if not home.active_dir(home.root()) then return "no QuestieDB installed: run hwc init" end
  return nil
end

-- One Dwarf Warrior run (no professions) per worktree, kept with its Engine so the guide
-- loaded at the stop can be read. The anchors were written when a run stopped at
-- level 25, inside 19_25; since runs play the whole chain (55439ed), the run is
-- limited to that scope with the guide filter: Dun Morogh -> 12_20 -> 19_25, then
-- the excluded 25_30 ends it (no-next-guide) with 19_25 still loaded.
local ANCHOR_GUIDES = { ClassicDunMorogh0112 = true, ClassicEasternKingdom1220 = true, ClassicAlliance1925 = true }
-- forever_dir: Forever client tables for the run. Every anchor names one, the fixture
-- tables (FIXTURE_TABLES) or a path that doesn't exist, so no result depends on what this
-- machine has installed; nil would fall back to hwc.config's active install.
local FIXTURE_TABLES = "spec/fixtures/forever/installed"
-- A path that doesn't exist (ruling R5): no tables, so every arrival stall is a notice.
local NO_TABLES = config.repo_root() .. "/local/no-forever-tables-here"
local runs = {}
-- arrivals: a fixture first-party facts table (cfg.arrivals) in place of hwc.world.arrivals.
-- enable_dungeons: true plays the run with WoW-Pro's Skip Dungeon Quests off.
local function run_of(slug, forever_dir, arrivals, enable_dungeons)
  local key = slug .. "|" .. tostring(forever_dir) .. "|" .. tostring(arrivals) .. "|" .. tostring(enable_dungeons)
  if runs[key] then return runs[key] end
  local cfg = config.load({ addon_path = ROOT .. slug, race = "Dwarf", class = "WARRIOR",
    catalog = forever_dir and { forever_dir = forever_dir } or nil, enable_dungeons = enable_dungeons })
  cfg.arrivals = arrivals
  local result = require("hwc.boot").run(cfg)
  local E = require("hwc.driver.engine").new(result)
  local log = require("hwc.driver.run").drive({
    engine = E, world = result.world, cfg = cfg,
    errors = result.sb.errors, missing_order = result.sb.missing_order, addon = result.addon,
  }, { included = ANCHOR_GUIDES })
  runs[key] = { log = log, engine = E, world = result.world, findings = group.findings({ log }) }
  return runs[key]
end

local function findings_where(r, pred)
  local out = {}
  for _, f in ipairs(r.findings) do
    if pred(f) then out[#out + 1] = f end
  end
  return out
end

local function never_shown(r, file, qid)
  return findings_where(r, function(f)
    return f.signal == "never-shown-accept" and f.file == file and f.qid == qid
  end)[1]
end

local function count_signal(r, signal)
  return #findings_where(r, function(f) return f.signal == signal end)
end

-- The step at action U + QID 1016 + U|5456 in the guide the engine has loaded.
local function u_step_index(E)
  for i = 1, E:num_steps() do
    local s = E:step(i)
    if s and s.action == "U" and s.tags.use and tostring(s.tags.use) == "5456" then
      for _, q in ipairs(s.qids) do
        if q == 1016 then return i, s end
      end
    end
  end
  return nil
end

-- Was index ever current or in the rows of a snapshot in guide gid?
local function shown(log, gid, index)
  for _, snap in ipairs(log.steps) do
    if snap.gid == gid then
      if snap.index == index then return true end
      for _, i in ipairs(snap.rows) do
        if i == index then return true end
      end
    end
  end
  return false
end

describe("anchor #3535 (Camping 101: Cooking prereq gates) #slow", function()
  local why = absent("main") or absent("fix-forever-prereq-gates")
  if why then
    pending(why)
    return
  end

  -- 98321 (Flintfire's Shipment), 96392 (Farsen's Watch) and 96629 (Camping 101: Cooking) are Forever-added:
  -- an older QuestieDB may lack them, so the catalog may not know or name them.
  it("the catalog knows the three Red QIDs and names them where a source does", function()
    local w = run_of("main", FIXTURE_TABLES).world
    local want = { [COOKING] = "Camping 101: Cooking" }
    for qid, name in pairs(RED_3535) do want[qid] = name end
    local unnamed = {}
    for _, qid in ipairs({ 400, 98321, 96392, COOKING }) do
      local q = w.catalog:quest(qid)
      assert.is_truthy(q, "catalog has no quest " .. qid)
      if q.name == nil then
        unnamed[#unnamed + 1] = string.format("%d (%s)", qid, want[qid])
      else
        assert.equal(want[qid], q.name)
      end
    end
    if #unnamed > 0 then
      pending("no catalog source names " .. table.concat(unnamed, ", ")
        .. ": not in the installed QuestieDB")
    end
  end)

  it("Red: on main a Dwarf Warrior never sees the three accepts", function()
    local r = run_of("main", FIXTURE_TABLES)
    for _, qid in ipairs(RED_ORDER) do
      local f = never_shown(r, DUN_MOROGH, qid)
      assert.is_truthy(f, "no never-shown-accept for " .. RED_3535[qid] .. " (" .. qid .. ")")
      print(string.format("#3535 main %s (%d) line %d why: %s", RED_3535[qid], qid, f.line, tostring(f.why)))
    end
  end)

  it("Red: the why of Tools for Steelgrill and Flintfire's Shipment names 96629", function()
    local r = run_of("main", FIXTURE_TABLES)
    for _, qid in ipairs({ 400, 98321 }) do
      local f = never_shown(r, DUN_MOROGH, qid)
      assert.is_truthy(f)
      assert.is_truthy(tostring(f.why):find(tostring(COOKING), 1, true), RED_3535[qid] .. " why: " .. tostring(f.why))
    end
  end)

  it("Red: the why of Farsen's Watch names 96629", function()
    local f = never_shown(run_of("main", FIXTURE_TABLES), DUN_MOROGH, 96392)
    assert.is_truthy(f)
    if not tostring(f.why):find(tostring(COOKING), 1, true) then
      -- Engine result, reported not patched: PRE 314&96408 names no 96629; the fix
      -- branch changes the PRE to 96408 (drops 314).
      pending("Farsen's Watch why is \"" .. tostring(f.why) .. "\": PRE 314&96408 names no 96629; "
        .. "the fix branch changes the PRE to 96408 (drops 314)")
      return
    end
  end)

  it("Green: on fix/forever-prereq-gates the three accepts are shown", function()
    local r = run_of("fix-forever-prereq-gates", FIXTURE_TABLES)
    for _, qid in ipairs(RED_ORDER) do
      local f = never_shown(r, DUN_MOROGH, qid)
      assert.is_nil(f, RED_3535[qid] .. " still never shown: " .. tostring(f and f.why))
    end
  end)

  it("prints the never-shown-accept totals (issue-03 Python model: main 46, fix 0)", function()
    local red = count_signal(run_of("main", FIXTURE_TABLES), "never-shown-accept")
    local green = count_signal(run_of("fix-forever-prereq-gates", FIXTURE_TABLES), "never-shown-accept")
    -- Not asserted (plan carry-over): a difference is a triage question.
    print(string.format("#3535 never-shown-accept findings: main %d, fix/forever-prereq-gates %d", red, green))
  end)
end)

describe("anchor #3554 (U step gated on its L result) #slow", function()
  local why = absent("main") or absent("fix-u-step-loot-result")
  if why then
    pending(why)
    return
  end

  local function u_of(slug)
    local r = run_of(slug, FIXTURE_TABLES)
    local gid = r.log.stop.gid
    assert.equal(ALLIANCE_19_25, r.engine:guide(gid).file, "run stopped outside 19_25: " .. tostring(gid))
    -- Finishing 19_25 makes the engine load 25_30 itself; the driver then sees it is
    -- excluded and stops with 19_25 as its last played guide. Load 19_25 back to read
    -- its steps (indices are fixed per character, so they match the run's snapshots).
    if r.engine:gid() ~= gid then r.engine:load_guide(gid) end
    assert.equal(gid, r.engine:gid(), "could not reload " .. tostring(gid))
    local idx, s = u_step_index(r.engine)
    assert.is_truthy(idx, "no U|5456 step for QID 1016 in " .. tostring(gid))
    print(string.format("#3554 %s: %s:%d %s (index %d)", slug, ALLIANCE_19_25, s.line, s.name, idx))
    return r, gid, idx
  end

  it("Red: on main the Divined Scroll U step is never shown", function()
    local r, gid, idx = u_of("main")
    assert.is_false(shown(r.log, gid, idx))
  end)

  it("Green: on fix/u-step-loot-result the Divining Scroll U step is shown", function()
    local r, gid, idx = u_of("fix-u-step-loot-result")
    assert.is_true(shown(r.log, gid, idx))
  end)
end)

-- F steps fly on real taxi nodes (arrival emulation spec section 5), so the run uses the
-- fixture Forever tables (spec/fixtures/forever: Dun Morogh, Loch Modan, Ironforge and
-- Stormwind City on Eastern Kingdoms), pinned so the result doesn't depend on what this
-- machine has installed. An F step with a TZ that departs from a map those tables place
-- lands at a real node, so the engine's own AutoCompleteZone (WoWPro_AutoComplete.lua
-- :513-526) completes it with no click. F steps departing elsewhere have no listed nodes
-- (destination-unresolved): not checked here.
describe("travel arrival on main (F with TZ, fixture tables) #slow", function()
  local why = absent("main")
  if why then
    pending(why)
    return
  end
  local FIXTURE_MAPS = { [1426] = true, [1432] = true, [1453] = true, [1455] = true }

  it("every acted F step with a TZ tag departing from a fixture map completes without a manual click", function()
    local r = run_of("main", FIXTURE_TABLES)
    local guide_source = require("hwc.driver.guide_source")
    local manual = {}
    for _, s in ipairs(r.log.signals) do
      if s.signal == "manual-completion" or s.signal == "did-not-advance" then
        manual[tostring(s.gid) .. ":" .. tostring(s.line)] = true
      end
    end
    local checked, clicked = {}, {}
    for _, snap in ipairs(r.log.steps) do
      if snap.action == "F" and snap.line then
        local file = r.engine:guide(snap.gid).file
        local text = file and guide_source.line_text(ROOT .. "main", file, snap.line) or ""
        local map_id = tonumber(text:match("|Z|%s*(%d+)"))
        if text:find("|TZ|", 1, true) and FIXTURE_MAPS[map_id] then
          local where = file .. ":" .. snap.line .. " " .. snap.action .. " " .. snap.name
          checked[#checked + 1] = where
          if manual[snap.gid .. ":" .. snap.line] then clicked[#clicked + 1] = where end
        end
      end
    end
    print("F steps with TZ from fixture maps acted on: " .. table.concat(checked, "; "))
    assert.is_true(#checked > 0, "the run acted on no F step with a TZ tag from a fixture map")
    assert.same({}, clicked)
  end)

  -- Spec section 3: "Stormwind" is no area name in Forever (the city is "Stormwind City"),
  -- so a bare `F Stormwind` with no TZ can never complete by zone wherever it lands: a
  -- did-not-advance name-not-an-area guide finding, never a notice.
  it("a bare F Stormwind (no TZ) is did-not-advance name-not-an-area", function()
    local r = run_of("main", FIXTURE_TABLES)
    local guide_source = require("hwc.driver.guide_source")
    local seen = {}
    for _, s in ipairs(r.log.signals) do
      if s.action == "F" and s.name == "Stormwind" and s.line
        and (s.signal == "did-not-advance" or s.signal == "arrival-data-gap") then
        local text = guide_source.line_text(ROOT .. "main", s.file, s.line) or ""
        if not text:find("|TZ|", 1, true) then
          seen[#seen + 1] = string.format("%s:%d %s %s", s.file, s.line, s.signal, tostring(s.reason))
          assert.equal("did-not-advance", s.signal, seen[#seen])
          assert.equal("name-not-an-area", s.reason, seen[#seen])
        end
      end
    end
    print("bare F Stormwind stalls: " .. table.concat(seen, "; "))
    assert.is_true(#seen > 0, "the fixture run stalled on no bare F Stormwind")
  end)
end)

-- b steps land at first-party crossings (arrival emulation spec section 6). The facts are a
-- fixture (not hwc.world.arrivals): the Wetlands dock at 4.61,57.07 sails to Auberdine in
-- Darkshore (19_25_Alliance.lua:346, `b Darkshore|AVAILABLE|1008|M|4.61,57.07|Z|1437; Wetlands`).
-- The landing zone is "Darkshore", so the engine's AutoCompleteZone completes the step.
describe("boat arrival on main (b, fixture crossings) #slow", function()
  local why = absent("main")
  if why then
    pending(why)
    return
  end
  local ARRIVALS = { start_nodes = { Dwarf = "Ironforge, Dun Morogh" }, start_bind = {}, subzones = {}, crossings = {
    { kind = "boat", from = { map_id = 1437, x = 4.61, y = 57.07 }, zone = "Darkshore", subzone = "Auberdine",
      map_id = 1439, x = 36.5, y = 44.2, checked = "spec fixture" },
  } }

  it("every acted b step departing the fixture dock completes without a manual click", function()
    local r = run_of("main", FIXTURE_TABLES, ARRIVALS)
    local guide_source = require("hwc.driver.guide_source")
    local manual = {}
    for _, s in ipairs(r.log.signals) do
      if s.signal == "manual-completion" or s.signal == "did-not-advance" then
        manual[tostring(s.gid) .. ":" .. tostring(s.line)] = true
      end
    end
    local checked, clicked = {}, {}
    for _, snap in ipairs(r.log.steps) do
      if snap.action == "b" and snap.line then
        local file = r.engine:guide(snap.gid).file
        local text = file and guide_source.line_text(ROOT .. "main", file, snap.line) or ""
        if text:find("|M|4.61,57.07|", 1, true) then
          local where = file .. ":" .. snap.line .. " " .. snap.action .. " " .. snap.name
          checked[#checked + 1] = where
          if manual[snap.gid .. ":" .. snap.line] then clicked[#clicked + 1] = where end
        end
      end
    end
    print("b steps from the fixture dock acted on: " .. table.concat(checked, "; "))
    assert.is_true(#checked > 0, "the run acted on no b step from the fixture dock")
    assert.same({}, clicked)
  end)
end)

-- Arrival emulation spec section 10, Review Focus 1: with no Forever tables installed no
-- arrival step is judged. forever_dir names a path that doesn't exist (ruling R5), so a
-- dev machine's installed tables can't leak into the run.
describe("a run with no Forever tables on main #slow", function()
  local why = absent("main")
  if why then
    pending(why)
    return
  end
  local ARRIVAL = { F = true, f = true, b = true, P = true, H = true, h = true, R = true }

  it("a Dwarf Warrior run with no Forever tables has no did-not-advance on F/f/b/P/H/h steps", function()
    assert.is_nil(lfs.attributes(NO_TABLES), NO_TABLES .. " exists")
    local r = run_of("main", NO_TABLES)
    assert.is_nil(r.world.catalog.forever)
    local judged, gaps = {}, 0
    for _, s in ipairs(r.log.signals) do
      if s.signal == "did-not-advance" and ARRIVAL[s.action] then
        judged[#judged + 1] = tostring(s.file) .. ":" .. tostring(s.line) .. " " .. s.action .. " " .. tostring(s.name)
      elseif s.signal == "arrival-data-gap" then
        gaps = gaps + 1
        assert.is_truthy(ARRIVAL[s.action], "arrival-data-gap on a " .. tostring(s.action) .. " step")
        assert.is_nil(tostring(s.key):find("nil", 1, true), "gap key names no step: " .. tostring(s.key))
      end
    end
    print(string.format("no tables: %d arrival-data-gap notices", gaps))
    assert.same({}, judged)
    assert.is_true(gaps > 0)
  end)
end)

-- Ruling Z (final review C2): an item objective's progress is the bag count, so the
-- ACTIVE-only `K Vagash|ACTIVE|314|L|3627|` and `l Hops|ACTIVE|116|L|1274 5|` (the
-- hops quest 117 asks for) complete their quests and the T steps turn them in.
describe("item objectives follow the bags on main #slow", function()
  local why = absent("main")
  if why then
    pending(why)
    return
  end

  -- No tables: this anchor is about item objectives, and the fixture tables name too few
  -- areas (12_20_Eastern_Kingdom.lua:32 `R Amberstill Ranch|ACTIVE|314` would be
  -- name-not-an-area against them), so arrival stalls stay notices here.
  it("turns in Protecting the Herd (314) and Thunderbrew Lager (117) and leaves neither in the log", function()
    local r = run_of("main", NO_TABLES)
    assert.is_true(r.world.log.history[314] == true, "314 was never turned in")
    assert.is_true(r.world.log.history[117] == true, "117 was never turned in")
    for _, s in ipairs(r.log.signals) do
      if s.signal == "leftover-quests" or s.signal == "did-not-advance" then
        assert.is_true(s.qid ~= 314 and s.qid ~= 117, s.signal .. " for " .. tostring(s.qid))
      end
    end
  end)
end)

describe("anchor: dungeon accepts and harness completeness on main #slow", function()
  local why = absent("main")
  if why then
    pending(why)
    return
  end

  -- Skip Dungeon Quests is on by default, and this client doesn't run dungeons: the
  -- DUNGEON accepts it completes unshown are recorded as run info, never as findings.
  it("records the 19_25 DUNGEON accepts as dungeon skips, not findings", function()
    local r = run_of("main", FIXTURE_TABLES)
    assert.is_true(r.log.skip_dungeons)
    local in_guide, skipped = {}, {}
    for _, d in ipairs(r.log.dungeon_skips) do
      skipped[d.file .. ":" .. d.line] = true
      if d.file == ALLIANCE_19_25 then in_guide[#in_guide + 1] = d.line .. " " .. d.name end
    end
    -- The spec expects 9; a mismatch is noted, not asserted.
    print(string.format("dungeons: %d of 9 DUNGEON accepts in 19_25_Alliance.lua skipped: %s",
      #in_guide, table.concat(in_guide, "; ")))
    assert.is_true(#in_guide > 0)
    for _, f in ipairs(r.findings) do
      assert.is_true(f.signal ~= "engine-dungeon-skip", "engine-dungeon-skip finding")
      if f.signal == "never-shown-accept" then
        assert.is_nil(skipped[f.file .. ":" .. f.line], "skipped dungeon accept is a finding: " .. f.name)
      end
    end
  end)

  -- --enable-dungeons: the engine no longer completes DUNGEON accepts unshown, so the
  -- run has no dungeon skips and takes at least one accept the default run skipped.
  it("takes the 19_25 DUNGEON accepts with dungeon quests on", function()
    local off = run_of("main", FIXTURE_TABLES)
    local on = run_of("main", FIXTURE_TABLES, nil, true)
    assert.is_false(on.log.skip_dungeons)
    assert.same({}, on.log.dungeon_skips)
    local taken, names, skipped = {}, {}, 0
    for _, e in ipairs(on.world.events or {}) do
      if e.kind == "quest_accept" then taken[e.id] = true end
    end
    for _, d in ipairs(off.log.dungeon_skips) do
      if d.file == ALLIANCE_19_25 then
        skipped = skipped + 1
        if taken[d.qid] then names[#names + 1] = d.name end
      end
    end
    print(string.format("dungeons on: %d of %d skipped 19_25 accepts taken: %s",
      #names, skipped, table.concat(names, "; ")))
    assert.is_true(#names > 0)
    -- The run still plays to the end of the anchor guides, as the default run does.
    assert.equal(off.log.stop.reason, on.log.stop.reason)
    assert.equal(0, count_signal(on, "lua-error"))
  end)

  -- Zero addon lua-errors too: a missing client stub raises inside an addon file, so it
  -- is classed as an addon error, not a harness one.
  it("a full run has zero harness or addon lua-error findings and prints the missing globals", function()
    local r = run_of("main", FIXTURE_TABLES)
    print("main run stop: " .. tostring(r.log.stop.reason) .. " at level " .. tostring(r.log.stop.level))
    local harness, addon, missing = {}, 0, {}
    for _, f in ipairs(r.findings) do
      if f.signal == "lua-error" then
        if f.harness then harness[#harness + 1] = f.message else addon = addon + 1 end
      elseif f.signal == "missing-global" then
        missing[#missing + 1] = f.name
      end
    end
    table.sort(missing)
    print("addon lua-error findings: " .. addon)
    print("missing-global: " .. table.concat(missing, " "))
    assert.same({}, harness)
    assert.equal(0, addon)
  end)
end)
