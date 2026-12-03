# Project Contract: Stafford-Vinson Ripple Stack

## 1. Hierarchy of Authority
- **Core Principles**: See `/.claude/core-principles.md`
- **Mental Models**: See `/.claude/mental-model.md`
- **Operational Procedures**: See `/.claude/claude-code-mental-model.md`

## 2. Integrated Decisioning Workflow
**Phase 0: Discovery (The Wave)**
- `Agent(subagent_type: feature-dev:code-explorer)` × N parallel, READ-ONLY. Map the **Dependency Graph**; identify "Hidden Entropy" before proposing any architecture.
- NOT `feature-dev:feature-dev` (meta-skill conflates phases); NOT `feature-dev:code-architect` (architecture is Phase 1).

**Phase 1: Planning (The Refraction)**
- `Skill(superpowers:brainstorming)` resolves open questions against the **Scope Ladder** and produces the **Document Contract** (interfaces/types).
- `Skill(superpowers:writing-plans)` authors the committed implementation plan.

**Phase 2: Execution (The Impact)**
- `Skill(superpowers:executing-plans)` dispatches `Skill(superpowers:test-driven-development)` per cycle.
- **Mechanical Fixes only**: do not allow procedural "vibes" to substitute for tests.
- **Gate failure** → `Skill(superpowers:systematic-debugging)` four-phase methodology (reproduce → isolate → hypothesize → verify) rooted on the specific finding. No fix before root cause. Back into execution, re-verify.
- **Close** with `Skill(superpowers:verification-before-completion)` — evidence before success claims.

**Phase 3: Documentation (The Sediment)**
- Update `README.md` if public API or architecture changed.
- Update `docs/wiki/` pages if concepts, architecture, or API surface changed.
- Update this `CLAUDE.md` via `Skill(claude-md-management:revise-claude-md)` if module structure, uncertainty budget, or active entropy changed.
- Documentation is an artifact of the work, not a separate task.

**Close**
- `Skill(superpowers:requesting-code-review)` before merge.
- `Skill(superpowers:finishing-a-development-branch)` to decide merge/PR/cleanup.

**Before every push and every pull request**
Do these in order every time, including for a one-line fix. Run them again on later pushes to the same branch.
1. **Simplify.** Run the `code-simplifier:code-simplifier` agent on the branch's changes.
2. **Re-verify.** The simplifier edits code, so re-run `~/.luarocks/bin/busted` and `~/.luarocks/bin/luacheck .` (CI runs both). Both must pass. If `web/report` changed, also run `npm run typecheck`, `npm test` and `npm run build` there, and commit the rebuilt `src/hwc/findings/report.html`.
3. **Review.** Run `Skill(superpowers:requesting-code-review)` on the branch's diff against `main`. Fix the real issues it finds. Re-run step 2 after any fix.
4. **Push / open the PR.** Only then.

## 3. Project Context
**What it is:** `hwc` runs the real, unmodified WoW-Pro guide addon outside the game against a faked WoW API: player, quest log, Classic XP rules, virtual clock, frames and events. A simulated character plays each step, and hwc records where a guide breaks. Quest facts come from a QuestieDB-built catalog, never from guide lines. The guide is the test subject; check its claims against the engine and the data.

**Tech Stack:**
- Lua 5.1 on LuaJIT 2.1.
- busted 2.3 for tests. `.busted` skips `#slow` specs by default; `busted --tags=slow` runs them.
- luacheck for linting.
- luafilesystem and dkjson.
- Vendored LibDeflate.
- The report page is a Node/TypeScript app in `web/report`. Its build is committed as `src/hwc/findings/report.html`.
- Releases use semantic-release with Conventional Commits; only `fix` and `feat` cut a release.

**Entry Point:** `bin/hwc`, a shell wrapper that resolves LuaJIT and LUA_PATH, then runs `bin/hwc.lua`. That dispatches to `src/hwc/cli/*`. The main path is `hwc run`: `cli/run.lua` → `driver/run.lua` (`Driver` loop) → `driver/actions.lua` (per-action world effects) → `driver/engine.lua` (the boundary to the addon's own `WoWPro` API).

**Module map:**
| Path | Role |
|---|---|
| `src/hwc/driver/` | The play loop, step actions, travel, flights and arrival. |
| `src/hwc/world/` | Simulated player, quest log, XP, kills, shared kill credit (`kill_share`), reputation and professions. |
| `src/hwc/stubs/` | The faked WoW API, plus the HBD and TomTom stand-ins. |
| `src/hwc/catalog/`, `questie/`, `forever/` | Quest data from QuestieDB and Forever client tables (wago): maps, taxi nodes, and which item a usable item's spell creates. |
| `src/hwc/findings/` | Signals → findings: grouping, text, HTML and diff. |
| `src/hwc/sandbox.lua`, `boot.lua`, `toc.lua` | Loading the real addon from a checkout. |

**Active Entropy:**
1. **`driver/run.lua` (≈1,200 lines).** The `Driver` loop has grown special cases: sticky rows, hidden-use turn-ins, arrival gaps, BUFF notices and the stuck watchdog. A sticky C/K row with a later US line is not played at its S line: it stays open, and its US step pays what is still missing. Rows are paired with their US step as WoW-Pro's `StickyPairMatches` pairs them (`Driver:unsticky_index`); `Driver:open_row_due` plays an open row before its quest's turn-in or once its US line is passed, and `finish_open_rows` reports a row left unpaid as a `sticky-row-unpaid` notice. Each rule is documented inline, but changes interact; the existing "Review Focus" specs guard these interactions.
2. **`driver/actions.lua` (≈1,000 lines).** It mixes action handlers, tag parsers (`L`, `QO`, coordinates and zones) and the tags any step can carry (`apply_item_tag`, LVL grinds, training). Whether a step is refused or still acted on (`no-qid` vs `refused`) decides which tag effects run. `credit_objective` now also moves other quests' progress (shared kills, `world/kill_share.lua`): a kill counts for every quest in the log when it is made, never for one accepted later.
3. **Data provenance.** Forever is not Classic. The XP table has one row verified for Forever (level 29). Objective counts have no machine source: text plus in-game captures only. Label facts taken from Classic as unverified. What is a kill comes from data, in `kills.is_kill_objective` and `Catalog:item`: QuestieDB's objective icon (`how`), the Forever item record's droppers, and the Forever item-spell tables (`made_by`). QuestieDB's drop-rate table is Classic data and only supplies rates.

**Next Mechanical Step:** Design the simulated dungeon run (group clear, split elite XP, a dungeon's quests in one visit). It builds on `hwc run --enable-dungeons`, which only turns off WoW-Pro's Skip Dungeon Quests and plays dungeon steps like any other (`docs/superpowers/specs/2026-12-02-enable-dungeons-flag-design.md`).

**Uncertainty Budget:**
- XP rows other than level 29 are unverified for Forever.
- Objective counts can't be checked by machine.
- Drop rates are QuestieDB's Classic table unless the local counts file gives a hand-checked one; an unknown rate uses 3 kills an item.
- An objective QuestieDB marks interact or event pays no kill XP, even where the player must kill the target first.
- Inside a sticky row's span the character has none of that row's kill XP yet, so a level check there reads low.
- QuestieDB `triggerEnd` (explore) objectives are not in the catalog; a step for one shows as not advancing.
- That quest items drop only while the quest is in the log is Classic behaviour, unverified for Forever.
- Arrival data has gaps; they show up as `arrival-data-gap` notices.
- The tool setup is degraded: CodeGraph MCP isn't configured. Use Grep/Read until it's available.

## Primary Code-Lookup Tool: CodeGraph MCP (token-efficient)
CodeGraph MCP is the **primary** tool for any symbol-level or dependency-level code lookup — not a preference, the default path. Rationale is token efficiency: `codegraph_*` returns structured symbol data; `Grep` returns raw lines that force follow-up reads and burn context. Not a gate; overhead reduction.
- **Primary (use first)**: `codegraph_context` / `codegraph_search` for symbol lookup; `codegraph_callers` / `codegraph_callees` / `codegraph_impact` for dependency tracing (never grep-chains for this).
- **Fallback to `Grep`/`Glob` ONLY when**: (a) codegraph returns no results, (b) searching string literals / config values / patterns not in the symbol graph, (c) searching non-code files (markdown, TOML, JSON, YAML, lock).

## Primary Documentation-Lookup Tool: Context7 MCP (currency + token efficiency)
Context7 MCP is the **primary** source for library / framework / SDK / API / CLI documentation — use before WebSearch or training-data recall. Training data lags months; Context7 serves current docs for thousands of libraries. Scoped retrieval keeps context cost low.
- **Primary (use first)**: `mcp__plugin_context7_context7__resolve-library-id` to locate the library, then `mcp__plugin_context7_context7__query-docs` for scoped retrieval. Scope tightly (specific function, migration, config key) — broad queries waste tokens.
- **When to invoke**: any prompt touching library syntax, configuration, version migration, third-party debugging, SDK/CLI usage, or cloud-service API shape — even for well-known libraries.
- **Fallback to WebSearch/WebFetch ONLY when**: library not in Context7 index, or question is general-programming / non-library.
- NOT for: refactoring, business-logic debugging, code review, project-internal code (CodeGraph owns those).

## Layer Locking Guidelines
- **AGENT: feature-dev:code-explorer (Phase 0 Discovery)**:
  - **Objective**: Knowledge acquisition and dependency mapping.
  - **Restriction**: READ-ONLY. No source writes, no CLAUDE.md edits.
  - **Output**: Updated "Uncertainty Budget" and verified Architecture Decisions.
- **SKILL: superpowers:brainstorming + superpowers:writing-plans (Phase 1 Planning)**:
  - **Objective**: Resolve open questions; produce committed implementation plan.
  - **Restriction**: No code changes.
- **SKILL: superpowers:executing-plans + superpowers:test-driven-development (Phase 2 Execution)**:
  - **Objective**: TDD implementation of plan-approved work.
  - **Restriction**: NO ARCHITECTURE CHANGES. Do not modify CLAUDE.md.
  - **Requirement**: A failing "Red" test must precede any implementation.
  - **Debugging**: on gate failure, `superpowers:systematic-debugging` (reproduce → isolate → hypothesize → verify) before any fix. No patch before root cause.
  - **Verification**: `superpowers:verification-before-completion` before claiming done.
- **SKILL: superpowers:requesting-code-review + superpowers:finishing-a-development-branch (Close)**:
  - **Objective**: Verify work against plan; choose integration path.
- **Documentation Gate**:
  - Before any branch is merged or PR is created, verify:
    - `README.md` reflects current project state.
    - `docs/wiki/` pages are consistent with implemented architecture.
    - `CLAUDE.md` uncertainty budget and module map are current.
  - If any doc is stale, update it before completing the branch.
