-- Quest step actions (design spec §5.2): what a player does for an A, C/K or T
-- step, as world changes plus the events the client fires for them.
--
-- Fidelity: nothing here writes engine state. The engine is touched only by
-- firing events, settling the virtual clock and the player-equivalent
-- E:update_guide() after a level-up (the addon has no level-up handler). F and f
-- live in hwc.driver.flight, b and P in hwc.driver.crossing, under the same rule.
--
-- Event sequences, checked against the handlers in ~/Projects/WoW-Pro-Guides:
--   QUEST_ACCEPTED(qlidx, qid)  WoWPro_Events.lua:783-793 (args read at :784); with
--       AutoAccept and GetTitleText() == the A step's name it runs
--       AutoCompleteQuestUpdate(nil) (:788-792), hence world.dialog = detail.
--   QUEST_LOG_UPDATE            WoWPro_Events.lua:881-905: PopulateQuestLog's diff
--       drives AutoCompleteQuestUpdate (AutoComplete.lua:317-399; "via QuestLog"
--       :368-380, partial QO completion :382-399) and UpdateGuide (:896).
--   BAG_UPDATE(bag)             WoWPro.lua:615, bucketed into AutoCompleteLoot
--       (AutoComplete.lua:251-277).
--   QUEST_TURNED_IN(qid, xp, money)  WoWPro_Events.lua:772-781: sets CompletingQuest,
--       then AutoCompleteQuestUpdate(qid) (:780) completes the T step (AutoComplete.lua
--       :356-366); the following QUEST_LOG_UPDATE's diff sets missingQuest
--       (Broker.lua:4103-4115) for the turn-in branch (AutoComplete.lua:339-347).
--   SKILL_LINES_CHANGED         WoWPro_Events.lua:796-798 (UpdateTradeSkills).
--   ZONE_CHANGED / ZONE_CHANGED_NEW_AREA  WoWPro_Events.lua:301-316 (also _INDOORS): the
--       handler runs AutoCompleteZone (AutoComplete.lua:488-530), which matches the
--       step name or TZ against GetZoneText / GetSubZoneText and the map id.
--   TAXIMAP_OPENED              WoWPro_Events.lua:815-826: RecordTaxiLocations (AutoComplete.lua
--       :9-29) and, on an F/b step with AutoSelect, TakeTaxiClassic (:32-53).
--   PLAYER_CONTROL_LOST / _GAINED  WoWPro_Events.lua:828-866: the F flight (hwc.driver.flight).
--   HEARTHSTONE_BOUND           WoWPro_Events.lua:868-879 reads GetBindLocation() and runs
--       AutoCompleteSetHearth.
--   UI_INFO_MESSAGE(idx, msg)   WoWPro_Events.lua:915-918; AutoCompleteGetFP reads
--       `_event, _idx, msg` and tests msg == ERR_NEWTAXIPATH (AutoComplete.lua:94-98).
--
-- Tag value forms (WoWPro_Parser.lua DefineTag, 416-620; the engine stores the parsed
-- value under the key name): Z "1426; Dun Morogh" | "1426" | name (:483, raw string);
-- M "x,y" / "x,y;x,y" / "PLAYER" (:481, raw); L {[itemID]=qty} (:491-504; the setter
-- splits on ";" and reads "(%d+)%s?(%-?%d*)", count default 1); U list of ints (:529);
-- LVL "n" (:547); P "Name;id;lvl..." (:548, WoWPro_Broker.lua:2738); SPELL
-- "Name; spellID; flip" (:553, WoWPro_Broker.lua:3332, tested with IsPlayerSpell).
--
-- Multi-QID steps (QID|179^180): the engine treats a step as satisfied when
-- any listed id is involved: the A test is QIDsInTable(QID, QuestLog), any of
-- "^&" (WoWPro_Events.lua:709; Broker.lua:266-275), and AutoCompleteQuestUpdate
-- walks every listed id for the T/C branches (AutoComplete.lua:329-336). So A is
-- a noop (already-in-log / already-completed, Ruling J) when ANY listed id is in
-- the log or completed, and otherwise accepts the first listed id the world allows
-- (alternatives such as 5926^5927^5928 are race/class variants); C/K/T act on the
-- first listed id in the log (qids[1] when none is).
local kills = require("hwc.world.kills")
local KillShare = require("hwc.world.kill_share")
local xp = require("hwc.world.xp")
local gap = require("hwc.findings.gap")
local flight = require("hwc.driver.flight")
local crossing = require("hwc.driver.crossing")
local hearth = require("hwc.driver.hearth")
local arrival = require("hwc.driver.arrival")
local tomtom = require("hwc.stubs.tomtom")

local actions = {}

-- Training Cooking at the trainer (Camping 101: Cooking): Apprentice, 1/75.
local TRAINED_RANK, TRAINED_MAX = 1, 75

local function new_outcome(qid)
  return { kind = "noop", qid = qid, events = {}, levels = 0, elite = false }
end

local function fire(ctx, out, event, ...)
  ctx.engine:fire(event, ...)
  out.events[#out.events + 1] = event
end

-- Settles the virtual clock. out.settle keeps the last result, with hit_limit OR-ed across
-- every settle of the step (an F flight settles mid-action, hwc.driver.flight).
local function settle(ctx, out)
  local r = ctx.engine:settle()
  if out.settle and out.settle.hit_limit and type(r) == "table" and not r.hit_limit then
    local copy = {}
    for k, v in pairs(r) do copy[k] = v end
    copy.hit_limit = true
    r = copy
  end
  out.settle = r
end

-- Forces the engine to re-evaluate after a ding (spec §5.2 "Level-up"). An addon
-- error is recorded in sb.errors by the adapter; the action carries on.
local function after_levels(ctx, levels)
  if levels and levels > 0 then ctx.engine:update_guide() end
end

-- Bag changes (Ruling Z). An item objective's progress is the bag count, so a bag
-- change that moves an in-log quest's item objective is also a quest-log change:
-- the client fires QUEST_LOG_UPDATE with the BAG_UPDATE (the engine re-reads the quest
-- log on QUEST_LOG_UPDATE, WoWPro_Events.lua:888 on main). Every bag change in
-- an action goes through add_item / remove_item, which mark the first event index
-- after such a change; actions.perform fires QUEST_LOG_UPDATE at the end when none
-- followed the mark. The in-game order of the two events is not confirmed.
local function mark_bags(ctx, out, id)
  if out.objective_mark == nil and ctx.world.log:counts_item(id) then out.objective_mark = #out.events end
end

local function add_item(ctx, out, id, n)
  ctx.world.player:add_item(id, n)
  mark_bags(ctx, out, id)
end

local function remove_item(ctx, out, id, n)
  if not ctx.world.player:remove_item(id, n) then return false end
  mark_bags(ctx, out, id)
  return true
end

local function finish_bags(ctx, out)
  local mark = out.objective_mark
  out.objective_mark = nil
  if mark == nil then return end
  for i = mark + 1, #out.events do
    if out.events[i] == "QUEST_LOG_UPDATE" then return end
  end
  fire(ctx, out, "QUEST_LOG_UPDATE")
end

local function log_index(world, qid)
  for i, e in ipairs(world.log:entries()) do
    if e.id == qid then return i end
  end
  return nil
end

-- The step's QO tag (engine key "questtext", Parser.lua:511), ";"-separated as the
-- engine splits it (AutoComplete.lua:385-388). Each part follows the engine's
-- OBJECTIVE_PATTERN "^(%d*)([<=>]*)(%d*)$" (Broker.lua:369): N, N>k / N>=k (count
-- >= k), N=k, N<k / N<=k (count <= k) (Broker.lua:420-441, 532-551).
-- Returns a list of { index, op, target }, or nil without a QO tag or when no part
-- parses (treated as no QO: the engine's ValidObjective rejects such parts too,
-- WoWPro_Broker.lua:381-391 called at WoWPro_AutoComplete.lua:405 on main, so it
-- cannot complete the step by them).
local function parse_qo(questtext)
  if type(questtext) ~= "string" then return nil end
  local out = {}
  for part in questtext:gmatch("[^;]+") do
    local n, op, target = part:match("^(%d*)([<=>]*)(%d*)$")
    n = tonumber(n)
    if n then out[#out + 1] = { index = n, op = op or "", target = tonumber(target) } end
  end
  if #out == 0 then return nil end
  return out
end

-- Placeholder objective count: enough objectives for every QO index the step names.
local function placeholder_count(qo)
  local n = 0
  for _, o in ipairs(qo or {}) do
    if o.index > n then n = o.index end
  end
  return math.max(n, qo and #qo or 0)
end

local function in_log_qid(world, qids)
  for _, q in ipairs(qids or {}) do
    if world.log:get(q) then return q end
  end
  return qids and qids[1]
end

local function is_camping(quest)
  return type(quest.name) == "string" and quest.name:sub(1, 11) == "Camping 101"
end

local function guide_turns_in(engine, qid)
  for i = 1, engine:num_steps() do
    local s = engine:step(i)
    if s and s.action == "T" then
      for _, q in ipairs(s.qids or {}) do
        if q == qid then return true end
      end
    end
  end
  return false
end

-- What training teaches (spec §5.2 train row): fires SKILL_LINES_CHANGED and
-- SPELLS_CHANGED once when anything was learned. learn = { skill = name, spell = id }.
local function train(ctx, out, learn)
  local player = ctx.world.player
  local changed = false
  if learn.skill and not player:knows_skill(learn.skill) then
    player:learn_skill(learn.skill, TRAINED_RANK, TRAINED_MAX)
    changed = true
  end
  if learn.spell and not player.spells[learn.spell] then
    player:learn_spell(learn.spell)
    changed = true
  end
  if changed then
    fire(ctx, out, "SKILL_LINES_CHANGED")
    fire(ctx, out, "SPELLS_CHANGED")
  end
  return changed
end

-- Turn-in under the NPC's reward dialog. Returns ok, reason.
local function turn_in(ctx, out, qid)
  local w = ctx.world
  w.dialog = { qid = qid, kind = "complete" }
  local ok, reason, gained, levels, bags = w.log:turn_in(qid)
  if not ok then
    w.dialog = nil
    return false, reason
  end
  out.levels = out.levels + levels
  fire(ctx, out, "QUEST_TURNED_IN", qid, gained, 0)
  fire(ctx, out, "QUEST_LOG_UPDATE")
  -- The objective items (and a held source item) left the bags with the turn-in.
  if bags then fire(ctx, out, "BAG_UPDATE", 0) end
  after_levels(ctx, levels)
  w.dialog = nil
  return true
end

local function accept_opts(w, qid, qo)
  if w.catalog and w.catalog:quest(qid) then return nil end
  return { placeholder_qo = placeholder_count(qo) }
end

-- Picks the id to accept from a multi-QID A step (any-of, as the engine's own
-- QIDsInTable test at WoWPro_Events.lua:709): the first id acceptable now, else
-- the first id whose only refusal is below-level (acceptable after a grind).
-- Returns qid, opts, needs_grind; or nil, first id's reason, its missing prerequisite
-- ids and whether they are any-of (QuestLog:refusal, for "prerequisite") when every id
-- is refused.
local function choose_accept(w, qids, qo)
  local first_reason, first_missing, first_any, grind_qid, grind_opts
  for _, qid in ipairs(qids) do
    local opts = accept_opts(w, qid, qo)
    local reason, missing, any_of = w.log:refusal(qid, opts)
    if not reason then return qid, opts, false end
    if not first_reason then first_reason, first_missing, first_any = reason, missing, any_of end
    if reason == "below-level" and not grind_qid then
      local other = w.log:refusal(qid, { placeholder_qo = opts and opts.placeholder_qo, ignore_level = true })
      if not other then grind_qid, grind_opts = qid, opts end
    end
  end
  if grind_qid then return grind_qid, grind_opts, true end
  -- Every id refused: the first id's reason, the world unchanged (no grind for a
  -- quest the player can't take even once levelled).
  if first_reason == "below-level" then
    local o = accept_opts(w, qids[1], qo)
    local other, missing, any_of = w.log:refusal(qids[1], { placeholder_qo = o and o.placeholder_qo, ignore_level = true })
    if other then first_reason, first_missing, first_any = other, missing, any_of end
  end
  if first_reason ~= "prerequisite" then return nil, first_reason end
  return nil, first_reason, first_missing, first_any
end

local record_shared -- defined below, with the other out.* recorders

local function perform_accept(ctx, step, out)
  local w = ctx.world
  local qo = parse_qo(step.tags and step.tags.questtext)
  -- Ruling J: the engine treats the step as satisfied when ANY listed id is in the log
  -- or completed (WoWPro_Events.lua:709), so never accept a later alternative.
  for _, q in ipairs(step.qids) do
    local why = w.log:refusal(q, accept_opts(w, q, qo))
    if why == "already-in-log" or why == "already-completed" then
      out.qid, out.kind, out.reason = q, "noop", why
      return
    end
  end
  local qid, opts, needs_grind, missing_any = choose_accept(w, step.qids, qo)
  if not qid then
    local reason, missing = opts, needs_grind -- the refused shape: nil, reason, missing, any-of
    out.qid = step.qids[1]
    out.kind, out.reason, out.missing = "refused", reason, missing
    out.missing_any = missing and missing_any or nil
    return
  end
  out.qid = qid

  if needs_grind then
    -- Under-levelled only (spec §5.2): grind generic mobs to the required level,
    -- fire nothing until the ding, force the update, then accept.
    local target = w.catalog:quest(qid).required_level
    -- Levels short of the target, from the real XP before the grind, to one decimal.
    local short = gap.round(target - w.player:fractional_level())
    local n, _, levels = kills.grind_to(w.player, target)
    out.grind = { kills = n, to = target, short = short }
    out.levels = out.levels + levels
    after_levels(ctx, levels)
  end
  local ok, reason = w.log:accept(qid, opts)
  if not ok then
    out.kind, out.reason = "refused", reason
    return
  end

  out.kind = "acted"
  -- An item-started quest (QuestieDB startedBy item, catalog starter_kind "item") is begun by
  -- using the item the player already holds, so the client has it in the bags when the quest
  -- is accepted (Stolen Blasting Powder 95213 turns in on that item). It goes in BEFORE the
  -- accept events and never leaves again here. Whether the game consumes the item on accept
  -- is unverified for Forever.
  local quest = w.log:get(qid).quest
  if quest.starter_kind == "item" and quest.starter and w.player:item_count(quest.starter) == 0 then
    add_item(ctx, out, quest.starter, 1)
    fire(ctx, out, "BAG_UPDATE", 0)
  end
  w.dialog = { qid = qid, kind = "detail" }
  fire(ctx, out, "QUEST_ACCEPTED", log_index(w, qid), qid)
  fire(ctx, out, "QUEST_LOG_UPDATE")
  w.dialog = nil
  -- A quest whose starter hands over an item (catalog source_item, QuestieDB sourceItemId) puts it
  -- in the bags with the accept: e.g. Elemental Bracers (1016) gives the Divining Scroll (5456)
  -- that its U step uses, and the engine shows a U step only while the U item is in the bags
  -- (WoWPro_Broker.lua NextStep, SelectItemToUse). BAG_UPDATE after the accept events: the in-game
  -- order of the item push against QUEST_ACCEPTED is not confirmed.
  local src = w.log:get(qid).quest.source_item
  if src and w.player:item_count(src) == 0 then
    add_item(ctx, out, src, 1)
    fire(ctx, out, "BAG_UPDATE", 0)
  end

  -- Kills an open sticky row made earlier count for this quest's objectives too.
  local ks = w.kill_share
  if ks then
    local shared, bags = ks:on_accept(qid)
    if #shared > 0 then
      record_shared(out, shared)
      fire(ctx, out, "QUEST_LOG_UPDATE")
      if bags then fire(ctx, out, "BAG_UPDATE", 0) end
    end
  end

  -- Camping 101 (spec §5.2): the client abstracts levelling the profession and
  -- turns the quest in at once, unless the guide has its own T step or the
  -- character lacks the gating skill. No skill is trained here: a character
  -- with no professions trains only when a guide step says so (spec §11), and Cooking has no
  -- requires_skill gate, so it is turned in without learning Cooking.
  if not is_camping(quest) or guide_turns_in(ctx.engine, qid) then return end
  if quest.requires_skill and not w.player:knows_skill(quest.requires_skill) then return end
  w.log:complete_objectives(qid, nil)
  local done, why = turn_in(ctx, out, qid)
  if done then
    w.log:record_abstracted_turnin(qid)
    out.abstracted_turnin = qid -- the run log's snapshot carries it (spec §5.2)
  else
    out.reason = why -- accepted, but the abstracted turn-in was refused; it stays in the log
  end
end

-- Adds a paid kill to out.kills (one entry per mob, sorted by npc). rate, stack and
-- rate_from are kept only for a drop with a known rate, so run logs stay small.
local function record_kills(out, k)
  out.kills = out.kills or {}
  for _, e in ipairs(out.kills) do
    if e.npc == k.npc_id then
      e.count = e.count + k.count
      return
    end
  end
  local e = { npc = k.npc_id, count = k.count }
  if k.rate then e.rate, e.stack, e.rate_from = k.rate, k.stack, k.rate_from end
  out.kills[#out.kills + 1] = e
  table.sort(out.kills, function(a, b) return a.npc < b.npc end)
end

-- Merges what a kill shared with other quests into out.shared: one entry per
-- (qid, index), summed over the step, in first-seen order. out.shared stays nil until
-- something is shared (credit_loot_kills reads it as "the log moved").
function record_shared(out, shared)
  if #shared > 0 then out.shared = KillShare.merge(shared, out.shared) end
end

-- True when a kill this step shared put items in the bags.
local function shared_items(out)
  for _, e in ipairs(out.shared or {}) do
    if e.items then return true end
  end
  return false
end

local function has_fired(out, event)
  for _, e in ipairs(out.events) do
    if e == event then return true end
  end
  return false
end

-- Credits the kill XP of an objective (drop kills for items) and shares the kills with
-- the rest of the log; returns levels, elite. qid and index name the objective the
-- kills are for: an item objective first draws on kills already tallied for it, and
-- the kills are not shared back to it. Both are nil for a step with no quest
-- (credit_loot_kills).
local function credit_kills(ctx, out, objective, quest, qid, index)
  local w = ctx.world
  local k = w.catalog and kills.objective_kills(w.catalog, objective, quest)
  if not k then return 0, false end
  local ks = w.kill_share
  if ks and qid and objective.kind == "item" then
    k.count = k.count - ks:take(qid, index, k.rate, k.count, k.stack)
  end
  if k.count <= 0 then return 0, k.elite end
  local _, levels = kills.credit(w.player, k, (ctx.cfg and ctx.cfg.party_size) or 1)
  record_kills(out, k)
  if ks then
    local shared = ks:killed(k.npc_id, k.count, qid and { qid = qid, index = index } or nil)
    record_shared(out, shared)
  end
  return levels, k.elite
end

-- Credits one objective's progress delta: kill XP (drop kills for items) and the items.
local function credit_objective(ctx, out, quest, qid, index, obj, delta)
  local levels, elite = credit_kills(ctx, out,
    { kind = obj.kind, ids = obj.ids, how = obj.how, made_by = obj.made_by, count = delta }, quest, qid, index)
  local items = false
  if obj.kind == "item" and obj.ids and obj.ids[1] then
    add_item(ctx, out, obj.ids[1], delta)
    items = true
  end
  return levels, elite, items
end

-- The have-count a QO part asks for (Broker.lua:420-441 operator semantics).
local function wanted(obj, have, part)
  if not part or part.op == "" or part.target == nil then return obj.count end
  if part.op == ">" or part.op == ">=" or part.op == "=" then return math.min(obj.count, part.target) end
  return have -- "<" / "<=": already satisfied by not progressing
end

local parse_loot -- defined with the tag parsers below

-- Ruling M: the item objectives a no-QO C/K step names through its item tags: the
-- engine-parsed L tag (loot, credited to the tag's count) or a raw B|<id> in the
-- step's guide source line (buy). The engine defines no B tag (WoWPro_Parser.lua:795
-- logs it as unknown), so it is read from the source line; global constraints allow a
-- step's own item tags to say what the player buys or loots. The old simulator did
-- the same for L (sim.py:840-843). Returns a todo list, or nil when no tag names one.
local function tagged_item_objectives(ctx, step, quest)
  local loot = {}
  for _, it in ipairs(parse_loot(step.tags and step.tags.lootitem)) do loot[it.id] = it.n end
  local bought = {}
  local raw = ctx.engine.source_line and ctx.engine:source_line(step)
  if type(raw) == "string" then
    for id in (raw .. "|"):gmatch("|B|(%d+)") do bought[tonumber(id)] = true end
  end
  local todo = {}
  for i, obj in ipairs(quest.objectives or {}) do
    if obj.kind == "item" then
      for _, id in ipairs(obj.ids or {}) do
        if bought[id] then
          todo[#todo + 1] = { index = i, bought = true }
          break
        elseif loot[id] then
          todo[#todo + 1] = { index = i, cap = math.min(obj.count, loot[id]) }
          break
        end
      end
    end
  end
  return #todo > 0 and todo or nil
end

local function perform_objectives(ctx, step, out)
  local w = ctx.world
  local qid = in_log_qid(w, step.qids)
  out.qid = qid
  local entry = w.log:get(qid)
  if not entry then
    out.kind, out.reason = "refused", "not-in-log"
    return
  end
  out.kind = "acted"
  local quest = entry.quest
  if is_camping(quest) and quest.completed_by_training then train(ctx, out, { skill = quest.completed_by_training }) end

  -- QO indices are 1-based and matched to the catalog objectives by order;
  -- without QO every objective is done.
  local parts = parse_qo(step.tags and step.tags.questtext)
  local todo = {}
  if parts then
    for _, p in ipairs(parts) do todo[#todo + 1] = { index = p.index, part = p } end
  else
    todo = tagged_item_objectives(ctx, step, quest)
    if not todo then
      todo = {}
      for i = 1, #quest.objectives do todo[#todo + 1] = { index = i } end
    end
  end

  local items_changed = false
  for _, t in ipairs(todo) do
    local obj = quest.objectives[t.index]
    if obj then
      local have = w.log:have(qid, t.index)
      local delta = (t.cap or wanted(obj, have, t.part)) - have
      if delta > 0 and t.bought then
        -- Bought, not looted: the item (its progress is the bag count), no drop kills.
        add_item(ctx, out, obj.ids[1], delta)
        items_changed = true
      elseif delta > 0 then
        local levels, elite, items = credit_objective(ctx, out, quest, qid, t.index, obj, delta)
        -- An item objective's progress is the bag count credit_objective just changed.
        if not items then w.log:progress(qid, t.index, delta) end
        out.levels = out.levels + levels
        out.elite = out.elite or elite
        items_changed = items_changed or items
      end
    end
  end

  fire(ctx, out, "QUEST_LOG_UPDATE")
  if items_changed or shared_items(out) then fire(ctx, out, "BAG_UPDATE", 0) end
  after_levels(ctx, out.levels)
end

-- Whether item id is got by killing, judged from every in-log objective for it: yes when
-- none wants it (it has droppers) or when at least one wants it as a kill drop; no when
-- every one gets it some other way (its own item makes it, or it is talked for, used, ...).
local function loot_by_kills(log, id)
  local any = false
  for _, qid in ipairs(log.order or {}) do
    for _, obj in ipairs(log:get(qid).quest.objectives or {}) do
      if obj.kind == "item" and obj.ids and obj.ids[1] == id then
        if kills.is_kill_objective(obj) then return true end
        any = true
      end
    end
  end
  return not any
end

-- A C/K with no quest (AVAILABLE only gates it: Riverglades K Scaldaron|AVAILABLE|95935|
-- L|271612 1|S!US|) has its L tag as its work. apply_item_tag adds the items; this
-- credits the drop kills for the ones still short first, as credit_objective does for an
-- item objective. Without it the quest's own C step later finds the items held and
-- credits no kills either.
local function credit_loot_kills(ctx, step, out)
  for _, it in ipairs(parse_loot(step.tags and step.tags.lootitem)) do
    local need = it.n - ctx.world.player:item_count(it.id)
    -- An item the log gets only some other way than killing pays no kills, like one
    -- with no dropper; apply_item_tag still adds it.
    if need > 0 and loot_by_kills(ctx.world.log, it.id) then
      local levels, elite = credit_kills(ctx, out, { kind = "item", ids = { it.id }, count = need })
      out.levels = out.levels + levels
      out.elite = out.elite or elite
    end
  end
  -- Shared kills move the quest log (a kill objective rises, or items arrive).
  if out.shared then fire(ctx, out, "QUEST_LOG_UPDATE") end
  after_levels(ctx, out.levels)
end

local function perform_turn_in(ctx, step, out)
  local qid = in_log_qid(ctx.world, step.qids)
  out.qid = qid
  local ok, reason = turn_in(ctx, out, qid)
  if ok then out.kind = "acted" else out.kind, out.reason = "refused", reason end
end

-- Tag parsing -------------------------------------------------------------

local function first_part(value)
  if type(value) ~= "string" then return nil end
  local p = value:match("^%s*([^;]*)")
  p = p and p:gsub("^%s+", ""):gsub("%s+$", "")
  if p == "" then return nil end
  return p
end

-- Z: "1426; Dun Morogh" | "1426" | zone name -> zone name or nil, map id or nil.
local function parse_zone(value)
  if type(value) ~= "string" then return nil, nil end
  local head, rest = value:match("^%s*([^;]*);?(.*)$")
  head = head:gsub("%s+$", "")
  rest = rest:gsub("^%s+", ""):gsub("%s+$", "")
  local id = tonumber(head)
  if id then return (rest ~= "" and rest or nil), id end
  return (head ~= "" and head or nil), nil
end

-- M: first "x,y" pair, percent -> fraction; nil for "PLAYER" / absent.
local function parse_coords(value)
  if type(value) ~= "string" then return nil, nil end
  local x, y = value:match("^%s*(%d*%.?%d+)%s*,%s*(%d*%.?%d+)")
  if not x then return nil, nil end
  -- Round through text so 46.74 gives the double 0.4674 (not 0.46739999...).
  local function frac(v) return tonumber(string.format("%.6f", tonumber(v) / 100)) end
  return frac(x), frac(y)
end

-- Every coordinate of an M tag ("x,y;x,y;..."), in order, as { x, y } fractions; unusable
-- ones are skipped.
local function parse_all_coords(value)
  local out = {}
  if type(value) ~= "string" then return out end
  for part in value:gmatch("[^;]+") do
    local x, y = parse_coords(part)
    if x then out[#out + 1] = { x, y } end
  end
  return out
end

-- L: { [itemID] = qty } as the engine stores it, or the raw "id qty;id qty" text.
-- Returns a list of { id, n } sorted by id (deterministic).
function parse_loot(value)
  local items = {}
  if type(value) == "table" then
    for id, n in pairs(value) do items[#items + 1] = { id = tonumber(id), n = tonumber(n) or 1 } end
    table.sort(items, function(a, b) return a.id < b.id end)
  elseif type(value) == "string" then
    for pair in value:gmatch("[^;]+") do
      local id, n = pair:match("(%d+)%s?(%-?%d*)")
      if id then items[#items + 1] = { id = tonumber(id), n = tonumber(n) or 1 } end
    end
  end
  return items
end

-- Rules ---------------------------------------------------------------------

-- Where a step's Z/M puts the player, shared by depart and R (perform_travel): nil when
-- the step has no Z, map id or usable M. The zone name comes from the map id through the
-- Forever tables (DB:zone_of_map) when they are installed and name it: the Z text is the
-- guide's own, the step being judged. Without the tables, or for a map they don't name,
-- the Z text; with neither, the current zone. A new zone or map: the subzone is unknown,
-- so it is cleared. The same zone and map: the player walks within it and keeps the
-- subzone (nothing says which subzone an arbitrary M is in).
local function destination(ctx, tags)
  local zone, map_id = parse_zone(tags.zone)
  local x, y = parse_coords(tags.map)
  if not (zone or map_id or x) then return nil end
  local p = ctx.world.player
  local db = ctx.world.catalog and ctx.world.catalog.forever
  if map_id and db then zone = db:zone_of_map(map_id) or zone end
  local to_zone, to_map = zone or p.zone, map_id or p.map_id
  local same_area = to_zone == p.zone and to_map == p.map_id
  return { zone = to_zone, subzone = same_area and p.subzone or "", map_id = to_map, x = x or p.x, y = y or p.y }
end

-- Spec §5.1: the player's position is the step's M coordinate when it has one. A
-- player walks to every step, so a non-travel step with a Z or M tag moves the
-- player there before its own rule runs. Without this the player stays where the
-- last travel step put them, and a later travel step to the same place completes
-- on the engine's "already there" check (WoWPro_Broker.lua:2531-2537,
-- AutoCompleteZone at WoWPro_AutoComplete.lua:499-526) without being acted on.
-- No Z, no usable M, or the current spot: no move and no zone events.
-- depart is the same move for a travel step whose Z/M say where it leaves from
-- (spec section 8: F and f call it from hwc.driver.flight).
local function depart(ctx, step, out)
  local tags = step.tags or {}
  local to = destination(ctx, tags)
  if not to then return end
  local p = ctx.world.player
  -- Already standing on that spot (subzone included): stay put.
  if to.zone == p.zone and to.map_id == p.map_id and to.x == p.x and to.y == p.y then return end
  p:set_zone(to.zone, to.subzone, to.map_id, to.x, to.y)
  fire(ctx, out, "ZONE_CHANGED_NEW_AREA")
  fire(ctx, out, "ZONE_CHANGED")
end

-- R, b, P and H land somewhere else; F and f depart from their handler (depart).
local TRAVEL = { R = true, F = true, f = true, b = true, P = true, H = true }
local function walk_to_step(ctx, step, out)
  if TRAVEL[step.action] then return end
  depart(ctx, step, out)
end

-- F and f (hwc.driver.flight), with this module's helpers.
local FLIGHT_HELPERS = { fire = fire, depart = depart, settle = settle }
local function perform_flight(ctx, step, out) flight.fly(ctx, step, out, FLIGHT_HELPERS) end
local function perform_flight_point(ctx, step, out) flight.learn(ctx, step, out, FLIGHT_HELPERS) end
-- b and P (hwc.driver.crossing): land at a real crossing arrival (spec section 6).
local function perform_crossing(ctx, step, out) crossing.perform(ctx, step, out, FLIGHT_HELPERS) end

-- The actions that work on their quest's objectives: a C, K, U, l or B step with the
-- quest's QID (its qids, ACTIVE included for the fallback actions, Engine.qids_of).
local WORKS_ON_QUEST = { C = true, K = true, U = true, l = true, B = true }

local function names_qid(list, qid)
  for _, q in ipairs(list or {}) do
    if q == qid then return true end
  end
  return false
end

local function active_qids(active)
  local out = {}
  for n in tostring(active or ""):gmatch("%d+") do out[#out + 1] = tonumber(n) end
  return out
end

-- Whether a step of the loaded guide other than `self_index` works on objective `index`
-- of quest `qid`: a C/K/U/l/B step with that QID (whatever its QO), or a step ACTIVE on
-- the quest whose QO names that index or that has no QO (an ACTIVE step without a QO
-- stays up for the whole quest, e.g. 01_12_Dun_Morogh.lua:219 L Level 10|ACTIVE|319|).
-- Read through the engine (as guide_turns_in does): the guide loaded now is the one the
-- player follows.
local function guide_covers(engine, self_index, qid, index)
  for j = 1, engine:num_steps() do
    local s = j ~= self_index and engine:step(j)
    if s then
      if WORKS_ON_QUEST[s.action] and names_qid(s.qids, qid) then return true end
      local tags = s.tags or {}
      if names_qid(active_qids(tags.active), qid) then
        local qo = parse_qo(tags.questtext)
        if not qo then return true end
        for _, part in ipairs(qo) do
          if part.index == index then return true end
        end
      end
    end
  end
  return false
end

-- An R step with a QO tag for a quest in the log (01_12_Dun_Morogh.lua:158, R Secure
-- the Mountain|ACTIVE|98319|QO|1|: find Mountaineer Cornelius' body): in game, reaching
-- the place credits the named objective. The engine fills a QO step's QID from ACTIVE
-- (WoWPro_Parser.lua:834-836), so step.qids holds it. Most such R steps instead mean
-- "head there; this step stays up until objective n is done" and later steps do the
-- work (:209 Shimmer Ridge|ACTIVE|315|QO|1| before :210's C step loots Shimmerweed;
-- :214 Frostmane Hold|ACTIVE|287|QO|1;2| before the C steps at :215-218). So an
-- objective is credited on arrival only when (a) it is not an item objective (arrival
-- loots nothing) and (b) no other step of the loaded guide works on it
-- (guide_covers). Progress only, up to what each QO part asks: no kill XP
-- (credit_objective's), since such an objective is a body or person found, not a
-- kill. out.arrivals lists the credited objective indices (the driver logs them in
-- log.arrivals).
local function credit_arrival(ctx, step, out)
  local w = ctx.world
  local parts = parse_qo(step.tags and step.tags.questtext)
  local qid = parts and in_log_qid(w, step.qids)
  local entry = qid and w.log:get(qid)
  if not entry then return end
  out.qid = qid
  out.arrivals = {}
  for _, part in ipairs(parts) do
    local obj = entry.quest.objectives[part.index]
    if obj and obj.kind ~= "item" and not guide_covers(ctx.engine, step.index, qid, part.index) then
      local have = w.log:have(qid, part.index)
      local delta = wanted(obj, have, part) - have
      if delta > 0 then
        w.log:progress(qid, part.index, delta)
        out.arrivals[#out.arrivals + 1] = part.index
      end
    end
  end
  if #out.arrivals > 0 then fire(ctx, out, "QUEST_LOG_UPDATE") end
end

-- R: run to Z/M (destination: the zone name from the map id through DB:zone_of_map when
-- the tables are installed, else the Z text); the subzone is "" on a zone or map change
-- and kept otherwise, never the step name, and never reported in out.arrived. out.arrived/out.classify/out.named feed the
-- driver's arrival grading (spec section 8), from out.classify. WoWPro_Events.lua:301-316 /
-- WoWPro_AutoComplete.lua:488-530. A multi-point M is walked in order, settling between
-- points, and ends on the last (TomTom stub design, 2026-11-23): the guide's own path, so the
-- TomTom stub's OnUpdate sees each waypoint arrival, which CC/CS completion needs
-- (WoWPro_Mapping.lua:103-170). The zone events fire once, on the first move.
local function perform_travel(ctx, step, out)
  local p = ctx.world.player
  local tags = step.tags or {}
  local db = ctx.world.catalog and ctx.world.catalog.forever
  local to = destination(ctx, tags)
  local points = parse_all_coords(tags.map)
  if to then p:set_zone(to.zone, to.subzone, to.map_id, to.x, to.y) end
  out.kind = "acted"
  out.named = { name = step.name, tz = tags.targetzone }
  -- subzone nil: a kept subzone is some earlier landing's, not a capture of this one, so
  -- §3 never reads it (spec section 7: name-not-an-area or subzone-unknown only).
  out.arrived = { zone = p.zone, map_id = p.map_id }
  out.classify = db and arrival.classify(db, out.arrived, step.name, tags.targetzone) or nil
  fire(ctx, out, "ZONE_CHANGED_NEW_AREA")
  fire(ctx, out, "ZONE_CHANGED")
  if to then
    for i = 2, #points do
      settle(ctx, out)
      p:set_zone(p.zone, p.subzone, p.map_id, points[i][1], points[i][2])
    end
  end
  -- CC/CS completes only through TomTom's distance callback: when the stub can't measure
  -- any of the step's waypoints, a stall is hwc's gap, not the guide's (final review).
  local wc = tags.waypcomplete
  if (wc == 1 or wc == 2) and tomtom.measurable(ctx.world) == false then
    out.data_gap = { reason = "waypoint-unmeasurable", key = arrival.step_key(step) }
  end
  credit_arrival(ctx, step, out)
end

-- h and H (hwc.driver.hearth): bind at, and hearth to, real inns (spec section 7).
local function perform_bind(ctx, step, out) hearth.bind(ctx, step, out, FLIGHT_HELPERS) end
local function perform_home(ctx, step, out) hearth.home(ctx, step, out, FLIGHT_HELPERS) end

-- U: the use item is in the bags (added when missing); a quest in the log gets the C
-- objective rule, then one use item is consumed unless it is also the L item.
local function perform_use(ctx, step, out)
  local w = ctx.world
  local use = tonumber(first_part(step.tags and step.tags.use and tostring(step.tags.use):gsub("[%^&].*", "")))
  out.kind = "acted"
  local is_loot = false
  for _, it in ipairs(parse_loot(step.tags and step.tags.lootitem)) do
    if it.id == use then is_loot = true end
  end
  -- The L tag supplies a use item that is also looted (see apply_item_tag).
  if use and not is_loot and w.player:item_count(use) == 0 then add_item(ctx, out, use, 1) end
  fire(ctx, out, "BAG_UPDATE", 0)
  local qid
  for _, q in ipairs(step.qids or {}) do
    if w.log:get(q) then qid = q; break end
  end
  if not qid then return end
  perform_objectives(ctx, step, out)
  if not use then return end
  if is_loot then return end
  if remove_item(ctx, out, use, 1) then fire(ctx, out, "BAG_UPDATE", 0) end
end

-- l (loot) and B (buy) through the item rule (Ruling Z): the L item is added by
-- apply_item_tag, which runs for every step; a B step with a QO and no L tag buys
-- the item of each QO-named catalog item objective, up to what the QO part asks.
-- The engine completes such a B step by its QO (QID filled from ACTIVE with a QO,
-- WoWPro_Parser.lua:834-836; partial completion, WoWPro_AutoComplete.lua:397-414 on main).
local function perform_item_step(ctx, step, out)
  if step.action ~= "B" or #parse_loot(step.tags and step.tags.lootitem) > 0 then return end
  local parts = parse_qo(step.tags and step.tags.questtext)
  if not parts then return end
  local w = ctx.world
  local qid = in_log_qid(w, step.qids)
  local entry = qid and w.log:get(qid)
  if not entry then return end
  out.qid = qid
  local added = false
  for _, p in ipairs(parts) do
    local obj = entry.quest.objectives[p.index]
    if obj and obj.kind == "item" and obj.ids and obj.ids[1] then
      local have = w.log:have(qid, p.index)
      local delta = wanted(obj, have, p) - have
      if delta > 0 then
        add_item(ctx, out, obj.ids[1], delta)
        added = true
      end
    end
  end
  if not added then return end
  out.kind = "acted"
  fire(ctx, out, "BAG_UPDATE", 0)
end

-- `*` (trash an item): the player destroys the item the step names, every copy held.
-- The step name is the item name, resolved by the catalog (Player:item_count). The
-- engine leaves the step for a right-click, so it is expected manual.
local function perform_trash(ctx, step, out)
  local w = ctx.world
  local id = w.catalog and w.catalog.item_id and w.catalog:item_id(step.name)
  local n = id and w.player:item_count(id) or 0
  if n == 0 then return end
  remove_item(ctx, out, id, n)
  out.kind = "acted"
  fire(ctx, out, "BAG_UPDATE", 0)
end

-- LVL is `level` or `level;offset` (WoWPro_Broker.lua:2597-2645): a positive offset is an XP
-- point at that level, a negative one is that many XP short of the next level. The character
-- ends at max(check, actual): grind only when below the check point. On a step that is not an L
-- step an offset tag never hides it (WoWPro_Broker.lua:2648-2680); the addon just completes it at
-- the XP point, so grinding there would invent XP the guide never asks for: only a plain
-- integer LVL grinds (Ruling G).
local function perform_level(ctx, step, out)
  local w = ctx.world
  local tag = tostring(step.tags and step.tags.level or "")
  local want = tonumber(tag:match("^%s*(%d+)"))
  if not want then return end
  local offset = tonumber(tag:match(";%s*(-?%d+)")) or 0
  if step.action ~= "L" and tag:find(";", 1, true) then return end
  local p = w.player
  -- At the cap there is no next level: the cap itself is the check, so the point is 0.
  local point = offset
  if want >= xp.CAP_LEVEL then
    point = 0
  elseif offset < 0 then
    point = math.max(0, xp.to_next(want) + offset)
  end
  if p.level > want or (p.level == want and p.xp >= point) then return end
  -- Levels short of the check point, from the real XP before the grind, to one decimal.
  local at_point = want + (want < xp.CAP_LEVEL and point / xp.to_next(want) or 0)
  local short = gap.round(at_point - p:fractional_level())
  local n, _, levels = kills.grind_to_point(p, want, point)
  if n == 0 then return end
  out.kind = "acted"
  -- Kept apart from out.grind: the accept's own grind (below-level) may share this step.
  out.level_grind = { kills = n, to = want, point = point, offset = offset, short = short }
  out.levels = out.levels + levels
  -- The addon has no XP handler either: an XP-only grind (no ding) still needs the guide
  -- re-evaluated, or the L step's own check never runs.
  ctx.engine:update_guide()
end

-- The tags every step can carry, applied after the step's own rule.
local function apply_item_tag(ctx, step, out)
  local items = parse_loot(step.tags and step.tags.lootitem)
  if #items == 0 then return end
  -- Ruling L: top up to the tag's quantity (the step's own rule, e.g. an item
  -- objective, may already have added some); BAG_UPDATE only when something was
  -- added and the step has not already fired it.
  local added = false
  for _, it in ipairs(items) do
    local need = it.n - ctx.world.player:item_count(it.id)
    if need > 0 then
      add_item(ctx, out, it.id, need)
      added = true
    end
  end
  if not added then return end
  out.kind = "acted"
  for _, e in ipairs(out.events) do
    if e == "BAG_UPDATE" then return end
  end
  fire(ctx, out, "BAG_UPDATE", 0)
end

-- P / SPELL name what a training step teaches; unknown ones are learned.
local function apply_training_tags(ctx, step, out)
  local tags = step.tags or {}
  local learn = {}
  learn.skill = first_part(tags.prof)
  if type(tags.spell) == "string" then
    local _, id = tags.spell:match("^%s*([^;]*);%s*(%d+)")
    learn.spell = tonumber(id)
  end
  if (learn.skill or learn.spell) and train(ctx, out, learn) then out.kind = "acted" end
end

-- = (training): a player at a trainer opens the trainer window. The engine completes
-- the first visible = row on TRAINER_SHOW (WoWPro_Events.lua:809-811, AutoCompleteTrain
-- at WoWPro_AutoComplete.lua:199-210). P/SPELL tags then teach what they name
-- (apply_training_tags). r (repair/sell) steps stay manual: the engine completes them
-- on MERCHANT_SHOW only when CanMerchantRepair() is true (WoWPro_Events.lua:515-526),
-- and the world can't tell yet whether the vendor at a step repairs.
local function perform_trainer(ctx, step, out)
  out.kind = "acted"
  fire(ctx, out, "TRAINER_SHOW")
  fire(ctx, out, "TRAINER_CLOSED")
end

local QUEST_HANDLERS = { A = perform_accept, C = perform_objectives, K = perform_objectives, T = perform_turn_in }
-- The actions that act on their quest. On any other step (f, h, R, ...) a QID only
-- skips the step once that quest is complete (WoWPro_Broker.lua:2037), so the quest's
-- race and class say nothing about who the step is for.
function actions.is_quest_step(step)
  return QUEST_HANDLERS[step.action] ~= nil
end
local OTHER_HANDLERS = {
  R = perform_travel, F = perform_flight, b = perform_crossing, P = perform_crossing, H = perform_home,
  f = perform_flight_point, h = perform_bind, U = perform_use, L = perform_level,
  l = perform_item_step, B = perform_item_step, ["*"] = perform_trash, ["="] = perform_trainer,
}

-- Actions whose completion is expected to need a right-click (Task 6 splits
-- manual-completion into expected and unexpected with this). A step whose note says
-- "Manually check this step off" is also expected: see actions.expects_manual.
-- = is not here: opening the trainer completes it (perform_trainer), so an = step that
-- still doesn't advance is a did-not-advance, unless its note says to check it off by
-- hand (actions.expects_manual), as the guides' class-training notes do.
actions.EXPECTED_MANUAL = { N = true, D = true, r = true, ["*"] = true }

-- The L tag's items as { {id, n}, ... } sorted by id (the driver matches a hidden U
-- step's L item against a refused turn-in's missing item with it).
actions.parse_loot = parse_loot

function actions.expects_manual(step)
  if actions.EXPECTED_MANUAL[step.action] then return true end
  local note = step.tags and step.tags.note
  return type(note) == "string" and note:find("Manually check this step off", 1, true) ~= nil
end

-- ctx = { engine = E, world = W, cfg = cfg }; step is an Engine:step() record.
-- Returns { kind = "acted"|"refused"|"noop", reason, qid, events = {names...},
-- levels, grind = {kills, to}|nil, elite, settle = <E:settle() result> }; travel steps add
-- the arrival fields (hwc.driver.flight header: data_gap, named, arrived, resolved_by,
-- classify). Every call settles once at the end and leaves world.dialog nil; an F step also
-- settles mid-flight (after TAXIMAP_OPENED, and past PLAYER_CONTROL_LOST when it flies), and
-- out.settle keeps the last result with hit_limit OR-ed across them.
function actions.perform(ctx, step)
  local qids = step.qids or {}
  local out = new_outcome(qids[1])
  local quest_handler = QUEST_HANDLERS[step.action]
  local handler = OTHER_HANDLERS[step.action]
  walk_to_step(ctx, step, out)
  if quest_handler then
    if #qids == 0 then
      out.reason = "no-qid"
      if step.action == "C" or step.action == "K" then credit_loot_kills(ctx, step, out) end
    else
      quest_handler(ctx, step, out)
    end
  elseif handler then
    handler(ctx, step, out)
  else
    out.reason = "not-a-quest-action"
  end
  if out.kind ~= "refused" then
    -- Tags any step can carry: LVL grinds (Ruling G), L adds items, P/SPELL train.
    -- U already adds its own use item; the L tag still applies to it.
    if step.action ~= "L" then perform_level(ctx, step, out) end
    apply_item_tag(ctx, step, out)
    apply_training_tags(ctx, step, out)
    -- Items a shared kill added are not in apply_item_tag's count; the bags changed.
    if shared_items(out) and not has_fired(out, "BAG_UPDATE") then fire(ctx, out, "BAG_UPDATE", 0) end
  end
  finish_bags(ctx, out)
  out.elite = out.elite or (step.tags ~= nil and step.tags.elite ~= nil and step.tags.elite ~= false)
  settle(ctx, out)
  ctx.world.dialog = nil
  return out
end

return actions
