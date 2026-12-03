-- Shared kill credit: a kill made for one quest also counts for every other quest in
-- the log that wants that mob (a kill objective) or its drops (an item objective).
-- Kill objectives move at once. Item objectives keep a tally of kills per (quest,
-- objective, drop rate, stack) and turn it into items with the same drop model the
-- driver uses to plan kills (kills.items_from), so shared and planned kills agree.
-- Works only over the world's log, catalog and player; it knows nothing of the driver.
local kills = require("hwc.world.kills")

local KillShare = {}
KillShare.__index = KillShare

function KillShare.new(world)
  return setmetatable({ world = world, tallies = {}, records = {} }, KillShare)
end

-- Mobs with different rates for one item stay apart: their kills are not equal.
local function key(qid, index, rate, stack)
  return table.concat({ qid, index, rate or "none", stack or 1 }, "|")
end

local function has_id(ids, id)
  for _, x in ipairs(ids or {}) do
    if x == id then return true end
  end
  return false
end

-- Sums list's entries for the same (qid, index) into `into` (a new list when nil),
-- in first-seen order, and returns it.
function KillShare.merge(list, into)
  local out, at = into or {}, {}
  for _, m in ipairs(out) do at[m.qid .. "|" .. m.index] = m end
  for _, s in ipairs(list) do
    local k = s.qid .. "|" .. s.index
    local m = at[k]
    if not m then
      m = { qid = s.qid, index = s.index, kills = 0 }
      at[k] = m
      out[#out + 1] = m
    end
    m.kills = m.kills + s.kills
    if s.progress then m.progress = (m.progress or 0) + s.progress end
    if s.items then m.items = (m.items or 0) + s.items end
  end
  return out
end

-- The item an objective wants, when it is an item objective; skip = { qid, index } is
-- the objective a kill was made for.
local function skip_item_of(log, skip)
  local e = skip and log:get(skip.qid)
  local obj = e and e.quest.objectives[skip.index]
  if obj and obj.kind == "item" then return obj.ids and obj.ids[1] end
end

-- Shares n kills of npc_id with one objective of a quest in the log, appending what it
-- gained to shared (only when it received something). batch is one batch of kills:
-- skip = { [item_id] = true } for the items the kills were made for (the step adds
-- those), minted = { [item_id] = n } for what this batch already put in the bags.
-- Returns whether the bags changed and whether the mob serves the objective at all (its
-- kill target or a dropper of its item), however much room the objective had left.
function KillShare:share_objective(qid, index, obj, npc_id, n, batch, shared)
  local w = self.world
  local log = w.log
  if obj.kind == "npc" then
    if kills.objective_kills(w.catalog, obj, log:get(qid).quest) and has_id(obj.ids, npc_id) then
      local before = log:have(qid, index)
      log:progress(qid, index, n)
      local rise = log:have(qid, index) - before
      if rise > 0 then shared[#shared + 1] = { qid = qid, index = index, kills = n, progress = rise } end
      return false, true
    end
  elseif obj.kind == "item" and obj.ids and obj.ids[1] and not batch.skip[obj.ids[1]]
      and kills.is_kill_objective(obj) then
    local item = obj.ids[1]
    local listed, rate, stack = kills.dropper_rate(w.catalog, item, npc_id)
    if listed then
      local k = key(qid, index, rate, stack)
      local tally = (self.tallies[k] or 0) + n
      local items, used = kills.items_from(rate, tally, stack)
      self.tallies[k] = tally - used
      -- A kill drops one stack of loot, however many quests want it: what an earlier
      -- objective took from this batch is not added again.
      local minted = batch.minted[item] or 0
      local added = math.max(0, math.min(items - minted, obj.count - log:have(qid, index)))
      if added > 0 then
        batch.minted[item] = minted + added
        w.player:add_item(item, added)
        shared[#shared + 1] = { qid = qid, index = index, kills = n, items = added }
        return true, true
      end
      return false, true
    end
  end
  return false, false
end

-- Shares n kills of npc_id with the log. skip = { qid, index } is the objective the
-- kills were made for (it gets them elsewhere), and any objective for that item too.
-- Returns the list of what was shared and whether the bags changed. While a record is
-- open (begin_record) the kills are also kept in it, with the item they were made for.
function KillShare:killed(npc_id, n, skip)
  local log = self.world.log
  local skip_item = skip_item_of(log, skip)
  local open = self.open
  if open then
    open.kills[npc_id] = (open.kills[npc_id] or 0) + n
    if skip_item then open.items[skip_item] = true end
  end
  local batch = { skip = {}, minted = {} }
  if skip_item then batch.skip[skip_item] = true end
  local shared, bags = {}, false
  for _, qid in ipairs(log.order) do
    for index, obj in ipairs(log:get(qid).quest.objectives or {}) do
      if not (skip and skip.qid == qid and skip.index == index) then
        if self:share_objective(qid, index, obj, npc_id, n, batch, shared) then bags = true end
      end
    end
  end
  return shared, bags
end

-- An open sticky row keeps the kills it makes until its unsticky line, so a quest
-- accepted meanwhile is credited from them (the character was standing there killing).
-- us_index is the guide index of the row's unsticky line.
-- items holds the item ids the row's own kills were made for: the bags already have
-- them, so a quest accepted later that wants one follows the bags instead.
function KillShare:begin_record(us_index)
  self.open = { us_index = us_index, kills = {}, items = {} }
end

-- Stops adding kills; a record with no kills is discarded.
function KillShare:end_record()
  local r = self.open
  self.open = nil
  if r and next(r.kills) then self.records[#self.records + 1] = r end
end

function KillShare:close_through(index)
  local keep = {}
  for _, r in ipairs(self.records) do
    if r.us_index > index then keep[#keep + 1] = r end
  end
  self.records = keep
end

function KillShare:close_all()
  self.records = {}
end

-- Shares each open record's kills, mob by mob in ascending id, with the objectives of
-- qid only, except those for an item the record's own row was killing for (the bags
-- hold what it made). Entries for the same objective are summed.
function KillShare:on_accept(qid)
  local log = self.world.log
  local e = log:get(qid)
  local shared, bags = {}, false
  if not e then return shared, bags end
  local offered = {}
  for _, r in ipairs(self.records) do
    local npcs = {}
    for npc in pairs(r.kills) do npcs[#npcs + 1] = npc end
    table.sort(npcs)
    for _, npc in ipairs(npcs) do
      local batch = { skip = r.items, minted = {} }
      for index, obj in ipairs(e.quest.objectives or {}) do
        local changed, serves = self:share_objective(qid, index, obj, npc, r.kills[npc], batch, shared)
        if changed then bags = true end
        if serves then offered[index] = (offered[index] or 0) + r.kills[npc] end
      end
    end
  end
  -- One entry per objective that received something; kills is everything offered.
  local out = KillShare.merge(shared)
  for _, m in ipairs(out) do m.kills = offered[m.index] end
  return out, bags
end

-- Removes and returns up to n of the unused kills in one tally (the driver spends them
-- toward the same objective's own kill plan).
function KillShare:take(qid, index, rate, n, stack)
  local k = key(qid, index, rate, stack or 1)
  local taken = math.min(n, self.tallies[k] or 0)
  self.tallies[k] = (self.tallies[k] or 0) - taken
  return taken
end

function KillShare:forget(qid)
  local prefix = qid .. "|"
  for k in pairs(self.tallies) do
    if k:sub(1, #prefix) == prefix then self.tallies[k] = nil end
  end
end

return KillShare
