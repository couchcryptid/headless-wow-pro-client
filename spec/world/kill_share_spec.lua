local F = dofile("spec/helpers/driver_fixtures.lua")

describe("world.kill_share", function()
  local w
  before_each(function()
    local _
    _, _, w = F.setup()
  end)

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

  it("adds one batch's yield of an item once when two quests want it", function()
    w.log:accept(92102); w.log:accept(92106)
    local yield = require("hwc.world.kills").items_from(nil, 15)   -- 5101 has no rate
    w.kill_share:killed(2102, 15)
    assert.equal(5, yield)
    assert.equal(yield, w.player:item_count(5101))
  end)

  describe("one tally per item, however many quests want it", function()
    it("gives every objective with room an entry with the items added", function()
      w.log:accept(92102); w.log:accept(92106)
      local shared = w.kill_share:killed(2102, 15)
      assert.same({ { qid = 92102, index = 1, kills = 15, items = 5 },
        { qid = 92106, index = 1, kills = 15, items = 5 } }, shared)
      assert.equal(5, w.player:item_count(5101))
    end)

    it("keeps kills tallied before a second quest's accept in step: 5 kills, 1 charm", function()
      w.log:accept(92102)
      w.kill_share:killed(2102, 2)
      w.log:accept(92106)
      w.kill_share:killed(2102, 1)
      w.kill_share:killed(2102, 2)
      assert.equal(1, w.player:item_count(5101))
    end)

    it("turns 32 kills in batches into 10 charms, not 11", function()
      w.log:accept(92102)
      w.kill_share:killed(2102, 2)
      w.log:accept(92106)
      for _ = 1, 3 do w.kill_share:killed(2102, 10) end
      assert.equal(10, w.player:item_count(5101))
    end)
  end)

  it("never progresses a talk-to NPC", function()
    w.log:accept(92105)
    assert.same({}, (w.kill_share:killed(2104, 5)))
    assert.equal(0, w.log:have(92105, 1))
  end)

  it("never progresses an objective QuestieDB marks as no kill", function()
    w.log:accept(92101); w.log:accept(92107); w.log:accept(92108)
    assert.same({}, (w.kill_share:killed(2102, 30, { qid = 92101, index = 2 })))
    assert.equal(0, w.log:have(92107, 1))
    assert.equal(0, w.player:item_count(5101))
  end)

  it("never gives an item the quest's own item makes, though its record lists the mob", function()
    w.log:accept(92109)
    assert.same({}, (w.kill_share:killed(2101, 30)))
    assert.equal(0, w.log:have(92109, 1))
    assert.equal(0, w.player:item_count(5202))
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

  -- The owner's rules (2026-12-03): "kill-collects should not be counted before quest
  -- item acquisition possible or after turn in. kills should not be counted if a kill
  -- quest is dropped and then re-picked up -- that's a start over".
  describe("when a kill counts", function()
    it("R1: kills made while no quest wants the item bank nothing toward it", function()
      w.kill_share:killed(2102, 2)
      assert.is_nil(w.kill_share.tallies[5101])
      w.log:accept(92102)
      w.kill_share:killed(2102, 1)   -- 1 kill alone is no charm; 3 would be one
      assert.equal(0, w.player:item_count(5101))
      assert.equal(1, w.kill_share:take(92102, 1, nil, 9))
    end)

    it("a kill quest abandoned and accepted again starts over", function()
      w.log:accept(92101)
      w.kill_share:killed(2102, 3)
      assert.equal(3, w.log:have(92101, 2))
      w.log:abandon(92101)
      w.log:accept(92101)
      assert.equal(0, w.log:have(92101, 2))
      w.kill_share:killed(2102, 1)
      assert.equal(1, w.log:have(92101, 2))
    end)
  end)

  it("caps shared items at the objective's count", function()
    w.log:accept(92103)
    w.kill_share:killed(2101, 300)
    assert.equal(20, w.player:item_count(5102))
  end)

  it("reports nothing for an item objective that is already full", function()
    w.log:accept(92103)
    w.player:add_item(5102, 20)
    local shared, bags = w.kill_share:killed(2102, 30)
    assert.same({}, shared)
    assert.is_false(bags)
  end)
end)
