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
  return setmetatable({ world = world, tallies = {} }, KillShare)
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

-- Shares n kills of npc_id with the log. skip = { qid, index } is the objective the
-- kills were made for (it gets them elsewhere), and any objective for that item too.
-- Returns the list of what was shared and whether the bags changed.
function KillShare:killed(npc_id, n, skip)
  local w = self.world
  local catalog, log, player = w.catalog, w.log, w.player
  local skip_item
  if skip then
    local e = log:get(skip.qid)
    local obj = e and e.quest.objectives[skip.index]
    if obj and obj.kind == "item" then skip_item = obj.ids and obj.ids[1] end
  end
  local shared, bags = {}, false
  for _, qid in ipairs(log.order) do
    local e = log:get(qid)
    for index, obj in ipairs(e.quest.objectives or {}) do
      local is_skip = skip and skip.qid == qid and skip.index == index
      if not is_skip then
        if obj.kind == "npc" then
          if kills.objective_kills(catalog, obj, e.quest) and has_id(obj.ids, npc_id) then
            local before = log:have(qid, index)
            log:progress(qid, index, n)
            local rise = log:have(qid, index) - before
            if rise > 0 then shared[#shared + 1] = { qid = qid, index = index, kills = n, progress = rise } end
          end
        elseif obj.kind == "item" and obj.ids and obj.ids[1] and obj.ids[1] ~= skip_item then
          local listed, rate, stack = kills.dropper_rate(catalog, obj.ids[1], npc_id)
          if listed then
            local k = key(qid, index, rate, stack)
            local tally = (self.tallies[k] or 0) + n
            local items, used = kills.items_from(rate, tally, stack)
            local added = math.min(items, obj.count - log:have(qid, index))
            if added > 0 then
              player:add_item(obj.ids[1], added)
              bags = true
              shared[#shared + 1] = { qid = qid, index = index, kills = n, items = added }
            end
            self.tallies[k] = tally - used
          end
        end
      end
    end
  end
  return shared, bags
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
