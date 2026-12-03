# Shared kill credit design

Date: 2026-12-03. Size: a project (it changes the XP of every run).

## Intent

In game, one kill progresses every quest in the log that wants that mob or its
drops. hwc counts each quest objective's kills on its own, so quests that share
mobs are paid for the same kills more than once. The simulated character ends
up with more XP than a player would have, which hides level findings.

Found in `40_44_Riverglades`, Sunnyglade (guide lines 180–196):

| Step | Quest | Kills hwc credits today |
|---|---|---|
| C Saving Sunnyglade (180, `S`) | 94877 | 8 Twilight Raider + 8 Shadowmancer + 8 Neophyte = 24 |
| C Curious Trinkets (181, `S`) | 94881 | 75 Shadowmancer, for 25 Twilight Charms |
| C Biting the Hand (192, `S`) | 94961 | 60 Shadowmancer, for 20 Twilight Finger Bones |

159 kills, about 35,600 XP. A player who holds all three quests needs 83
(75 Shadowmancer/Neophyte kills cover the charms, those two kill objectives
and the bones; the 8 Raiders are extra): about 17,000 XP less, a fifth of
level 40.

## Today

- `perform_objectives` (`driver/actions.lua`) works one step's quest. For each
  objective it calls `credit_objective` → `credit_kills` →
  `kills.objective_kills` (`world/kills.lua`), a pure function of one
  objective, then `kills.credit` pays the XP. Nothing records which mobs died.
- An item objective's kills are `kills.for_drop(rate, count)` on its best
  dropper, or `count * 3` when QuestieDB has no rate (`item_kills`). The
  Sunnyglade items have droppers but no rates.
- `credit_loot_kills` does the same for a questless `C`/`K` step's `L` tag.
- The driver plays each shown sticky `C`/`K` row once, as soon as it shows
  (`Driver:sticky_row`, `driver/run.lua`). So lines 180 and 181 are finished
  before Biting the Hand is accepted at line 191. Their `US` lines are 195–196.

## Goals

1. **The game's rule.** Every kill hwc credits to a known mob also progresses
   every other quest in the log that wants it: a kill objective for that mob,
   or an item objective whose item that mob drops. No extra XP is paid for the
   shared progress. This holds whether or not the guide is on that quest's step.
2. **Open sticky rows share with quests accepted later.** The kills a sticky
   row makes stay on record until its `US` line. A quest accepted before that
   line is credited from them at the accept.
3. Sunnyglade costs 83 kills on a Riverglades-only run.
4. The run log says how many kills each step made and what they shared, so the
   numbers above can be read from it.
5. **Hand-checked drop rates.** The counts file can give an item's drop rate
   and stack size per mob, so a Forever item QuestieDB has no rate for stops
   using the 1-in-3 guess. (Added 2026-12-03 at Brendan's direction.)

## Non-goals

- No change to when sticky rows are played.
- No sharing between quests that were never in the log together outside an
  open sticky row's `S` … `US` span. A guide that orders an accept after the
  grind, with no sticky, still pays twice; a player would too.
- No new choice of which mob a drop objective kills. `item_kills` keeps its
  rule (ordinary mob first, then highest rate, then first listed).
- No sharing for level grinds (`kills.grind_to*`): they kill generic mobs.
- No report (HTML or text) change beyond what the run log carries.
- Progressive loot (a drop rate that rises with quest progress) is not
  modelled.
- No change to the 90% rule for rated drops.
- No kills for a quest-starting drop (`l Field Marshal's Log|AVAILABLE|…`).

## Anti-goals

- Kills must never be shared with a quest that was not in the log when they
  were made, except through goal 2. That would hide a guide that really does
  put an accept after its grind.
- A talk-to NPC (the `talk_to` heuristic in `kills.lua`) is never progressed
  by a shared kill.

## Approaches

Three ways to handle the sticky timing were considered, on top of goal 1:

1. **Remember an open sticky row's kills until its `US` line** (chosen). The
   order of the loop in `run.lua` is untouched; it gains two hooks. Sunnyglade: 83. XP still lands at the `S`
   line, as it does today.
2. **Play sticky rows at their `US` line.** No memory, about 91 at Sunnyglade.
   It changes sticky timing in `run.lua`, the fragile part of the driver, and
   rows with no `US` (`K Scaldaron|S!US|`) would need today's timing kept.
3. **Goal 1 alone.** Smallest, but Sunnyglade stays at 144.

Rejected earlier: pooling kills by mob regardless of the log (breaks the first
anti-goal), and sharing only between quests whose steps the guide has open
(replaced by the game's rule, at Brendan's direction).

## Design

### Sharing a kill (goal 1)

After any step pays XP for `n` kills of mob `M` (`credit_objective` or
`credit_loot_kills`), every other objective of every quest in the log is
checked:

- **Kill objective** naming `M`, not a talk-to: progress rises by `n`, capped
  at its count.
- **Item objective** whose catalog item lists `M` as a dropper: the `n` kills
  are added to that objective's *kill tally*. The tally turns into items by
  the rule hwc already uses the other way round: with no rate, 3 kills give 1
  item; with a rate, the most items `m` for which
  `kills.for_drop(rate, m) <= tally`. Items go into the bags, capped at the
  objective's count. Kills the conversion did not use stay in the tally.

Tallies are kept per item objective, and within it per drop rate (my call).
A rate belongs to a mob and an item together, so one mob that drops two quest
items adds each kill to both objectives' tallies, and each converts at its own
rate. Within one objective, a mob's *effective rate* for that item
is what `item_kills` would use for it: its QuestieDB rate, 1 for an elite
with one or two spawns, or "none". Mobs with the same effective rate share a
tally, so Shadowmancer and Neophyte kills pool for the charms. Mobs with
different rates keep separate tallies, each converted at its own rate; their
leftovers are not combined.

A guide will usually send the player to the best-rate mob and say to kill the
lower-rate ones on the way. hwc already matches that without reading the note:
a step kills the best-rate dropper (`item_kills`), and lower-rate kills count
only when another quest's step makes them.

The objective the step itself is working is not shared with: it gets its
progress the existing way.

When a step later works an item objective, it asks for the kills of the items
still missing, less the unused kills in that objective's tally for the
effective rate of the mob the step kills, never below zero. With no rate this is exact: 16 shared kills give 5 charms and leave 1;
the 20 missing charms then cost 60 − 1 = 59. With a rate it is close, not
exact, because `for_drop` is not linear; that is accepted.

The tally is per quest and objective, starts at zero on accept and is dropped
when the quest leaves the log.

### Open sticky rows (goal 2)

When the driver plays a sticky row, the kills that row makes are recorded by
mob as an *open record*, with the index of the row's `US` step: the next step
in the same guide with the `unsticky` tag and the same action and QID list
(for a questless row, the same action and name). A row tagged `S!US` carries
both the `sticky` and `unsticky` tags on itself (`WoWPro_Parser.lua:576-578`):
it leaves no record, and it never counts as another row's `US` step. A sticky
row with no `US` step leaves no record either.

A record closes when the driver acts on a step whose index is at or past the
`US` index, or the guide changes. Closed records are never reopened.

When a quest is accepted (`perform_accept`, the only place a quest enters the
log), each open record's
kills are shared with the new quest's objectives exactly as above. A quest
that was already in the log when the kills were made got them then, so nothing
is counted twice.

### Hand-checked drop rates (goal 5)

The counts file gains an `items` section beside `quests`:

```json
"items": {
  "266425": {
    "source": "Wowhead Forever item page, read 2026-12-03: drops/kills as listed; stack 1-3 in equal thirds",
    "drops": [
      { "npc": 256798, "rate": 0.224,  "stack": 2 },
      { "npc": 254560, "rate": 0.1725, "stack": 2 }
    ]
  }
}
```

- `rate` is the chance of a drop per kill, above 0 and at most 1. `stack` is
  the average number of items in a drop, at least 1, default 1.
- A file entry replaces QuestieDB's rate for that item and mob, and adds the
  mob as a dropper when QuestieDB does not list it. Droppers the file does not
  name keep what QuestieDB says.
- A malformed entry stops the load with an error naming the item, as a
  malformed quest entry does. A mob the catalog does not know is noted on the
  item and left out (hwc needs its level).
- A quest with an item objective whose rates came from the file says so in its
  `notes` ("item 266425 drop rates from the counts file (<source>)"), so
  `hwc quest <id>` shows it. A step's `kills` entries in the run log carry the
  `rate`, `stack` and `rate_from` they used.

**Stack size in the kill rule.** With a rate, the kills for `n` items are
`kills.for_drop(rate, ceil(n / stack))`: the existing 90% rule, applied to the
drops needed. The other way round, `d` drops give `floor(d * stack)` items.
With no rate the rule stays 3 kills an item. `item_kills` ranks rated droppers
by `rate * stack`. A tally is keyed by rate and stack together.

The 90% rule is kept for every rated item (Brendan's choice, 2026-12-03). It
reads high for the two Sunnyglade items: about 100 kills shared, where the
plain average is about 70 and Wowhead's rate is already a lower bound.
Changing the rule would lower kills for every QuestieDB-rated drop and is a
separate change.

The two Sunnyglade items go into Brendan's local `local/catalog/counts.json`
(not committed) with the Wowhead figures in "Unverified" below. The repository
fixtures have no rate for their Sunnyglade stand-ins, so the 83-kill test
stands.

### Events

Shared progress changes the quest log and maybe the bags, so the step that
caused it fires `QUEST_LOG_UPDATE`, and `BAG_UPDATE` when items were added,
as `perform_objectives` already does for its own quest. `credit_loot_kills`
fires nothing today, so the questless path gains both, without a second
`BAG_UPDATE` from `apply_item_tag` for the same step. An accept that draws on an open record
fires them after its accept events. The engine may then complete another
quest's `C` step by itself; that is what happens in game and is wanted.

### Run log

A step's `outcome` gains:

- `kills`: the kills the step paid XP for, as `{ { npc, count } }`; absent
  when there were none.
- `shared`: what those kills, or an accept's open records, gave other
  objectives, as `{ { qid, index, kills, progress | items } }`; absent when
  empty.

`Driver:snapshot` copies named outcome fields, so both are added there. An
off-guide `U` step can pay kill XP too (`perform_use` → `perform_objectives`);
its `log.offguide` entry carries the same two fields.

### Where the code goes (my call)

- A new `world/kill_share.lua` holds the tallies and open records and does the
  sharing over the world's log, catalog and player. It has no engine
  knowledge. `kills.lua` gains the inverse of its drop rule (kills → items).
- `actions.lua` calls it from `credit_objective`, `credit_loot_kills` and
  `perform_accept`, and fires the events. `credit_kills` and
  `kills.objective_kills` already know the mob; they pass it on.
- `run.lua` tells it when a sticky row was played, with the `US` index, and
  when to close records (on acting past the `US` index, and where the guide
  changes). `Driver:sticky_row` and the order of the loop do not change.

The builder may shape the module's functions as the tests need.

## Left to the builder

- Function names and signatures in `kill_share.lua`.
- Whether the `US` index is found in `run.lua` or behind an `Engine` method.
- Test fixture layout. The Sunnyglade case must be covered at driver level
  with a fixture shaped like lines 180–196 (three quests, the accept between
  the sticky rows and their `US` lines) asserting 24 and 59 kills on the two
  sticky rows, 20 bones in the accept's `shared`, and 83 kills in the whole
  log.

## Constraints

- TDD: a failing spec before each piece. `busted` and `luacheck .` pass.
- No guide text is a source of quest facts; mobs, droppers and counts come
  from the catalog.
- One commit of type `fix` at least (this corrects wrong XP).

## Checking the result

- Riverglades-only Dwarf Priest run: lines 180 and 181 show 24 and 59 kills,
  the accept at line 191 shows the 20 bones in `shared`, and the kills over
  lines 180–196 sum to 83. Line 192 may have no entry at all (the engine can
  complete the row once the bones are held) or an entry with no `kills`;
  either is right.
- A full Dwarf Warrior chain run before and after, compared with `hwc diff`
  and by per-step kills. Every step whose kills or completion changed is
  listed, and each is explained by two quests sharing a mob. Anything else is
  a bug in the change.

## Unverified

- Quest items drop only while their quest is in the log: Classic behaviour,
  not checked in Forever for these items.
- "3 kills give 1 item" is the old simulator's guess for an unknown rate.
  QuestieDB's drop tables are Classic-only and hold no Forever item. A one-off
  Wowhead check on 2026-12-03 (not a source hwc reads) gives, for the two
  Sunnyglade items: a drop on 15–22% of recorded kills, 1 to 3 items a drop
  in equal thirds, so 0.30–0.45 items a kill, or one item per 2.2–3.3 kills.
  Those kills include players without the quest, so the rate while holding
  it is higher. Both items are marked "progressive loot" (the rate rises with
  quest progress). The guess is close for these two; the guide's notes
  ("about 1 in 5", "about 125 kills") leave out the stack size.

## Documentation

- README: the XP model section says kills are shared between quests in the
  log, and what stays unshared. "Objective counts" gains the `items` section.
  `catalog/counts.example.json` gains an `items` example.
- `CLAUDE.md`: module map row for `world/` and the Active Entropy note on
  `actions.lua`, if the new call sites change it.

## Amendments (2026-12-03, after review)

Review changed five points, and the owner's ruling a sixth. The text above is
kept as written; where it and this section disagree, this section holds.

**1. What counts as a kill objective.** The anti-goals say:

> A talk-to NPC (the `talk_to` heuristic in `kills.lua`) is never progressed
> by a shared kill.

Now `kills.is_kill_objective` decides, for paying kill XP and for sharing
alike. In order: QuestieDB's objective icon (the catalog's `how`): only `slay`
and `loot` are kills; `event`, `object`, `talk`, `interact` and `mount` are
not. Then `made_by`: an item the quest's own item makes (The Super Snapper FX)
is no kill. Only for an npc objective with no icon does the `talk_to` guess
(quest starter or ender, no level range, any npc flag) still decide.

**2. Droppers and their rates.** "Sharing a kill" says:

> **Item objective** whose catalog item lists `M` as a dropper

The droppers are the mobs in QuestieDB's Forever item record (`npcDrops`).
QuestieDB's drop table is Classic data: it gives only the rates of those
droppers, and a mob it names that the record does not is left out, with a note
on the item (shown on each quest that wants it). The counts file can still
give a rate, or add a dropper.

**3. One tally per item, across quests.** "Sharing a kill" says:

> the `n` kills are added to that objective's *kill tally*.

and "Tallies are kept per item objective, and within it per drop rate". That
let two quests wanting one item convert the same kills twice, out of step.
Now the tally is kept per (item, rate or none, stack) and shared by every quest
in the log that wants the item. A batch of kills is converted once: its items
go into the bags once, up to the most that any of those quests (kill
objectives only) still lacks, and each of them that lacked some gets a
`shared` entry with that number of items. Kills past what fills that room drop
nothing. With no room at all the kills do not touch the tally. The step's own
objective still draws on the tally (`take`), now the item's. The tally is
dropped when no quest in the log wants the item.

**4. How a record credits an accept.** "Open sticky rows" says:

> each open record's kills are shared with the new quest's objectives exactly
> as above. A quest that was already in the log when the kills were made got
> them then, so nothing is counted twice.

That missed kills that already became the item for another quest. A record
now remembers, per mob and item, the kills already spent on that item: those
the row itself made for it, and those that went into the item's tally. At an
accept, an item objective is credited only from the rest, into its own room;
a kill objective takes all of the record's kills of its mob, as before. Kills
that dropped nothing because every quest wanting the item was full are not
spent, so they count at the accept. What an accept converts is spent too, so a
second accept for the same item gets nothing from the same kills.

**5. Matching and closing records.** "Open sticky rows" says:

> (for a questless row, the same action and name)

and

> A record closes when the driver acts on a step whose index is at or past the
> `US` index

A questless sticky row's `US` step must itself be questless: a `US` step with
the same action and name but quest ids does not close it. And the check runs
on every step the driver acts on (`close_through`), sticky rows included; a
row's own record joins the closable records only when the row ends, so it is
never closed by its own act.

**6. A kill counts only for quests in the log when it is made.** The owner
ruled (2026-12-03):

> kill-collects should not be counted before quest item acquisition possible
> or after turn in. kills should not be counted if a kill quest is dropped and
> then re-picked up -- that's a start over

> quests that exist in the log together, get kill counts together. If there's
> a gap in kills from when curious trinkets is picked up and biting the hand,
> then that gap should be allocated to the quests that are in the log at that
> time with biting the hand accruing new ones once it's picked up.

An open record hands a quest, at its accept, kills made before it was in the
log, which the rule forbids. So goal 2, the "Open sticky rows" section and
amendments 4 and 5 no longer hold: there are no records, and an accept shares
nothing (it fires only what it fired before this work). The shared tally,
`take` and `forget` stay, so kills banked toward an item are still dropped
when the last quest wanting it leaves the log. A quest abandoned and taken
again starts over: its kill objectives start from zero; its item objectives
follow the bags, which an abandon leaves alone (questlog.lua, Ruling Z).

With records gone, the sticky timing has to change instead (approach 2 under
"Approaches"). The driver performed a sticky C/K row once at its `S` line, so
every kill of the row came before any quest taken inside its span: at
Sunnyglade, Biting the Hand would share nothing. Now a sticky row with a later
`US` step (`Driver:unsticky_index`) is not performed at its `S` line. It stays
shown and open, and its `US` step does its work when it comes up as the current
step: the engine completes the row then (`WoWPro_Broker.lua:1831-1866`), and
the step pays only what the quest still lacks, after the kills other steps made
in the span were shared with it. A quest accepted inside the span is in the log
when those kills are made, so it shares them like any other. A row tagged
`S!US`, or one with no later `US` step, is performed at its `S` line as before.
If a turn-in of the row's quest comes up while the row is still open, the
driver performs the row first, as the player would finish it there. The fixture
Sunnyglade costs 91 kills (60 + 15 + 16), the figure approach 2 gave.

For the same reason these no longer hold either: the non-goal "No change to
when sticky rows are played"; "(chosen)" on approach 1, since approach 2's
timing is what was built; and the open-record lines of "Events" (an accept that
draws on an open record), "Run log" (`shared` from an accept's open records)
and "Where the code goes" (`kill_share.lua` holding open records).

Review of this timing (2026-12-03) added two rules:

- **Exact pairing.** A row is paired with a `US` step only as WoW-Pro pairs
  them (`StickyPairMatches` and `FindPairedStickyStep`,
  `WoWPro_Broker.lua:979-1019`): the `US` step's raw QID (when it has one),
  step text, `QO` and `L` equal the row's, and the row is the first sticky row
  that matches that step. hwc had paired by action and quest ids alone, so it
  deferred rows whose real `US` step does not exist or is for another
  objective (25_30_Alliance.lua:37 `QO|2` with :41 `QO|4`), and that objective
  was never paid. A row with no exact `US` step is performed at its `S` line,
  as before this work; there is no looser fallback.
- **Safety net.** A deferred row keeps its `US` index. If the run is past it
  and the row is still shown and not completed (the `US` step was passed
  without closing it), the row is performed then. When the run leaves the
  guide (`Driver:close`), a row still open is performed first if the engine
  still has the guide loaded; otherwise it is recorded as the harness notice
  `emulation-gap` with reason `sticky-row-unpaid` (guide, line, quest), so the
  loss is never silent and is not blamed on the guide.
