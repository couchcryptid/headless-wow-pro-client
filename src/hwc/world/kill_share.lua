-- Shared kill credit: a kill made for one quest also counts for every other quest in
-- the log that wants that mob (a kill objective) or its drops (an item objective).
-- Only quests in the log when the kill is made get it: a quest taken later starts from
-- nothing, and nothing is banked for an item no quest in the log wants. Kill objectives
-- move at once. Item objectives share one tally of kills per (item, drop rate, stack),
-- however many quests want the item: the game rolls loot once per
-- kill and every quest reads the same bag count. The tally turns into items with the
-- drop model the driver uses to plan kills (kills.items_from), so shared and planned
-- kills agree. Works only over the world's log, catalog and player; it knows nothing
-- of the driver.
local kills = require("hwc.world.kills")

local KillShare = {}
KillShare.__index = KillShare

-- tallies[item][rate|stack] = kills not yet turned into items.
function KillShare.new(world)
  return setmetatable({ world = world, tallies = {} }, KillShare)
end

-- Mobs with different rates for one item stay apart: their kills are not equal.
local function key(rate, stack)
  return (rate or "none") .. "|" .. (stack or 1)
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

-- The item an item objective a kill can serve wants (nil for any other objective).
local function kill_item(obj)
  if obj.kind == "item" and obj.ids and obj.ids[1] and kills.is_kill_objective(obj) then return obj.ids[1] end
end

-- The item an objective wants, when it is an item objective; skip = { qid, index } is
-- the objective a kill was made for.
local function skip_item_of(log, skip)
  local e = skip and log:get(skip.qid)
  local obj = e and e.quest.objectives[skip.index]
  if obj and obj.kind == "item" then return obj.ids and obj.ids[1] end
end

-- The in-log kill objectives for item that still lack some, as a set of "qid|index",
-- and the most any of them lacks (the room a drop can fill: they all read one bag count).
local function wanting(log, item)
  local lacking, room = {}, 0
  for _, qid in ipairs(log.order) do
    for index, obj in ipairs(log:get(qid).quest.objectives or {}) do
      if kill_item(obj) == item then
        local lack = obj.count - log:have(qid, index)
        if lack > 0 then
          lacking[qid .. "|" .. index] = true
          room = math.max(room, lack)
        end
      end
    end
  end
  return lacking, room
end

-- Whether any in-log kill objective wants item, full or not.
local function wanted(log, item)
  for _, qid in ipairs(log.order) do
    for _, obj in ipairs(log:get(qid).quest.objectives or {}) do
      if kill_item(obj) == item then return true end
    end
  end
  return false
end

-- Adds n kills to item's tally for (rate, stack) and turns the tally into at most room
-- items, which go into the bags. Returns the items added. Kills past what filled the
-- room drop nothing (no quest has room left) and leave the tally like the used ones.
-- With no room at all the kills do not touch the tally: nothing is banked for an item
-- no quest in the log wants.
local function convert(self, item, rate, stack, n, room)
  if room <= 0 then return 0 end
  self.tallies[item] = self.tallies[item] or {}
  local t, k = self.tallies[item], key(rate, stack)
  local tally = (t[k] or 0) + n
  local items, used = kills.items_from(rate, tally, stack)
  t[k] = tally - used
  local added = math.min(items, room)
  if added > 0 then self.world.player:add_item(item, added) end
  return added
end

-- Moves the kill objective (qid, index) by n kills, appending an entry to shared when
-- it rose. The caller has checked that the kills serve it.
local function progress_kills(log, qid, index, n, shared)
  local before = log:have(qid, index)
  log:progress(qid, index, n)
  local rise = log:have(qid, index) - before
  if rise > 0 then shared[#shared + 1] = { qid = qid, index = index, kills = n, progress = rise } end
end

-- Shares n kills of npc_id with the log. skip = { qid, index } is the objective the
-- kills were made for (it gets them elsewhere), and any objective for that item too.
-- Each item the mob drops is converted once, and every objective for it that had room
-- gets an entry with the items added. Returns the list of what was shared and whether
-- the bags changed.
function KillShare:killed(npc_id, n, skip)
  local w = self.world
  local log = w.log
  local skip_item = skip_item_of(log, skip)
  local done = {}   -- item -> { added, lacking } for the items this batch was converted into
  if skip_item then done[skip_item] = { added = 0, lacking = {} } end
  local shared, bags = {}, false
  for _, qid in ipairs(log.order) do
    for index, obj in ipairs(log:get(qid).quest.objectives or {}) do
      if not (skip and skip.qid == qid and skip.index == index) then
        local item = kill_item(obj)
        if obj.kind == "npc" then
          if kills.objective_kills(w.catalog, obj, log:get(qid).quest) and has_id(obj.ids, npc_id) then
            progress_kills(log, qid, index, n, shared)
          end
        elseif item then
          local d = done[item]
          if not d then
            d = { added = 0, lacking = {} }
            done[item] = d
            local listed, rate, stack = kills.dropper_rate(w.catalog, item, npc_id)
            if listed then
              local room
              d.lacking, room = wanting(log, item)
              d.added = convert(self, item, rate, stack, n, room)
              if d.added > 0 then bags = true end
            end
          end
          if d.added > 0 and d.lacking[qid .. "|" .. index] then
            shared[#shared + 1] = { qid = qid, index = index, kills = n, items = d.added }
          end
        end
      end
    end
  end
  return shared, bags
end

-- Removes and returns up to n of the unused kills in the tally of the objective's item
-- (the driver spends them toward that objective's own kill plan).
function KillShare:take(qid, index, rate, n, stack)
  local e = self.world.log:get(qid)
  local obj = e and e.quest.objectives[index]
  local t = obj and obj.ids and self.tallies[obj.ids[1]]
  if not t then return 0 end
  local k = key(rate, stack)
  local taken = math.min(n, t[k] or 0)
  t[k] = (t[k] or 0) - taken
  return taken
end

-- Called when a quest leaves the log: drops the tallies of items no quest in it wants.
function KillShare:forget()
  local log = self.world.log
  for item in pairs(self.tallies) do
    if not wanted(log, item) then self.tallies[item] = nil end
  end
end

return KillShare
