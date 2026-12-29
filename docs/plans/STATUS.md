# sparecore — Status

This file records where the work stands: which plans are done, which one is next, what waits on the author, and what is left to clean up. Read it at the start of a session; update it whenever a plan starts, stops part-way or is merged.

Last updated: 2026-12-29.

## Contents

1. [Plans](#1-plans)
2. [Next step](#2-next-step)
3. [Waiting on the author](#3-waiting-on-the-author)
4. [Leftovers](#4-leftovers)
5. [Keeping this file current](#5-keeping-this-file-current)

## 1. Plans

The order is the [roadmap](2026-12-03-roadmap.md)'s: 1a, then 1b and 1d in either order, then 1c; the Doom demo after 1c.

| Plan | Branch | State | PR | Merged as |
|---|---|---|---|---|
| [Phase 0: infrastructure and simple core](2026-12-03-phase0-infra-simple-core-plan.md) | `feat/phase0-infra-simple-core` | done | #1 | `7072037` |
| [Phase 1 design](2026-12-11-phase1-pipeline-design.md) and its four plans | `feat/phase1-plans` | done | #2 | `0ffa7fb` |
| [1a: 5-stage pipeline](2026-12-11-phase1a-pipeline-plan.md) | `feat/phase1a-pipeline` | done | #3 | `1256bfc` |
| [1b: Spike comparison](2026-12-11-phase1b-spike-plan.md) | `feat/phase1b-spike` | in progress | | |
| [1d: Yosys synthesis check](2026-12-11-phase1d-yosys-plan.md) | `feat/phase1d-yosys` | not started; can start now | | |
| [1c: C runtime, counters, CPI](2026-12-11-phase1c-software-plan.md) | `feat/phase1c-software` | not started; needs 1b and 1d | | |
| [Doom demo](2026-12-18-demo-doom-plan.md) | `feat/demo-doom` | plan merged; implementation needs 1c | #4 (plan) | `7185324` (plan) |
| Phases 2–5 | | not designed yet; each starts with a design doc | | |

## 2. Next step

1b, Task 5: completion (docs, full local run, whole-branch review R4, squash, then R5). Tasks 1–4 are done on `feat/phase1b-spike`: concept doc read by the author, Spike installed, `py/spike_diff.py` with its tests, `make diff` and `make test-diff` clean on `stall` and `fwd` at both latencies, CI wired. Uncommitted: two spaces before the title of `docs/arch/background/spike-diff.md`, the author's change, left as it is.

## 3. Waiting on the author

- Doom demo plan, open questions at its end: where the GIF lives, whether CI runs the frame check, whether the README shows the shareware art. They are needed before its Task 6, not before it starts.

## 4. Leftovers

None.

## 5. Keeping this file current

- **A plan starts:** set its state to "in progress" with the branch name.
- **During a plan:** tick the plan's checkboxes (`- [x]`) in the commit that finishes the step, so the plan file on the branch shows where work stopped, and record every decision and deviation in the plan's Execution notes in the same commit (`.claude/skills/plan-workflow/SKILL.md` §6). The superpowers ledger in `.superpowers/` is local and not committed; it replaces neither.
- **Work stops part-way:** write the last finished step, what comes next, and any uncommitted work (which files, and why they are not committed) in §2.
- **A plan's PR is opened:** only when the author says so (review R5), with auto-merge on, as `CLAUDE.md` (Git rules) says; it merges when CI passes.
- **A plan's PR is merged:** state "done", PR number, merge commit; update the roadmap row and the README Status section in the same change.
- **A decision is needed from the author:** add it to §3; remove it once made.
