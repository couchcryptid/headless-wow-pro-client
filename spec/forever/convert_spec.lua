local convert = require("hwc.forever.convert")

local function fixture(name)
  local f = assert(io.open("spec/fixtures/forever/" .. name .. ".csv", "rb"))
  local text = f:read("*a")
  f:close()
  return text
end

local function col(t, name)
  for i, c in ipairs(t.columns) do
    if c == name then return i end
  end
end

describe("forever.convert", function()
  it("lists the eight tables in order", function()
    local names = {}
    for _, t in ipairs(convert.TABLES) do names[#names + 1] = t.name end
    assert.same({ "TaxiNodes", "UiMap", "UiMapAssignment", "AreaTable", "WMOAreaTable",
      "ItemXItemEffect", "ItemEffect", "SpellEffect" }, names)
  end)

  it("keeps the item-spell tables' read columns", function()
    assert.same({ "ItemEffectID", "ItemID" }, convert.table("ItemXItemEffect", fixture("ItemXItemEffect")).columns)
    assert.same({ "ID", "SpellID" }, convert.table("ItemEffect", fixture("ItemEffect")).columns)
    local t = convert.table("SpellEffect", fixture("SpellEffect"))
    assert.same({ "SpellID", "Effect", "EffectItemType" }, t.columns)
  end)

  -- Effect 24 is "create item"; the fixture also has an aura row, a create row with no
  -- item and a non-create row naming an item, all dropped.
  it("keeps only SpellEffect rows that create an item", function()
    local t = convert.table("SpellEffect", fixture("SpellEffect"))
    assert.same({ { 9001, 24, 5202 }, { 9004, 24, 5205 } }, t.rows)
  end)

  -- The filter reads the raw cells, so a row it drops is never typed. A kept create-item
  -- row with no item cannot be typed: that still fails the conversion.
  it("converts a dropped SpellEffect row with an empty item", function()
    local t = convert.table("SpellEffect", "SpellID,Effect,EffectItemType\n9001,24,5202\n9002,6,\n")
    assert.same({ { 9001, 24, 5202 } }, t.rows)
  end)

  it("errors on a create-item SpellEffect row with an empty item", function()
    local ok, err = pcall(convert.table, "SpellEffect", "SpellID,Effect,EffectItemType\n9002,24,\n")
    assert.is_false(ok)
    assert.matches("SpellEffect: row 1: EffectItemType is not a number", err, 1, true)
  end)

  it("keeps only the kept TaxiNodes columns, numeric except the name", function()
    local t = convert.table("TaxiNodes", fixture("TaxiNodes"))
    assert.same({ "ID", "Name_lang", "ContinentID", "Flags", "Pos_0", "Pos_1" }, t.columns)
    local stormwind
    for _, row in ipairs(t.rows) do
      if row[col(t, "Name_lang")] == "Stormwind, Elwynn" then stormwind = row end
    end
    assert.is_table(stormwind)
    assert.same(6, #stormwind)
    for _, c in ipairs({ "ID", "ContinentID", "Flags", "Pos_0", "Pos_1" }) do
      assert.is_number(stormwind[col(t, c)], c)
    end
    assert.same(2, stormwind[col(t, "ID")])
    assert.is_true(stormwind[col(t, "Pos_0")] < -8800)
  end)

  it("converts every table with its kept columns", function()
    for _, spec in ipairs(convert.TABLES) do
      local t = convert.table(spec.name, fixture(spec.name))
      assert.same(spec.keep, t.columns)
      assert.is_true(#t.rows > 0, spec.name)
      for _, row in ipairs(t.rows) do assert.same(#spec.keep, #row) end
    end
  end)

  it("errors on a CSV missing Pos_1", function()
    local text = fixture("TaxiNodes"):gsub("Pos_1", "Pos_9", 1)
    local ok, err = pcall(convert.table, "TaxiNodes", text)
    assert.is_false(ok)
    assert.same("hwc: forever: TaxiNodes: missing column Pos_1", err)
  end)

  it("errors on an unknown table", function()
    local ok, err = pcall(convert.table, "Nope", "a\n1\n")
    assert.is_false(ok)
    assert.same("hwc: forever: unknown table Nope", err)
  end)
end)
