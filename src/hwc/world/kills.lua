-- Kill and grind XP model (design spec §5.5). Pure functions over the catalog and a Player.
-- Kill counts for drop objectives use the old simulator's 90%-confidence binomial rule
-- (wow-pro-leveling/sim/sim.py:323-335 kills_needed) and its source choice (sim.py:520-551):
-- an ordinary mob beats an elite/rare, then the highest known rate; a named elite with 1-2 spawns
-- always drops; an unknown rate costs count * 3 kills (sim.py:550).
local xp = require("hwc.world.xp")

local kills = {}

local CONFIDENCE = 0.9
local MAX_KILLS = 5000

-- Smallest n with P(>= needed drops in n kills at probability rate) >= 0.9. rate is 0-1.
function kills.for_drop(rate, needed)
  if rate >= 0.999 then return needed end
  local n = needed
  while n < MAX_KILLS do
    local q, term = 0, (1 - rate) ^ n  -- term = P(exactly 0 drops)
    for i = 0, needed - 1 do
      q = q + term
      -- P(i+1) = P(i) * (n-i)/(i+1) * rate/(1-rate)
      term = term * (n - i) / (i + 1) * rate / (1 - rate)
    end
    if 1 - q >= CONFIDENCE then return n end
    n = n + 1
  end
  return n
end

function kills.mob_level(npc)
  return math.floor((npc.level_min + npc.level_max) / 2)
end

local function is_elite(npc) return npc.rank == 1 or npc.rank == 2 end

local function spawn_count(npc)
  local n = 0
  for _, v in pairs(npc.spawns or {}) do
    if type(v) == "table" and type(v[1]) == "table" then n = n + #v else n = n + 1 end
  end
  return n
end

local function result(npc, count)
  return { npc_id = npc.id, level = kills.mob_level(npc), elite = is_elite(npc), count = count }
end

-- Kills for `items` items. A stack drop gives several items at once, so it takes
-- fewer drops; with no rate the old 3-kills-an-item guess stays, whatever the stack.
function kills.cost(rate, items, stack)
  if items <= 0 then return 0 end
  if not rate or rate <= 0 then return items * 3 end
  return kills.for_drop(rate, math.ceil(items / (stack or 1)))
end

-- The inverse of cost: items that n kills are enough for, and the kills they use.
function kills.items_from(rate, n, stack)
  if not rate or rate <= 0 then
    local items = math.floor(n / 3)
    return items, items * 3
  end
  local d = 0
  while kills.for_drop(rate, d + 1) <= n do d = d + 1 end
  if d == 0 then return 0, 0 end
  return math.floor(d * (stack or 1)), kills.for_drop(rate, d)
end

local function entry_score(d) return (d.rate or 0) * (d.stack or 1) end

-- dropper_rate for an item already looked up (nil when the catalog lacks it).
local function drop_rate(catalog, item, npc_id)
  local best, first
  for _, d in ipairs(item and item.drops or {}) do
    if d.npc == npc_id then
      first = first or d
      if (d.rate or 0) > 0 and (not best or entry_score(d) > entry_score(best)) then best = d end
    end
  end
  if not first then return false end
  local npc = catalog:npc(npc_id)
  local e = best or first
  local rate = best and best.rate or nil
  if npc and is_elite(npc) then
    local spawns = spawn_count(npc)
    if spawns >= 1 and spawns <= 2 then rate = 1 end
  end
  return true, rate, e.stack or 1, e.from
end

-- Whether the item lists the mob, and the rate it drops at: 1 for a named elite, else
-- the listed entry with the best rate * stack. Also that entry's stack and `from`.
-- A mob the item does not list gives just false.
function kills.dropper_rate(catalog, item_id, npc_id)
  return drop_rate(catalog, catalog:item(item_id), npc_id)
end

local function item_kills(catalog, objective)
  local item = catalog:item(objective.ids and objective.ids[1])
  if not item then return nil end
  local count = objective.count or 1
  local best, best_score
  for _, d in ipairs(item.drops or {}) do
    local npc = catalog:npc(d.npc)
    if npc then
      local ordinary = (npc.rank == 1 or npc.rank == 2 or npc.rank == 4) and 0 or 1
      local score_rate = entry_score(d)
      if not best or ordinary > best_score[1] or (ordinary == best_score[1] and score_rate > best_score[2]) then
        best, best_score = npc, { ordinary, score_rate }
      end
    end
  end
  if not best then return nil end
  local _, rate, stack, from = drop_rate(catalog, item, best.id)
  local r = result(best, kills.cost(rate, count, stack))
  r.rate, r.stack, r.rate_from = rate, stack, from
  return r
end

-- Ruling AC: is an npc objective's NPC someone the player talks to rather than
-- kills? An objective's QuestieDB icon (the catalog's `how`) says so when it gives one
-- (kills.is_kill_objective); most creature objectives give none (icon 0, QuestieDB's
-- default "slain"), and Forever's talk-to objectives (e.g. 96044 -> Tognus Flintfire,
-- 96629 -> Gremlock Pilsnor) are among them. For those a heuristic decides, flagged in the
-- findings gaps: the quest's starter or ender NPC; an NPC with no level range; or,
-- beyond the ruling's two tests (which miss both examples above: neither quest has a
-- starter/ender on record and both NPCs have levels), a service NPC, one with any
-- QuestieDB npcFlags bit set (gossip, questgiver, vendor, trainer, ...).
local function talk_to(npc, quest)
  if not (npc.level_min and npc.level_max) then return true end
  if (npc.flags or 0) ~= 0 then return true end
  if quest then
    if quest.starter == npc.id and (quest.starter_kind == nil or quest.starter_kind == "npc") then return true end
    if quest.ender == npc.id and (quest.ender_kind == nil or quest.ender_kind == "npc") then return true end
  end
  return false
end

-- Objective icons that are no kill: the mob is tamed, used, spoken to, ridden, or the
-- item handed over (catalog OBJECTIVE_HOW).
local NOT_KILLED = { event = true, object = true, talk = true, interact = true, mount = true }

-- Whether an npc or item objective can be done by killing, by its `how`; an item made by
-- using the quest's own item (catalog `made_by`, 2944 The Super Snapper FX) is not, whatever
-- mob its record lists. kill_share asks this too, so a shared kill never moves an objective
-- that pays no kills.
function kills.is_kill_objective(objective)
  return (objective.kind == "npc" or objective.kind == "item") and not NOT_KILLED[objective.how]
    and objective.made_by == nil
end

-- { npc_id, level, elite, count } for a kill/drop objective, or nil when it yields no
-- kill XP (quest, optional, lets a talk-to NPC objective be told from a kill when
-- QuestieDB gives no `how`).
function kills.objective_kills(catalog, objective, quest)
  if not kills.is_kill_objective(objective) then return nil end
  if objective.kind == "npc" then
    local npc = catalog:npc(objective.ids and objective.ids[1])
    if not npc or (objective.how ~= "slay" and talk_to(npc, quest)) then return nil end
    return result(npc, objective.count or 1)
  end
  return item_kills(catalog, objective)
end

-- Credits k.count kills, flooring each kill and recomputing at the current level. Returns xp, levels.
function kills.credit(player, k, party_size)
  local total, levels = 0, 0
  for _ = 1, k.count do
    if player.level >= xp.CAP_LEVEL then break end
    local n = math.floor(xp.mob_xp(player.level, k.level, k.elite, party_size))
    total = total + n
    levels = levels + player:add_xp(n)
  end
  return total, levels
end

-- Grinds same-level generic mobs until player.level >= target_level (clamped to the cap).
-- Returns kills, xp, levels.
function kills.grind_to(player, target_level)
  local target = math.min(target_level, xp.CAP_LEVEL)
  local n, total, levels = 0, 0, 0
  while player.level < target do
    local gained = math.floor(xp.mob_xp(player.level, player.level, false, 1))
    total = total + gained
    levels = levels + player:add_xp(gained)
    n = n + 1
  end
  player._record("grind", { to = target_level, kills = n })
  return n, total, levels
end

-- Grinds same-level generic mobs until the player passes `level`, or is at `level` with
-- at least `point` XP (the WoWPro LVL check, WoWPro_Broker.lua:2597-2645). Never moves back.
-- Returns kills, xp, levels.
function kills.grind_to_point(player, level, point)
  level = math.min(level, xp.CAP_LEVEL)
  local n, total, levels = 0, 0, 0
  while player.level < level or (player.level == level and player.xp < point
      and player.level < xp.CAP_LEVEL) do
    local gained = math.floor(xp.mob_xp(player.level, player.level, false, 1))
    total = total + gained
    levels = levels + player:add_xp(gained)
    n = n + 1
  end
  if n > 0 then player._record("grind", { to = level, kills = n, xp = point }) end
  return n, total, levels
end

return kills
