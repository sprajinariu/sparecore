---
name: plan-workflow
description: Use when writing a design doc or a plan in docs/plans/, executing a plan, reviewing a branch before its PR, or resuming plan work in the sparecore project. Encodes the design and plan templates, how a plan is executed, the five reviews, and the execution notes each plan keeps.
---

# Plan workflow

## Overview

Work moves from a phase design to one or more plans, each plan is executed on its own branch, reviewed, and merged as one squashed commit. The author learns by reviewing, so the workflow has fixed points where the author reads or decides (the reviews of section 5), and between them the builder works without check-ins. Everything a later session needs is committed: the plan with its ticked steps and execution notes, and `docs/plans/STATUS.md`. Nothing depends on a tool outside the repo; the superpowers plugin (`superpowers:writing-plans`, `superpowers:executing-plans`) implements the same steps and may be used, but its local ledger is never the record.

Worked examples: `docs/plans/2026-12-11-phase1-pipeline-design.md` (a design), `docs/plans/2026-12-11-phase1a-pipeline-plan.md` (a plan).

## 1. Documents in `docs/plans/`

| Document | One per | File name |
|---|---|---|
| Strategy | Project (done) | `2026-12-03-riscv-core-strategy-design.md` |
| Roadmap | Project; one row per phase | `2026-12-03-roadmap.md` |
| Design | Phase | `<date>-<phase>-<topic>-design.md` |
| Plan | Part of a phase | `<date>-<phase><part>-<topic>-plan.md` |
| Status | Project | `STATUS.md` |

`<date>` is the day the document is written, `YYYY-MM-DD`. A design and its plans merge in a PR of their own, before any implementation, on a branch `docs/<topic>`.

## 2. Design template

The design fixes the decisions of a phase and the contracts between its plans, so that each plan can be picked up on its own. Sections, in order:

1. **Intent**: what the phase is for, in a few sentences.
2. **Goals**, **Non-goals**, **Anti-goals** (what would make the phase worse even if it worked).
3. **Constraints**: what the phase must respect (`CLAUDE.md`, earlier contracts).
4. **Approaches**: one subsection per open question, titled with the decision (`### How X is done (decided: A)`), the alternatives and why A won.
5. **Plans and order**: the plans, their branches, which may run in parallel.
6. **Contracts between the plans**: a table (contract, what it fixes, producer, consumers), then one subsection per contract with the exact formats, names and targets.
7. **One section per plan**: New concepts, Docs written first, Decisions, Exit criteria.
8. **Reality check**: what is likely to be harder than it looks.
9. **Left to the builder**: decisions the plans may take without asking.

The author approves the design before the plans are written.

## 3. Plan template

```markdown
# Phase <n><part> — <Topic> Implementation Plan

> Execute with the plan-workflow skill (`.claude/skills/plan-workflow/SKILL.md`). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** <one sentence: the outcome, checkable>
**Architecture:** <two or three sentences>
**Tech Stack:** <tools and languages>
**Spec:** <link to the design doc, naming the sections and contracts>
**Branch:** `feat/<topic>` from up-to-date `main` <or: from the predecessor, and why>. Squash to one commit at the end.

## New concepts (author reads these before <what is built> — Task 1 checkpoint)
| Concept | Where it is taught |

## Global Constraints
<everything that holds for every task: CLAUDE.md, pinned versions, formats, what is out of scope>

## Review Focus
1. **<a failure mode the reviewer must check>**: <what must happen>. Pinned by: <test names>.

### Task 1: <concept doc> — checkpoint
### Task 2 … N-1: <one concept or one block per task>
### Task N: Completion

## Execution notes
```

Each task has:

- **Files:** Create, Modify, Test, with paths.
- **Interfaces:** what the task consumes from earlier tasks and produces for later ones, exactly: function signatures, file formats, make targets and their variables, exit codes. A fresh session must be able to implement the task from the plan without the conversation that wrote it.
- **Steps** in test-first order: write the test; run it and see it fail, with the expected failure; implement; run it and see it pass, with the expected output; commit, with the exact message. Every command is followed by its expected result.

Rules:

- Task 1 is always the concept doc (or the Concept section of a design doc) and the reading checkpoint (`CLAUDE.md`, Learning workflow). If the plan writes new RTL or a new kind of testbench, the task that writes the first one ends with the style checkpoint (section 5, R3).
- The last task is completion: docs, the full local run, the execution notes complete, squash, PR when the author says so.
- One concept per task where possible. No placeholder steps ("add error handling", "write tests for this").
- Every Review Focus item names the test that pins it.

**Pre-flight scan.** Before Task 1 of a plan, check every task that consumes what an earlier task produces: names, formats, signatures and paths must match, and every expected result must be reachable. Fix defects in the plan itself, committed as `Fix plan defects found by the pre-flight scan`, before the plan is executed.

## 4. Executing a plan

1. **Start.** Read `STATUS.md`, the plan and its spec. Create the branch (`CLAUDE.md`, Git rules) and set the plan's state in `STATUS.md` to "in progress".
2. **Task by task, step by step, in order.** Write the test first and watch it fail for the expected reason, then implement and watch it pass. Compare every command's output with the plan's expected result.
3. **When the output differs**, find out which side is wrong:
   - *The code is wrong:* find the cause before changing anything; never patch the symptom, and never bend the test environment to hide a core bug.
   - *The plan is wrong or silent:* decide by the spec, record the decision in the execution notes (section 6), and continue.
4. **Tick each step's checkbox** in the commit that finishes it.
5. **Keep long output out of the conversation:** redirect it to a file under `build/` or the session's scratch directory and read the tail.
6. **Work without check-ins.** Stop and ask only at a review of section 5, for a decision listed in `STATUS.md` §3 or one that is the author's to make (scope, naming, style taste), before an irreversible or outward-facing action, or when the plan is so broken that every way forward is a guess.
7. **Stopping part-way:** write the last finished step, the next one and any uncommitted work into `STATUS.md` §2.

## 5. Reviews

| # | Review | Who | When | Passes when |
|---|---|---|---|---|
| R1 | Doc readability | A fresh subagent that sees only the doc | Before a concept or design doc goes to the author | Its flags are fixed or answered (`doc-writing` skill) |
| R2 | Reading checkpoint | Author | End of Task 1 | The author says "proceed" |
| R3 | Style sample | Author | After the first RTL module, and the first testbench of a new kind, of a plan | The author accepts it; feedback goes into the matching skill before the rest is written |
| R4 | Whole branch | A fresh subagent on the most capable model | After the last task, before the squash | Every Critical and Important finding is fixed |
| R5 | Opening the PR | Author | After R4 | The author says to open it (with auto-merge on, opening a PR merges it) |

**R3, style sample.** Hand over the one file with a short note: what it is, which style rules it applies, and that the rest of the plan's RTL or testbenches will follow it. This catches naming, structure and formatting preferences while they cost one file to change, not every file of the plan.

**R4, whole-branch review.** The reviewer gets the plan, its spec, the plan's Review Focus section verbatim, the execution notes, and the diff `git diff $(git merge-base main HEAD)..HEAD`. It does not get the conversation. It checks each Review Focus item deliberately, then correctness, then the rules of `CLAUDE.md` and the skills. Its findings are graded by their effect on someone using the result, not by whether the spec mentions the case:

- *Critical or Important:* fixed in one pass. Each fix starts with a test that reproduces the finding and fails; then the fix; then the whole suite. No second review.
- *Minor:* listed under "Deferred review findings" in the execution notes.
- *Not fixed although Critical or Important:* a decision in the execution notes, with the reason and the cost if wrong.

## 6. Execution notes

The last section of every plan, committed with the work as it happens, never collected afterwards:

```markdown
## Execution notes

### Decisions
- Task <n>: <what was found> — <what was decided, and why> — <what it costs if wrong>

### Deviations from the plan
- Task <n>, Step <k>: <what was done instead, and why>

### Deferred review findings
- <finding> — <why it is deferred>
```

A section with nothing in it says "None." The PR description copies the execution notes. They are how the author sees every decision taken on their behalf.

## 7. Completing a plan

1. Docs updated for the plan's changes; `make docs-check` clean.
2. The full local run of the plan's last task passes.
3. R4 done, its fixes committed, the execution notes complete.
4. Squash to one commit whose message names the concept introduced and the outcome (`CLAUDE.md`, Git rules).
5. R5: open the PR when the author says so, with auto-merge on. After the merge, update `STATUS.md`, the roadmap row and the README Status section (`STATUS.md` §5).
