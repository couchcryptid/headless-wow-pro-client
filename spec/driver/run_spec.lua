-- The driver loop (design spec §4.4) against a scripted fake engine: which
-- signals it records, when it right-clicks and when it stops.
local fx = dofile("spec/helpers/driver_fixtures.lua")
local run = require("hwc.driver.run")
local actions = require("hwc.driver.actions")

local function drive(guides, script, opts, world)
  world = world or fx.fake_world()
  local E = fx.scripted_engine(guides, script, "G1", world)
  opts = opts or {}
  opts.perform = E.perform
  local log = run.drive({ engine = E, world = world, cfg = { race = "Dwarf", class = "WARRIOR" },
    errors = {}, missing_order = {}, addon = { path = "/x" } }, opts)
  return log, E
end

-- The driver over a real World on the fixture catalog, performing with the real
-- actions.perform; the scripted engine's settle still applies `script`.
local function drive_real(guides, script, extra)
  local _, _, w = fx.setup()
  local E = fx.scripted_engine(guides, script, "G1", w)
  local opts = {
    perform = function(c, s)
      E.pending = { gid = E.cur_gid, index = s.index }
      return actions.perform(c, s)
    end,
  }
  for k, v in pairs(extra or {}) do opts[k] = v end
  local log = run.drive({ engine = E, world = w, cfg = { race = "Dwarf", class = "WARRIOR" },
    errors = {}, missing_order = {}, addon = { path = "/x" } }, opts)
  return log, E, w
end

local function signals(log, name)
  local out = {}
  for _, s in ipairs(log.signals) do
    if s.signal == name then out[#out + 1] = s end
  end
  return out
end

local function kinds(log)
  local out = {}
  for _, s in ipairs(log.signals) do out[#out + 1] = s.signal end
  return out
end

-- A one-guide chain ending in a D step with no next guide.
local function one_guide(steps)
  steps[#steps + 1] = { action = "D", name = "Done" }
  return { G1 = { startlevel = 1, file = "g1.lua", steps = steps } }
end

local function completes(n)
  local s = {}
  for i = 1, n do s[i] = { complete = { i } } end
  return s
end

describe("driver.run", function()
  it("records no signal for a step that completes on its action", function()
    local log, E = drive(one_guide({ { action = "R", name = "Go" } }), { G1 = completes(1) })
    assert.same({ "manual-completion" }, kinds(log)) -- only the closing D
    assert.is_true(signals(log, "manual-completion")[1].expected)
    assert.equal("D", signals(log, "manual-completion")[1].action)
    assert.same({ "G1:2" }, E.manual)
    assert.equal("no-next-guide", log.stop.reason)
    assert.same({ "G1" }, log.guides)
    assert.equal(2, #log.steps)
    assert.equal("Go", log.steps[1].name)
    assert.equal("acted", log.steps[1].outcome.kind)
  end)

  -- Guide-filters final review 1: a git-less addon's identity (git = false and
  -- the TOC version) survives into the run log, which the report header reads.
  it("carries the addon's git flag and version into the log", function()
    local world = fx.fake_world()
    local guides = one_guide({ { action = "R", name = "Go" } })
    local E = fx.scripted_engine(guides, { G1 = completes(1) }, "G1", world)
    local log = run.drive({ engine = E, world = world, cfg = { race = "Dwarf", class = "WARRIOR" },
      errors = {}, missing_order = {}, addon = { path = "/x", git = false, version = "x" } },
      { perform = E.perform })
    assert.is_false(log.addon.git)
    assert.equal("x", log.addon.version)
    assert.equal("/x", log.addon.path)
  end)

  -- Final review minor 2: spec §5.2 "logged as an abstracted-turnin event".
  it("copies an abstracted turn-in into the snapshot outcome", function()
    local log = drive(one_guide({ { action = "A", name = "Camping 101: Cooking", qids = { 96629 },
      outcome = { kind = "acted", abstracted_turnin = 96629 } } }), { G1 = completes(1) })
    assert.equal(96629, log.steps[1].outcome.abstracted_turnin)
  end)

  it("records an expected manual-completion for an N step", function()
    local log = drive(one_guide({ { action = "N", name = "Read this", outcome = { kind = "noop" } } }), {})
    local m = signals(log, "manual-completion")
    assert.equal(2, #m)
    assert.equal("N", m[1].action)
    assert.is_true(m[1].expected)
    assert.same({}, signals(log, "did-not-advance"))
  end)

  it("records did-not-advance for a C that does not complete and right-clicks it once", function()
    local log, E = drive(one_guide({ { action = "C", name = "Kill", qids = { 7 },
      outcome = { kind = "refused", reason = "incomplete" } } }), {})
    local d = signals(log, "did-not-advance")
    assert.equal(1, #d)
    assert.equal("incomplete", d[1].reason)
    assert.equal(7, d[1].qid)
    assert.equal(101, d[1].line)
    assert.equal("g1.lua", d[1].file)
    assert.equal("Done", d[1].after.name)
    -- one click, one signal: the C's click is the did-not-advance, not also a manual-completion
    local m = signals(log, "manual-completion")
    assert.equal(1, #m)
    assert.equal("D", m[1].action)
    assert.same({ "G1:1", "G1:2" }, E.manual)
  end)

  it("counts a step as advanced when its action also completes a sticky row (Review Focus 2)", function()
    local steps = {
      { action = "R", name = "a" },
      { action = "C", name = "sticky", sticky = true },
      { action = "R", name = "b" },
      { action = "T", name = "turn" },
    }
    local log, E = drive(one_guide(steps), { G1 = { { complete = { 1 } }, nil, { complete = { 3 } },
      { complete = { 4, 2 } } } })
    assert.same({}, signals(log, "did-not-advance"))
    assert.same({ "G1:5" }, E.manual)
    assert.same({ "G1:1", "G1:3", "G1:4", "G1:5" }, E.acted)
  end)

  it("performs a shown sticky objective row once, without right-clicking it", function()
    local steps = {
      { action = "C", name = "Kill boars", qids = { 183 }, sticky = true },
      { action = "R", name = "walk" },
      { action = "T", name = "The Boar Hunter", qids = { 183 } },
    }
    -- the sticky's objectives are not complete until the player does them;
    -- the turn-in only completes once they are (the sticky row completes with them)
    local script = { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3 } } } }
    local log, E = drive(one_guide(steps), script)
    assert.same({ "G1:1", "G1:2", "G1:3", "G1:4" }, E.acted)
    assert.same({ "G1:4" }, E.manual)
    assert.same({}, signals(log, "did-not-advance"))
    assert.is_true(log.steps[1].sticky)
  end)

  -- 40_44_Riverglades: K Scaldaron|AVAILABLE|95935|L|271612 1|S!US| has no QID (AVAILABLE
  -- only gates it); looting the head is what shows the item-started accept that follows.
  it("performs a shown sticky loot row that has no QID", function()
    local steps = {
      { action = "K", name = "Scaldaron", sticky = true, tags = { lootitem = "271612 1", available = "95935" } },
      { action = "R", name = "walk" },
    }
    local log, E = drive(one_guide(steps), { G1 = { nil, { complete = { 2 } } } })
    assert.same({ "G1:1", "G1:2", "G1:3" }, E.acted)
    assert.is_true(log.steps[1].sticky)
  end)

  it("performs a sticky loot row with no QID at most once even when it stays shown", function()
    local steps = {
      { action = "K", name = "Scaldaron", sticky = true, tags = { lootitem = "271612 1" } },
      { action = "R", name = "walk" },
      { action = "R", name = "walk more" },
    }
    local log, E = drive(one_guide(steps), { G1 = { nil, { complete = { 2 } }, { complete = { 3 } } } })
    assert.same({ "G1:1", "G1:2", "G1:3", "G1:4" }, E.acted)
    assert.same({}, signals(log, "did-not-advance"))
  end)

  it("performs a sticky row at most once even when it stays shown", function()
    local steps = {
      { action = "C", name = "Kill boars", qids = { 183 }, sticky = true },
      { action = "R", name = "walk" },
      { action = "R", name = "walk more" },
    }
    local log, E = drive(one_guide(steps), { G1 = { nil, { complete = { 2 } }, { complete = { 3 } } } })
    assert.same({ "G1:1", "G1:2", "G1:3", "G1:4" }, E.acted)
    assert.same({}, signals(log, "did-not-advance"))
  end)

  it("fires stuck after the limit when a step comes back after every right-click (Review Focus 3)", function()
    local steps = {}
    for i = 1, 4 do steps[i] = { action = "R", name = "r" .. i } end
    steps[5] = { action = "C", name = "Loot", qids = { 9 } }
    local script = completes(4)
    script[5] = { on_manual = { uncomplete = { 5 } } }
    local log, E = drive(one_guide(steps), { G1 = script })
    assert.equal("stuck", log.stop.reason)
    assert.equal(5, #signals(log, "did-not-advance"))
    local stuck = signals(log, "stuck")
    assert.equal(1, #stuck)
    assert.equal("Loot", stuck[1].name)
    local n5 = 0
    for _, a in ipairs(E.acted) do if a == "G1:5" then n5 = n5 + 1 end end
    assert.equal(5, n5)
  end)

  it("closes G1 when its last action switches the guide inside the settle (Review Focus 1)", function()
    local world = fx.fake_world({}, { 77 })
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = {
        { action = "R", name = "a" },
        { action = "A", name = "Hidden", qids = { 55 }, why = "PRE not met", hidden = true },
        { action = "T", name = "last" },
      } },
      G2 = { startlevel = 5, file = "g2.lua", steps = {
        { action = "R", name = "g2 first" },
        { action = "D", name = "Done" },
      } },
    }
    local script = { G1 = { { complete = { 1 } }, nil, { complete = { 3 }, done = true, switch = "G2" } },
      G2 = completes(1) }
    local log, E = drive(guides, script, {}, world)
    assert.same({ "G1", "G2" }, log.guides)
    local hidden = signals(log, "never-shown-accept")
    assert.equal(1, #hidden)
    assert.equal("G1", hidden[1].gid)
    assert.equal("Hidden", hidden[1].name)
    assert.equal("PRE not met", hidden[1].why)
    assert.equal("g1.lua", hidden[1].file)
    -- 77 has no turn-in step in any guide played: carried past the run, not a signal
    assert.same({}, signals(log, "leftover-quests"))
    assert.same({ { qid = 77 } }, log.carried)
    assert.same({ "G1:1", "G1:3", "G2:1", "G2:2" }, E.acted)
    assert.equal("no-next-guide", log.stop.reason)
  end)

  -- A quest in the log is a finding only once, at the end of the run, and only when the
  -- run reached a turn-in step for it. Carrying a quest into the next guide is normal;
  -- one with no turn-in in the guides played is carried past the run (RunLog.carried).
  it("records one leftover-quests at the reached turn-in step, not one per guide", function()
    local world = fx.fake_world({ [77] = { name = "Wolves" } }, { 77 })
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = {
        { action = "T", name = "Wolves", qids = { 77 } },
        { action = "R", name = "a" },
      } },
      G2 = { startlevel = 5, file = "g2.lua", steps = { { action = "R", name = "b" } } },
    }
    local script = { G1 = { nil, { complete = { 2 }, done = true, switch = "G2" } }, G2 = completes(1) }
    local log = drive(guides, script, {}, world)
    local left = signals(log, "leftover-quests")
    assert.equal(1, #left)
    assert.same({ "G1", "g1.lua", 101, "T", "Wolves", 77, "Wolves" },
      { left[1].gid, left[1].file, left[1].line, left[1].action, left[1].name, left[1].qid, left[1].qname })
    assert.is_nil(left[1].before)
    assert.is_nil(left[1].after)
    assert.same({}, log.carried)
  end)

  it("carries a quest whose turn-in step the run never reached", function()
    local world = fx.fake_world({ [77] = { name = "Wolves" } }, { 77 })
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = { { action = "R", name = "a" } } },
      G2 = { startlevel = 25, file = "g2.lua", steps = { { action = "T", name = "Wolves", qids = { 77 } } } },
    }
    local log = drive(guides, { G1 = { { complete = { 1 }, done = true, switch = "G2" } } }, { max_guides = 2 }, world)
    assert.equal("max-guides", log.stop.reason)
    assert.same({}, signals(log, "leftover-quests"))
    assert.same({ { qid = 77, qname = "Wolves" } }, log.carried)
  end)

  -- A quest accepted in an earlier guide that no guide played turns in is a finding:
  -- only the guide the run stopped in can still turn its quests in after the run.
  it("flags a quest accepted in an earlier guide with no turn-in in scope", function()
    local world = fx.fake_world({ [77] = { name = "Wolves" }, [88] = { name = "Bears" } }, { 77, 88 })
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = {
        { action = "A", name = "Wolves", qids = { 77 } },
        { action = "R", name = "a" },
      } },
      G2 = { startlevel = 5, file = "g2.lua", steps = {
        { action = "A", name = "Bears", qids = { 88 } },
        { action = "R", name = "b" },
      } },
    }
    local script = { G1 = { { complete = { 1 } }, { complete = { 2 }, done = true, switch = "G2" } },
      G2 = completes(2) }
    local log = drive(guides, script, {}, world)
    local left = signals(log, "leftover-quests")
    assert.equal(1, #left)
    assert.same({ "G1", "g1.lua", 101, "A", 77, "not-turned-in" },
      { left[1].gid, left[1].file, left[1].line, left[1].action, left[1].qid, left[1].reason })
    assert.same({ { qid = 88, qname = "Bears" } }, log.carried) -- G2 is where the run stopped
  end)

  -- 01_12_Dun_Morogh.lua:273: Forever quest 95213 has no catalog entry, so its
  -- leftover-quests finding read "Quest 95213 is left in the log" with no name.
  it("names a quest the catalog lacks from the guide's own A step for it", function()
    local world = fx.fake_world({ [96] = { name = "Catalog Name" } }, { 95213, 96 })
    local steps = {
      { action = "A", name = "Stolen Blasting Powder", qids = { 95213 } },
      { action = "T", name = "Stolen Blasting Powder", qids = { 95213 } },
      { action = "T", name = "Guide Name", qids = { 96 } },
    }
    local log = drive(one_guide(steps), { G1 = completes(1) }, {}, world)
    local names = {}
    for _, l in ipairs(signals(log, "leftover-quests")) do names[l.qid] = l.qname end
    assert.equal("Stolen Blasting Powder", names[95213])
    assert.equal("Catalog Name", names[96]) -- the catalog wins when it has a name
  end)

  it("attaches the chain part to a signal, and names the prerequisite a hidden accept waits on", function()
    local world = fx.fake_world({
      [1030] = { name = "Raene's Cleansing", chain = { 9, 11 } },
      [1029] = { name = "Raene's Cleansing", chain = { 8, 11 } },
    })
    local guides = {
      G1 = { startlevel = 1, file = "g1.lua", steps = {
        { action = "R", name = "a" },
        { action = "A", name = "Raene's Cleansing", qids = { 1030 },
          why = "NextStep:PRE&(1029): A mandatory prereq was not met: 1029", hidden = true },
        { action = "D", name = "Done" },
      } },
    }
    local log = drive(guides, { G1 = { { complete = { 1 } }, nil, { complete = { 3 }, done = true } } }, {}, world)
    local hidden = signals(log, "never-shown-accept")
    assert.equal(1, #hidden)
    assert.same({ part = 9, total = 11 }, hidden[1].chain)
    assert.equal("Raene's Cleansing", hidden[1].pre_qname)
    assert.same({ part = 8, total = 11 }, hidden[1].pre_chain)
  end)

  -- Ruling X: an accept the engine skipped because its quest is already done
  -- (WoWPro_Broker.lua:2042, "NextStep(): QID is complete: " .. QID) is not a hidden accept.
  it("records no never-shown-accept for an A step skipped as 'QID is complete', but does for a PRE why", function()
    local guides = {
      G1 = { startlevel = 1, file = "g1.lua", steps = {
        { action = "R", name = "a" },
        { action = "A", name = "Done Before", qids = { 55 }, why = "NextStep(): QID is complete: 55", hidden = true },
        { action = "A", name = "Gated", qids = { 56 },
          why = "NextStep:PRE&(55): A mandatory prereq was not met: 55", hidden = true },
        { action = "D", name = "Done" },
      } },
    }
    local script = { G1 = { { complete = { 1 } }, nil, nil, { complete = { 4 }, done = true } } }
    local log = drive(guides, script, {})
    local hidden = signals(log, "never-shown-accept")
    assert.equal(1, #hidden)
    assert.equal("Gated", hidden[1].name)
  end)

  -- An accept whose quest entered the log or the history anyway hid nothing; an accept
  -- gated by a P| profession the character doesn't know is hidden by design (spec §3:
  -- only a gated accept withheld from a character WITH the skill is a finding).
  it("records no never-shown-accept for a quest that was taken anyway or a profession the character lacks", function()
    local world = fx.fake_world({}, { 57 })
    world.log.history[58] = true
    world.player.skills["Fishing"] = { rank = 1, max = 75 }
    local guides = {
      G1 = { startlevel = 1, file = "g1.lua", steps = {
        { action = "R", name = "a" },
        { action = "A", name = "In Log", qids = { 57 }, why = "Quest in QuestLog", hidden = true },
        { action = "A", name = "Turned In", qids = { 58 }, why = "AutoCompleteQuestUpdate: AutoComplete", hidden = true },
        { action = "A", name = "Camping 101: First Aid", qids = { 59 }, why = "NextStep(): SkippedStep.", hidden = true,
          tags = { prof = "First Aid;129" } },
        { action = "A", name = "Camping 101: Fishing", qids = { 60 }, why = "NextStep(): SkippedStep.", hidden = true,
          tags = { prof = "Fishing;356" } },
        -- Skill level 0: the engine shows it without the profession (WoWPro_Broker.lua:2783-2787),
        -- so hiding it for another reason is still a finding.
        { action = "A", name = "Level Zero Cooking", qids = { 61 }, why = "NextStep:PRE&(9): A mandatory prereq was not met: 9",
          hidden = true, tags = { prof = "Cooking;185;0;0" } },
        { action = "D", name = "Done" },
      } },
    }
    local script = { G1 = { { complete = { 1 } }, nil, nil, nil, nil, nil, { complete = { 7 }, done = true } } }
    local log = drive(guides, script, {}, world)
    local hidden = signals(log, "never-shown-accept")
    assert.equal(2, #hidden)
    assert.equal("Camping 101: Fishing", hidden[1].name)
    assert.equal("Level Zero Cooking", hidden[2].name)
  end)

  it("closes G1 when the right-click on its D step loads G2 (Review Focus 1, manual path)", function()
    local world = fx.fake_world({}, { 77 })
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = {
        { action = "R", name = "a" },
        { action = "A", name = "Hidden", qids = { 55 }, why = "PRE not met", hidden = true },
        { action = "D", name = "Onwards" },
      } },
      G2 = { startlevel = 5, file = "g2.lua", steps = {
        { action = "R", name = "g2 first" },
        { action = "D", name = "Done" },
      } },
    }
    local script = { G1 = { { complete = { 1 } }, nil, { on_manual = { switch = "G2" } } }, G2 = completes(1) }
    local log, E = drive(guides, script, {}, world)
    assert.same({ "G1", "G2" }, log.guides)
    assert.same({ "G1:1", "G1:3", "G2:1", "G2:2" }, E.acted)
    assert.same({ "G1:3", "G2:2" }, E.manual)
    local hidden = signals(log, "never-shown-accept")
    assert.equal(1, #hidden)
    assert.equal("Hidden", hidden[1].name)
    assert.same({}, signals(log, "leftover-quests"))
    assert.same({ { qid = 77 } }, log.carried)
    assert.equal("Onwards", signals(log, "manual-completion")[1].name)
  end)

  -- WoWPro's "Skip Dungeon Quests" (WoWProCharDB.EnableDungeons, on by default) completes
  -- DUNGEON accepts unshown (WoWPro_Broker.lua:2589). This client doesn't run dungeons, so
  -- that's expected: the RunLog records the setting and the skipped accepts, not signals.
  it("records an engine-completed unshown DUNGEON accept as a dungeon skip, not a signal", function()
    local steps = {
      { action = "R", name = "a" },
      { action = "A", name = "Deadmines", qids = { 3 }, tags = { dungeon = "1581" }, hidden = true },
    }
    local log = drive(one_guide(steps), { G1 = { { complete = { 1, 2 } } } })
    assert.same({}, signals(log, "never-shown-accept"))
    assert.is_true(log.skip_dungeons)
    assert.same({ { gid = "G1", file = "g1.lua", line = 102, qid = 3, name = "Deadmines" } }, log.dungeon_skips)
  end)

  -- The guide rank hides a step whose RANK is above it, and a negative RANK at any other
  -- rank (WoWPro_Broker.lua:3594-3610). That is the setting working: run info, not a signal.
  it("records an unshown accept the guide rank hides as a rank skip, not a signal", function()
    local steps = {
      { action = "R", name = "a" },
      { action = "A", name = "Above", qids = { 3 }, tags = { rank = "3" }, why = "NextStep(): SkippedStep.", hidden = true },
      { action = "A", name = "Only At Three", qids = { 4 }, tags = { rank = "-3" }, why = "NextStep(): SkippedStep.", hidden = true },
      { action = "A", name = "At Rank", qids = { 5 }, tags = { rank = "2" }, why = "PRE not met", hidden = true },
      { action = "A", name = "Below", qids = { 6 }, tags = { rank = "1" }, why = "PRE not met", hidden = true },
      { action = "A", name = "Only At Two", qids = { 7 }, tags = { rank = "-2" }, why = "PRE not met", hidden = true },
    }
    local log = drive(one_guide(steps), { G1 = { { complete = { 1 } }, nil, nil, nil, nil, nil, { complete = { 7 }, done = true } } })
    local hidden = signals(log, "never-shown-accept")
    assert.equal(3, #hidden)
    assert.equal("At Rank", hidden[1].name)
    assert.equal("Below", hidden[2].name)
    assert.equal("Only At Two", hidden[3].name)
    assert.same({
      { gid = "G1", file = "g1.lua", line = 102, qid = 3, name = "Above", rank = 3 },
      { gid = "G1", file = "g1.lua", line = 103, qid = 4, name = "Only At Three", rank = -3 },
    }, log.rank_skips)
  end)

  -- A step the rank doesn't hide whose prerequisite's accept it does hide: the guide offers a
  -- quest that can't be taken at this rank. The signal names the cause, wherever the
  -- prerequisite's accept sits in the guide.
  it("names the rank-hidden accept behind a never-shown accept's unmet prerequisite", function()
    local PRE = "NextStep:PRE&(3): A mandatory prereq was not met: 3"
    local one = { action = "A", name = "Part One", qids = { 3 }, tags = { rank = "3" }, why = "NextStep(): SkippedStep.", hidden = true }
    local two = { action = "A", name = "Part Two", qids = { 4 }, why = PRE, hidden = true }
    local other = { action = "A", name = "Other", qids = { 9 }, why = "NextStep:PRE&(8): A mandatory prereq was not met: 8", hidden = true }
    for _, order in ipairs({ { one, two, other }, { two, other, one } }) do
      local steps = { { action = "R", name = "a" }, order[1], order[2], order[3] }
      local log = drive(one_guide(steps), { G1 = { { complete = { 1 } }, nil, nil, nil, { complete = { 5 }, done = true } } })
      local hidden = signals(log, "never-shown-accept")
      assert.equal(2, #hidden)
      local by = {}
      for _, h in ipairs(hidden) do by[h.name] = h end
      local line = order[1] == one and 102 or 104
      assert.same({ rank = 3, played = 2, file = "g1.lua", line = line }, by["Part Two"].pre_rank)
      assert.is_nil(by["Other"].pre_rank)
    end
  end)

  -- An earlier guide's rank skip says nothing once a later guide's own accept gave the quest:
  -- the prerequisite was taken, so the rank is not why the follow-on never showed.
  describe("an earlier guide's rank-hidden accept", function()
    local PRE = "NextStep:PRE&(3): A mandatory prereq was not met: 3"
    local function two_guides(g2_steps)
      return {
        G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = {
          { action = "R", name = "a" },
          { action = "A", name = "Opt", qids = { 3 }, tags = { rank = "3" }, why = "NextStep(): SkippedStep.", hidden = true },
          { action = "T", name = "last" } } },
        G2 = { startlevel = 5, file = "g2.lua", steps = g2_steps },
      }
    end
    local function play_two(guides, script, world, tweak)
      local E = fx.scripted_engine(guides, script, "G1", world)
      local perform = E.perform
      if tweak then perform = tweak(E, perform) end
      local log = run.drive({ engine = E, world = world, cfg = { race = "Dwarf", class = "WARRIOR" },
        errors = {}, missing_order = {}, addon = { path = "/x" } }, { perform = perform })
      return signals(log, "never-shown-accept"), log
    end
    local G1 = { { complete = { 1 } }, nil, { complete = { 3 }, done = true, switch = "G2" } }

    it("is named when the quest is still never taken", function()
      local guides = two_guides({
        { action = "R", name = "b" },
        { action = "A", name = "Next", qids = { 4 }, why = PRE, hidden = true },
        { action = "D", name = "Done" } })
      local hidden = play_two(guides, { G1 = G1, G2 = { { complete = { 1 } }, nil, { complete = { 3 }, done = true } } }, fx.fake_world())
      assert.equal(1, #hidden)
      assert.same({ rank = 3, played = 2, file = "g1.lua", line = 102 }, hidden[1].pre_rank)
    end)

    it("is not named when a later accept gave the quest", function()
      local in_log = {}
      local guides = two_guides({
        { action = "A", name = "Opt again", qids = { 3 } },
        { action = "A", name = "Next", qids = { 4 }, why = PRE, hidden = true },
        { action = "D", name = "Done" } })
      local hidden = play_two(guides, { G1 = G1, G2 = { { complete = { 1 } }, nil, { complete = { 3 }, done = true } } },
        fx.fake_world({}, in_log), function(_, perform)
          return function(ctx, step)
            if step.name == "Opt again" then in_log[#in_log + 1] = 3 end
            return perform(ctx, step)
          end
        end)
      assert.equal(1, #hidden)
      assert.equal("Next", hidden[1].name)
      assert.is_nil(hidden[1].pre_rank)
    end)

    it("is not named when the engine can't say the rank any more", function()
      local guides = two_guides({
        { action = "R", name = "b" },
        { action = "A", name = "Next", qids = { 4 }, why = PRE, hidden = true },
        { action = "D", name = "Done" } })
      local hidden = play_two(guides, { G1 = G1, G2 = { { complete = { 1 } }, nil, { complete = { 3 }, done = true } } },
        fx.fake_world(), function(E, perform)
          local calls = 0
          function E:rank() calls = calls + 1; if calls <= 2 then return 2 end end
          return perform
        end)
      assert.equal(1, #hidden)
      assert.is_nil(hidden[1].pre_rank)
    end)
  end)

  it("tells a step the guide rank hides from one it shows", function()
    local hides = require("hwc.driver.run").hidden_by_rank
    for _, c in ipairs({
      { "1", 1, false }, { "2", 1, true }, { "3", 1, true }, { "-1", 1, false }, { "-3", 1, true },
      { "1", 2, false }, { "2", 2, false }, { "3", 2, true }, { "-2", 2, false }, { "-3", 2, true },
      { "3", 3, false }, { "-3", 3, false }, { "-1", 3, true },
      { nil, 2, false }, { "x", 2, false }, { "3", nil, false },
    }) do
      assert.equal(c[3], hides(c[1], c[2]), "RANK " .. tostring(c[1]) .. " at rank " .. tostring(c[2]))
    end
  end)

  -- WoWPro hides a non-optional U step with an L tag until every L item is in bags
  -- (WoWPro_Broker.lua:2182, why "You don't have the required items for this step.").
  local HIDDEN_USE = "You don't have the required items for this step."
  local function use_step(extra)
    local s = { action = "U", name = "Scroll", qids = { 1016 }, hidden = true, why = HIDDEN_USE,
      tags = { use = "5456", lootitem = { [5455] = 1 } } }
    for k, v in pairs(extra or {}) do s[k] = v end
    return s
  end

  it("records hidden-use-step for a U step hidden until its L items are in bags", function()
    local steps = {
      { action = "A", name = "Q", qids = { 1016 } },
      { action = "l", name = "Q", qids = { 1016 } },
      use_step(),
      { action = "T", name = "Q", qids = { 1016 } },
      { action = "D", name = "Done" },
    }
    local log = drive(one_guide(steps), { G1 = { { complete = { 1, 2, 4, 5 }, done = true } } })
    local hits = signals(log, "hidden-use-step")
    assert.equal(1, #hits)
    assert.equal(103, hits[1].line)
    assert.equal("5456", hits[1].use)
    assert.same({ [5455] = 1 }, hits[1].loot)
    assert.equal(1016, hits[1].qid)
    assert.equal("l", hits[1].before.action)
    assert.equal("T", hits[1].after.action)
  end)

  it("records no hidden-use-step without an L tag, for an optional step, or for another why", function()
    local steps = {
      { action = "R", name = "a" },
      use_step({ tags = { use = "5456" } }),
      use_step({ tags = { use = "5456", lootitem = { [5455] = 1 }, optional = true } }),
      use_step({ why = "Some other reason." }),
      { action = "D", name = "Done" },
    }
    local log = drive(one_guide(steps), { G1 = { { complete = { 1, 5 }, done = true } } })
    assert.same({}, signals(log, "hidden-use-step"))
  end)

  it("keeps a hidden A step with a use item as never-shown-accept", function()
    local steps = {
      { action = "R", name = "a" },
      { action = "A", name = "Q", qids = { 5 }, hidden = true, why = HIDDEN_USE,
        tags = { use = "5456", lootitem = { [5455] = 1 } } },
      { action = "D", name = "Done" },
    }
    local log = drive(one_guide(steps), { G1 = { { complete = { 1, 3 }, done = true } } })
    assert.equal(1, #signals(log, "never-shown-accept"))
    assert.same({}, signals(log, "hidden-use-step"))
  end)

  -- A turn-in refused for a missing item that a hidden L-gated U step of the same
  -- quest produces: the player combines the item off-guide and turns in once more
  -- (design 2026-11-18-hidden-use-turnin). The world is a quest log over bags: an
  -- item objective's progress is the bag count, and a turn-in removes the quest.
  describe("a hidden use step at a refused turn-in", function()
    local function item_world(objectives)
      local w = fx.fake_world()
      local quest = { objectives = objectives }
      local order = { 1016 }
      -- The U steps' use item (U|5456|) is in the bags: the player can use it.
      w.player.bags = { [5456] = 1 }
      w.log = {
        history = {},
        entries = function() local out = {} for i, q in ipairs(order) do out[i] = { id = q, quest = quest } end return out end,
        get = function(_, q) if order[1] == q then return { id = q, quest = quest } end return nil end,
        have = function(_, _, i)
          local obj = quest.objectives[i]
          return math.min(obj.count, w.player.bags[obj.ids[1]] or 0)
        end,
      }
      w.turn_in = function(q)
        for i, obj in ipairs(quest.objectives) do
          if w.log:have(q, i) < obj.count then return false end
        end
        order = {}
        w.log.history[q] = true
        return true
      end
      w.catalog = { quest = function(_, q) return q == 1016 and quest or nil end }
      return w
    end

    -- perform stand-in over the scripted engine: U puts its step's `gives` items in
    -- the bags and fires BAG_UPDATE (with `levels` levels); T turns 1016 in or is
    -- refused "incomplete" while an item objective is short.
    local function drive_items(steps, script, w, opts, guides)
      local E = fx.scripted_engine(guides or one_guide(steps), script, "G1", w)
      E.fired_events = {}
      function E:fire(event) self.fired_events[#self.fired_events + 1] = event end
      opts = opts or {}
      opts.perform = function(ctx, step)
        local s = E.guides[E.cur_gid].steps[step.index] -- before E.perform's settle may switch guides
        if s.before then s.before() end
        local out = E.perform(ctx, step)
        if s.action == "U" then
          for _, id in ipairs(s.gives or {}) do w.player.bags[id] = (w.player.bags[id] or 0) + 1 end
          ctx.engine:fire("BAG_UPDATE", 0)
          out.events = { "BAG_UPDATE" }
          if s.levels then
            w.player.level = w.player.level + s.levels
            out.levels = s.levels
          end
        elseif s.action == "T" then
          if s.refuse then
            out.kind, out.reason = "refused", s.refuse
          elseif not w.turn_in(1016) then
            out.kind, out.reason = "refused", "incomplete"
          else
            -- The engine skips a done quest's steps with this why (WoWPro_Broker.lua:2042).
            for _, u in ipairs(E.guides.G1.steps) do
              if u.action == "U" then u.why = "NextStep(): QID is complete: 1016" end
            end
          end
        end
        return out
      end
      local log = run.drive({ engine = E, world = w, cfg = { race = "Dwarf", class = "WARRIOR" },
        errors = {}, missing_order = {}, addon = { path = "/x" } }, opts)
      return log, E
    end

    local function hidden_use(lootid, extra)
      local s = use_step({ tags = { use = "5456", lootitem = { [lootid] = 1 } }, gives = { lootid } })
      for k, v in pairs(extra or {}) do s[k] = v end
      return s
    end

    local function count(list, v)
      local n = 0
      for _, x in ipairs(list) do if x == v then n = n + 1 end end
      return n
    end

    local SCROLL = { { kind = "item", ids = { 5455 }, count = 1 } }

    it("performs the hidden U step off-guide and turns in", function()
      local w = item_world(SCROLL)
      local kills = { { npc = 1, count = 2 } }
      local steps = {
        { action = "l", name = "Q", qids = { 1016 }, tags = { lootitem = { [12220] = 5 } } },
        hidden_use(5455, { outcome = { kind = "acted", kills = kills } }),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, { complete = { 3 } },
        { complete = { 4 }, done = true } } }, w)
      assert.same({ { gid = "G1", file = "g1.lua", line = 102, qid = 1016, action = "U", for_line = 103,
        events = { "BAG_UPDATE" }, levels = 0, kills = kills } }, log.offguide)
      assert.same({ "G1:1", "G1:3", "G1:2", "G1:3", "G1:4" }, E.acted)
      assert.is_true(w.log.history[1016])
      local t = log.steps[2]
      assert.equal("T", t.action)
      assert.equal("acted", t.outcome.kind)
      assert.same({}, signals(log, "did-not-advance"))
      assert.same({}, signals(log, "leftover-quests"))
      local hits = signals(log, "hidden-use-step")
      assert.equal(1, #hits)
      assert.equal(102, hits[1].line)
    end)

    it("has an empty offguide list when nothing was done off-guide", function()
      local log = drive(one_guide({ { action = "R", name = "a" } }), { G1 = { { complete = { 1 } },
        { complete = { 2 }, done = true } } })
      assert.same({}, log.offguide)
    end)

    it("uses the lowest-index hidden U step whose L item is the missing item (Review Focus 1)", function()
      local w = item_world(SCROLL)
      local steps = {
        { action = "R", name = "a" },
        hidden_use(9999),
        hidden_use(5455),
        hidden_use(5455),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, nil, nil, { complete = { 5 } },
        { complete = { 6 }, done = true } } }, w)
      assert.equal(1, #log.offguide)
      assert.equal(103, log.offguide[1].line)
      assert.equal(105, log.offguide[1].for_line)
      assert.equal(0, count(E.acted, "G1:2"))
      assert.equal(0, count(E.acted, "G1:4"))
      assert.same({}, signals(log, "did-not-advance"))
    end)

    it("does nothing when the hidden U step's L item isn't the missing item (Review Focus 2)", function()
      local w = item_world(SCROLL)
      local steps = {
        { action = "R", name = "a" },
        hidden_use(9999),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, nil,
        { complete = { 4 }, done = true } } }, w)
      assert.same({}, log.offguide)
      assert.equal(0, count(E.acted, "G1:2"))
      assert.equal(1, #signals(log, "did-not-advance"))
      assert.equal(1, #signals(log, "leftover-quests"))
      assert.equal(1, #signals(log, "hidden-use-step"))
    end)

    it("tries the turn-in once more only, then records did-not-advance (Review Focus 3)", function()
      local w = item_world({ { kind = "item", ids = { 5455 }, count = 1 }, { kind = "item", ids = { 7777 }, count = 1 } })
      local steps = {
        { action = "R", name = "a" },
        hidden_use(5455),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, nil,
        { complete = { 4 }, done = true } } }, w)
      assert.equal(1, #log.offguide)
      assert.equal(1, count(E.acted, "G1:2"))
      assert.equal(2, count(E.acted, "G1:3"))
      local dna = signals(log, "did-not-advance")
      assert.equal(1, #dna)
      assert.equal(103, dna[1].line)
      assert.equal("incomplete", dna[1].reason)
      assert.equal("refused", log.steps[2].outcome.kind)
      assert.equal(1, #signals(log, "leftover-quests"))
    end)

    it("never re-performs a U step the guide showed (Review Focus 4)", function()
      local w = item_world(SCROLL)
      local steps = {
        { action = "R", name = "a" },
        use_step({ hidden = false, why = HIDDEN_USE }), -- shown and performed; gives nothing
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, { complete = { 2 } }, nil,
        { complete = { 4 }, done = true } } }, w)
      assert.same({}, log.offguide)
      assert.equal(1, count(E.acted, "G1:2"))
      assert.equal(1, #signals(log, "did-not-advance"))
    end)

    it("applies the off-guide U action's events and levels (Review Focus 5)", function()
      local w = item_world(SCROLL)
      local steps = {
        { action = "R", name = "a" },
        hidden_use(5455, { levels = 1 }),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local events = {}
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, { complete = { 3 } },
        { complete = { 4 }, done = true } } }, w, { on_progress = function(e) events[#events + 1] = e end })
      assert.same({ "BAG_UPDATE" }, E.fired_events)
      assert.same({ "BAG_UPDATE" }, log.offguide[1].events)
      assert.equal(1, log.offguide[1].levels)
      assert.equal(2, w.player.level)
      local levels = {}
      for _, e in ipairs(events) do if e.kind == "level" then levels[#levels + 1] = e.level end end
      assert.same({ 2 }, levels)
      assert.same({}, signals(log, "did-not-advance"))
    end)
    it("does not use the U step off-guide when its use item is not in the bags", function()
      local w = item_world(SCROLL)
      w.player.bags[5456] = nil
      local steps = {
        { action = "R", name = "a" },
        hidden_use(5455),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, nil,
        { complete = { 4 }, done = true } } }, w)
      assert.same({}, log.offguide)
      assert.equal(0, count(E.acted, "G1:2"))
      assert.is_nil(w.player.bags[5456])
      assert.equal(1, #signals(log, "did-not-advance"))
    end)

    it("does not perform the U step again for a second turn-in of the quest after a failed retry", function()
      local w = item_world({ { kind = "item", ids = { 5455 }, count = 1 }, { kind = "item", ids = { 7777 }, count = 1 } })
      local steps = {
        { action = "R", name = "a" },
        hidden_use(5455),
        { action = "T", name = "Q", qids = { 1016 } },
        -- 5455 is short again at the second turn-in (as if the combined item were lost).
        { action = "T", name = "Q", qids = { 1016 }, before = function() w.player.bags[5455] = nil end },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, nil, nil,
        { complete = { 5 }, done = true } } }, w)
      assert.equal(1, #log.offguide)
      assert.equal(1, count(E.acted, "G1:2"))
      assert.equal(1, count(E.acted, "G1:4"))
    end)

    it("does not use the U step off-guide for a refusal other than incomplete", function()
      local w = item_world(SCROLL)
      local steps = {
        { action = "R", name = "a" },
        hidden_use(5455),
        { action = "T", name = "Q", qids = { 1016 }, refuse = "not-in-log" },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, nil,
        { complete = { 4 }, done = true } } }, w)
      assert.same({}, log.offguide)
      assert.equal(0, count(E.acted, "G1:2"))
      assert.equal(1, count(E.acted, "G1:3"))
    end)

    it("does not use a U step off-guide whose why is not the missing-items why", function()
      local w = item_world(SCROLL)
      local steps = {
        { action = "R", name = "a" },
        hidden_use(5455, { why = "NextStep(): skipped by the player" }),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local log, E = drive_items(steps, { G1 = { { complete = { 1 } }, nil, nil,
        { complete = { 4 }, done = true } } }, w)
      assert.same({}, log.offguide)
      assert.equal(0, count(E.acted, "G1:2"))
      assert.equal(1, #signals(log, "did-not-advance"))
    end)

    it("checks a turn-in's settle once when the off-guide U step leaves the guide", function()
      local w = item_world(SCROLL)
      local steps = {
        { action = "R", name = "a" },
        hidden_use(5455),
        { action = "T", name = "Q", qids = { 1016 } },
      }
      local guides = one_guide(steps)
      guides.G1.next_gid = nil
      guides.G2 = { startlevel = 1, file = "g2.lua", steps = { { action = "D", name = "Done" } } }
      local log = drive_items(steps, { G1 = { { complete = { 1 } }, { switch = "G2" }, { hit_limit = true } },
        G2 = { { complete = { 1 }, done = true } } }, w, nil, guides)
      local limits = {}
      for _, s in ipairs(signals(log, "stuck")) do
        if s.reason == "settle-limit" and s.line == 103 then limits[#limits + 1] = s end
      end
      assert.equal(1, #limits)
    end)
  end)

  describe("arrival credits", function()
    it("records each objective an arrival credited in log.arrivals", function()
      local steps = {
        { action = "R", name = "Secure the Mountain", qids = { 98319 },
          outcome = { kind = "acted", arrivals = { 1 } } },
      }
      local log = drive(one_guide(steps), { G1 = { { complete = { 1 } }, { complete = { 2 }, done = true } } })
      assert.same({ { gid = "G1", file = "g1.lua", line = 101, qid = 98319, objective = 1 } }, log.arrivals)
    end)

    it("has an empty arrivals list when no arrival credited anything", function()
      local log = drive(one_guide({ { action = "R", name = "a" } }), { G1 = { { complete = { 1 } },
        { complete = { 2 }, done = true } } })
      assert.same({}, log.arrivals)
    end)
  end)

  it("still flags a hidden DUNGEON accept the engine did not complete", function()
    local steps = {
      { action = "R", name = "a" },
      { action = "A", name = "Deadmines", qids = { 3 }, tags = { dungeon = "1581" }, hidden = true },
    }
    local log = drive(one_guide(steps), { G1 = { { complete = { 1 } } } })
    assert.equal(1, #signals(log, "never-shown-accept"))
    assert.same({}, log.dungeon_skips)
  end)

  it("stops with max-guides once that many guides have loaded", function()
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", steps = { { action = "R", name = "a" } } },
      G2 = { startlevel = 5, steps = { { action = "R", name = "b" } } },
    }
    local log = drive(guides, { G1 = { { complete = { 1 }, done = true, switch = "G2" } } }, { max_guides = 2 })
    assert.equal("max-guides", log.stop.reason)
    assert.same({ "G1", "G2" }, log.guides)
  end)

  -- Forever 30_41 -> Dungeon_Uld -> 30_41 ...: Uld has no next guide, so the addon pops
  -- back to 30_41, which comes back on the same final step that sent the run away. A
  -- player stops there; the driver must too, instead of clicking it until max-iterations.
  it("stops with guide-cycle when a guide comes back on the step that left it", function()
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = {
        { action = "R", name = "a" }, { action = "R", name = "Onwards" } } },
      G2 = { startlevel = 5, file = "g2.lua", steps = { { action = "R", name = "Onwards" } } },
    }
    local script = { G1 = { { complete = { 1 } }, { switch = "G2" } }, G2 = { { switch = "G1" } } }
    local log = drive(guides, script, { max_iterations = 200 })
    assert.equal("guide-cycle", log.stop.reason)
    assert.same({ "G1", "G2" }, log.guides)
    local stuck = signals(log, "stuck")
    assert.equal(1, #stuck)
    assert.equal("guide-cycle", stuck[1].reason)
    assert.equal("G1", stuck[1].gid)
    assert.equal("Onwards", stuck[1].name)
  end)

  it("keeps playing a guide the engine returns to further along", function()
    local guides = {
      G1 = { startlevel = 1, file = "g1.lua", steps = {
        { action = "R", name = "a" }, { action = "R", name = "jump" }, { action = "R", name = "after" } } },
      G2 = { startlevel = 5, file = "g2.lua", steps = { { action = "R", name = "x" } } },
    }
    local script = {
      G1 = { { complete = { 1 } }, { complete = { 2 }, switch = "G2" }, { complete = { 3 }, done = true } },
      G2 = { { complete = { 1 }, switch = "G1" } },
    }
    local log = drive(guides, script, { max_iterations = 200 })
    assert.equal("no-next-guide", log.stop.reason)
    assert.same({ "G1", "G2", "G1" }, log.guides)
    assert.same({}, signals(log, "stuck"))
  end)

  it("turns refusals into log-full, accept-refused, orphan-turnin and below-level", function()
    local steps = {
      { action = "A", name = "Full", qids = { 1 }, outcome = { kind = "refused", reason = "log-full" } },
      { action = "A", name = "Class", qids = { 2 }, outcome = { kind = "refused", reason = "class" } },
      { action = "T", name = "Orphan", qids = { 3, 4 }, outcome = { kind = "refused", reason = "not-in-log" } },
      { action = "A", name = "Low", qids = { 5 }, outcome = { kind = "acted", grind = { kills = 9, to = 4 } } },
    }
    local script = { G1 = { nil, nil, nil, { complete = { 4 } } } }
    local log, E = drive(one_guide(steps), script, {}, fx.fake_world({ [5] = { name = "Low Quest" } }))
    assert.equal(1, #signals(log, "log-full"))
    local ar = signals(log, "accept-refused")
    assert.equal(1, #ar)
    assert.equal("class", ar[1].reason)
    local o = signals(log, "orphan-turnin")
    assert.equal(2, #o)
    assert.same({ 3, 4 }, { o[1].qid, o[2].qid })
    local b = signals(log, "below-level")
    assert.equal(1, #b)
    assert.equal(5, b[1].qid)
    assert.equal("Orphan", b[1].before.name)
    assert.equal("T", b[1].before.action)
    assert.equal("Low Quest", b[1].qname)
    assert.same({ kills = 9, to = 4 }, b[1].grind)
    -- One click, one finding: a refused step's own signal already says why it didn't
    -- advance, so the client clicks it off without a did-not-advance as well.
    assert.same({}, signals(log, "did-not-advance"))
    assert.same({ "G1:1", "G1:2", "G1:3", "G1:5" }, E.manual)
  end)

  describe("quest difficulty", function()
    -- The client grades whether the character can accept a quest, not how hard it is: a played
    -- accept far above or below the character's level, at or above its required level, is no finding.
    local function played(char_level, quest)
      local steps = { { action = "A", name = "Q", qids = { 5 } }, { action = "C", name = "Q", qids = { 5 } },
        { action = "T", name = "Q", qids = { 5 } } }
      local world = fx.fake_world({ [5] = quest })
      world.player.level = char_level
      return drive(one_guide(steps), { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3 } } } }, {}, world)
    end

    -- The guide's end-of-guide D step adds an expected manual-completion; it is not a finding about the quest.
    local function names(log)
      local o = {}
      for _, s in ipairs(log.signals) do
        if s.signal ~= "manual-completion" then o[#o + 1] = s.signal end
      end
      return o
    end

    it("emits no finding for an accept 5 or more levels below the quest's level", function()
      assert.same({}, names(played(30, { name = "Hard", level = 36, required_level = 1 })))
    end)
    it("emits no finding for a quest far below the character", function()
      assert.same({}, names(played(30, { name = "Old", level = 5, required_level = 1 })))
    end)
    it("still emits below-level for an accept below the required level", function()
      local steps = { { action = "A", name = "Q", qids = { 5 },
        outcome = { kind = "acted", grind = { kills = 9, to = 33, short = 4.5 } } } }
      local world = fx.fake_world({ [5] = { name = "Q", level = 33, required_level = 33 } })
      world.player.level = 30
      local log = drive(one_guide(steps), { G1 = { { complete = { 1 } } } }, {}, world)
      assert.same({ "below-level" }, names(log))
    end)
  end)

  describe("level gap", function()
    -- Accept (A), then the do steps. Quest 5 is level 26; the character is level 20 at the accept.
    local function play(steps, script, quest, level)
      local world = fx.fake_world({ [5] = quest or { name = "Hard", level = 26 }, [6] = { name = "Other", level = 40 } })
      world.player.level = level or 20
      return drive(one_guide(steps), script, {}, world)
    end

    it("emits level-check with the gap when an L step ground to its check point", function()
      local steps = { { action = "L", name = "Level 2", tags = { level = "2;-650" },
        outcome = { kind = "acted", level_grind = { kills = 7, to = 2, point = 250, offset = -650, short = 1.0 } } } }
      local log = play(steps, { G1 = { { complete = { 1 } } } })
      local c = signals(log, "level-check")
      assert.equal(1, #c)
      assert.equal(1.0, c[1].gap)
      assert.same({ kills = 7, to = 2, point = 250, offset = -650 }, c[1].grind)
      assert.same({}, signals(log, "below-level"))
    end)
    it("emits level-check on a non-L step carrying a LVL tag that ground", function()
      local steps = { { action = "R", name = "Go", tags = { level = "3" },
        outcome = { kind = "acted", level_grind = { kills = 3, to = 3, point = 0, offset = 0, short = 2.0 } } } }
      local log = play(steps, { G1 = { { complete = { 1 } } } })
      assert.equal(2.0, signals(log, "level-check")[1].gap)
    end)
    it("emits both below-level and level-check when an accept and its LVL tag both ground", function()
      local steps = { { action = "A", name = "Q", qids = { 5 }, tags = { level = "8" },
        outcome = { kind = "acted", grind = { kills = 9, to = 6, short = 2.0 },
          level_grind = { kills = 4, to = 8, point = 0, offset = 0, short = 1.5 } } } }
      local log = play(steps, { G1 = { { complete = { 1 } } } })
      assert.equal(2.0, signals(log, "below-level")[1].levels_short)
      assert.equal(1.5, signals(log, "level-check")[1].gap)
    end)
    it("emits no level-check when the step needed no grind", function()
      local steps = { { action = "L", name = "Level 2", tags = { level = "2" }, outcome = { kind = "acted" } } }
      assert.same({}, signals(play(steps, { G1 = { { complete = { 1 } } } }), "level-check"))
    end)
  end)

  it("records levels_short from the grind on a below-level signal", function()
    local steps = { { action = "A", name = "Low", qids = { 5 },
      outcome = { kind = "acted", grind = { kills = 228, to = 32, short = 0.9 } } } }
    local log = drive(one_guide(steps), {}, {}, fx.fake_world({ [5] = { name = "Low Quest" } }))
    local b = signals(log, "below-level")
    assert.equal(0.9, b[1].levels_short)
    assert.same({ kills = 228, to = 32 }, b[1].grind)
  end)

  it("carries the missing prerequisites and their names on a prerequisite accept-refused", function()
    local steps = {
      { action = "A", name = "The Reports", qids = { 291 },
        outcome = { kind = "refused", reason = "prerequisite", missing = { 98323, 99999 }, missing_any = true } },
    }
    local log = drive(one_guide(steps), {}, {}, fx.fake_world({ [98323] = { name = "Secure the Mountain" } }))
    local ar = signals(log, "accept-refused")
    assert.equal(1, #ar)
    assert.equal("prerequisite", ar[1].reason)
    assert.same({ 98323, 99999 }, ar[1].missing)
    assert.same({ ["98323"] = "Secure the Mountain" }, ar[1].missing_names)
    assert.is_true(ar[1].missing_any)
  end)

  describe("missing_outcome on a prerequisite accept-refused", function()
    local function refused() return { action = "A", name = "Tharil'zun", qids = { 19 },
      outcome = { kind = "refused", reason = "prerequisite", missing = { 98387 } } } end
    local function after(records) return { action = "A", name = "Later", qids = { 5 }, outcome = { kind = "acted", records = records } } end
    local function outcome_of(steps)
      local log = drive(one_guide(steps), {}, {}, fx.fake_world({ [98387] = { name = "Blackrock Blockade" } }))
      return signals(log, "accept-refused")[1]
    end
    it("never-accepted when the quest never appears", function()
      assert.same({ ["98387"] = "never-accepted" }, outcome_of({ refused() }).missing_outcome)
    end)
    it("never-completed when it is accepted later but not turned in", function()
      local sig = outcome_of({ refused(), after({ { kind = "quest_accept", id = 98387 } }) })
      assert.same({ ["98387"] = "never-completed" }, sig.missing_outcome)
    end)
    it("never-completed when accepted, abandoned and re-accepted without a turn-in", function()
      local sig = outcome_of({ refused(), after({ { kind = "quest_accept", id = 98387 }, { kind = "quest_accept", id = 98387 } }) })
      assert.same({ ["98387"] = "never-completed" }, sig.missing_outcome)
    end)
    it("completed-later when turned in after the refusal", function()
      local sig = outcome_of({ refused(), after({ { kind = "quest_accept", id = 98387 }, { kind = "quest_turn_in", id = 98387 } }) })
      assert.same({ ["98387"] = "completed-later" }, sig.missing_outcome)
    end)
    it("drops a quest completed before the refusal, without crashing", function()
      local before = after({ { kind = "quest_accept", id = 98387 }, { kind = "quest_turn_in", id = 98387 } })
      local sig = outcome_of({ before, refused() })
      assert.is_nil(sig.missing_outcome)
    end)
  end)

  it("carries the chain part of a missing prerequisite", function()
    local steps = {
      { action = "A", name = "The Reports", qids = { 291 },
        outcome = { kind = "refused", reason = "prerequisite", missing = { 1029 } } },
    }
    local log = drive(one_guide(steps), {}, {}, fx.fake_world({ [1029] = { name = "Raene's Cleansing", chain = { 8, 11 } } }))
    local ar = signals(log, "accept-refused")
    assert.same({ ["1029"] = { part = 8, total = 11 } }, ar[1].missing_chain)
  end)

  it("turns a reputation refusal into an unverified accept-refused naming the gate", function()
    local ReputationState = require("hwc.world.reputation_state")
    -- The catalog calls the quest verified: the refusal's own confidence wins.
    local world = fx.fake_world({ [9] = { name = "Honored Only", confidence = "verified",
      min_rep = { faction = 72, value = 9000 } } })
    world.reputation = ReputationState.new("Dwarf", "Alliance", { [72] = "Stormwind" })
    local steps = { { action = "A", name = "Honored Only", qids = { 9 },
      outcome = { kind = "refused", reason = "reputation" } } }
    local log, E = drive(one_guide(steps), {}, {}, world)
    local ar = signals(log, "accept-refused")
    assert.equal(1, #ar)
    assert.equal("reputation", ar[1].reason)
    assert.equal("unverified", ar[1].confidence)
    assert.same({ faction = 72, name = "Stormwind", bound = "min", value = 9000, points = 3100 }, ar[1].rep)
    assert.same({}, signals(log, "did-not-advance"))
    assert.same({ "G1:1", "G1:2" }, E.manual)
  end)

  it("still records a reputation refusal when the world has no reputation state", function()
    local steps = { { action = "A", name = "Gated", qids = { 9 }, outcome = { kind = "refused", reason = "reputation" } } }
    local log = drive(one_guide(steps), {}, {}, fx.fake_world({ [9] = { confidence = "verified" } }))
    local ar = signals(log, "accept-refused")
    assert.equal(1, #ar)
    assert.equal("unverified", ar[1].confidence)
    assert.is_nil(ar[1].rep)
    assert.is_nil(log.reputation)
  end)

  -- Design 2026-11-18-reputation §4.5, §6: REP|Gelkis Clan Centaur;91;hated-neutral (Galak) at
  -- 30_41_Alliance.lua:544. The stub returned nil for 91 (unmet_lookups) when WoWPro asked.
  describe("rep-faction-unmet", function()
    local ReputationState = require("hwc.world.reputation_state")
    local function rep_run(prepare, rep, steps_override, opts, script)
      local world = fx.fake_world({ [1382] = { name = "Strange Alliance", confidence = "verified" } })
      world.reputation = ReputationState.new("Dwarf", "Alliance", {})
      prepare(world.reputation)
      local steps = steps_override or {
        { action = "R", name = "Go" },
        { action = "C", name = "Strange Alliance", qids = { 1382 }, rep = rep or "Gelkis Clan Centaur;91;hated-neutral", hidden = true },
      }
      return drive(one_guide(steps), script or { G1 = completes(1) }, opts or {}, world)
    end

    it("reports a REP step whose faction the stub returned nil for", function()
      local log = rep_run(function(r) r.lookups[91] = true; r.unmet_lookups[91] = true end)
      local u = signals(log, "rep-faction-unmet")
      assert.equal(1, #u)
      assert.equal(91, u[1].faction)
      assert.equal("unverified", u[1].confidence)
      assert.equal("G1", u[1].gid)
      assert.equal("g1.lua", u[1].file)
      assert.equal(102, u[1].line)
      assert.equal("C", u[1].action)
      assert.equal("Strange Alliance", u[1].name)
      assert.equal(1382, u[1].qid)
      assert.equal("Faction 91", u[1].faction_name)
      assert.equal("Gelkis Clan Centaur", u[1].tag_faction)
    end)

    it("reports nothing when the stub only ever found the faction", function()
      local log = rep_run(function(r) r.lookups[91] = true; r:gain(91, 0) end)
      assert.same({}, signals(log, "rep-faction-unmet"))
    end)

    it("still reports a faction looked up while unmet and met later in the same guide", function()
      local log = rep_run(function(r) r.lookups[91] = true; r.unmet_lookups[91] = true; r:gain(91, 0) end)
      assert.equal(1, #signals(log, "rep-faction-unmet"))
    end)

    it("reports nothing when the stub was never asked for the faction", function()
      local log = rep_run(function() end)
      assert.same({}, signals(log, "rep-faction-unmet"))
    end)

    -- Driver:close's limit: a run that stops early never reached steps at or past the
    -- furthest one it acted on.
    it("reports nothing for a REP step at or after where an early stop left the run", function()
      local steps = {
        { action = "C", name = "loop", qids = { 1 } },
        { action = "C", name = "Strange Alliance", qids = { 1382 }, rep = "Gelkis Clan Centaur;91;hated-neutral", hidden = true },
      }
      local log = rep_run(function(r) r.unmet_lookups[91] = true end, nil, steps,
        { max_iterations = 3, stuck_limit = 100 }, { G1 = { { on_manual = { uncomplete = { 1 } } } } })
      assert.equal("iterations", log.stop.reason)
      assert.same({}, signals(log, "rep-faction-unmet"))
    end)

    it("gives no signal and no error for a tag with no id or a non-numeric id", function()
      for _, tag in ipairs({ "Gelkis Clan Centaur", "Gelkis Clan Centaur;", "Gelkis Clan Centaur;abc;neutral", ";;" }) do
        local log = rep_run(function(r) r.unmet_lookups[91] = true end, tag)
        assert.same({}, signals(log, "rep-faction-unmet"), tag)
      end
    end)

    it("gives no signal and no error for a spaced tag whose id was never looked up", function()
      local log = rep_run(function() end, " Gelkis Clan Centaur ; 91 ; hated-neutral ")
      assert.same({}, signals(log, "rep-faction-unmet"))
    end)

    -- WoWPro_Broker.lua:2807/:2816 split on ";" and tonumber the id, which accepts spaces.
    it("trims the tag's faction name and reads a spaced id as WoWPro does", function()
      local log = rep_run(function(r) r.unmet_lookups[91] = true end, " Gelkis Clan Centaur ; 91 ; hated-neutral ")
      local u = signals(log, "rep-faction-unmet")
      assert.equal(1, #u)
      assert.equal("Gelkis Clan Centaur", u[1].tag_faction)
    end)

    it("leaves the tag name out when the tag's first field is empty", function()
      local log = rep_run(function(r) r.unmet_lookups[91] = true end, " ;91;neutral")
      local u = signals(log, "rep-faction-unmet")
      assert.equal(1, #u)
      assert.is_nil(u[1].tag_faction)
    end)
  end)

  -- Review Focus 5: changes in turn-in order, assumptions sorted; identical JSON twice.
  it("carries the world's reputation changes and assumptions into the log, deterministically", function()
    local ReputationState = require("hwc.world.reputation_state")
    local function world()
      local w = fx.fake_world()
      local r = ReputationState.new("Gnome", "Alliance", { [500] = "Zeta", [600] = "Alpha", [92] = "Gelkis Clan Centaur" })
      for _, g in ipairs({ { 7, 600, 10 }, { 7, 500, 20 }, { 8, 92, 100 } }) do r:reward(g[1], g[2], g[3]) end
      w.reputation = r
      return w
    end
    local json = require("hwc.json")
    local a = drive(one_guide({ { action = "R", name = "Go" } }), { G1 = completes(1) }, {}, world())
    local b = drive(one_guide({ { action = "R", name = "Go" } }), { G1 = completes(1) }, {}, world())
    assert.same({ 7, 7, 8 }, { a.reputation.changes[1].qid, a.reputation.changes[2].qid, a.reputation.changes[3].qid })
    assert.same({ "starting reputation for Gnome is inferred, not captured",
      "factions first met at an assumed Neutral 0: Alpha, Zeta",
      "reward scaling by level is unverified for Forever" }, a.reputation.assumptions)
    assert.equal(json.encode(a.reputation), json.encode(b.reputation))
    assert.equal(json.encode(a), json.encode(b))
  end)

  it("flags a shown step whose quest the catalog keeps from this race or class, once", function()
    local world = fx.fake_world({ [8] = { races = { "Human" }, confidence = "unverified" } })
    local steps = { { action = "C", name = "Human only", qids = { 8 } } }
    local log = drive(one_guide(steps), {}, {}, world)
    local w = signals(log, "wrong-race-class")
    assert.equal(1, #w)
    assert.equal("race", w[1].reason)
    assert.equal("unverified", w[1].confidence)
  end)

  it("flags wrong-race-class only when every listed QID excludes the character (Ruling P)", function()
    local world = fx.fake_world({ [8] = { races = { "Human" } }, [9] = {}, [10] = { classes = { "MAGE" } } })
    local steps = {
      { action = "A", name = "Variants", qids = { 8, 9 } },
      { action = "A", name = "None for me", qids = { 8, 10 } },
    }
    local log = drive(one_guide(steps), {}, {}, world)
    local w = signals(log, "wrong-race-class")
    assert.equal(1, #w)
    assert.equal("None for me", w[1].name)
    assert.equal(8, w[1].qid)
    assert.equal("race", w[1].reason)
  end)

  it("does not flag a non-quest step that borrows a race/class quest's QID", function()
    -- 01_12_Dun_Morogh.lua:301-302: `f Thelsamar` and `h Stoutlager Inn` carry the
    -- Shaman-only QID 94466. On a non-quest step the QID only skips the step once that
    -- quest is complete (WoWPro_Broker.lua:2037); it gates nothing by race or class.
    local world = fx.fake_world({ [8] = { classes = { "SHAMAN" } } })
    local steps = {
      { action = "f", name = "Thelsamar", qids = { 8 } },
      { action = "h", name = "Stoutlager Inn", qids = { 8 } },
      { action = "R", name = "Run", qids = { 8 } },
    }
    local log = drive(one_guide(steps), {}, {}, world)
    assert.same({}, signals(log, "wrong-race-class"))
  end)

  it("reads why from the acted step's guide when a signal follows a guide switch", function()
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", steps = {
        { action = "A", name = "Full", qids = { 1 }, why = "g1 why", outcome = { kind = "refused", reason = "log-full" } },
      } },
      G2 = { startlevel = 5, steps = { { action = "R", name = "b", why = "g2 why" } } },
    }
    local log = drive(guides, { G1 = { { switch = "G2" } } }, { max_guides = 2 })
    local f = signals(log, "log-full")[1]
    assert.equal("G1", f.gid)
    assert.equal("g1 why", f.why)
  end)

  it("records the right-click error as the manual-completion reason", function()
    local world = fx.fake_world()
    local E = fx.scripted_engine(one_guide({ { action = "N", name = "note", outcome = { kind = "noop" } } }), {}, "G1", world)
    local real = E.complete_manual
    function E:complete_manual(i)
      real(self, i)
      if i == 1 then return false, "Broker.lua:1: boom" end
      return true
    end
    local log = run.drive({ engine = E, world = world, cfg = {}, errors = {}, missing_order = {} }, { perform = E.perform })
    assert.equal("Broker.lua:1: boom", signals(log, "manual-completion")[1].reason)
  end)

  it("records the right-click error as the did-not-advance reason for an unexpected click", function()
    local world = fx.fake_world()
    local E = fx.scripted_engine(one_guide({ { action = "C", name = "Kill", qids = { 7 },
      outcome = { kind = "refused", reason = "incomplete" } } }), {}, "G1", world)
    local real = E.complete_manual
    function E:complete_manual(i)
      real(self, i)
      if i == 1 then return false, "Broker.lua:1: boom" end
      return true
    end
    local ctx = { engine = E, world = world, cfg = {}, errors = {}, missing_order = {} }
    local log = run.drive(ctx, { perform = E.perform })
    assert.equal("Broker.lua:1: boom", signals(log, "did-not-advance")[1].reason)
    assert.equal("D", signals(log, "manual-completion")[1].action)
    assert.equal(1, #signals(log, "manual-completion"))
  end)

  it("records stuck with settle-limit when a settle hits its limit", function()
    local log = drive(one_guide({ { action = "R", name = "a" } }), { G1 = { { complete = { 1 }, hit_limit = true } } })
    local s = signals(log, "stuck")
    assert.equal(1, #s)
    assert.equal("settle-limit", s[1].reason)
  end)

  it("stops with iterations past max_iterations", function()
    local steps = { { action = "C", name = "loop", qids = { 1 } } }
    local log = drive(one_guide(steps), { G1 = { { on_manual = { uncomplete = { 1 } } } } },
      { max_iterations = 3, stuck_limit = 100 })
    assert.equal("iterations", log.stop.reason)
    assert.equal(1, #signals(log, "stuck"))
  end)

  it("records the level the run passed a hidden accept at, not the level at close", function()
    local guides = one_guide({
      { action = "R", name = "a" },
      { action = "A", name = "Hidden", qids = { 55 }, why = "PRE not met", hidden = true },
      { action = "R", name = "b" },
      { action = "R", name = "c" },
    })
    local script = { G1 = { { complete = { 1 }, level = 4 }, nil, { complete = { 3 } }, { complete = { 4 }, level = 7 } } }
    local log = drive(guides, script)
    assert.equal(4, signals(log, "never-shown-accept")[1].level)
    assert.equal(1, log.guide_levels[1].enter)
    assert.equal(7, log.guide_levels[1].leave)
  end)

  it("records each guide's entry and exit levels", function()
    local guides = {
      G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = { { action = "R", name = "a" } } },
      G2 = { startlevel = 5, next_gid = "G3", file = "g2.lua", steps = { { action = "R", name = "b" } } },
      G3 = { startlevel = 10, file = "g3.lua", steps = { { action = "R", name = "c" }, { action = "D", name = "Done" } } },
    }
    local script = {
      G1 = { { complete = { 1 }, done = true, switch = "G2", level = 5 } },
      G2 = { { complete = { 1 }, done = true, switch = "G3" } },
      G3 = completes(1),
    }
    local log = drive(guides, script)
    assert.same({ gid = "G1", file = "g1.lua", start_level = 1, enter = 1, leave = 5, finished = true, last_line = 101 },
      log.guide_levels[1])
    assert.equal("G2", log.guide_levels[2].gid)
    assert.equal(5, log.guide_levels[2].enter)
  end)

  it("marks a guide cut short as not finished", function()
    local steps = { { action = "C", name = "loop", qids = { 1 } } }
    local log = drive(one_guide(steps), { G1 = { { on_manual = { uncomplete = { 1 } } } } },
      { max_iterations = 3, stuck_limit = 100 })
    assert.equal(1, #log.guide_levels)
    assert.is_false(log.guide_levels[1].finished)
  end)

  it("stops with no-step when nothing is current and the guide is not done", function()
    local steps = { { action = "R", name = "a" }, { action = "R", name = "s", sticky = true } }
    local guides = { G1 = { startlevel = 1, steps = steps } }
    local log = drive(guides, { G1 = { { complete = { 1 } } } })
    assert.equal("no-step", log.stop.reason)
    assert.equal(1, #signals(log, "stuck"))
  end)

  it("stops with no-step and a stuck reason when the engine read fails", function()
    local world = fx.fake_world()
    local E = fx.scripted_engine(one_guide({ { action = "R", name = "a" } }), {}, "G1", world)
    function E:current() return nil, "boom" end
    local log = run.drive({ engine = E, world = world, cfg = {}, errors = {}, missing_order = {} },
      { perform = E.perform })
    assert.equal("no-step", log.stop.reason)
    assert.equal("boom", signals(log, "stuck")[1].reason)
    assert.is_nil(E.acted)
  end)

  it("turns addon errors, harness errors and missing globals into signals at the end", function()
    local world = fx.fake_world()
    local E = fx.scripted_engine(one_guide({}), {}, "G1", world)
    local errors = {
      { msg = "WoWPro_Broker.lua:10: attempt to index nil", stack = "stack traceback:\n\tWoWPro_Broker.lua:10: in f\n\tx" },
      { msg = "src/hwc/stubs/core.lua:5: bad", stack = "" },
    }
    local log = run.drive({ engine = E, world = world, cfg = {}, errors = errors, missing_order = { "Foo", "Foo", "Bar" } },
      { perform = E.perform })
    local l = signals(log, "lua-error")
    assert.equal(2, #l)
    assert.equal("WoWPro_Broker.lua:10: attempt to index nil", l[1].message)
    assert.equal("WoWPro_Broker.lua:10: in f", l[1].stack)
    assert.is_nil(l[1].reason)
    assert.equal("harness", l[2].reason)
    local m = signals(log, "missing-global")
    assert.same({ "Foo", "Bar" }, { m[1].global, m[2].global })
  end)

  it("stops with errors past max_addon_errors", function()
    local world = fx.fake_world()
    local steps = { { action = "R", name = "a" }, { action = "R", name = "b" } }
    local E = fx.scripted_engine(one_guide(steps), { G1 = completes(2) }, "G1", world)
    local errors = {}
    local perform = E.perform
    local function noisy(ctx, step)
      errors[#errors + 1] = { msg = "WoWPro.lua:1: x", stack = "" }
      errors[#errors + 1] = { msg = "WoWPro.lua:1: y", stack = "" }
      return perform(ctx, step)
    end
    local log = run.drive({ engine = E, world = world, cfg = {}, errors = errors, missing_order = {} },
      { perform = noisy, max_addon_errors = 1 })
    assert.equal("errors", log.stop.reason)
    assert.same({ "G1:1" }, E.acted)
  end)

  it("builds the run log from ordered data only", function()
    local log = drive(one_guide({ { action = "R", name = "Go" } }), { G1 = completes(1) })
    assert.same({ race = "Dwarf", class = "WARRIOR", professions = {} }, log.character)
    assert.equal(2, log.rank)
    local s = log.steps[1]
    assert.same({ 1, 2 }, s.rows)
    assert.same({}, s.log)
    assert.equal(1, s.n)
    assert.equal("G1", s.gid)
    local a = require("hwc.json").encode(log)
    local b = require("hwc.json").encode(drive(one_guide({ { action = "R", name = "Go" } }), { G1 = completes(1) }))
    assert.equal(a, b)
  end)

  it("lists the stop reasons", function()
    for _, r in ipairs({ "no-next-guide", "stuck", "iterations", "errors", "no-step", "max-guides", "guide-cycle" }) do
      assert.is_true(run.STOP[r], r)
    end
    assert.is_nil(run.STOP.level)
    assert.is_nil(run.STOP["chain-range"])
    assert.is_nil(run.DEFAULTS.stop_level)
    assert.is_nil(run.CHAIN_MAX_START)
  end)

  -- Guide filters: the driver plays the chain to its last line and jumps over the
  -- guides the include/exclude filters left out, with the guide-list click (LoadGuide).
  describe("guide filters", function()
    local function set(...)
      local out = {}
      for _, g in ipairs({ ... }) do out[g] = true end
      return out
    end

    -- G1 (1) -> G2 (5) -> G3 (10); G1 completes and the engine switches to G2.
    local function chain()
      return {
        G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = { { action = "R", name = "a" } } },
        G2 = { startlevel = 5, next_gid = "G3", file = "g2.lua", steps = { { action = "R", name = "b" } } },
        G3 = { startlevel = 10, file = "g3.lua", steps = {
          { action = "R", name = "c" }, { action = "D", name = "Done" },
        } },
      }
    end
    local SCRIPT = {
      G1 = { { complete = { 1 }, done = true, switch = "G2" } },
      G2 = { { complete = { 1 }, done = true, switch = "G3" } },
      G3 = completes(1),
    }

    it("an excluded guide is jumped to the next included one on the chain", function()
      local log, E = drive(chain(), SCRIPT, { included = set("G1", "G3") })
      assert.same({ "G1", "G3" }, log.guides)
      assert.same({ "G3" }, E.loaded)
      assert.equal(1, #log.jumps)
      local j = log.jumps[1]
      assert.equal("G2", j.from)
      assert.same({ "G2" }, j.passed)
      assert.equal("G3", j.to)
      assert.equal(1, j.level_before)
      assert.equal(1, j.level_after)
      for _, s in ipairs(log.steps) do assert.not_equal("G2", s.gid) end
      assert.same({ "G1:1", "G3:1", "G3:2" }, E.acted)
      assert.equal("no-next-guide", log.stop.reason)
    end)

    it("the start guide excluded jumps before playing", function()
      local log, E = drive(chain(), SCRIPT, { included = set("G2") })
      assert.same({ "G2" }, log.guides)
      assert.equal("G1", log.jumps[1].from)
      assert.same({ "G1" }, log.jumps[1].passed)
      assert.equal("G2", log.jumps[1].to)
      assert.equal(5, log.jumps[1].level_after)
      assert.same({ "G2" }, E.loaded)
      assert.equal("G2:1", E.acted[1])
    end)

    it("excluded guides to the end of the chain stop with no-next-guide", function()
      local log, E = drive(chain(), SCRIPT, { included = set("G1") })
      assert.equal("no-next-guide", log.stop.reason)
      assert.same({ "G1" }, log.guides)
      assert.same({ "G2", "G3" }, log.jumps[1].passed)
      assert.is_nil(log.jumps[1].to)
      assert.equal(1, log.jumps[1].level_after)
      assert.same({}, E.loaded)
    end)

    it("treats a cycle in the chain as its end", function()
      local guides = chain()
      guides.G3.next_gid = "G2"
      local log = drive(guides, SCRIPT, { included = set("G1") })
      assert.equal("no-next-guide", log.stop.reason)
      assert.same({ "G2", "G3" }, log.jumps[1].passed)
      assert.is_nil(log.jumps[1].to)
    end)

    it("the level is never lowered", function()
      local world = fx.fake_world()
      world.player.level = 12
      local log = drive(chain(), SCRIPT, { included = set("G1", "G3") }, world)
      assert.equal(12, log.jumps[1].level_before)
      assert.equal(12, log.jumps[1].level_after)
    end)

    it("raises the level with the XP table when the start guide is excluded", function()
      local world = fx.fake_world()
      local log = drive(chain(), SCRIPT, { included = set("G2", "G3") }, world)
      assert.equal(5, world.player.level)
      local xp = require("hwc.world.xp")
      local total = 0
      for l = 1, 4 do total = total + xp.to_next(l) end
      local recorded = 0
      for _, r in ipairs(world.xp_records) do recorded = recorded + r.n end
      assert.equal(total, recorded)
      assert.equal(5, log.jumps[1].level_after)
    end)

    it("a mid-chain jump keeps the level earned so far", function()
      local world = fx.fake_world()
      world.player.level = 3
      local log = drive(chain(), SCRIPT, { included = set("G1", "G3") }, world)
      assert.equal(3, log.jumps[1].level_before)
      assert.equal(3, log.jumps[1].level_after)
    end)

    it("raises the level past 25 to a later guide's start level", function()
      local guides = chain()
      guides.G3.startlevel = 40
      local log = drive(guides, SCRIPT, { included = set("G3") })
      assert.equal(40, log.jumps[1].level_after)
    end)

    -- --starting-level: the character enters the first included guide at exactly
    -- that level, so an under-levelled entry can be tested.
    it("a starting level replaces the raise to the first guide's start level", function()
      local world = fx.fake_world()
      world.player.level = 5
      local E = fx.scripted_engine(chain(), SCRIPT, "G1", world)
      local log = run.drive({ engine = E, world = world, cfg = { race = "Dwarf", class = "WARRIOR", starting_level = 5 },
        errors = {}, missing_order = {}, addon = { path = "/x" } }, { perform = E.perform, included = set("G3") })
      assert.equal(5, log.jumps[1].level_before)
      assert.equal(5, log.jumps[1].level_after)
      assert.same({}, world.xp_records)
      assert.equal(5, log.starting_level)
    end)

    -- WoW-Pro loads the race's start guide only for a new level-1 character
    -- (WoWPro_Leveling.lua: UnitLevel 1 and UnitXP < 100). Above that the player
    -- clicks it in the guide list, and so does the driver.
    local function no_guide(starting_level)
      local world = fx.fake_world()
      world.player.level = starting_level or 1
      local E = fx.scripted_engine(chain(), SCRIPT, nil, world)
      function E:start_guide(race) self.asked = race; return "G1" end
      local log = run.drive({ engine = E, world = world,
        cfg = { race = "Dwarf", class = "WARRIOR", starting_level = starting_level },
        errors = {}, missing_order = {}, addon = { path = "/x" } }, { perform = E.perform })
      return log, E
    end

    it("clicks the race's start guide when the addon loaded none at a starting level", function()
      local log, E = no_guide(8)
      assert.equal("Dwarf", E.asked)
      assert.same({ "G1" }, E.loaded)
      assert.equal("G1", log.guides[1])
      assert.equal("G1", log.start_click)
      assert.equal(0, #signals(log, "stuck"))
    end)

    it("clicks nothing when the addon loaded no guide without a starting level", function()
      local log, E = no_guide(nil)
      assert.same({}, E.loaded)
      assert.is_nil(log.start_click)
      assert.equal("no-guide-loaded", signals(log, "stuck")[1].reason)
    end)

    it("clicks nothing when the addon already loaded a guide", function()
      local log, E = drive(chain(), SCRIPT, {})
      assert.same({}, E.loaded)
      assert.is_nil(log.start_click)
    end)

    it("records the starting level when none was given", function()
      local log = drive(chain(), SCRIPT, { included = set("G3") })
      assert.equal(1, log.starting_level)
      assert.equal(10, log.jumps[1].level_after)
    end)

    it("stops the raise at the XP cap", function()
      local guides = chain()
      guides.G3.startlevel = 70
      local log = drive(guides, SCRIPT, { included = set("G3") })
      assert.equal(require("hwc.world.xp").CAP_LEVEL, log.jumps[1].level_after)
    end)

    -- --include lists guides (opts.order): the driver clicks each wherever it
    -- sits, plays it to its end, then moves to the next listed guide.
    describe("listed guides (opts.order)", function()
      -- chain() plus G4, a guide no other guide links to (it links to G1).
      local function with_g4()
        local guides = chain()
        guides.G4 = { startlevel = 10, next_gid = "G1", file = "g4.lua", steps = {
          { action = "R", name = "d" }, { action = "D", name = "Done" },
        } }
        local script = { G1 = SCRIPT.G1, G2 = SCRIPT.G2, G3 = SCRIPT.G3,
          G4 = { { complete = { 1 }, done = true, switch = "G1" } } }
        return guides, script
      end
      local function play_order(order, o)
        o = o or {}
        local guides, script = with_g4()
        local world = fx.fake_world()
        world.player.level = o.level or 1
        local E = fx.scripted_engine(guides, script, "G1", world)
        if o.no_start then E.cur_gid = nil end
        if o.load then E.load_guide = o.load end
        local included = {}
        for _, g in ipairs(order) do included[g] = true end
        local log = run.drive({ engine = E, world = world,
          cfg = { race = "Dwarf", class = "WARRIOR", starting_level = o.starting_level },
          errors = {}, missing_order = {}, addon = { path = "/x" } },
          { perform = E.perform, included = included, order = order })
        return log, E, world
      end

      it("clicks a guide no chain reaches and plays only it", function()
        local log, E = play_order({ "G4" })
        assert.same({ "G4" }, E.loaded)
        assert.same({ "G4" }, log.guides)
        assert.same({ "G4" }, log.clicks)
        assert.same({}, log.jumps)
        assert.equal("no-next-guide", log.stop.reason)
      end)

      it("stops at the last listed guide's end instead of following its next link", function()
        local log, E = play_order({ "G2" })
        assert.same({ "G2" }, E.loaded)
        assert.same({ "G2" }, log.guides)
        assert.equal("no-next-guide", log.stop.reason)
      end)

      it("plays the listed guides in the order given, clicking each unlinked one", function()
        local log, E = play_order({ "G4", "G2" })
        assert.same({ "G4", "G2" }, E.loaded)
        assert.same({ "G4", "G2" }, log.guides)
        assert.same({ "G4", "G2" }, log.clicks)
        assert.equal("no-next-guide", log.stop.reason)
      end)

      it("takes the addon's own switch when it lands on the next listed guide", function()
        local log, E = play_order({ "G2", "G3" })
        assert.same({ "G2" }, E.loaded)
        assert.same({ "G2", "G3" }, log.guides)
        assert.same({ "G2" }, log.clicks)
      end)

      it("moves on from a listed guide that ends with no next guide", function()
        local log, E = play_order({ "G3", "G4" })
        assert.same({ "G3", "G4" }, E.loaded)
        assert.same({ "G3", "G4" }, log.guides)
      end)

      it("closes each listed guide as finished", function()
        local log = play_order({ "G4", "G2" })
        local finished = {}
        for _, g in ipairs(log.guide_levels) do finished[g.gid] = g.finished end
        assert.same({ G4 = true, G2 = true }, finished)
      end)

      it("raises the level to the first guide's start level only", function()
        local _, _, world = play_order({ "G4" })
        assert.equal(10, world.player.level)
        local _, _, w2 = play_order({ "G1", "G4" })
        assert.equal(1, w2.player.level)
      end)

      it("enters at exactly the starting level when one is given", function()
        local _, _, world = play_order({ "G4" }, { level = 5, starting_level = 5 })
        assert.equal(5, world.player.level)
        assert.same({}, world.xp_records)
      end)

      it("clicks the first guide when the addon loaded none at boot", function()
        local log, E = play_order({ "G4" }, { no_start = true, level = 8, starting_level = 8 })
        assert.same({ "G4" }, E.loaded)
        assert.same({ "G4" }, log.guides)
      end)

      it("records the first click failing and plays nothing", function()
        local log = play_order({ "G4", "G2" }, { load = function(self, gid)
          self.loaded[#self.loaded + 1] = gid; return false, "boom" end })
        assert.same({}, log.guides)
        assert.equal("no-step", log.stop.reason)
        local stuck = signals(log, "stuck")
        assert.equal("load-guide-failed", stuck[1].reason)
        assert.equal("G4", stuck[1].gid)
        assert.equal("boom", stuck[1].message)
      end)

      -- The addon leaving a listed guide partway (e.g. a J step to a side guide):
      -- recorded, the guide closed as unfinished, and the next listed guide played.
      it("records a listed guide the addon leaves before its end and moves on", function()
        local guides, script = with_g4()
        guides.G4.steps = { { action = "R", name = "d" }, { action = "R", name = "e" }, { action = "D", name = "Done" } }
        script.G4 = { { complete = { 1 }, switch = "G1" } }
        local world = fx.fake_world()
        local E = fx.scripted_engine(guides, script, "G1", world)
        local log = run.drive({ engine = E, world = world, cfg = { race = "Dwarf", class = "WARRIOR" },
          errors = {}, missing_order = {}, addon = { path = "/x" } },
          { perform = E.perform, order = { "G4", "G2" } })
        local stuck = signals(log, "stuck")
        assert.equal(1, #stuck)
        assert.equal("left-listed-guide", stuck[1].reason)
        assert.equal("G4", stuck[1].gid)
        assert.equal("G1", stuck[1].to)
        assert.same({ "G4", "G2" }, log.guides)
        local finished = {}
        for _, g in ipairs(log.guide_levels) do finished[g.gid] = g.finished end
        assert.same({ G4 = false, G2 = true }, finished)
      end)

      it("stops with load-guide-failed when a click doesn't load the guide", function()
        local log = play_order({ "G4", "G2" }, { load = function(self, gid)
          self.loaded[#self.loaded + 1] = gid
          if gid == "G2" then return false, "boom" end
          self.cur_gid = gid; self:settle(); return true
        end })
        assert.same({ "G4" }, log.guides)
        assert.equal("no-step", log.stop.reason)
        local stuck = signals(log, "stuck")
        assert.equal("load-guide-failed", stuck[1].reason)
        assert.equal("G2", stuck[1].gid)
      end)
    end)

    it("stops with load-guide-failed when the engine does not load the guide", function()
      local guides = chain()
      local world = fx.fake_world()
      local E = fx.scripted_engine(guides, SCRIPT, "G1", world)
      function E:load_guide(gid) self.loaded[#self.loaded + 1] = gid; return false, "boom" end
      local log = run.drive({ engine = E, world = world, cfg = {}, errors = {}, missing_order = {} },
        { perform = E.perform, included = set("G1", "G3") })
      assert.equal("no-step", log.stop.reason)
      local stuck = signals(log, "stuck")
      assert.equal(1, #stuck)
      assert.equal("load-guide-failed", stuck[1].reason)
      assert.same({ "G1" }, log.guides)
    end)

    it("plays every guide with no included set", function()
      local log, E = drive(chain(), SCRIPT)
      assert.same({ "G1", "G2", "G3" }, log.guides)
      assert.same({}, log.jumps)
      assert.same({}, E.loaded)
    end)

    it("a run past level 25 keeps playing", function()
      local steps = { { action = "R", name = "a" }, { action = "R", name = "b" } }
      local log, E = drive(one_guide(steps), { G1 = { { complete = { 1 }, level = 30 }, { complete = { 2 } } } })
      assert.equal("no-next-guide", log.stop.reason)
      assert.equal(30, log.stop.level)
      assert.same({ "G1:1", "G1:2", "G1:3" }, E.acted)
    end)
  end)

  -- opts.on_progress: the driver reports guide, jump and level events and never prints.
  describe("progress events", function()
    local function collect(guides, script, opts, world)
      local events = {}
      opts = opts or {}
      opts.on_progress = function(e) events[#events + 1] = e end
      local log, E = drive(guides, script, opts, world)
      return events, log, E
    end

    local function of(events, kind)
      local out = {}
      for _, e in ipairs(events) do
        if e.kind == kind then out[#out + 1] = e end
      end
      return out
    end

    local function chain()
      return {
        G1 = { startlevel = 1, next_gid = "G2", file = "g1.lua", steps = { { action = "R", name = "a" } } },
        G2 = { startlevel = 1, next_gid = "G3", file = "g2.lua", steps = { { action = "R", name = "b" } } },
        G3 = { startlevel = 1, file = "g3.lua", steps = { { action = "R", name = "c" }, { action = "D", name = "Done" } } },
      }
    end
    local SCRIPT = {
      G1 = { { complete = { 1 }, done = true, switch = "G2" } },
      G2 = { { complete = { 1 }, done = true, switch = "G3" } },
      G3 = completes(1),
    }

    it("reports each opened guide with its file and index, in order", function()
      local events = collect(chain(), SCRIPT)
      local guides = of(events, "guide")
      assert.same({
        { kind = "guide", gid = "G1", file = "g1.lua", index = 1 },
        { kind = "guide", gid = "G2", file = "g2.lua", index = 2 },
        { kind = "guide", gid = "G3", file = "g3.lua", index = 3 },
      }, guides)
    end)

    it("reports one jump event naming the excluded guides", function()
      local events = collect(chain(), SCRIPT, { included = { G1 = true, G3 = true } })
      local jumps = of(events, "jump")
      assert.same({ { kind = "jump", from = "G2", to = "G3", passed = { "G2" } } }, jumps)
    end)

    it("reports a jump that ends the chain with no target", function()
      local events = collect(chain(), SCRIPT, { included = { G1 = true } })
      local jumps = of(events, "jump")
      assert.equal(1, #jumps)
      assert.is_nil(jumps[1].to)
      assert.same({ "G2", "G3" }, jumps[1].passed)
    end)

    it("reports one level event per level gained, not the starting level", function()
      local steps = { { action = "R", name = "a" }, { action = "R", name = "b" } }
      local events = collect(one_guide(steps), { G1 = {
        { complete = { 1 }, level = 2 }, { complete = { 2 }, level = 3 },
      } })
      assert.same({ { kind = "level", level = 2 }, { kind = "level", level = 3 } }, of(events, "level"))
    end)

    it("reports the level a jump at the start of a run raises", function()
      local guides = chain()
      guides.G2.startlevel = 5
      local events = collect(guides, SCRIPT, { included = { G2 = true } })
      assert.same({ { kind = "level", level = 5 } }, of(events, "level"))
    end)

    it("leaves the run log byte-identical with and without on_progress", function()
      local json = require("hwc.json")
      local plain = drive(chain(), SCRIPT, { included = { G1 = true, G3 = true } })
      local _, with = collect(chain(), SCRIPT, { included = { G1 = true, G3 = true } })
      assert.equal(json.encode(plain), json.encode(with))
    end)
  end)
end)

-- Arrival emulation spec section 10: a travel step that didn't advance is a harness notice
-- (arrival-data-gap) when hwc's own data is missing, else a guide did-not-advance that
-- carries what the step asked for and where the player arrived.
describe("driver.run: arrival signals", function()
  -- A world with the Forever tables (catalog.forever) unless no_tables; problems are the
  -- catalog's arrival_problems() rows.
  local function arrival_world(opts)
    opts = opts or {}
    local w = fx.fake_world()
    if not opts.no_tables then w.catalog.forever = {} end
    w.catalog.arrival_problems = function() return opts.problems or {} end
    w.player.race_key = "Dwarf"
    w.start_node_unknown = opts.start_node_unknown
    return w
  end

  local function stalled(step, opts)
    return drive(one_guide({ step }), {}, nil, arrival_world(opts))
  end

  it("a stalled arrival with a data gap records arrival-data-gap, not did-not-advance", function()
    local log, E = stalled({ action = "F", name = "Stormwind", outcome = { kind = "acted",
      data_gap = { reason = "destination-unresolved", key = "Stormwind" }, named = { name = "Stormwind" } } })
    assert.same({}, signals(log, "did-not-advance"))
    local g = signals(log, "arrival-data-gap")
    assert.equal(1, #g)
    assert.equal("destination-unresolved", g[1].reason)
    assert.equal("Stormwind", g[1].key)
    assert.equal("F", g[1].action)
    assert.equal(101, g[1].line)
    assert.same({ "G1:1", "G1:2" }, E.manual) -- still clicked off once
  end)

  it("a stalled F named Stormwind records did-not-advance name-not-an-area with expected and arrived", function()
    local arrived = { zone = "Stormwind City", map_id = 1453 }
    local log = stalled({ action = "F", name = "Stormwind", outcome = { kind = "acted",
      named = { name = "Stormwind" }, arrived = arrived, classify = "name-not-an-area" } })
    local d = signals(log, "did-not-advance")
    assert.equal(1, #d)
    assert.equal("name-not-an-area", d[1].reason)
    assert.same({ name = "Stormwind" }, d[1].named)
    assert.same(arrived, d[1].arrived)
    assert.same({}, signals(log, "arrival-data-gap"))
  end)

  it("a stalled F named after a real area records arrival-mismatch", function()
    local arrived = { zone = "Loch Modan", subzone = "Thelsamar", map_id = 1432 }
    local log = stalled({ action = "F", name = "Sentinel Hill", outcome = { kind = "acted",
      named = { name = "Sentinel Hill", tz = "Westfall" }, arrived = arrived, classify = "subzone-known",
      resolved_by = "loose" } })
    local d = signals(log, "did-not-advance")
    assert.equal(1, #d)
    assert.equal("arrival-mismatch", d[1].reason)
    assert.same({ name = "Sentinel Hill", tz = "Westfall" }, d[1].named)
    assert.same(arrived, d[1].arrived)
    assert.equal("loose", d[1].resolved_by)
  end)

  it("a guide reason wins over the arrival classification", function()
    local log = stalled({ action = "F", name = "Thelsamar", outcome = { kind = "acted",
      reason = "flight-point-undiscovered", named = { name = "Thelsamar" },
      arrived = { zone = "Loch Modan", map_id = 1432 }, classify = "advances", resolved_by = "loose" } })
    local d = signals(log, "did-not-advance")
    assert.equal(1, #d)
    assert.equal("flight-point-undiscovered", d[1].reason)
  end)

  -- Ruling R14: destination-unresolved only says where the player didn't land; the guide
  -- reason (spec sections 5.3 and 5.4) is still the guide's finding.
  for _, reason in ipairs({ "no-taxi-node", "flight-point-undiscovered" }) do
    it("a stalled F with " .. reason .. " and an unresolved landing records did-not-advance " .. reason, function()
      local log = stalled({ action = "F", name = "Darnassus", outcome = { kind = "acted", reason = reason,
        data_gap = { reason = "destination-unresolved", key = "Darnassus" }, named = { name = "Darnassus" } } })
      assert.same({}, signals(log, "arrival-data-gap"))
      local d = signals(log, "did-not-advance")
      assert.equal(1, #d)
      assert.equal(reason, d[1].reason)
    end)
  end

  it("a landing subzone no capture knows doesn't hide a guide reason either", function()
    local log = stalled({ action = "F", name = "Thelsamar", outcome = { kind = "acted",
      reason = "flight-point-undiscovered", arrived = { zone = "Loch Modan", map_id = 1432 },
      classify = "subzone-unknown", resolved_by = "loose" } })
    assert.same({}, signals(log, "arrival-data-gap"))
    assert.equal("flight-point-undiscovered", signals(log, "did-not-advance")[1].reason)
  end)

  it("a gap that explains the stall still wins over a guide reason", function()
    local log = stalled({ action = "F", name = "Thelsamar", outcome = { kind = "acted",
      reason = "flight-point-undiscovered", data_gap = { reason = "fp-unknown", key = "1415" } } })
    assert.same({}, signals(log, "did-not-advance"))
    assert.equal("fp-unknown", signals(log, "arrival-data-gap")[1].reason)
  end)

  it("subzone-unknown is a notice", function()
    local log = stalled({ action = "R", name = "Amberstill Ranch", outcome = { kind = "acted",
      named = { name = "Amberstill Ranch" }, arrived = { zone = "Dun Morogh", map_id = 1426 },
      classify = "subzone-unknown" } })
    assert.same({}, signals(log, "did-not-advance"))
    local g = signals(log, "arrival-data-gap")
    assert.equal(1, #g)
    assert.equal("subzone-unknown", g[1].reason)
    assert.equal("G1:101", g[1].key)
  end)

  it("an advanced step records nothing", function()
    local log = drive(one_guide({ { action = "F", name = "Stormwind", outcome = { kind = "acted",
      data_gap = { reason = "tables-missing", key = "no-tables" }, classify = "subzone-unknown" } } }),
      { G1 = completes(1) }, nil, arrival_world())
    assert.same({ "manual-completion" }, kinds(log)) -- only the closing D
  end)

  it("without the Forever tables a stalled R step is tables-missing, not did-not-advance", function()
    local log = stalled({ action = "R", name = "Amberstill Ranch", qids = { 314 }, outcome = { kind = "acted",
      named = { name = "Amberstill Ranch" }, arrived = { zone = "Dun Morogh", map_id = 1426 } } },
      { no_tables = true })
    assert.same({}, signals(log, "did-not-advance"))
    local g = signals(log, "arrival-data-gap")
    assert.equal(1, #g)
    assert.same({ "tables-missing", "no-tables", 314 }, { g[1].reason, g[1].key, g[1].qid })
  end)

  it("with the tables a stalled R step without a classification stays did-not-advance", function()
    local log = stalled({ action = "R", name = "Go", outcome = { kind = "acted" } })
    assert.equal(1, #signals(log, "did-not-advance"))
    assert.same({}, signals(log, "arrival-data-gap"))
  end)

  it("arrival_problems rows become arrival-data-mismatch once", function()
    local problems = { { key = "inns[1]", detail = "npc 1 is not an innkeeper in QuestieDB" },
      { key = "start_nodes.Gnome", detail = "taxi node X is not in the Forever tables" } }
    local log = drive(one_guide({ { action = "R", name = "a" }, { action = "R", name = "b" } }),
      { G1 = completes(2) }, nil, arrival_world({ problems = problems }))
    local g = signals(log, "arrival-data-gap")
    assert.equal(2, #g)
    for i, row in ipairs(problems) do
      assert.same({ "arrival-data-mismatch", row.key, row.detail }, { g[i].reason, g[i].key, g[i].detail })
      assert.is_nil(g[i].gid)
    end
  end)

  it("records start-node-unknown once at run start only when the tables are present", function()
    local steps = { { action = "R", name = "a" }, { action = "R", name = "b" } }
    local log = drive(one_guide(steps), { G1 = completes(2) }, nil, arrival_world({ start_node_unknown = true }))
    local g = signals(log, "arrival-data-gap")
    assert.equal(1, #g)
    assert.same({ "start-node-unknown", "Dwarf" }, { g[1].reason, g[1].key })
    log = drive(one_guide(steps), { G1 = completes(2) }, nil,
      arrival_world({ start_node_unknown = true, no_tables = true }))
    assert.same({}, signals(log, "arrival-data-gap"))
  end)

  it("passes actions the step with its gid and line", function()
    local _, E = drive(one_guide({ { action = "R", name = "a" } }), { G1 = completes(1) }, nil, arrival_world())
    assert.same({ "G1", 101 }, { E.performed[1].gid, E.performed[1].line })
  end)
end)

-- Aura stub design (2026-11-23): hwc models no auras, so a BUFF step that didn't advance is
-- the harness notice emulation-gap (aura-not-emulated), never a guide finding.
describe("driver.run: emulation-gap for BUFF steps", function()
  local function world()
    local w = fx.fake_world()
    w.catalog.forever = {}
    w.catalog.arrival_problems = function() return {} end
    w.player.race_key = "Dwarf"
    return w
  end
  local function stalled(step) return drive(one_guide({ step }), {}, nil, world()) end

  it("a stalled C step with a BUFF tag records emulation-gap, not did-not-advance", function()
    local log, E = stalled({ action = "C", name = "The Great Outdoors", qids = { 96608 },
      tags = { buff = "1229451" }, outcome = { kind = "acted", qid = 96608 } })
    assert.same({}, signals(log, "did-not-advance"))
    local g = signals(log, "emulation-gap")
    assert.equal(1, #g)
    assert.same({ "aura-not-emulated", "G1:101", "1229451", "C", 96608 },
      { g[1].reason, g[1].key, g[1].buff, g[1].action, g[1].qid })
    assert.same({ "G1:1", "G1:2" }, E.manual) -- still clicked off once
  end)

  it("an arrival gap wins over the BUFF tag (one notice)", function()
    local log = stalled({ action = "F", name = "Stormwind", tags = { buff = "1" }, outcome = { kind = "acted",
      data_gap = { reason = "destination-unresolved", key = "Stormwind" }, named = { name = "Stormwind" } } })
    assert.equal(1, #signals(log, "arrival-data-gap"))
    assert.same({}, signals(log, "emulation-gap"))
  end)

  it("an expected manual step with a BUFF tag stays manual-completion", function()
    local log = stalled({ action = "N", name = "Note", tags = { buff = "1" }, outcome = { kind = "acted" } })
    local n = 0
    for _, m in ipairs(signals(log, "manual-completion")) do if m.action == "N" then n = n + 1 end end
    assert.equal(1, n)
    assert.same({}, signals(log, "emulation-gap"))
  end)

  it("a BUFF step with a guide stall reason stays a did-not-advance with that reason", function()
    local log = stalled({ action = "T", name = "Q", qids = { 7 }, tags = { buff = "1" },
      outcome = { kind = "refused", reason = "incomplete", qid = 7 } })
    local d = signals(log, "did-not-advance")
    assert.equal(1, #d)
    assert.equal("incomplete", d[1].reason)
    assert.same({}, signals(log, "emulation-gap"))
    log = stalled({ action = "T", name = "Q", qids = { 7 }, tags = { buff = "1" },
      outcome = { kind = "refused", reason = "not-in-log", qid = 7 } })
    assert.equal(1, #signals(log, "orphan-turnin"))
    assert.same({}, signals(log, "emulation-gap"))
    log = stalled({ action = "R", name = "Kharanos", tags = { buff = "1" }, outcome = { kind = "acted",
      named = { name = "Kharanos" }, arrived = { zone = "Dun Morogh", map_id = 1426 } } })
    assert.equal("arrival-mismatch", signals(log, "did-not-advance")[1].reason)
    assert.same({}, signals(log, "emulation-gap"))
  end)

  it("a refusal already signalled gets no emulation-gap", function()
    local log = stalled({ action = "A", name = "Q", qids = { 7 }, tags = { buff = "1" },
      outcome = { kind = "refused", reason = "race", qid = 7 } })
    assert.equal(1, #signals(log, "accept-refused"))
    assert.same({}, signals(log, "emulation-gap"))
  end)
end)

-- The owner's rule (2026-12-03): a kill counts only for quests in the log when it is made.
-- A sticky row with a later US line is worked through its span, so its kills are made at
-- the US line, where the game's row closes (WoWPro_Broker.lua:1831-1866), not at its S line.
describe("driver.run: sticky rows and shared kills (40_44_Riverglades 180-196)", function()
  local S, US = { sticky = true }, { unsticky = true }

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
  local function sticky_snaps(log)
    local out = {}
    for _, s in ipairs(log.steps) do if s.sticky then out[#out + 1] = s.index end end
    return out
  end

  -- Sunnyglade's shape: Saving (92101) and Trinkets (92102) open at 3-4, Biting (92103) is
  -- taken at 5 and opens at 6; the US lines close Biting, Trinkets, Saving in that order.
  -- 7 Biting US: 20 bones at 3 kills a bone = 60 Shadowmancers (2102). In the log they also
  --   give Saving its 8 Shadowmancers and Trinkets 60 / 3 = 20 charms.
  -- 8 Trinkets US: 25 - 20 = 5 charms short = 15 Shadowmancers; nobody has room for them.
  -- 9 Saving US: 8 Raiders and 8 Neophytes still short = 16; nobody has room for them.
  -- 60 + 15 + 16 = 91 kills.
  it("makes a sticky row's kills at its US line, counting what the quest already has: 91 kills", function()
    local log = drive_real(one_guide({
      { action = "A", name = "Saving", qids = { 92101 } },
      { action = "A", name = "Trinkets", qids = { 92102 } },
      { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 2 },
      { action = "C", name = "Trinkets", qids = { 92102 }, sticky = true, tags = S, after = 2 },
      { action = "A", name = "Biting", qids = { 92103 } },
      { action = "C", name = "Biting", qids = { 92103 }, sticky = true, tags = S, after = 5 },
      { action = "C", name = "Biting", qids = { 92103 }, tags = US },
      { action = "C", name = "Trinkets", qids = { 92102 }, tags = US },
      { action = "C", name = "Saving", qids = { 92101 }, tags = US },
    }), { G1 = { { complete = { 1 } }, { complete = { 2 } }, nil, nil, { complete = { 5 } }, nil,
      { complete = { 6, 7 } }, { complete = { 4, 8 } }, { complete = { 3, 9 } } } })
    local order = {}
    for i, s in ipairs(log.steps) do order[i] = s.index end
    assert.same({ 1, 2, 5, 7, 8, 9, 10 }, order)
    assert.same({}, sticky_snaps(log))
    assert.is_nil(by_index(log, 5).outcome.shared)
    assert.same({ { npc = 2102, count = 60 } }, by_index(log, 7).outcome.kills)
    assert.same({ { qid = 92101, index = 2, kills = 60, progress = 8 },
      { qid = 92102, index = 1, kills = 60, items = 20 } }, by_index(log, 7).outcome.shared)
    assert.same({ { npc = 2102, count = 15 } }, by_index(log, 8).outcome.kills)
    assert.is_nil(by_index(log, 8).outcome.shared)
    assert.same({ { npc = 2101, count = 8 }, { npc = 2103, count = 8 } }, by_index(log, 9).outcome.kills)
    assert.is_nil(by_index(log, 9).outcome.shared)
    assert.equal(91, total_kills(log))
    assert.same({}, signals(log, "did-not-advance"))
  end)

  -- Trinkets' row opens before Biting is taken, so Biting gets nothing at its accept; the
  -- row's 75 Shadowmancers are made at its US line, with Biting in the log: 75 / 3 = 25
  -- bones, 20 of them room.
  it("gives a quest taken inside the span nothing at its accept, then shares the kills made after", function()
    local log = drive_real(one_guide({
      { action = "A", name = "Trinkets", qids = { 92102 } },
      { action = "C", name = "Trinkets", qids = { 92102 }, sticky = true, tags = S, after = 1 },
      { action = "A", name = "Biting", qids = { 92103 } },
      { action = "C", name = "Trinkets", qids = { 92102 }, tags = US },
      { action = "C", name = "Biting", qids = { 92103 } },
    }), { G1 = { { complete = { 1 } }, nil, { complete = { 3 } }, { complete = { 2, 4 } }, { complete = { 5 } } } })
    local accept = by_index(log, 3).outcome
    assert.is_nil(accept.shared)
    assert.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, accept.events)
    assert.same({ { npc = 2102, count = 75 } }, by_index(log, 4).outcome.kills)
    assert.same({ { qid = 92103, index = 1, kills = 75, items = 20 } }, by_index(log, 4).outcome.shared)
    assert.is_nil(by_index(log, 5).outcome.kills)
  end)

  -- Trinkets' own C step inside Saving's span kills 75 Shadowmancers: Saving's 8 come from
  -- them, so its US line pays only the 8 Raiders and 8 Neophytes.
  it("pays at the US line only what kills made inside the span left short", function()
    local log = drive_real(one_guide({
      { action = "A", name = "Saving", qids = { 92101 } },
      { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 1 },
      { action = "A", name = "Trinkets", qids = { 92102 } },
      { action = "C", name = "Trinkets", qids = { 92102 } },
      { action = "C", name = "Saving", qids = { 92101 }, tags = US },
    }), { G1 = { { complete = { 1 } }, nil, { complete = { 3 } }, { complete = { 4 } }, { complete = { 2, 5 } } } })
    assert.same({ { qid = 92101, index = 2, kills = 75, progress = 8 } }, by_index(log, 4).outcome.shared)
    assert.same({ { npc = 2101, count = 8 }, { npc = 2103, count = 8 } }, by_index(log, 5).outcome.kills)
  end)

  it("performs a sticky row with no US line, and an S!US row, at the S line as before", function()
    local log = drive_real(one_guide({
      { action = "A", name = "Saving", qids = { 92101 } },
      { action = "A", name = "Biting", qids = { 92103 } },
      { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 2 },
      { action = "C", name = "Biting", qids = { 92103 }, sticky = true, tags = { sticky = true, unsticky = true }, after = 2 },
      { action = "R", name = "walk" },
      { action = "C", name = "Biting", qids = { 92103 }, tags = US },
    }), { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3 } }, { complete = { 4, 6 } },
      { complete = { 5 } } } })
    assert.same({ 3, 4 }, sticky_snaps(log))
    assert.same({ { npc = 2101, count = 8 }, { npc = 2102, count = 8 }, { npc = 2103, count = 8 } },
      by_index(log, 3).outcome.kills)
    -- Saving's 24 kills gave Biting 8 bones (3 a bone, per mob's batch), so its row pays 12 more.
    assert.same({ { npc = 2102, count = 36 } }, by_index(log, 4).outcome.kills)
  end)

  it("performs an open row first when its quest's turn-in comes up inside the span", function()
    local log = drive_real(one_guide({
      { action = "A", name = "Saving", qids = { 92101 } },
      { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 1 },
      { action = "R", name = "walk" },
      { action = "T", name = "Saving", qids = { 92101 } },
      { action = "C", name = "Saving", qids = { 92101 }, tags = US },
    }), { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3 } }, { complete = { 4, 5 } } } })
    local order = {}
    for i, s in ipairs(log.steps) do order[i] = s.index end
    assert.same({ 1, 3, 2, 4, 6 }, order)
    assert.same({ 2 }, sticky_snaps(log))
    assert.same({ { npc = 2101, count = 8 }, { npc = 2102, count = 8 }, { npc = 2103, count = 8 } },
      by_index(log, 2).outcome.kills)
    assert.equal("acted", by_index(log, 4).outcome.kind)
    assert.same({}, signals(log, "did-not-advance"))
  end)

  it("defers a questless sticky row to the US step with its action and name and no quest", function()
    local log = drive_real(one_guide({
      { action = "K", name = "Boss", sticky = true, tags = { sticky = true, lootitem = "5101 2" } },
      { action = "R", name = "walk" },
      { action = "K", name = "Boss", tags = { unsticky = true, lootitem = "5101 2" } },
    }), { G1 = { nil, { complete = { 2 } }, { complete = { 1, 3 } } } })
    assert.same({}, sticky_snaps(log))
    assert.same({ { npc = 2102, count = 6 } }, by_index(log, 3).outcome.kills)
  end)

  it("performs a questless sticky row at its S line when no US step has its name and no quest", function()
    local log = drive_real(one_guide({
      { action = "K", name = "Boss", sticky = true, tags = { sticky = true, lootitem = "5101 2" } },
      { action = "K", name = "Other", tags = { unsticky = true, lootitem = "5101 2" } },
      { action = "K", name = "Boss", qids = { 92101 }, tags = { unsticky = true } },
      { action = "R", name = "walk" },
    }), { G1 = { { complete = { 1 } }, { complete = { 2, 3 } }, nil, { complete = { 4 } } } })
    assert.same({ 1 }, sticky_snaps(log))
    assert.same({ { npc = 2102, count = 6 } }, by_index(log, 1).outcome.kills)
  end)

  -- WoW-Pro pairs a US step with a sticky row only when QID, step text, QO and L all agree
  -- (StickyPairMatches, WoWPro_Broker.lua:979-1004). A row with no such US step is played
  -- at its S line, so its objective is never left unpaid (25_30_Alliance.lua:37 -> :41).
  describe("pairing a sticky row with its US step as WoW-Pro does", function()
    -- 1 A Saving; 2 the row; 3 walk; 4 the US candidate; 5 D. The US step completes itself,
    -- and the row too when `closes` (the engine closes the row its US step pairs with).
    local function span(row_tags, us, row_extra, closes)
      local row = { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = row_tags, after = 1 }
      for k, v in pairs(row_extra or {}) do row[k] = v end
      return drive_real(one_guide({
        { action = "A", name = "Saving", qids = { 92101 } },
        row,
        { action = "R", name = "walk" },
        us,
      }), { G1 = { { complete = { 1 } }, nil, { complete = { 3 } }, { complete = closes and { 2, 4 } or { 4 } } } })
    end

    it("plays a row at its S line when the only US step is for another QO", function()
      local log, _, w = span({ sticky = true, questtext = "1" },
        { action = "C", name = "Saving", qids = { 92101 }, tags = { unsticky = true, questtext = "3" } })
      assert.same({ 2 }, sticky_snaps(log))
      assert.equal(8, w.log:have(92101, 1))
      assert.same({ { npc = 2101, count = 8 } }, by_index(log, 2).outcome.kills)
    end)

    it("plays a row at its S line when the only US step differs in its L tag", function()
      local log = span({ sticky = true, lootitem = "5101 2" },
        { action = "C", name = "Saving", qids = { 92101 }, tags = { unsticky = true, lootitem = "5101 3" } })
      assert.same({ 2 }, sticky_snaps(log))
    end)

    it("plays a row at its S line when the only US step differs in its step text", function()
      local log = span(S, { action = "C", name = "Saving Sunnyglade", qids = { 92101 }, tags = US })
      assert.same({ 2 }, sticky_snaps(log))
    end)

    it("plays an ACTIVE-only row (no QID) at its S line when the US step has a QID", function()
      local log = span(S, { action = "C", name = "Saving", qids = { 92101 }, tags = US }, { qid = false })
      assert.same({ 2 }, sticky_snaps(log))
    end)

    it("defers a row whose US step has the same QID, text, QO and L", function()
      local log = span({ sticky = true, questtext = "1", lootitem = "5101 2" },
        { action = "C", name = "Saving", qids = { 92101 }, tags = { unsticky = true, questtext = "1", lootitem = "5101 2" } },
        nil, true)
      assert.same({}, sticky_snaps(log))
    end)

    -- FindPairedStickyStep (WoWPro_Broker.lua:1006-1019) gives a US step the first sticky row
    -- that matches it, so a second identical row has no US step of its own.
    it("pairs a US step with the first matching row only; the second is played at its S line", function()
      local log = drive_real(one_guide({
        { action = "A", name = "Saving", qids = { 92101 } },
        { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 1 },
        { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 1 },
        { action = "R", name = "walk" },
        { action = "C", name = "Saving", qids = { 92101 }, tags = US },
      }), { G1 = { { complete = { 1 } }, { complete = { 3 } }, nil, { complete = { 4 } }, { complete = { 2, 5 } } } })
      assert.same({ 3 }, sticky_snaps(log))
    end)
  end)

  -- A deferred row's work is never dropped: its US step may be passed without paying it, or
  -- the guide may be left before its US line.
  describe("a deferred row whose US step does not pay it", function()
    it("is played once the current step is past its US step", function()
      -- The walk's settle also completes the US step (4), as if the engine skipped it.
      local log, _, w = drive_real(one_guide({
        { action = "A", name = "Saving", qids = { 92101 } },
        { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 1 },
        { action = "R", name = "walk" },
        { action = "C", name = "Saving", qids = { 92101 }, tags = US },
        { action = "R", name = "walk on" },
      }), { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3, 4 } }, nil, { complete = { 5 } } } })
      local order = {}
      for i, s in ipairs(log.steps) do order[i] = s.index end
      assert.same({ 1, 3, 2, 5, 6 }, order)
      assert.same({ 2 }, sticky_snaps(log))
      assert.equal(8, w.log:have(92101, 1))
    end)

    local function two_guides()
      return {
        G1 = { startlevel = 1, file = "g1.lua", steps = {
          { action = "A", name = "Saving", qids = { 92101 } },
          { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 1 },
          { action = "R", name = "walk" },
          { action = "C", name = "Saving", qids = { 92101 }, tags = US },
        } },
        G2 = { startlevel = 1, file = "g2.lua", steps = {
          { action = "T", name = "Saving", qids = { 92101 } }, { action = "D", name = "Done" },
        } },
      }
    end

    it("is played before the run leaves its guide, so the next guide's turn-in passes", function()
      -- The walk ends G1 (done, no switch): the run clicks the next listed guide.
      local log = drive_real(two_guides(),
        { G1 = { { complete = { 1 } }, { complete = { 2 } }, { complete = { 3 }, done = true } },
          G2 = { { complete = { 1 } }, { complete = { 2 } } } },
        { order = { "G1", "G2" }, included = { G1 = true, G2 = true } })
      assert.same({ "G1", "G2" }, log.guides)
      local row
      for _, s in ipairs(log.steps) do if s.gid == "G1" and s.index == 2 then row = s end end
      assert.is_true(row.sticky)
      local turnin
      for _, s in ipairs(log.steps) do if s.gid == "G2" and s.index == 1 then turnin = s end end
      assert.equal("acted", turnin.outcome.kind)
      assert.same({}, signals(log, "emulation-gap"))
    end)

    -- WoW-Pro clears a loot-backed C row's completion once its loot leaves the bags
    -- (WoWPro_Broker.lua:1987-1993), as at the turn-in: the row was still paid at its US step.
    it("counts a row as paid once its US step closed it, even if the engine clears it later", function()
      local log = drive_real(one_guide({
        { action = "A", name = "Saving", qids = { 92101 } },
        { action = "C", name = "Saving", qids = { 92101 }, sticky = true, tags = S, after = 1 },
        { action = "R", name = "walk" },
        { action = "C", name = "Saving", qids = { 92101 }, tags = US },
        { action = "T", name = "Saving", qids = { 92101 } },
        { action = "R", name = "walk on" },
      }), { G1 = { { complete = { 1 } }, nil, { complete = { 3 } }, { complete = { 2, 4 } },
        { complete = { 5 }, uncomplete = { 2 } }, { complete = { 6 } } } })
      assert.same({}, sticky_snaps(log))
      assert.same({}, signals(log, "emulation-gap"))
    end)

    it("is a sticky-row-unpaid notice when the engine has already left its guide", function()
      -- The walk's settle loads G2 itself: G1's row can no longer be played.
      local log = drive_real(two_guides(),
        { G1 = { { complete = { 1 } }, nil, { complete = { 3 }, switch = "G2" } },
          G2 = { { complete = { 1 } }, { complete = { 2 } } } })
      assert.same({}, sticky_snaps(log))
      local g = signals(log, "emulation-gap")
      assert.equal(1, #g)
      assert.same({ "sticky-row-unpaid", "G1", 102, 92101, "G1:102" },
        { g[1].reason, g[1].gid, g[1].line, g[1].qid, g[1].key })
    end)
  end)

  it("copies an outcome's kills and shared into the step snapshot", function()
    local k, sh = { { npc = 1, count = 2 } }, { { qid = 9, index = 1, kills = 2, progress = 2 } }
    local log = drive(one_guide({ { action = "C", name = "x", qids = { 183 },
      outcome = { kind = "acted", kills = k, shared = sh } } }), { G1 = completes(1) })
    assert.same(k, log.steps[1].outcome.kills)
    assert.same(sh, log.steps[1].outcome.shared)
  end)
end)
