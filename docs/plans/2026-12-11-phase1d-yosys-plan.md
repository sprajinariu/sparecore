# Phase 1d — Yosys Synthesis Check Implementation Plan

> Execute with the plan-workflow skill (`.claude/skills/plan-workflow/SKILL.md`). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every core profile is synthesized with Yosys to generic gates in CI; the check fails on synthesis errors, latches, combinational loops and driver problems, and reports a cell count, a per-submodule breakdown and a logic depth that plan 1c uses as the cost column.

**Architecture:** A pinned Yosys with a SystemVerilog front end synthesizes a plain-port wrapper of each profile's core. A Python script generates the Yosys script, runs it and parses the statistics into a text report and a JSON summary.

**Tech Stack:** Yosys + `yosys-slang` front end (from a pinned OSS CAD Suite release), Python 3 stdlib, make.

**Spec:** [2026-12-11-phase1-pipeline-design.md](2026-12-11-phase1-pipeline-design.md), sections "Contracts" (C2, C6) and "1d".

**Branch:** `feat/phase1d-yosys` from up-to-date `main` after plan 1a is merged (independent of 1b). Squash to one commit at the end; no `Co-Authored-By` trailers.

## New concepts (Task 1 checkpoint)

| Concept | Where it is taught |
|---|---|
| Logic synthesis to generic cells | `docs/arch/background/synthesis.md` |
| Cell count and logic depth as cost indicators, and their limits (no technology, timing or area) | `docs/arch/background/synthesis.md` |
| Rules simulation does not enforce: latches, combinational loops, multiple drivers | `docs/arch/background/synthesis.md` |

## Global Constraints

- Everything in `CLAUDE.md`. Python stdlib only.
- Reproducible setup: the tool release in `tools/versions.env` (`OSS_CAD_SUITE_DATE` plus a SHA-256 per platform: darwin-arm64, linux-x64), downloaded and checksummed by `tools/install-pinned.sh` into `tools/install/oss-cad-suite/`; only `yosys` (and what it needs) is exposed in `tools/install/bin` through a wrapper script, so the suite's own Verilator, Python and other tools never shadow the pinned ones on `PATH`. `make doctor` checks the Yosys version string and that `yosys -m slang -p 'help read_slang'` works. If `yosys-slang` cannot read the project's RTL unchanged (packages, packed structs, interfaces through the wrapper), fall back to `sv2v` (pinned release) feeding Yosys's own reader; record the choice and reason in `docs/setup.md`.
- Synthesis tops are plain-port wrappers, one per core kind: the existing `sparecore_core_simple_lint_top` and 1a's `sparecore_core_pipeline_lint_top` (`parameter bit FORWARDING`). Profile → top and parameter: `simple` → simple wrapper; `stall` → pipeline wrapper, `FORWARDING=0`; `fwd` → `FORWARDING=1`.
- Report contract (C6): `build/synth/<profile>/report.txt` (human-readable) and `build/synth/<profile>/summary.json` with exactly these keys: `{"profile": str, "top": str, "cells_total": int, "cells_by_module": {str: int}, "logic_depth": int, "yosys_version": str}`. `logic_depth` = longest combinational path in cells between flip-flops/ports (Yosys `ltp -noff` on the flattened design).
- The check fails on: any Yosys error; any inferred latch (`$dlatch` or `$_DLATCH_*` cell after `proc`); `check -assert` failures (combinational loops, undriven or multiply-driven wires).

## Review Focus

1. **An inferred latch** (incomplete assignment in `always_comb`): must fail `make synth` and name the module. Pinned by: Task 3 `synth_negative.sh` latch case.
2. **A combinational loop**: must fail. Pinned by: Task 3 `synth_negative.sh` loop case.
3. **The interface-based core boundary**: synthesis must see plain ports, not fail on `obi_if`. Pinned by: Task 3 Step 5 synthesizing every profile.
4. **Regfile-dominated totals hiding the hazard logic**: the per-module breakdown must list the hazard unit and fetch unit separately. Pinned by: Task 3 `test_summary_has_modules`.
5. **Yosys missing or the wrong version**: `make synth` fails with a message naming `make setup`; `make doctor` reports it. Pinned by: Task 2 Step 1.

---

### Task 1: Re-read main, concept doc — checkpoint

**Files:** Create `docs/arch/background/synthesis.md` (background template); modify `docs/arch/README.md`.

- [ ] **Step 1: Re-read `main`.** Branch `feat/phase1d-yosys`. Confirm both lint tops exist and `make lint` passes; confirm profile names. Stop and report if not.
- [ ] **Step 2: Write `synthesis.md`**: what synthesis does (RTL → generic gates and flip-flops), what Yosys's generic `synth` gives, what a cell count and a logic depth mean and what they do not (no library, no wire delays, no µm²); latches, loops and multiple drivers, each with a three-line SV example and what the check prints; how this project uses it (cost column, CI check). §7 ends with `make synth CFG=fwd` and how to read the report.
- [ ] **Step 3: Readability review**, fix, commit `git commit -m "Add synthesis concept doc"`.
- [ ] **Step 4: CHECKPOINT.** Hand the doc to the author; wait for "proceed".

---

### Task 2: Install Yosys, pinned

**Files:** Modify `tools/versions.env`, `tools/install-pinned.sh` (`install_yosys`), `tools/doctor.sh`, `docs/setup.md`.

- [ ] **Step 1: Doctor first**: add `yosys` and `yosys-slang` lines → `make doctor` reports MISSING, exit non-zero.
- [ ] **Step 2: Implement `install_yosys`** per Global Constraints (download, checksum, unpack, wrapper in `tools/install/bin/yosys`, skip when installed date matches).
- [ ] **Step 3: Run** `make setup && make doctor` → all `ok`; `which verilator` still points to the pinned Verilator.
- [ ] **Step 4: `docs/setup.md`** section; extend `doctor_negative.sh` with a wrong `OSS_CAD_SUITE_DATE`. Commit `git commit -m "Install Yosys with yosys-slang at a pinned release"`.

---

### Task 3: Synthesis flow and report

**Files:**
- Create: `py/synth.py`, `py/tests/test_synth.py` (stdlib `unittest`, parses a captured Yosys log fixture), `tools/tests/synth_negative.sh`, `tools/tests/synth/latch.sv`, `tools/tests/synth/loop.sv`
- Modify: `Makefile` (`synth`, `help`)

**Interfaces:**
- Produces: `python3 py/synth.py --profile <p> --out build/synth/<p>` (and `--top <module> --files <f...>` for the negative tests); `make synth [CFG=...]`, and `make synth CFG=all` for every profile (the `synth` target accepts `all` in addition to the profile names checked by 1a's `CFG` guard; other targets still reject it). Exit 0 on a clean design; non-zero with the offending module/wire named otherwise.

- [ ] **Step 1: Write `test_synth.py`**: from a captured Yosys `stat` / `ltp` log fixture: `test_cells_total`, `test_summary_has_modules` (the pipeline fixture lists `sparecore_fetch`, `sparecore_hazard`, `rv_regfile`, `rv_alu` separately), `test_logic_depth`, `test_latch_detected` (a fixture containing a `$dlatch` cell → reported as failure).
- [ ] **Step 2: Write `synth_negative.sh`**: runs `py/synth.py` on `latch.sv` → non-zero, output contains `latch`; on `loop.sv` → non-zero, output contains `loop`.
- [ ] **Step 3: Run** both → fail (script missing).
- [ ] **Step 4: Implement `py/synth.py`**: Yosys script: read with slang (packages from `hw/pkg`, `obi_if.sv`, `rv_common`, `core_common`, the core, the wrapper), `hierarchy -top`, `proc`, latch check, `synth -top <top>` (hierarchical), `check -assert`, `stat` (per module), then `flatten; ltp -noff`. Parse into `report.txt` and `summary.json`.
- [ ] **Step 5: Run** unit tests and `synth_negative.sh` → pass. `make synth CFG=all` → three clean reports; `fwd` has more cells than `stall` and a hazard-unit/forwarding delta visible in `cells_by_module`.
- [ ] **Step 6: Commit** `git commit -m "Add Yosys synthesis check with cell and depth report"`.

---

### Task 4: CI and completion

- [ ] **Step 1: CI**: the CI command list lives in the Makefile targets `ci` and `ci-profile`, and CI runs `make ci`. Extend `ci` with `make synth CFG=all` and `tools/tests/synth_negative.sh`, not `ci.yml`; the toolchain cache covers the new download (key already hashes `versions.env` and `install-pinned.sh`).
- [ ] **Step 2: Docs**: `CLAUDE.md` make-target table, `make help`, roadmap row (1d done), `docs/arch/core-pipeline.md` §7 gets the measured cell counts and depths of `stall` vs `fwd` with the command that produced them.
- [ ] **Step 3: Full local run**: `make doctor lint synth CFG=all` → all pass.
- [ ] **Step 4: Squash** (message names the concept: synthesis as a cost indicator and synthesizability check), push and open the PR after the author agrees.

## Execution notes

### Decisions

None yet.

### Deviations from the plan

None yet.

### Deferred review findings

None yet.
