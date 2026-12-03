-- A fixture QuestieDB Source (the interface of src/hwc/questie/source.lua),
-- built from plain tables. Invented rows, not real data; records use
-- QuestieDB's own field names. Fields a row leaves out are nil, as in a
-- real Source.
local QUESTS = {
  [1001] = { name = "Fixture Wolves", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 3,
    questLevel = 18, requiredRaces = 77, objectives = { nil, nil, { { 5001, "Fixture Pelt" } } },
    preQuestSingle = { 1000 } },
  [1002] = { name = "Camping 101: First Aid", startedBy = { { 2001 } }, finishedBy = { { 2001 } }, requiredLevel = 1,
    questLevel = 1 },
  [1003] = { name = "Fixture Mask", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 5,
    questLevel = 5, requiredRaces = 4294967373, preQuestGroup = { 1001, 1002 } },
  [1004] = { name = "Fixture Horde Only", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 4, requiredRaces = 8589934770, requiredClasses = 64,
    objectives = { { { 2003, "Fixture Boss" } }, { { 3001 } } } },
  [1005] = { name = "Fixture Level From XP" },
  [1007] = { name = "Fixture Disagree", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 2, requiredRaces = 1 },
  [1008] = { name = "Camping 101: Fishing", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 5 },
  [1009] = { name = "Camping 101: Cooking", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 5 },
  [1010] = { name = "Fixture Provided Item", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 5, sourceItemId = 5002 },
  -- reputationReward in QuestieDB order (1382's shape: Magram -500, then Gelkis +100).
  [1382] = { name = "Fixture Centaur Reward", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 30, reputationReward = { { 93, -500 }, { 92, 100 } } },
  [1383] = { name = "Fixture Rep Gate", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 30, requiredMinRep = { 72, 9000 }, requiredMaxRep = { 92, 3000 } },
  [1384] = { name = "Fixture Bad Rep Gate", startedBy = { { 2001 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
    questLevel = 30, requiredMinRep = { 72 }, requiredMaxRep = { "92", 3000 } },
}

-- Counts from the objective text (1011: a number, and an item named bare with none) and a
-- text count the counts file overrides (1012).
QUESTS[1011] = { name = "Fixture Text Counts", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, { { 5001, "Fixture Pelt" }, { 5002, "Fixture Fang" } } },
  objectivesText = { "Bring 8 Fixture Pelts and Fixture Fang to the Fixture Taker." } }
-- Named NPCs with no number: 2003 is elite (one of it), 2002 has no spawns on record (a guess).
QUESTS[1013] = { name = "Fixture Named Kills", requiredLevel = 1, questLevel = 5,
  objectives = { { { 2003, "Fixture Boss" }, { 2002, "Fixture Taker" } } },
  objectivesText = { "Kill Fixture Boss, then speak with Fixture Taker." } }
QUESTS[1012] = { name = "Fixture Text Overridden", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, { { 5001, "Fixture Pelt" } } }, objectivesText = { "Bring 3 Fixture Pelts." } }
-- Objectives the counts file marks absent from Forever (count 0): 1014 drops the first of two
-- (the second shifts to index 1); 1016 drops two adjacent ones and keeps the last.
QUESTS[1014] = { name = "Fixture Removed Objective", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, { { 5002, "Fixture Fang" }, { 5001, "Fixture Pelt" } } },
  objectivesText = { "Bring 3 Fixture Pelts and Fixture Fang." } }
-- A kill-credit objective (QuestieDB group 5: { {npc ids}, credit npc, text? }) with no text.
QUESTS[1015] = { name = "Fixture Kill Credit", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, nil, nil, { { { 2001, 2003 }, 2003 } } } }
-- Kill credit with no NPC list (malformed row), and one whose credit NPC is not in its group.
QUESTS[1017] = { name = "Fixture Credit No Group", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, nil, nil, { { nil, 2003 } } } }
QUESTS[1018] = { name = "Fixture Credit Outside Group", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, nil, nil, { { { 2001 }, 2003 } } } }
-- QuestieDB objective icons (the last field of an objective entry; 0 is "none given"):
-- 17 interact, 5 talk. 1020's icon 42 is not one QuestieDB defines.
QUESTS[1019] = { name = "Fixture Icons", requiredLevel = 1, questLevel = 5,
  objectives = { { { 2101, "Fixture Raider", 17 }, { 2102, "Fixture Shadowmancer", 0 } }, nil,
    { { 5101, "Fixture Charm", 5 } }, nil, { { { 2101, 2103 }, 2101, nil, 17 } } } }
QUESTS[1020] = { name = "Fixture Unknown Icon", requiredLevel = 1, questLevel = 5,
  objectives = { { { 2101, "Fixture Raider", 42 } } } }
-- Objective items made by using a quest-provided item (the Forever fixture tables: 5201's
-- spell creates 5202; 5206's and 5207's create 5205), 2944 The Super Snapper FX's shape:
-- 1021 hands over 5201; 1022 wants 5202 but provides nothing; 1023 lists both makers of
-- 5205 in requiredSourceItems.
QUESTS[1021] = { name = "Fixture Snapper", requiredLevel = 1, questLevel = 5, sourceItemId = 5201,
  objectives = { nil, nil, { { 5202, "Fixture Snapshot" } } } }
QUESTS[1022] = { name = "Fixture Snapshot Buyer", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, { { 5202, "Fixture Snapshot" } } } }
QUESTS[1023] = { name = "Fixture Two Makers", requiredLevel = 1, questLevel = 5, requiredSourceItems = { 5207, 5206 },
  objectives = { nil, nil, { { 5205, "Fixture Print" } } } }
QUESTS[1016] = { name = "Fixture Two Removed", requiredLevel = 1, questLevel = 5,
  objectives = { nil, nil, { { 5002, "Fixture Fang" }, { 5020, "Fixture Note" }, { 5001, "Fixture Pelt" } } },
  objectivesText = { "Bring 3 Fixture Pelts." } }

-- Item-started quests (QuestieDB startedBy = { creatures, objects, items }): the starter item is
-- the item objective (1201), is no objective (1202), comes with a sourceItemId (1203), or the
-- quest is refused for a Dwarf (1204, Human only).
QUESTS[1201] = { name = "Fixture Note Quest", startedBy = { nil, nil, { 5020 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
  questLevel = 5, objectives = { nil, nil, { { 5020, "Fixture Note" } } } }
QUESTS[1202] = { name = "Fixture Map Quest", startedBy = { nil, nil, { 5021 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
  questLevel = 5 }
QUESTS[1203] = { name = "Fixture Map And Fang", startedBy = { nil, nil, { 5021 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
  questLevel = 5, sourceItemId = 5002 }
QUESTS[1204] = { name = "Fixture Human Note", startedBy = { nil, nil, { 5021 } }, finishedBy = { { 2002 } }, requiredLevel = 1,
  questLevel = 5, requiredRaces = 1 }

-- A same-name chain (1101 -> 1104), a branch off 1102 with another name, a cycle,
-- two same-name quests behind one predecessor, and a same-name pair that is not adjacent.
QUESTS[1101] = { name = "Fixture Chain", nextQuestInChain = 1102 }
QUESTS[1102] = { name = "Fixture Chain", preQuestSingle = { 1101 }, nextQuestInChain = 1103 }
QUESTS[1103] = { name = "Fixture Chain", preQuestSingle = { 1102 }, nextQuestInChain = 1104 }
QUESTS[1104] = { name = "Fixture Chain", preQuestGroup = { 1103 } }
QUESTS[1105] = { name = "Fixture Branch", preQuestSingle = { 1102 } }
QUESTS[1111] = { name = "Fixture Cycle", preQuestSingle = { 1112 }, nextQuestInChain = 1112 }
QUESTS[1112] = { name = "Fixture Cycle", preQuestSingle = { 1111 }, nextQuestInChain = 1111 }
QUESTS[1121] = { name = "Fixture Fork", nextQuestInChain = 1122 }
QUESTS[1122] = { name = "Fixture Fork", preQuestSingle = { 1121 } }
QUESTS[1123] = { name = "Fixture Fork", preQuestSingle = { 1121 } }
-- next_in_chain loops with no predecessor cycle: 1141 -> 1142 -> 1143 -> 1142.
QUESTS[1141] = { name = "Fixture Loop", nextQuestInChain = 1142 }
QUESTS[1142] = { name = "Fixture Loop", preQuestSingle = { 1141 }, nextQuestInChain = 1143 }
QUESTS[1143] = { name = "Fixture Loop", preQuestSingle = { 1142 }, nextQuestInChain = 1142 }
QUESTS[1131] = { name = "Fixture Solo" }
QUESTS[1132] = { name = "Fixture Solo", preQuestSingle = { 1105 } }
-- Counts file item rates: 5103 has a hand-checked rate.
QUESTS[1133] = { name = "Fixture Sigils Catalog", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5103, "Fixture Sigil" } } }, objectivesText = { "Get 4 Fixture Sigil." } }
-- Item notes on the quest: 5104 has a left-out dropper; 5105 has no dropper, only an object.
QUESTS[1134] = { name = "Fixture Gem Hunt", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5104, "Fixture Gem" } } }, objectivesText = { "Get 2 Fixture Gem." } }
QUESTS[1135] = { name = "Fixture Bottle Hunt", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5105, "Fixture Bottle" } } }, objectivesText = { "Get 2 Fixture Bottle." } }

local NPCS = {
  [2001] = { name = "Fixture Giver", minLevel = 5, maxLevel = 5, rank = 0, spawns = { [12] = { { 10.5, 20.5 }, { 11, 21 } } },
    zoneID = 12 },
  [2002] = { name = "Fixture Taker", minLevel = 6, maxLevel = 6, rank = 0, zoneID = 12 },
  -- Test data, not a QuestieDB row: shaped like a Loch Modan flight master (npcFlags 11,
  -- no innkeeper bit) for the arrivals specs' mislabelled-innkeeper case.
  [1572] = { name = "Thorgrum Borrelson", minLevel = 0, maxLevel = 0, rank = 0, npcFlags = 11, zoneID = 38, spawns = { [38] = { { 33.94, 50.95 } } } },
  [2003] = { name = "Fixture Boss", minLevel = 11, maxLevel = 11, rank = 1, spawns = { [1] = { { 62.6, 46.1 } } }, zoneID = 1 },
  -- Shared kill credit specs: three kill mobs and a talk-to NPC (npcFlags 3).
  [2101] = { name = "Fixture Raider", minLevel = 1, maxLevel = 1, rank = 0 },
  [2102] = { name = "Fixture Shadowmancer", minLevel = 1, maxLevel = 1, rank = 0 },
  [2103] = { name = "Fixture Neophyte", minLevel = 1, maxLevel = 1, rank = 0 },
  [2104] = { name = "Fixture Envoy", minLevel = 1, maxLevel = 1, rank = 0, npcFlags = 3 },
}

-- 4990 is listed last on purpose: quest_rewards must sort, not keep row order.
local ITEMS = {
  [5001] = { name = "Fixture Pelt", npcDrops = { 2001, 2003 } },
  [5002] = { name = "Fixture Fang", npcDrops = { 2001, 2002 } },
  [5003] = { name = "Fixture Fang" },
  [5004] = { name = "Fixture Keg", questRewards = { 179 } },
  [5020] = { name = "Fixture Note" },
  [5021] = { name = "Fixture Map" },
  [4990] = { name = "Fixture Mug", questRewards = { 179 } },
  -- Shared kill credit specs: 5103 has rates (DROPS), 5101 and 5102 do not.
  [5101] = { name = "Fixture Charm", npcDrops = { 2102, 2103 } },
  [5102] = { name = "Fixture Bone", npcDrops = { 2102, 2103, 2101 } },
  [5103] = { name = "Fixture Sigil", npcDrops = { 2102, 2103 } },
  -- The record names the droppers; DROPS gives only their rates. 5104's table also lists a
  -- mob the record does not; 5105 is picked up from an object, with a table dropper all the
  -- same (3900 Pupellyverbos Port's shape); 5106 has a record dropper the table lacks.
  [5104] = { name = "Fixture Gem", npcDrops = { 2101 } },
  [5105] = { name = "Fixture Bottle", objectDrops = { 3001 } },
  -- 5202 is made with 5201 (the Forever fixture tables) yet its record lists a dropper,
  -- as QuestieDB lists Gammerita for 9330 Snapshot of Gammerita.
  [5201] = { name = "Fixture Camera" },
  [5202] = { name = "Fixture Snapshot", npcDrops = { 2101 } },
  [5205] = { name = "Fixture Print", npcDrops = { 2101 } },
  [5106] = { name = "Fixture Tusk", npcDrops = { 2103, 2101 }, vendors = { 2001 }, itemDrops = { 5004 } },
  -- 5107's table lists two mobs its record does not.
  [5107] = { name = "Fixture Plume", npcDrops = { 2101 } },
}

local OBJECTS = {
  [3001] = { name = "Fixture Chest", spawns = { [12] = { { 50, 50 } } } },
}

-- Drop tables (Source:drops shape, rate 0-1); 5002 has none, so npcDrops serves it.
local DROPS = {
  [5001] = { { npc = 2001, rate = 0.5 }, { npc = 2003, rate = 0.25 } },
  [5103] = { { npc = 2102, rate = 0.5 }, { npc = 2103, rate = 0.25 } },
  [5104] = { { npc = 2101, rate = 0.5 }, { npc = 2102, rate = 0.25 } },
  [5105] = { { npc = 2003, rate = 0.016923 } },
  [5106] = { { npc = 2103, rate = 0.5 } },
  [5107] = { { npc = 2101, rate = 0.5 }, { npc = 2102, rate = 0.25 }, { npc = 2103, rate = 0.25 } },
}

-- QuestXP rows {level, xp}; 1006 is in no other table.
local XP = {
  [1001] = { 18, 700 },
  [1005] = { 9, 250 },
  [1006] = { 13, 450 },
  [1014] = { 5, 100 },
  [1016] = { 5, 100 },
}

-- QuestieDB Enum.factionIDs shape: constant name -> faction id (invented subset).
local FACTIONS = {
  STORMWIND = 72, GELKIS_CLAN_CENTAUR = 92, MAGRAM_CLAN_CENTAUR = 93, THE_LEAGUE_OF_ARATHOR = 509,
  BRAWLGAR_ARENA_SEASON_1 = 1374,
}

local function record(pool, id)
  local row = pool[id]
  if not row then return nil end
  local out = { id = id }
  for k, v in pairs(row) do out[k] = v end
  return out
end

local Source = {
  info = { path = "spec/fixtures/catalog/questie_source.lua", tag = "v0.0.0", build = "fixture" },
}

function Source:quest(id) return record(QUESTS, id) end
function Source:npc(id) return record(NPCS, id) end
function Source:item(id) return record(ITEMS, id) end
function Source:object(id) return record(OBJECTS, id) end

function Source:xp(id)
  local e = XP[id]
  return e and { e[1], e[2] } or nil
end

function Source:drops(id)
  local d = DROPS[id]
  if not d then return nil end
  local out = {}
  for i, r in ipairs(d) do out[i] = { npc = r.npc, rate = r.rate } end
  return out
end

function Source:factions()
  local out = {}
  for k, v in pairs(FACTIONS) do out[k] = v end
  return out
end

function Source:item_ids()
  local ids = {}
  for id in pairs(ITEMS) do ids[#ids + 1] = id end
  table.sort(ids)
  return ids
end

return Source
