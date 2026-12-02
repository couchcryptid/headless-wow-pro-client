# Removed objectives and kill-credit labels

Date: 2026-12-02. Size: small change.

## Why

Two gaps came out of reading every undetermined objective count:

1. **QuestieDB lists objectives that Forever removed.** Quest 90 (Seasoned Wolf Kabobs) lists Stormwind Seasoning Herbs (item 2665) as its second objective. Forever removed it (the user, from in game; the guide only asks for `L|1015 10`). The counts file can't say so: `counts_entry_problem` requires a count of at least 1. The best an entry could do is 1, which would make the simulated character get an item the game no longer asks for.
2. **Kill-credit objectives are named after the NPC that receives the credit.** When QuestieDB has no text for a kill-credit objective, hwc names it after that NPC. For quest 94489 the "heal 7 druids" credit (7 druid NPCs, credit NPC 258134) appeared as "Naaleos Leafwhisper", which reads like one named NPC. A reader took it for a single person and left its count unclear; it is 7.

## Goals

- A counts-file entry can mark a QuestieDB objective as absent from Forever, and hwc then drops it from the quest.
- A kill-credit objective says that it is a credit and how many NPCs feed it, wherever the quest is inspected (`hwc quest <id>`, dumps).

## Non-goals

- Objective order. QuestieDB groups objectives by type (creature, object, item, reputation, kill credit, spell); the game doesn't. For 94489 the guide's `QO|1` (druids healed) is hwc's objective 2. This is a separate follow-up.
- Supplying the game's real objective text ("Injured Druids healed") where QuestieDB has none.
- New report notices.

## Anti-goals

- Changing what the emulated quest log shows WoW-Pro, or what the quest-text count reader matches against. Either would change run results under a change that is only meant to label things.

## Approaches

Removal had one sensible way, recorded below. For labels:

- **A. Rewrite the objective's `text` as the label** ("Naaleos Leafwhisper (credit for 7 NPCs)"). This is visible everywhere. But the quest-text reader matches on `text`, so a name the quest text does use (Nathanos Blightcaller, 6185) would stop matching. And WoW-Pro would see a quest-log line the game never shows.
- **B. Keep `text` and add a structured `credit` field** to kill-credit objectives. (**Chosen by the user, 2026-12-02.**) It labels the objective honestly and changes no behaviour.

## Design

### Count 0: objective absent from Forever

- `Catalog.counts_entry_problem` (`src/hwc/catalog/init.lua`) accepts a whole count of at least 0. Its message becomes "... a whole count of at least 0 (0: the objective is not in Forever)".
- In `build_quest`, after the counts file is applied, an objective whose count is 0 is removed from `quest.objectives`. The objectives after it shift down one index, matching the game's numbering for that quest. For each removed objective, add the note: `<kind> <id> removed: not in Forever per the counts file (<source>)`.
- A removed objective doesn't count as assumed or guessed, so it can't hold a quest at unverified.
- An entry with count 0 that matches no objective gets the existing "matches no objective" note.
- `hwc doctor` keeps validating through `counts_entry_problem`, so it accepts 0 without changes.
- `catalog/counts.example.json` documents the 0 case in its `source` example text, or in a second example quest.
- No report notice: since PR #14, the top of the report only carries notices that change how findings read, and a removed objective doesn't.

### Kill-credit label

- In `questie_objectives`, each kill-credit objective (group 5) also gets `credit = { npc = <e[2]>, npcs = <#e[1]> }`. `text`, `kind` (`npc`), `ids` and counting are unchanged.
- `hwc quest <id>` prints the catalog quest as JSON, so the field shows up there with no further change. Check that the JSON encoder emits it.

### Tests (busted)

- `spec/catalog/catalog_spec.lua`:
  - The "rejects ... a bad count" case for count 0 becomes count -1, plus a non-whole count (1.5).
  - A count-0 entry removes the objective, renumbers the rest, adds the removal note, and leaves the quest verified when nothing else is assumed.
  - A count-0 entry that matches nothing is noted and removes nothing.
  - A kill-credit objective carries `credit` with the credit NPC and the size of the NPC group, and its `text` is unchanged.
- `spec/doctor_spec.lua`: a count-0 entry is "ok".

## Data follow-up (not code)

Once this lands, add `{ "kind": "item", "id": 2665, "count": 0 }` to quest 90 in `local/catalog/counts.json` and drop that row from `counts-todo.md`.

## Left to the builder

- The fixture shape for the count-0 and kill-credit tests: extend the existing QuestieDB fixture or build objectives inline, whichever the spec file already does.
- The exact wording of the removal note, within the shape above.
