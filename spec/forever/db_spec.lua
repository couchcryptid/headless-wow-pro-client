local db = require("hwc.forever.db")
local catalog = require("hwc.catalog")

local FIX = "spec/fixtures/forever/installed"

local function near(expected, actual) assert.is_true(math.abs(expected - actual) < 0.001, actual) end

describe("forever db", function()
  local d = assert(db.open(FIX))

  it("reports the installed build", function()
    assert.are.equal("1.60.1.70959", d.build)
  end)

  it("returns nil, 'none installed' for a missing dir", function()
    assert.same({ nil, "none installed" }, { db.open("spec/fixtures/forever/nope") })
    assert.same({ nil, "none installed" }, { db.open(nil) })
  end)

  it("derives a node's map, zone and position from the region holding it", function()
    local n = d:node("Thelsamar, Loch Modan")
    assert.are.equal(8, n.id)
    assert.are.equal(1432, n.map_id)
    assert.are.equal("Loch Modan", n.zone)
    assert.are.equal(1415, n.continent)
    assert.are.equal(1, n.faction_bits)
    near(0.3394, n.x)
    near(0.5079, n.y)
  end)

  it("prefers the zone over the continent when both hold a node", function()
    assert.are.equal(1413, d:node("Crossroads, The Barrens").map_id)
    assert.is_nil(d:node("Nowhere"))
  end)

  it("lists a continent's nodes in ID order, by faction", function()
    local names = {}
    for _, n in ipairs(d:taxi_nodes(1415, "Alliance")) do names[#names + 1] = n.name end
    assert.same({ "Stormwind, Elwynn", "Ironforge, Dun Morogh", "Thelsamar, Loch Modan" }, names)
    local horde = d:taxi_nodes(1415, "Horde")
    assert.are.equal(1, #horde)
    assert.are.equal("Undercity, Tirisfal", horde[1].name)
    assert.has_error(function() d:taxi_nodes(1415, "Elf") end)
  end)

  it("walks UiMap parents to the continent", function()
    assert.are.equal(1415, d:continent_of(1453))
    assert.are.equal(1415, d:continent_of(1415))
    assert.are.equal(1414, d:continent_of(1413))
    assert.is_nil(d:continent_of(947))
    assert.is_nil(d:continent_of(99999))
  end)

  it("names a map's zone from AreaTable, else the UiMap name", function()
    assert.are.equal("Loch Modan", d:zone_of_map(1432))
    assert.are.equal("Eastern Kingdoms", d:zone_of_map(1415))
    assert.is_nil(d:zone_of_map(99999))
  end)

  it("maps an area to its UI map", function()
    assert.are.equal(1432, d:ui_map_of_area(38))
    assert.is_nil(d:ui_map_of_area(144))
  end)

  it("knows area names exactly", function()
    assert.is_false(d:is_area_name("Stormwind"))
    assert.is_false(d:is_area_name("stormwind city"))
    assert.is_true(d:is_area_name("Stormwind City"))
    assert.is_true(d:is_area_name("Trade District"))
    assert.is_true(d:is_area_name("Loch Modan"))
  end)
end)

-- TomTom stub design (2026-11-23): arrival distance in yards needs each map's size.
describe("forever db map_yards", function()
  local d = assert(db.open(FIX))
  -- The installed JSON keeps no UiMin/UiMax, so a region is taken as the whole map, as the
  -- node placement does; the largest region assigned to the map wins.
  it("sizes a map from its largest UiMapAssignment region", function()
    local row
    for line in io.lines("spec/fixtures/forever/UiMapAssignment.csv") do
      local f = {}
      for v in line:gmatch("[^,]+") do f[#f + 1] = v end
      if f[12] == "1426" then row = f break end
    end
    assert.is_truthy(row, "fixture has no 1426 row")
    local n = function(i) return tonumber(row[i]) end
    local w, h = d:map_yards(1426)
    assert.near(math.abs(n(9) - n(6)), w, 1e-6)
    assert.near(math.abs(n(8) - n(5)), h, 1e-6)
    assert.is_true(w > 0 and h > 0)
  end)
  it("is nil for a map with no region", function()
    assert.is_nil(d:map_yards(999999))
  end)
end)

-- The item-spell tables: an item's effect casts a spell whose effect creates an item.
describe("forever db created_by", function()
  local d = assert(db.open(FIX))

  it("lists the items whose spell creates an item", function()
    assert.same({ 5201 }, d:created_by(5202))
  end)

  it("lists several creators in id order", function()
    assert.same({ 5206, 5207 }, d:created_by(5205))
  end)

  it("is empty for an item nothing creates", function()
    assert.same({}, d:created_by(5103))
    assert.same({}, d:created_by(5201))
  end)
end)

-- A build installed before the item-spell tables were added has none of their files.
local ITEM_SPELL = { ItemXItemEffect = true, ItemEffect = true, SpellEffect = true }

local function copy_without_item_spells()
  local lfs = require("lfs")
  local dir = os.tmpname()
  os.remove(dir)
  assert(lfs.mkdir(dir))
  for name in lfs.dir(FIX) do
    local base = name:match("^(.-)%.json$")
    if lfs.attributes(FIX .. "/" .. name, "mode") == "file" and not ITEM_SPELL[base] then
      local src = assert(io.open(FIX .. "/" .. name, "rb"))
      local dst = assert(io.open(dir .. "/" .. name, "wb"))
      dst:write(src:read("*a"))
      src:close()
      dst:close()
    end
  end
  return dir
end

describe("forever db without the item-spell tables", function()
  local dir
  before_each(function() dir = copy_without_item_spells() end)
  after_each(function() os.execute("rm -rf '" .. dir .. "'") end)

  it("still opens and answers the other queries", function()
    local d = assert(db.open(dir))
    assert.are.equal("1.60.1.70959", d.build)
    assert.are.equal(1432, d:node("Thelsamar, Loch Modan").map_id)
    assert.are.equal(1415, d:continent_of(1453))
    assert.is_true(d:is_area_name("Loch Modan"))
    assert.same({}, d:created_by(5202))
  end)

  it("names the missing tables", function()
    assert.same({ "ItemXItemEffect", "ItemEffect", "SpellEffect" }, assert(db.open(dir)).missing)
    assert.same({}, assert(db.open(FIX)).missing)
  end)

  it("gives the catalog's forever source a note to run hwc update", function()
    local cat = catalog.load({ catalog = { questie_source = dofile("spec/fixtures/catalog/questie_source.lua"),
      forever_dir = dir }, class = "WARRIOR", faction = "Alliance" })
    assert.is_true(cat.sources.forever.present)
    assert.are.equal("item-spell tables missing: run hwc update", cat.sources.forever.note)
    local full = catalog.load({ catalog = { questie_source = dofile("spec/fixtures/catalog/questie_source.lua"),
      forever_dir = FIX }, class = "WARRIOR", faction = "Alliance" })
    assert.is_nil(full.sources.forever.note)
  end)
end)

describe("forever db with a broken table file", function()
  local dir
  before_each(function() dir = copy_without_item_spells() end)
  after_each(function() os.execute("rm -rf '" .. dir .. "'") end)

  local function write(name, text)
    local f = assert(io.open(dir .. "/" .. name .. ".json", "wb"))
    f:write(text)
    f:close()
  end

  it("treats an item-spell table that is not table JSON as missing", function()
    local lfs = require("lfs")
    for name in pairs(ITEM_SPELL) do
      local src = assert(io.open(FIX .. "/" .. name .. ".json", "rb"))
      write(name, src:read("*a"))
      src:close()
    end
    assert(lfs.attributes(dir .. "/SpellEffect.json", "mode"))
    write("SpellEffect", "{ not json")
    local d = assert(db.open(dir))
    assert.same({ "SpellEffect" }, d.missing)
    assert.same({}, d:created_by(5202))
    local cat = catalog.load({ catalog = { questie_source = dofile("spec/fixtures/catalog/questie_source.lua"),
      forever_dir = dir }, class = "WARRIOR", faction = "Alliance" })
    assert.are.equal("item-spell tables missing: run hwc update", cat.sources.forever.note)
  end)

  it("still fails the open for one of the original tables", function()
    write("AreaTable", "{ not json")
    local d, err = db.open(dir)
    assert.is_nil(d)
    assert.matches("AreaTable.json is not valid JSON", err, 1, true)
  end)
end)

describe("catalog forever", function()
  local function cfg(over)
    local c = { questie_source = dofile("spec/fixtures/catalog/questie_source.lua") }
    for k, v in pairs(over or {}) do c[k] = v end
    return { catalog = c, class = "WARRIOR", faction = "Alliance" }
  end

  it("opens the DB from forever_dir and records the source", function()
    local cat = catalog.load(cfg { forever_dir = FIX })
    assert.is_true(cat.sources.forever.present)
    assert.are.equal("1.60.1.70959", cat.sources.forever.build)
    assert.are.equal(FIX, cat.sources.forever.path)
    local map_id, x, y = cat:npc_position(1572)
    assert.are.equal(1432, map_id)
    near(0.3394, x)
    near(0.5095, y)
  end)

  it("records an absent DB and gives no position", function()
    local cat = catalog.load(cfg { forever_dir = "spec/fixtures/forever/nope" })
    assert.is_false(cat.sources.forever.present)
    assert.is_nil(cat.forever)
    assert.is_nil(cat:npc_position(1572))
  end)

  it("gives no position for an npc without spawns or without QuestieDB", function()
    local cat = catalog.load(cfg { forever_dir = FIX })
    assert.is_nil(cat:npc_position(2002))
    local no_questie = catalog.load(cfg { forever_dir = FIX, questie_source = false })
    no_questie.questie = nil
    assert.is_nil(no_questie:npc_position(1572))
  end)

  it("accepts a ready DB for specs", function()
    local cat = catalog.load(cfg { forever_db = assert(db.open(FIX)) })
    assert.is_true(cat.sources.forever.present)
    assert.is_not_nil(cat.forever)
  end)
end)
