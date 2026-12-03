-- Quest step actions (design spec §5.2): A, C/K, T, refusals, grind-to-level and
-- the Camping 101 abstraction, against a fake engine and a real World on the
-- fixture catalog.
local actions = require("hwc.driver.actions")
local F = dofile("spec/helpers/driver_fixtures.lua")
local step, setup, names, has_event = F.step, F.setup, F.names, F.has_event

describe("actions.perform: A", function()
  it("accepts and fires QUEST_ACCEPTED(1, 179), QUEST_LOG_UPDATE, then settles", function()
    local ctx, E, w = setup()
    local o = actions.perform(ctx, step("A", { 179 }))
    assert.are.equal("acted", o.kind)
    assert.are.equal(179, o.qid)
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, names(E))
    assert.are.same({ "QUEST_ACCEPTED", 1, 179 }, E.fired[1])
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, o.events)
    assert.are.equal(1, E.settles)
    assert.are.equal(0, o.levels)
    assert.is_nil(o.grind)
    assert.is_truthy(w.log:get(179))
    assert.is_nil(w.dialog)
  end)

  it("puts the quest's source item in the bags on accept and fires BAG_UPDATE", function()
    local ctx, E, w = setup()
    local o = actions.perform(ctx, step("A", { 1010 }))
    assert.are.equal("acted", o.kind)
    assert.are.equal(1, w.player:item_count(5002))
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
  end)

  describe("item-started quests (QuestieDB startedBy item)", function()
    local function count(E, name)
      local n = 0
      for _, e in ipairs(names(E)) do if e == name then n = n + 1 end end
      return n
    end

    it("puts the starter item in the bags before QUEST_ACCEPTED, then BAG_UPDATE", function()
      local ctx, E, w = setup()
      local at_accept
      local fire = E.fire
      function E:fire(event, ...)
        if event == "QUEST_ACCEPTED" then at_accept = w.player:item_count(5021) end
        return fire(self, event, ...)
      end
      local o = actions.perform(ctx, step("A", { 1202 }))
      assert.are.equal("acted", o.kind)
      assert.are.equal(1, at_accept)
      assert.are.equal(1, w.player:item_count(5021))
      assert.are.same({ "BAG_UPDATE", "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, names(E))
    end)

    it("credits a starter item that is also the objective, so the turn-in succeeds", function()
      local ctx, E, w = setup()
      actions.perform(ctx, step("A", { 1201 }))
      assert.is_true(w.log:is_complete(1201))
      local o = actions.perform(ctx, step("T", { 1201 }))
      assert.are.equal("acted", o.kind)
      assert.is_nil(w.log:get(1201))
      assert.is_truthy(has_event(w, "quest_turn_in"))
    end)

    it("adds no second copy and no extra BAG_UPDATE when the bags already hold it", function()
      local ctx, E, w = setup()
      w.player:add_item(5021, 1)
      actions.perform(ctx, step("A", { 1202 }))
      assert.are.equal(1, w.player:item_count(5021))
      assert.are.equal(0, count(E, "BAG_UPDATE"))
    end)

    it("leaves an NPC-started quest alone", function()
      local ctx, E, w = setup()
      actions.perform(ctx, step("A", { 179 }))
      assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, names(E))
    end)

    it("gives both the starter item and the source item", function()
      local ctx, E, w = setup()
      actions.perform(ctx, step("A", { 1203 }))
      assert.are.equal(1, w.player:item_count(5021))
      assert.are.equal(1, w.player:item_count(5002))
    end)

    it("adds no item when the accept is refused", function()
      local ctx, E, w = setup("Dwarf")
      local o = actions.perform(ctx, step("A", { 1204 }))
      assert.are.equal("refused", o.kind)
      assert.are.equal(0, w.player:item_count(5021))
      assert.are.same({}, E.fired)
    end)
  end)

  it("holds world.dialog = {qid, detail} while the accept events fire", function()
    local ctx, E, w = setup()
    local seen
    function E:fire(event) if event == "QUEST_ACCEPTED" then seen = w.dialog end end
    actions.perform(ctx, step("A", { 179 }))
    assert.are.same({ qid = 179, kind = "detail" }, seen)
    assert.is_nil(w.dialog)
  end)

  it("refuses the 41st quest with log-full, firing nothing", function()
    local ctx, E, w = setup()
    for i = 1, 40 do assert.is_true(w.log:accept(800000 + i, { placeholder_qo = 0 })) end
    local o = actions.perform(ctx, step("A", { 179 }))
    assert.are.equal("refused", o.kind)
    assert.are.equal("log-full", o.reason)
    assert.are.same({}, E.fired)
    assert.are.same({}, o.events)
    assert.are.equal(40, #w.log:entries())
    assert.are.equal(1, E.settles)
  end)

  it("refuses a Human-only quest for a Dwarf (race) and leaves the world unchanged", function()
    local ctx, E, w = setup("Dwarf")
    local before = #w.events
    local o = actions.perform(ctx, step("A", { 92001 }))
    assert.are.equal("refused", o.kind)
    assert.are.equal("race", o.reason)
    assert.are.same({}, E.fired)
    assert.is_nil(w.log:get(92001))
    assert.are.equal(before, #w.events)
  end)

  it("passes class, prerequisite, already-completed and unknown-quest refusals through (already-completed is a noop)", function()
    local ctx = setup()
    assert.are.equal("class", actions.perform(ctx, step("A", { 92006 })).reason)
    local pre = actions.perform(ctx, step("A", { 92007 }))
    assert.are.equal("prerequisite", pre.reason)
    assert.are.same({ 92004 }, pre.missing) -- the prerequisite that isn't done
    assert.is_true(pre.missing_any) -- 92007's is a pre_single (any-of) list
    actions.perform(ctx, step("A", { 92004 }))
    actions.perform(ctx, step("T", { 92004 }))
    local o = actions.perform(ctx, step("A", { 92004 }))
    -- Ruling J: the engine treats an already-completed A step as satisfied.
    assert.are.equal("noop", o.kind)
    assert.are.equal("already-completed", o.reason)
  end)

  it("refuses unknown-quest only when there is no catalog to shape a placeholder", function()
    local ctx, E, w = setup()
    w.catalog = nil
    local o = actions.perform(ctx, step("A", { 999999 }))
    assert.are.equal("refused", o.kind)
    assert.are.equal("unknown-quest", o.reason)
    assert.are.same({}, E.fired)
  end)

  it("accepts an unknown quest as a placeholder shaped from the step's QO", function()
    local ctx, E, w = setup()
    local o = actions.perform(ctx, step("A", { 999999 }, { questtext = "1;3" }))
    assert.are.equal("acted", o.kind)
    assert.are.equal(3, #w.log:get(999999).quest.objectives)
  end)

  it("grinds to the required level when below it, updates the guide, then accepts", function()
    local ctx, E, w = setup()
    local fired_before_ding
    function E:update_guide()
      self.updates = self.updates + 1
      fired_before_ding = fired_before_ding or #self.fired
      return true
    end
    local o = actions.perform(ctx, step("A", { 92002 }))
    assert.are.equal("acted", o.kind)
    assert.are.equal(3, o.grind.to)
    assert.is_true(o.grind.kills > 0)
    assert.are.equal(2, o.levels)
    assert.are.equal(3, w.player.level)
    assert.is_truthy(w.log:get(92002))
    assert.is_true(E.updates >= 1)
    assert.are.equal(0, fired_before_ding)
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, names(E))
    assert.is_truthy(has_event(w, "grind"))
  end)

  it("records the levels short from the real XP before the grind", function()
    local ctx, _, w = setup()
    local xp = require("hwc.world.xp")
    w.player.xp = xp.to_next(1) / 2 -- halfway through level 1: required 3 - 1.5
    local o = actions.perform(ctx, step("A", { 92002 }))
    assert.are.equal(1.5, o.grind.short)
  end)

  it("keeps the accept's grind when a higher plain LVL tag also grinds", function()
    local ctx, _, w = setup()
    local o = actions.perform(ctx, step("A", { 92002 }, { level = "5" }))
    assert.are.equal(3, o.grind.to)
    assert.are.equal(5, o.level_grind.to)
    assert.are.equal(5, w.player.level)
  end)

  it("does not grind for an under-levelled quest the character can't take anyway", function()
    local ctx, E, w = setup("Dwarf")
    local o = actions.perform(ctx, step("A", { 92009 }))
    assert.are.equal("refused", o.kind)
    assert.are.equal("race", o.reason)
    assert.is_nil(o.grind)
    assert.are.equal(1, w.player.level)
    assert.are.equal(0, E.updates)
  end)

  it("acts on the first id of a multi-QID step (QID|179^180)", function()
    local ctx, E, w = setup()
    local o = actions.perform(ctx, step("A", { 179, 180 }))
    assert.are.equal(179, o.qid)
    assert.is_truthy(w.log:get(179))
    assert.is_nil(w.log:get(180))
    assert.are.same({ "QUEST_ACCEPTED", 1, 179 }, E.fired[1])
  end)

  it("accepts the first allowed id of a multi-QID step (QID|Human-only^any for a Dwarf)", function()
    local ctx, E, w = setup("Dwarf")
    local o = actions.perform(ctx, step("A", { 92001, 180 }))
    assert.are.equal("acted", o.kind)
    assert.is_nil(o.reason)
    assert.are.equal(180, o.qid)
    assert.is_nil(w.log:get(92001))
    assert.are.same({ "QUEST_ACCEPTED", 1, 180 }, E.fired[1])
  end)

  it("returns the first id's reason when every listed id is refused", function()
    local ctx, E, w = setup("Dwarf")
    local o = actions.perform(ctx, step("A", { 92001, 92006 }))
    assert.are.equal("refused", o.kind)
    assert.are.equal("race", o.reason)
    assert.are.equal(92001, o.qid)
    assert.are.same({}, E.fired)
  end)

  it("prefers an id acceptable now over one that needs a grind", function()
    local ctx, E, w = setup("Dwarf")
    local o = actions.perform(ctx, step("A", { 92002, 180 }))
    assert.are.equal(180, o.qid)
    assert.is_nil(o.grind)
    assert.are.equal(1, w.player.level)
  end)

  it("grinds for the first id refused only for level when no id is acceptable now", function()
    local ctx, E, w = setup("Dwarf")
    local o = actions.perform(ctx, step("A", { 92009, 92002 }))
    assert.are.equal("acted", o.kind)
    assert.are.equal(92002, o.qid)
    assert.are.equal(3, o.grind.to)
    assert.is_truthy(w.log:get(92002))
  end)

  it("is a noop for an already-held quest", function()
    local ctx, E = setup()
    actions.perform(ctx, step("A", { 179 }))
    E.fired = {}
    local o = actions.perform(ctx, step("A", { 179 }))
    assert.are.equal("noop", o.kind)
    assert.are.equal("already-in-log", o.reason)
    assert.are.same({}, E.fired)
  end)
end)

describe("actions.perform: C/K", function()
  it("completes only the QO objective (QO|2|) and credits its kill XP", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92003 }))
    E.fired = {}
    local o = actions.perform(ctx, step("C", { 92003 }, { questtext = "2" }))
    assert.are.equal("acted", o.kind)
    assert.are.same({ 0, 6 }, w.log:haves(92003))
    assert.is_true(w.player.xp > 0 or w.player.level > 1)
    assert.are.same({ "QUEST_LOG_UPDATE" }, names(E))
  end)

  it("progresses a QO|1>k| objective only to the target", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92008 }))
    actions.perform(ctx, step("C", { 92008 }, { questtext = "1>3" }))
    assert.are.same({ 3 }, w.log:haves(92008))
    assert.are.equal(3, w.player.bags[5002])
  end)

  it("completes every objective without QO", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92003 }))
    actions.perform(ctx, step("K", { 92003 }))
    assert.is_true(w.log:is_complete(92003))
  end)

  -- Ruling M: a no-QO C/K whose item tag names an item objective does only that one.
  it("completes only the objective a raw B|id in the source line names (no QO)", function()
    local ctx, E, w = setup()
    function E:source_line() return "C Fixture Ribs And Malt|QID|92010|NC|N|Buy malt.|B|5011|" end
    actions.perform(ctx, step("A", { 92010 }))
    local xp = w.player.xp
    local o = actions.perform(ctx, step("C", { 92010 }))
    assert.are.equal("acted", o.kind)
    assert.are.same({ 0, 1 }, w.log:haves(92010))
    assert.are.equal(1, w.player.bags[5011])
    assert.is_nil(w.player.bags[5010])
    assert.are.equal(xp, w.player.xp) -- bought, not looted: no drop-kill XP
    assert.is_false(w.log:is_complete(92010))
  end)

  it("completes only the objective an L tag names, to the tag's count (no QO)", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92010 }))
    actions.perform(ctx, step("C", { 92010 }, { lootitem = { [5010] = 4 } }))
    assert.are.same({ 4, 0 }, w.log:haves(92010))
  end)

  it("completes every objective of a no-QO C without a B or L objective item", function()
    local ctx, E, w = setup()
    function E:source_line() return "C Fixture Ribs And Malt|QID|92010|B|9999|" end
    actions.perform(ctx, step("A", { 92010 }))
    actions.perform(ctx, step("C", { 92010 }))
    assert.is_true(w.log:is_complete(92010))
  end)

  -- 40_44_Riverglades K Scaldaron|AVAILABLE|95935|L|271612 1|S!US| and Dun Morogh
  -- C Beer Basted Boar Ribs|AVAILABLE|384|L|2886 6|S!US|: no QID, so the L tag is the work.
  -- The loot is dropped by kills, so it earns their XP as an item objective's does; without
  -- it the quest's own C step later finds the items held and credits no kills either.
  describe("with no QID and an L tag", function()
    it("loots the L item, credits its drop-kill XP and fires BAG_UPDATE", function()
      local ctx, E, w = setup()
      local o = actions.perform(ctx, step("K", {}, { lootitem = { [5001] = 2 } }))
      assert.are.equal("acted", o.kind)
      assert.are.equal("no-qid", o.reason)
      assert.are.equal(2, w.player.bags[5001])
      assert.are.same({ "BAG_UPDATE" }, names(E))
      assert.is_true(o.levels > 0) -- same 2 pelts as the item-objective spec below: enough to ding
    end)

    -- 92109 hands over 5201, whose spell makes 5202; 5202's record still lists Raiders.
    it("pays no drop kills for an item a quest in the log makes with its own item", function()
      local ctx, E, w = setup()
      actions.perform(ctx, step("A", { 92109 }))
      E.fired = {}
      local xp, level = w.player.xp, w.player.level
      local o = actions.perform(ctx, step("K", {}, { lootitem = { [5202] = 1 } }))
      assert.is_nil(o.kills)
      assert.are.equal(0, o.levels)
      assert.are.same({ xp, level }, { w.player.xp, w.player.level })
      assert.are.equal(1, w.player:item_count(5202))
      -- 92109 counts 5202, so its log moves with the bags.
      assert.are.same({ "BAG_UPDATE", "QUEST_LOG_UPDATE" }, names(E))
    end)

    it("credits kills only for the items still short", function()
      local ctx, E, w = setup()
      w.player:add_item(5001, 2)
      local xp = w.player.xp
      local o = actions.perform(ctx, step("C", {}, { lootitem = { [5001] = 2 } }))
      assert.are.equal(xp, w.player.xp)
      assert.are.equal(0, o.levels)
    end)
  end)

  it("adds the items of an item objective, credits drop-kill XP and fires BAG_UPDATE(0)", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 179 }))
    E.fired, E.updates = {}, 0
    local o = actions.perform(ctx, step("C", { 179 }))
    assert.are.equal(2, w.player.bags[5001])
    assert.is_true(w.log:is_complete(179))
    assert.is_true(w.player.level > 1 or w.player.xp > 0)
    assert.are.same({ "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
    assert.are.same({ "BAG_UPDATE", 0 }, E.fired[2])
    -- 2 pelts at a 0.5 drop rate from a level 5 mob: enough kills (60 XP each) to ding
    assert.is_true(o.levels > 0)
    assert.is_true(E.updates >= 1)
  end)

  it("flags a step tagged ELITE, and not an ordinary one", function()
    local ctx = setup()
    actions.perform(ctx, step("A", { 92003 }))
    assert.is_true(actions.perform(ctx, step("C", { 92003 }, { questtext = "1", elite = true })).elite)
    assert.is_false(actions.perform(ctx, step("C", { 92003 }, { questtext = "2" })).elite)
  end)

  it("refuses not-in-log and fires nothing", function()
    local ctx, E = setup()
    local o = actions.perform(ctx, step("C", { 92003 }))
    assert.are.equal("refused", o.kind)
    assert.are.equal("not-in-log", o.reason)
    assert.are.same({}, E.fired)
  end)

  it("credits levels from kill XP with an update_guide call", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92003 }))
    E.updates = 0
    local o = actions.perform(ctx, step("C", { 92003 }))
    -- 8 kills of level 5-6 mobs at 60 XP each at level 1 is more than 400 XP
    assert.is_true(o.levels > 0)
    assert.is_true(E.updates >= 1)
  end)
end)

-- Ruling Z: item-objective progress is the bag count; l and B go through the item
-- rule; any bag change that moves an in-log item objective fires QUEST_LOG_UPDATE.
describe("actions.perform: item objectives follow the bags", function()
  it("looting the 8 objective items with an l step completes the quest with no C step", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92008 }))
    E.fired = {}
    local o = actions.perform(ctx, step("l", { 92008 }, { lootitem = { [5002] = 8 } }, "Fixture Fang"))
    assert.are.equal("acted", o.kind)
    assert.is_true(w.log:is_complete(92008))
    assert.are.same({ "BAG_UPDATE", "QUEST_LOG_UPDATE" }, names(E))
  end)

  it("an ACTIVE-only K step (qids from ACTIVE) with an L tag credits the objective", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 179 }))
    local o = actions.perform(ctx, step("K", { 179 }, { active = "179", lootitem = { [5001] = 2 } }, "Vagash"))
    assert.are.equal("acted", o.kind)
    assert.are.equal(2, w.player:item_count(5001))
    assert.is_true(w.log:is_complete(179))
  end)

  it("B with a QO and no L buys the item of that catalog objective", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92010 }))
    E.fired = {}
    local o = actions.perform(ctx, step("B", { 92010 }, { questtext = "2" }, "Fixture Malt"))
    assert.are.equal("acted", o.kind)
    assert.are.equal(1, w.player:item_count(5011))
    assert.are.same({ 0, 1 }, w.log:haves(92010))
    assert.are.same({ "BAG_UPDATE", "QUEST_LOG_UPDATE" }, names(E))
  end)

  it("B with an L tag adds the item and moves the objective", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92010 }))
    E.fired = {}
    actions.perform(ctx, step("B", { 92010 }, { lootitem = { [5011] = 1 } }, "Fixture Malt"))
    assert.are.same({ 0, 1 }, w.log:haves(92010))
    assert.are.same({ "BAG_UPDATE", "QUEST_LOG_UPDATE" }, names(E))
  end)

  it("an l item no in-log quest counts fires only BAG_UPDATE", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("l", {}, { lootitem = { [2894] = 1 } }))
    assert.are.same({ "BAG_UPDATE" }, names(E))
  end)

  it("turning in after an l loot still takes the items", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92008 }))
    actions.perform(ctx, step("l", { 92008 }, { lootitem = { [5002] = 8 } }))
    E.fired = {}
    local o = actions.perform(ctx, step("T", { 92008 }))
    assert.are.equal("acted", o.kind)
    assert.are.equal(0, w.player:item_count(5002))
    assert.are.same({ "QUEST_TURNED_IN", "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
  end)

  it("a QO whose every part fails to parse is no QO: every objective is done", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92003 }))
    actions.perform(ctx, step("C", { 92003 }, { questtext = "Kill them;all" }))
    assert.is_true(w.log:is_complete(92003))
  end)
end)

describe("actions.perform: T", function()
  it("refuses an incomplete turn-in and fires nothing", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92005 }))
    E.fired = {}
    local o = actions.perform(ctx, step("T", { 92005 }))
    assert.are.equal("refused", o.kind)
    assert.are.equal("incomplete", o.reason)
    assert.are.same({}, E.fired)
    assert.is_truthy(w.log:get(92005))
  end)

  it("refuses a turn-in of a quest not in the log", function()
    local ctx, E = setup()
    local o = actions.perform(ctx, step("T", { 92005 }))
    assert.are.equal("not-in-log", o.reason)
    assert.are.same({}, E.fired)
  end)

  it("turns in with QUEST_TURNED_IN(qid, xp, 0), QUEST_LOG_UPDATE under a complete dialog", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 180 }))
    E.fired = {}
    local seen
    local fire = E.fire
    function E:fire(event, ...) if event == "QUEST_TURNED_IN" then seen = w.dialog end; fire(self, event, ...) end
    local o = actions.perform(ctx, step("T", { 180 }))
    assert.are.equal("acted", o.kind)
    assert.are.same({ "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }, names(E))
    assert.are.same({ "QUEST_TURNED_IN", 180, 80, 0 }, E.fired[1])
    assert.are.same({ qid = 180, kind = "complete" }, seen)
    assert.is_nil(w.dialog)
    assert.is_nil(w.log:get(180))
  end)

  it("calls update_guide when the turn-in gains a level", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 92004 }))
    E.updates = 0
    local o = actions.perform(ctx, step("T", { 92004 }))
    assert.is_true(o.levels > 0)
    assert.is_true(w.player.level > 1)
    assert.is_true(E.updates >= 1)
  end)

  it("acts on the listed id that is in the log for a multi-QID turn-in", function()
    local ctx, E, w = setup()
    actions.perform(ctx, step("A", { 180 }))
    local o = actions.perform(ctx, step("T", { 179, 180 }))
    assert.are.equal("acted", o.kind)
    assert.are.equal(180, o.qid)
  end)
end)

describe("actions.perform: Camping 101", function()
  it("leaves Camping 101: First Aid in the log without First Aid", function()
    local ctx, E, w = setup()
    local o = actions.perform(ctx, step("A", { 1002 }))
    assert.are.equal("acted", o.kind)
    assert.is_truthy(w.log:get(1002))
    assert.is_nil(has_event(w, "abstracted-turnin"))
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, names(E))
  end)

  it("turns Camping 101: First Aid in at once with First Aid, as an abstracted-turnin", function()
    local ctx, E, w = setup()
    w.player:learn_skill("First Aid", 1, 75)
    local o = actions.perform(ctx, step("A", { 1002 }))
    assert.are.equal("acted", o.kind)
    assert.is_nil(w.log:get(1002))
    assert.is_true(w.log.history[1002])
    assert.are.equal(1002, has_event(w, "abstracted-turnin").id)
    assert.are.equal(1002, o.abstracted_turnin)
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }, names(E))
    assert.are.same(names(E), o.events)
    assert.are.equal(1, E.settles)
  end)

  it("keeps it in the log when the guide has a T step for its QID", function()
    local guide = { step("A", { 1002 }), step("T", { 1002 }) }
    local ctx, E, w = setup(nil, guide)
    w.player:learn_skill("First Aid", 1, 75)
    actions.perform(ctx, guide[1])
    assert.is_truthy(w.log:get(1002))
    assert.is_nil(has_event(w, "abstracted-turnin"))
  end)

  it("turns Camping 101: Cooking in at once without a T step, training nothing", function()
    local ctx, E, w = setup()
    local o = actions.perform(ctx, step("A", { 1009 }))
    assert.are.equal("acted", o.kind)
    assert.is_true(w.log.history[1009])
    assert.is_false(w.player:knows_skill("Cooking"))
    assert.is_nil(has_event(w, "learn_skill"))
    assert.are.equal(1009, has_event(w, "abstracted-turnin").id)
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }, names(E))
  end)

  it("records no abstracted-turnin when the turn-in is refused, leaving the quest in the log", function()
    local ctx, E, w = setup()
    w.player:learn_skill("First Aid", 1, 75)
    function w.log.turn_in() return false, "requires-skill" end
    local o = actions.perform(ctx, step("A", { 1002 }))
    assert.are.equal("acted", o.kind)
    assert.are.equal("requires-skill", o.reason)
    assert.is_truthy(w.log:get(1002))
    assert.is_nil(has_event(w, "abstracted-turnin"))
    assert.are.same({ "QUEST_ACCEPTED", "QUEST_LOG_UPDATE" }, names(E))
    assert.is_nil(w.dialog)
  end)

  it("learns Cooking and completes Camping 101: Cooking on its C step", function()
    local guide = { step("A", { 1009 }), step("C", { 1009 }), step("T", { 1009 }) }
    local ctx, E, w = setup(nil, guide)
    actions.perform(ctx, guide[1])
    assert.is_truthy(w.log:get(1009))
    E.fired = {}
    local o = actions.perform(ctx, guide[2])
    assert.are.equal("acted", o.kind)
    assert.is_true(w.player:knows_skill("Cooking"))
    assert.is_true(w.log:is_complete(1009))
    assert.are.same({ "SKILL_LINES_CHANGED", "SPELLS_CHANGED", "QUEST_LOG_UPDATE" }, names(E))
    assert.are.equal("acted", actions.perform(ctx, guide[3]).kind)
  end)
end)

describe("actions.perform: other actions", function()
  it("is a noop for a non-quest action, settling once", function()
    local ctx, E = setup()
    local o = actions.perform(ctx, step("N", {}))
    assert.are.equal("noop", o.kind)
    assert.are.same({}, E.fired)
    assert.are.equal(1, E.settles)
  end)
end)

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
    local ctx = setup()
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
    local ctx, E = setup()
    actions.perform(ctx, step("A", { 92101 })); actions.perform(ctx, step("A", { 92102 }))
    E.fired = {}
    actions.perform(ctx, step("C", { 92101 }))
    assert.same({ "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
  end)

  it("a questless loot step's kills are shared too", function()
    local ctx, E = setup()
    actions.perform(ctx, step("A", { 92103 }))
    E.fired = {}
    local o = actions.perform(ctx, step("K", {}, { lootitem = "5101 2" }))   -- 6 Shadowmancer kills
    assert.same({ { npc = 2102, count = 6 } }, o.kills)
    assert.same({ { qid = 92103, index = 1, kills = 6, items = 2 } }, o.shared)
    assert.same({ "QUEST_LOG_UPDATE", "BAG_UPDATE" }, names(E))
  end)

  it("a questless loot step pays no kills for an item an in-log quest gets by talking", function()
    local ctx = setup()
    actions.perform(ctx, step("A", { 92108 }))   -- 5101 with QuestieDB's talk icon
    local o = actions.perform(ctx, step("K", {}, { lootitem = "5101 2" }))
    assert.is_nil(o.kills)
  end)

  -- 92102 wants 5101 as a kill drop, 92108 by talking: one quest that kills for it is enough.
  for _, order in ipairs({ { 92102, 92108 }, { 92108, 92102 } }) do
    it("a questless loot step pays kills when any in-log quest kills for the item (" ..
      order[1] .. " first)", function()
      local ctx = setup()
      actions.perform(ctx, step("A", { order[1] })); actions.perform(ctx, step("A", { order[2] }))
      local o = actions.perform(ctx, step("K", {}, { lootitem = "5101 2" }))
      assert.same({ { npc = 2102, count = 6 } }, o.kills)
    end)
  end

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

  it("a C step completes an objective QuestieDB marks as no kill, with no kills and no XP", function()
    local ctx, _, w = setup()
    actions.perform(ctx, step("A", { 92107 }))
    local before = #w.events
    local o = actions.perform(ctx, step("C", { 92107 }))
    assert.equal("acted", o.kind)
    assert.equal(8, w.log:have(92107, 1))
    assert.is_nil(o.kills)
    for i = before + 1, #w.events do assert.are_not.equal("xp", w.events[i].kind) end
  end)

  it("a C step completes an item the quest's own item makes, with no kills and no XP", function()
    local ctx, _, w = setup()
    actions.perform(ctx, step("A", { 92109 }))
    assert.equal(1, w.player:item_count(5201))
    local before = #w.events
    local o = actions.perform(ctx, step("C", { 92109 }))
    assert.equal("acted", o.kind)
    assert.equal(1, w.log:have(92109, 1))
    assert.equal(1, w.player:item_count(5202))
    assert.is_nil(o.kills)
    for i = before + 1, #w.events do assert.are_not.equal("xp", w.events[i].kind) end
  end)

  it("a file rate with a stack sets the kills and is named in the outcome", function()
    local ctx = setup(nil, nil, { counts = true })
    actions.perform(ctx, step("A", { 92104 }))                 -- 4 sigils: 2 drops of 2 at 0.5
    local o = actions.perform(ctx, step("C", { 92104 }))
    assert.same({ { npc = 2102, count = 7, rate = 0.5, stack = 2, rate_from = "counts file" } }, o.kills)
  end)
end)
