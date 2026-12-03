-- hwc run (design §4.3): play one character along the guide chain, then write
-- its findings and run log (run_output.lua). Progress goes to stderr through
-- ui; the summary (summary.lua) and the wrote line go to stdout.
local Player = require("hwc.world.player")
local professions = require("hwc.world.professions")

local function races()
  local out = {}
  for name in pairs(Player.RACES) do out[#out + 1] = name end
  table.sort(out)
  return out
end

-- Every class token any race can play, sorted.
local function classes()
  local seen, out = {}, {}
  for _, r in pairs(Player.RACES) do
    for _, c in ipairs(r.classes) do
      if not seen[c] then seen[c] = true; out[#out + 1] = c end
    end
  end
  table.sort(out)
  return out
end

-- The date names the output files: anything but YYYY-MM-DD (e.g. ../x) would
-- change the write path.
local function valid_date(v)
  if v:match("^%d%d%d%d%-%d%d%-%d%d$") then return v end
  return nil, "--date needs YYYY-MM-DD"
end

-- A whole level from 1 to the cap. The number goes into the config and the file names.
local function valid_level(v)
  local cap = require("hwc.world.xp").CAP_LEVEL
  local n = v:match("^%d+$") and tonumber(v)
  if n and n >= 1 and n <= cap then return n end
  return nil, "--starting-level needs a whole number from 1 to " .. cap
end

-- WoW-Pro's default guide rank (WoWPro.lua:345): what a run plays without --rank.
local DEFAULT_RANK = 2

-- Exactly 1, 2 or 3: "03" or "3.0" is a typo, not a rank.
local function valid_rank(v)
  if v:match("^[123]$") then return tonumber(v) end
  return nil, "--rank needs 1, 2 or 3"
end

-- --out "" or --relative-to "" would quietly mean the current directory.
local function non_empty(name)
  return function(v)
    if v == "" then return nil, "--" .. name .. " needs a value" end
    return v
  end
end

local decl = {
  name = "run",
  summary = "Play one character along the guide chain; write findings and its run log",
  usage = "--race RACE --class CLASS [--professions LIST] [--starting-level N] [--rank N] [--enable-dungeons] [options]",
  description = "Play one character along the guide chain; write findings and its run log.\n"
    .. "Run it from a WoW-Pro folder (the one holding WoWPro/WoWPro.toc) or below it.",
  needs_folder = true,
  -- Options an older hwc took: an unknown-option error names the replacement.
  renamed = { variant = "--professions", races = "--race" },
  options = {
    { name = "race", metavar = "RACE", required = true, choices = races, help = "Player race.",
      see = "hwc list races" },
    { name = "class", metavar = "CLASS", required = true, choices = classes, help = "Player class.",
      see = "hwc list classes RACE" },
    { name = "professions", metavar = "LIST", validate = professions.parse, default_text = "none",
      help = "What the character knows from the start, e.g. herbalism,skinning.", see = "hwc list professions" },
    { name = "starting-level", metavar = "N", validate = valid_level, default_text = "1",
      help = "Level the character starts at, 1 to 60." },
    { name = "rank", metavar = "N", validate = valid_rank, default_text = tostring(DEFAULT_RANK),
      help = "WoW-Pro guide rank, 1 to 3: which optional (RANK) steps the guide shows." },
    { name = "enable-dungeons", flag = true,
      help = "Take the guide's dungeon quests (turns off WoW-Pro's Skip Dungeon Quests)." },
    { name = "include", metavar = "PATTERN", filter = true, help = "Play this one guide file (a glob matching one); repeatable, played in order." },
    { name = "exclude", metavar = "PATTERN", filter = true, help = "Jump over the guide files this glob matches." },
    { name = "date", metavar = "D", validate = valid_date, default_text = "today", help = "Findings date, YYYY-MM-DD." },
    { name = "out", metavar = "DIR", validate = non_empty("out"), default_text = "~/.hwc/findings", help = "Findings directory." },
    { name = "relative-to", metavar = "DIR", validate = non_empty("relative-to"), default_text = "current directory",
      help = "Every path in the output is written relative to DIR." },
  },
  notes = {
    "--starting-level sets the level the character enters its first guide with. Without it,\n"
      .. "a run whose filters skip the start guide is raised to the first included guide's start level.",
    "--rank sets WoW-Pro's guide rank for the character, the setting a player changes with the\n"
      .. "rank slider; the addon hides each |RANK| step above it (a negative RANK shows at that rank only).\n"
      .. "A rank other than "
      .. DEFAULT_RANK .. " adds -R<N> to the file names.",
    "--enable-dungeons turns off WoW-Pro's Skip Dungeon Quests option (saved as EnableDungeons, where\n"
      .. "true means skip). hwc plays the dungeon steps like any other: no dungeon run, no instance XP.",
    "--professions takes at most two primary professions. Cooking can't be named:\n"
      .. "every character learns it from the guide (Camping 101: Cooking).",
    'See README "Choosing guides" for the filter rules.',
    "Example: hwc run --race Dwarf --class WARRIOR --professions herbalism,skinning",
  },
  check = function(opts)
    if not Player.can_play(opts.race, opts.class) then
      return string.format("%s can't be a %s in Forever; %s classes: %s", opts.race, opts.class, opts.race,
        table.concat(Player.classes_for(opts.race), ", "))
    end
  end,
}

local function strip(msg) return (tostring(msg):gsub("^hwc: ", "")) end

-- The one guide an --include names (design 2026-12-02-include-guide-list):
-- its pattern must match exactly one guide file, and that file must register
-- exactly one guide the character's faction can load (its own, Neutral, or none
-- given). Returns the gid, or nil and a usage message.
local function one_guide(opts, include, guides, files)
  local match = require("hwc.filters").compile(include.pattern)
  local matched = {}
  for _, rel in ipairs(files) do
    if match(rel) then matched[#matched + 1] = rel end
  end
  if #matched == 0 then return nil, '--include "' .. include.raw .. '" matches no guide' end
  if #matched > 1 then
    return nil, string.format('--include "%s" matches %d guide files: %s; name one file', include.raw, #matched,
      table.concat(matched, ", "))
  end
  local guide_source = require("hwc.driver.guide_source")
  local faction = Player.RACES[opts.race].faction
  local mine, seen, other = {}, {}, nil
  for _, g in ipairs(guides) do
    if g.rel == matched[1] then
      if guide_source.loads_for(g.faction, faction) then
        if not seen[g.gid] then seen[g.gid] = true; mine[#mine + 1] = g.gid end
      else
        other = g.faction
      end
    end
  end
  if #mine == 0 then
    return nil, string.format('--include "%s" is a %s guide; a %s is %s', include.raw, other, opts.race, faction)
  end
  if #mine > 1 then
    return nil, string.format('--include "%s" registers several guides (%s); hwc plays one', include.raw,
      table.concat(mine, ", "))
  end
  return mine[1]
end

-- Resolves opts.filters against the WoW-Pro folder and selects the guides they
-- keep. At most one --exclude. With --include the run plays the guides they
-- name, one each (one_guide), in the order given; with only an --exclude it
-- walks the race's chain and jumps over what the exclude matches. Returns nil
-- when no filter is given, the selection { filters, guides (the TOC's), and
-- either order ({ gid... } from the --include flags) or included ({ [gid] =
-- true }, an --exclude alone) }, or false and a usage message. Raises (exit 1) when the Leveling TOC
-- cannot be read.
local function select_guides(opts, root, start)
  if #opts.filters == 0 then return nil end
  local filters = require("hwc.filters")
  local excludes = 0
  for _, f in ipairs(opts.filters) do
    if f.kind == "exclude" then excludes = excludes + 1 end
  end
  if excludes > 1 then return false, "--exclude can be given once" end
  local list, includes = {}, {}
  for i, f in ipairs(opts.filters) do
    local pattern, rerr = filters.resolve(f.raw, root, start)
    if not pattern then return false, strip(rerr) end
    f.pattern = pattern
    list[i] = { kind = f.kind, pattern = pattern, raw = f.raw }
    if f.kind == "include" then includes[#includes + 1] = list[i] end
  end
  local guides = require("hwc.driver.guide_source").toc_guides(root)
  local files, seen = {}, {}
  for _, g in ipairs(guides) do
    if not seen[g.rel] then seen[g.rel] = true; files[#files + 1] = g.rel end
  end
  if #includes > 0 then
    local order, listed = {}, {}
    for _, include in ipairs(includes) do
      local gid, gerr = one_guide(opts, include, guides, files)
      if not gid then return false, gerr end
      if listed[gid] then
        return false, string.format('--include "%s" names %s again; list each guide once', include.raw, gid)
      end
      listed[gid] = true
      order[#order + 1] = gid
    end
    return { filters = opts.filters, guides = guides, order = order }
  end
  local set = filters.select(files, list)
  local included, any = {}, false
  for _, g in ipairs(guides) do
    if set[g.rel] then included[g.gid] = true; any = true end
  end
  if not any then return false, "no guide left after filters" end
  return { filters = opts.filters, guides = guides, included = included }
end

local function clock_text(seconds)
  seconds = math.max(0, math.floor(seconds))
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function guide_name(file) return (tostring(file):match("([^/]+)$") or ""):gsub("%.lua$", "") end

-- Turns driver progress events into ui:progress lines and jump details, and
-- keeps each guide's start time for the verbose timings. Off a terminal the
-- line leaves out level and time, so it changes (and prints) once per guide.
local function new_progress(ui, label, clock, level)
  local p = { started = clock(), level = level or Player.START_LEVEL, guides = {} }
  local function line(now)
    local g = p.guides[#p.guides]
    if not g then return end
    local text = string.format("%s · %s (guide %d)", label, g.name, g.index)
    if ui.tty then
      text = text .. string.format(" · level %d · %s", p.level, clock_text(now - p.started))
    end
    ui:progress(text)
  end
  function p.event(e)
    local now = clock()
    if e.kind == "guide" then
      p.guides[#p.guides + 1] = { name = guide_name(e.file), index = e.index, started = now }
    elseif e.kind == "level" then
      p.level = e.level
    elseif e.kind == "jump" then
      ui:detail("jumped over " .. table.concat(e.passed or {}, ", ") .. " (excluded)"
        .. (e.to == nil and "; no included guide follows" or ""))
      return
    end
    line(now)
  end
  -- The run's wall time, then each guide's: the time until the next guide opened.
  function p.timings()
    local now = clock()
    local out = { "wall time: " .. clock_text(now - p.started) .. " total" }
    for i, g in ipairs(p.guides) do
      local finished = p.guides[i + 1] and p.guides[i + 1].started or now
      out[#out + 1] = string.format("wall time: %s %s (guide %d)", clock_text(finished - g.started), g.name, g.index)
    end
    return out
  end
  return p
end

-- Plays the character and writes its findings. Returns the exit status, or nil
-- and a usage message.
local function play(ctx)
  local opts, ui = ctx.opts, ctx.ui
  local config = require("hwc.config")
  local text = require("hwc.findings.text")
  local selection, serr = select_guides(opts, ctx.root, ctx.start)
  if selection == false then return nil, serr end
  local list = opts.professions or {}
  -- Read before anything is played or written: a missing template must not leave
  -- a .json (or run log) with no .html beside it.
  local template = require("hwc.findings.html").template()
  local cfg = config.load({
    addon_path = ctx.root, race = opts.race, class = opts.class,
    professions = professions.skills(list), starting_level = opts["starting-level"],
    enable_dungeons = opts["enable-dungeons"], rank = opts.rank,
    -- Resolved once, so the run reads one QuestieDB version throughout.
    catalog = { questie_dir = config.default_questie_dir() },
  })
  -- boot.run's "no QuestieDB installed" goes through ui, so -q silences it.
  cfg.warn = function(msg) ui:warn(msg) end
  ui:detail("catalog questie: " .. tostring(cfg.catalog.questie_dir or "none"))
  ui:detail("catalog counts: " .. tostring(cfg.catalog.counts))
  local label = text.character(string.format("%s %s %s", opts.race, opts.class, professions.token(list)))
  local progress = new_progress(ui, label, ctx.env.clock, opts["starting-level"])
  local log = require("hwc.driver.run").character(cfg, {
    included = selection and selection.included, order = selection and selection.order,
    on_progress = progress.event,
  })
  -- An --include run clicks its guides, so playing none is a finding (load-guide-failed), not a usage error.
  if selection and not selection.order and #(log.guides or {}) == 0 then
    ui:done()
    return nil, label .. " reaches no included guide"
  end
  local name = opts.race .. "-" .. opts.class .. (professions.stem(list) and ("-" .. professions.stem(list)) or "")
  -- Level 1 is the default, so its runs keep the plain names.
  local level = opts["starting-level"]
  if level and level ~= Player.START_LEVEL then name = name .. "-L" .. level end
  -- Likewise the default rank.
  if opts.rank and opts.rank ~= DEFAULT_RANK then name = name .. "-R" .. opts.rank end
  local stem, rep = require("hwc.cli.run_output").write({
    log = log, scope = selection and (name .. "-filtered") or name, file_name = name,
    date = opts.date or os.date("%Y-%m-%d"), outdir = opts.out or (ctx.env.home .. "/.hwc/findings"),
    start = ctx.start, relative_to = opts["relative-to"], template = template, selection = selection,
  })
  ui:done()
  for _, w in ipairs(rep.header.warnings or {}) do ui:warn(w) end
  for _, t in ipairs(progress.timings()) do ui:detail(t) end
  if ui.level ~= "quiet" then
    local lines = require("hwc.cli.summary").lines(rep)
    if #lines > 0 then ui:result(table.concat(lines, "\n") .. "\n") end
  end
  ui:result(require("hwc.cli").wrote_line(stem))
  return 0
end

function decl.run(ctx)
  local usage_error = require("hwc.cli.commands").usage_error
  -- --out defaults under $HOME: without one, say so rather than fail on a nil path.
  if not ctx.opts.out and not (ctx.env.home and ctx.env.home ~= "") then
    return usage_error(ctx.ui, "HOME is not set; pass --out DIR", "run")
  end
  local ok, code, uerr = pcall(play, ctx)
  -- A progress line must not stay on the terminal under an error.
  ctx.ui:done()
  if not ok then error(code, 0) end
  if code == nil then return usage_error(ctx.ui, uerr, "run") end
  return code
end

return decl
