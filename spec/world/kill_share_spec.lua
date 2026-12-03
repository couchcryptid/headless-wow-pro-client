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
end)
