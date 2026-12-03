-- Shared kill credit: a kill made for one quest also counts for every other quest in
-- the log that wants that mob (a kill objective) or its drops (an item objective).
-- Kill objectives move at once. Item objectives share one tally of kills per (item,
-- drop rate, stack), however many quests want the item: the game rolls loot once per
-- kill and every quest reads the same bag count. The tally turns into items with the
-- drop model the driver uses to plan kills (kills.items_from), so shared and planned
-- kills agree. Works only over the world's log, catalog and player; it knows nothing
-- of the driver.
local kills = require("hwc.world.kills")

local KillShare = {}
KillShare.__index = KillShare

-- tallies[item][rate|stack] = kills not yet turned into items.
function KillShare.new(world)
  return setmetatable({ world = world, tallies = {}, records = {} }, KillShare)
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

-- Kills of npc a record has already spent on item (turned into it, or left in its tally).
local function spent(r, npc, item)
  return r.spent[npc] and r.spent[npc][item] or 0
end

local function spend(r, npc, item, n)
  if n <= 0 then return end
  r.spent[npc] = r.spent[npc] or {}
  r.spent[npc][item] = (r.spent[npc][item] or 0) + n
end

-- Adds n kills to item's tally for (rate, stack) and turns the tally into at most room
-- items, which go into the bags. Returns the items added and how many of the n kills
-- were spent on the item: all of them (the tally keeps what it did not use), less
-- those past what filled the room. Those drop nothing, since no quest has room left:
-- they leave the tally like the used kills, but a record still offers them to a later
-- accept. With no room at all the kills do not touch the tally.
local function convert(self, item, rate, stack, n, room)
  if room <= 0 then return 0, 0 end
  self.tallies[item] = self.tallies[item] or {}
  local t, k = self.tallies[item], key(rate, stack)
  local tally = (t[k] or 0) + n
  local items, used = kills.items_from(rate, tally, stack)
  t[k] = tally - used
  local added = math.min(items, room)
  if added > 0 then self.world.player:add_item(item, added) end
  if added == items then return added, n end
  local wasted = used - kills.cost(rate, added, stack)
  return added, math.max(0, n - wasted)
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
-- the bags changed. While a record is open (begin_record) the kills are also kept in
-- it, with what they were spent on.
function KillShare:killed(npc_id, n, skip)
  local w = self.world
  local log = w.log
  local skip_item = skip_item_of(log, skip)
  local rec = self.open
  if rec then
    rec.kills[npc_id] = (rec.kills[npc_id] or 0) + n
    -- The step adds the items these kills were made for itself.
    if skip_item then spend(rec, npc_id, skip_item, n) end
  end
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
              local room, used
              d.lacking, room = wanting(log, item)
              d.added, used = convert(self, item, rate, stack, n, room)
              if rec then spend(rec, npc_id, item, used) end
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

-- An open sticky row keeps the kills it makes until its unsticky line, so a quest
-- accepted meanwhile is credited from them (the character was standing there killing).
-- us_index is the guide index of the row's unsticky line. spent[npc][item] counts the
-- kills already spent on an item (the row's own kills made for it, or shared into its
-- tally), so an accept is credited only from the rest. dropped[qid][npc] is how many
-- kills of npc the record held when qid was abandoned (see dropped).
function KillShare:begin_record(us_index)
  self.open = { us_index = us_index, kills = {}, spent = {}, dropped = {} }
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

-- Called when qid is abandoned: taking it again starts it over (the owner's rule), so
-- every record, recording or not, marks the kills it holds now and credits a later
-- accept of qid only with kills beyond that mark.
function KillShare:dropped(qid)
  local function mark(r)
    local at = {}
    for npc, n in pairs(r.kills) do at[npc] = n end
    r.dropped[qid] = at
  end
  for _, r in ipairs(self.records) do mark(r) end
  if self.open then mark(self.open) end
end

-- Shares each open record's kills, mob by mob in ascending id, with the objectives of
-- qid only: a kill objective takes them all, an item objective the kills not yet spent
-- on its item, into its room alone. Kills made before qid was abandoned are not
-- offered (dropped). Entries for the same objective are summed; kills is everything
-- offered to it.
function KillShare:on_accept(qid)
  local w = self.world
  local log = w.log
  local e = log:get(qid)
  local shared, bags = {}, false
  if not e then return shared, bags end
  local offered = {}
  for _, r in ipairs(self.records) do
    local npcs = {}
    for npc in pairs(r.kills) do npcs[#npcs + 1] = npc end
    table.sort(npcs)
    local mark = r.dropped[qid] or {}
    for _, npc in ipairs(npcs) do
      local n = r.kills[npc] - (mark[npc] or 0)
      for index, obj in ipairs(e.quest.objectives or {}) do
        local item = kill_item(obj)
        if obj.kind == "npc" then
          if n > 0 and kills.objective_kills(w.catalog, obj, e.quest) and has_id(obj.ids, npc) then
            offered[index] = (offered[index] or 0) + n
            progress_kills(log, qid, index, n, shared)
          end
        elseif item then
          local listed, rate, stack = kills.dropper_rate(w.catalog, item, npc)
          -- Which kills were spent is not kept, only how many: past a mark, at most
          -- the kills since it are left.
          local left = math.min(n, r.kills[npc] - spent(r, npc, item))
          if listed and left > 0 then
            offered[index] = (offered[index] or 0) + left
            local added, used = convert(self, item, rate, stack, left, obj.count - log:have(qid, index))
            spend(r, npc, item, used)
            if added > 0 then
              bags = true
              shared[#shared + 1] = { qid = qid, index = index, kills = left, items = added }
            end
          end
        end
      end
    end
  end
  local out = KillShare.merge(shared)
  for _, m in ipairs(out) do m.kills = offered[m.index] end
  return out, bags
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
