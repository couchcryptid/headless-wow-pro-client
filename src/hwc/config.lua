-- Harness configuration: defaults plus validation of the addon checkout path.
local Player = require("hwc.world.player")
local SKILL_LINES = require("hwc.world.skill_lines")
local home = require("hwc.questie.home")
local lfs = require("lfs")

local M = {}

-- The hwc repo root (the directory containing bin/hwc), derived from where this
-- module was loaded from, so catalog paths do not depend on the process cwd.
function M.repo_root()
  local src = debug.getinfo(1, "S").source:gsub("^@", "")
  local dir = src:match("^(.*)/src/hwc/config%.lua$") or "."
  if dir:sub(1, 1) ~= "/" then dir = lfs.currentdir() .. "/" .. dir end
  return (dir:gsub("/%.$", ""):gsub("/%./", "/"))
end

local function resolve(path)
  if path:sub(1, 1) == "/" then return path end
  return M.repo_root() .. "/" .. path
end

-- The active QuestieDB version dir, even when it is broken, so the catalog
-- can report "broken: <tag>"; nil with no store or no active tag. A tag
-- version_dir rejects is never turned into a path, so nil too.
function M.default_questie_dir()
  local root = home.root()
  local tag = home.active(root)
  if not tag then return nil end
  local ok, dir = pcall(home.version_dir, root, tag)
  return ok and dir or nil
end

-- The active Forever tables build dir, even when broken (doctor reports it);
-- nil with no store, no active build or a build string that is not a build.
function M.default_forever_dir()
  local fhome = require("hwc.forever.home")
  local root = home.root()
  local build = fhome.active(root)
  if not build then return nil end
  local ok, dir = pcall(fhome.dir, root, build)
  return ok and dir or nil
end

-- Catalog sources (design spec §6): QuestieDB and the hand-checked objective
-- counts. Both optional; relative paths resolve against the repo root.
local function catalog_config(c)
  c = c or {}
  return {
    questie_dir = c.questie_dir and resolve(c.questie_dir) or M.default_questie_dir(),
    forever_dir = c.forever_dir and resolve(c.forever_dir) or M.default_forever_dir(),
    counts = resolve(c.counts or "local/catalog/counts.json"),
  }
end

local function file_exists(path)
  local f = io.open(path, "r")
  if f then
    f:close()
    return true
  end
  return false
end

function M.load(tbl)
  tbl = tbl or {}
  -- No default: the CLI finds the WoW-Pro folder (hwc.source). Without one the
  -- config still serves world and catalog code; boot.run refuses it.
  local addon_path = tbl.addon_path
  if addon_path and not file_exists(addon_path .. "/WoWPro/WoWPro.toc") then
    error("hwc: addon path not found: " .. addon_path, 0)
  end
  local race = tbl.race or "Human"
  if not Player.RACES[race] then
    error("hwc: race not in scope: " .. tostring(race), 0)
  end
  local class = tbl.class or "WARRIOR"
  if not Player.can_play(race, class) then
    error("hwc: " .. race .. " can't be a " .. tostring(class) .. " in Forever", 0)
  end
  for _, p in ipairs(tbl.professions or {}) do
    if not SKILL_LINES[p.name] then
      error("hwc: unknown profession: " .. tostring(p.name), 0)
    end
  end
  local starting_level = tbl.starting_level
  if starting_level ~= nil then
    local cap = require("hwc.world.xp").CAP_LEVEL
    if type(starting_level) ~= "number" or starting_level % 1 ~= 0 or starting_level < 1 or starting_level > cap then
      error("hwc: starting level must be a whole number from 1 to " .. cap .. ": " .. tostring(starting_level), 0)
    end
  end
  local enable_dungeons = tbl.enable_dungeons
  if enable_dungeons ~= nil and type(enable_dungeons) ~= "boolean" then
    error("hwc: enable_dungeons must be true or false: " .. tostring(enable_dungeons), 0)
  end
  local rank = tbl.rank
  if rank ~= nil and rank ~= 1 and rank ~= 2 and rank ~= 3 then
    error("hwc: rank must be 1, 2 or 3: " .. tostring(rank), 0)
  end
  return {
    addon_path = addon_path,
    -- WoW-Pro's guide rank (hwc run --rank); nil keeps the addon's default of 2.
    rank = rank,
    -- true (hwc run --enable-dungeons) turns off WoW-Pro's Skip Dungeon Quests; nil keeps the addon's default.
    enable_dungeons = enable_dungeons or nil,
    -- nil: the default level 1, and the first included guide's startlevel may raise it (driver jump).
    starting_level = starting_level,
    flavor = "Forever",
    toc_version = 16001,
    race = race,
    class = class,
    faction = Player.RACES[race].faction,
    sex = tbl.sex or 2,
    seed = tbl.seed or 1,
    quest_log_size = 40,
    professions = tbl.professions or {},
    catalog = catalog_config(tbl.catalog),
  }
end

return M
