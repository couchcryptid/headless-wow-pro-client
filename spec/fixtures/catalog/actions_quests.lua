-- The driver specs' invented quests (spec/helpers/driver_fixtures.lua), as QuestieDB rows
-- on top of questie_source.lua. Each objective's count is in the quest's objectivesText,
-- the way real QuestieDB quests carry it ("8 pieces of Tough Wolf Meat").
local QUESTS, XP = {}, {}

QUESTS[179] = { name = "Fixture Outfitters", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5001, "Fixture Pelt" } } }, objectivesText = { "Get 2 Fixture Pelt." } }
XP[179] = { 1, 80 }
QUESTS[180] = { name = "Fixture Outfitters Alt", questLevel = 1, requiredLevel = 1 }
XP[180] = { 1, 80 }
QUESTS[92001] = { name = "Fixture Human Only", questLevel = 1, requiredLevel = 1, requiredRaces = 1 }
XP[92001] = { 1, 50 }
QUESTS[92002] = { name = "Fixture Level Three", questLevel = 3, requiredLevel = 3 }
XP[92002] = { 3, 50 }
QUESTS[92003] = { name = "Fixture Two Kills", questLevel = 1, requiredLevel = 1, objectives = { { { 2001, "Fixture Giver" }, { 2002, "Fixture Taker" } } }, objectivesText = { "Get 2 Fixture Giver, 6 Fixture Taker." } }
XP[92003] = { 1, 50 }
QUESTS[92004] = { name = "Fixture Big Reward", questLevel = 1, requiredLevel = 1 }
XP[92004] = { 1, 2000 }
QUESTS[92005] = { name = "Fixture Errand", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, nil, nil, nil, { { 0, "Do it" } } } }
XP[92005] = { 1, 50 }
QUESTS[92006] = { name = "Fixture Mage Only", questLevel = 1, requiredLevel = 1, requiredClasses = 128 }
XP[92006] = { 1, 50 }
QUESTS[92007] = { name = "Fixture Needs Prior", questLevel = 1, requiredLevel = 1, preQuestSingle = { 92004 } }
XP[92007] = { 1, 50 }
QUESTS[92008] = { name = "Fixture Pack Run", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5002, "Fixture Fang" } } }, objectivesText = { "Get 8 Fixture Fang." } }
XP[92008] = { 1, 50 }
QUESTS[92009] = { name = "Fixture Human Level Three", questLevel = 3, requiredLevel = 3, requiredRaces = 1 }
XP[92009] = { 3, 50 }
QUESTS[92010] = { name = "Fixture Ribs And Malt", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5010, "Fixture Rib" }, { 5011, "Fixture Malt" } } }, objectivesText = { "Get 6 Fixture Rib, 1 Fixture Malt." } }
XP[92010] = { 1, 50 }
QUESTS[92011] = { name = "Fixture Find The Body", questLevel = 1, requiredLevel = 1, objectives = { { { 2003, "Fixture Body" } } }, objectivesText = { "Get 1 Fixture Body." } }
XP[92011] = { 1, 50 }
QUESTS[98319] = { name = "Secure the Mountain", questLevel = 1, requiredLevel = 1, objectives = { { { 278166, "Mountaineer Cornelius' body located" } } }, objectivesText = { "Get 1 Mountaineer Cornelius' body located." } }
XP[98319] = { 1, 50 }

QUESTS[92101] = { name = "Fixture Saving", questLevel = 1, requiredLevel = 1, objectives = { { { 2101, "Fixture Raider" }, { 2102, "Fixture Shadowmancer" }, { 2103, "Fixture Neophyte" } } }, objectivesText = { "Get 8 Fixture Raider, 8 Fixture Shadowmancer, 8 Fixture Neophyte." } }
XP[92101] = { 1, 50 }
QUESTS[92102] = { name = "Fixture Trinkets", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5101, "Fixture Charm" } } }, objectivesText = { "Get 25 Fixture Charm." } }
XP[92102] = { 1, 50 }
QUESTS[92103] = { name = "Fixture Biting", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5102, "Fixture Bone" } } }, objectivesText = { "Get 20 Fixture Bone." } }
XP[92103] = { 1, 50 }
QUESTS[92104] = { name = "Fixture Sigils", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5103, "Fixture Sigil" } } }, objectivesText = { "Get 4 Fixture Sigil." } }
XP[92104] = { 1, 50 }
QUESTS[92105] = { name = "Fixture Parley", questLevel = 1, requiredLevel = 1, objectives = { { { 2104, "Fixture Envoy" } } }, objectivesText = { "Get 1 Fixture Envoy." } }
XP[92105] = { 1, 50 }
QUESTS[92106] = { name = "Fixture More Charms", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5101, "Fixture Charm" } } }, objectivesText = { "Get 30 Fixture Charm." } }
XP[92106] = { 1, 50 }
-- Objectives QuestieDB marks as no kill: Shadowmancers tamed (icon 17 interact), Charms
-- given by talking (icon 5 talk).
QUESTS[92107] = { name = "Fixture Taming", questLevel = 1, requiredLevel = 1, objectives = { { { 2102, "Fixture Shadowmancer", 17 } } }, objectivesText = { "Get 8 Fixture Shadowmancer." } }
XP[92107] = { 1, 50 }
QUESTS[92108] = { name = "Fixture Charm Talk", questLevel = 1, requiredLevel = 1, objectives = { nil, nil, { { 5101, "Fixture Charm", 5 } } }, objectivesText = { "Get 5 Fixture Charm." } }
XP[92108] = { 1, 50 }
-- An objective item made by using the item the quest hands over (5201 makes 5202 in the
-- Forever fixture tables); its record still lists Raiders as droppers.
QUESTS[92109] = { name = "Fixture Snapper Run", questLevel = 1, requiredLevel = 1, sourceItemId = 5201, objectives = { nil, nil, { { 5202, "Fixture Snapshot" } } }, objectivesText = { "Get 1 Fixture Snapshot." } }
XP[92109] = { 1, 50 }

return { quests = QUESTS, xp = XP }
