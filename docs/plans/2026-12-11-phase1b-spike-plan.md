# Phase 1b — Spike Comparison Implementation Plan

> Execute with the plan-workflow skill (`.claude/skills/plan-workflow/SKILL.md`). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The retire trace of every passing rv32ui program, on every pipeline profile, is compared instruction by instruction with the commit log of Spike, the RISC-V reference simulator, and the comparison is clean, locally and in CI.

**Architecture:** Spike is installed from source at a pinned commit. A Python script runs Spike on the same ELF, brings Spike's commit log and the core's retire trace to one normalised form, and reports the first mismatch. Offline comparison of complete logs, not lockstep.

**Tech Stack:** Spike (riscv-isa-sim, C++ source build), device-tree compiler (Spike build dependency), Python 3 stdlib (`unittest` for the script's tests), existing make/FuseSoC flow.

**Spec:** [2026-12-11-phase1-pipeline-design.md](2026-12-11-phase1-pipeline-design.md), sections "Contracts" (C2, C3, C5) and "1b".

**Branch:** `feat/phase1b-spike` from up-to-date `main` after plan 1a is merged. Squash to one commit at the end; no `Co-Authored-By` trailers.

## New concepts (author reads these before the comparison is built — Task 1 checkpoint)

| Concept | Where it is taught |
|---|---|
| Instruction-set simulator (ISS), reference model | `docs/arch/background/spike-diff.md` |
| Spike's commit log | `docs/arch/background/spike-diff.md` |
| Trace comparison: offline vs lockstep; normalised form; what it catches and misses | `docs/arch/background/spike-diff.md` |

## Global Constraints

- Everything in `CLAUDE.md`. Python is glue only; no new pip dependency (stdlib only).
- Reproducible setup: Spike's commit in `tools/versions.env` as `SPIKE_COMMIT` (latest commit of the default branch at execution time that builds on both hosts); installed into `tools/install/` by `tools/install-pinned.sh`, idempotent; `make doctor` checks it; `docs/setup.md` explains it; CI caches it with the rest of `tools/install` (the cache key already hashes `versions.env` and `install-pinned.sh`).
- Spike command: RAM at `0x80000000`, size `0x100000` (`-m0x80000000:0x100000`), ISA `rv32i`, commit log on. Plan 1c adds the console region and the counter CSRs; leave one place in the script where the memory regions and ISA string are defined.
- Normalised form (C5), one line per retired instruction: `<pc> <insn> [x<rd>=<value>] [mem <addr> [<store data>]]`, all hex, 8 digits. `x0` writes omitted. Load data is not compared (it is checked through `rd`). Spike's boot-ROM instructions (PC below `0x80000000`) dropped. Spike's log cut after the first store to the `tohost` address (from `nm`).
- Masking rules (values that legitimately differ) live in one table in the script, each with a reason; Phase 1b has none, plan 1c adds counter CSR reads.
- Targets compare passing programs only. Programs that end in a halt (smoke `illegal`, `misaligned`, `bus_err`, `fetch_err`, `misaligned_jump`, `fail`, `hang`, hazard `halt_shadow_store`, `err_shadow_store`, `err_shadow_fault`) are not compared: Spike takes a trap there and the logs diverge by design.

## Review Focus

1. **A program whose result is wrong only in one register at one instruction**: the diff must name that instruction (PC, encoding, both values), not just "differs". Pinned by: Task 3 `test_first_mismatch_named`, Task 4 negative self-test.
2. **A core trace shorter than Spike's** (the core stopped early) or longer: reported as a mismatch at the first missing line, never as clean. Pinned by: Task 3 `test_truncated_core_trace`, `test_extra_core_lines`.
3. **Spike executing the spin loop after `tohost`**: the extra iterations must not count as a mismatch. Pinned by: Task 3 `test_cut_after_tohost`.
4. **Spike not installed or wrong commit**: `make diff` must fail with a message naming `make setup`, and `make doctor` must report `spike` MISMATCH/MISSING. Pinned by: Task 2 Step 4.
5. **Random memory latency**: the trace is timing-independent, so the comparison must be clean for every seed. Pinned by: Task 4 Step 4 (`SEEDS=3`).

---

### Task 1: Re-read main, concept doc — checkpoint

**Files:**
- Create: `docs/arch/background/spike-diff.md` (background template, 8 sections)
- Modify: `docs/arch/background/test-flow.md` §2.6 (point to `spike-diff.md`), `docs/arch/README.md` (new row, Phase 1)

- [x] **Step 1: Re-read `main`.** `git checkout main && git pull && git checkout -b feat/phase1b-spike`. Confirm: `make test-isa CFG=fwd` passes; traces land in `build/trace/<profile>/<suite>/<name>.trace`; the trace format matches `test-flow.md` §3.3. If not, stop and report.
- [x] **Step 2: Write `spike-diff.md`.** Concept: what an ISS is, why a reference model catches bugs self-checking tests miss (a wrong value in a register the test never checks); Spike's boot ROM at `0x1000`; its commit log (show three real lines: an ALU op, a load, a store); the normalised form; offline vs lockstep (§6 comparison table: setup cost, speed, what each catches, why offline is enough for Phase 1); a worked mismatch example (one wrong `rd` value: both logs side by side, the report). §7: the make targets.
- [x] **Step 3: Readability review** by a fresh reviewer per the `doc-writing` skill; fix; commit `git commit -m "Add Spike comparison concept doc"`.
- [x] **Step 4: CHECKPOINT.** Hand the doc to the author with a one-line reading note; wait for "proceed".

---

### Task 2: Install Spike, pinned

**Files:**
- Modify: `tools/versions.env` (`SPIKE_COMMIT`), `tools/install-pinned.sh` (`install_spike`), `tools/Brewfile` (`dtc`), `tools/setup-ubuntu.sh` (`device-tree-compiler`), `tools/doctor.sh` (`spike` line), `docs/setup.md` (Spike section)

**Interfaces:**
- Produces: `tools/install/bin/spike`; the installer writes `tools/install/share/spike.commit` containing the commit it built; `doctor.sh` compares that file with `SPIKE_COMMIT` and checks `command -v spike` resolves into `tools/install/bin` (like `check_path`).

- [x] **Step 1: Write the doctor check first**: `tools/doctor.sh` gets a `spike` line. Run `make doctor` → `spike MISSING`, exit non-zero.
- [x] **Step 2: Implement `install_spike`**: clone `riscv-software-src/riscv-isa-sim` into `tools/install/cache/spike-src`, check out `SPIKE_COMMIT`, configure with `--prefix=$PREFIX`, build with `$JOBS`, install, write the stamp file; skip when the stamp matches. Add `dtc` / `device-tree-compiler` to the host prerequisites.
- [x] **Step 3: Run** `make setup && make doctor` → every line `ok`. Run `spike --isa=rv32i -m0x80000000:0x100000 --log-commits build/sw/rv32ui/add.elf; echo $?` → exit 0 (Spike ends on `tohost = 1`) and commit-log lines on stderr.
- [x] **Step 4: Negative check**: `tools/tests/doctor_negative.sh` still passes; with `SPIKE_COMMIT` changed in a temp versions file, `VERSIONS_FILE=<tmp> tools/doctor.sh` reports `spike` MISMATCH. Extend `doctor_negative.sh` to cover it.
- [x] **Step 5: `docs/setup.md`**: what Spike is, why the project needs it, how it is built, where it is pinned.
- [x] **Step 6: Commit** `git commit -m "Install Spike at a pinned commit"`.

---

### Task 3: Normaliser and diff script

**Files:**
- Create: `py/spike_diff.py`, `py/tests/test_spike_diff.py`, `py/tests/fixtures/spike/` (small real Spike log excerpt and matching core trace, captured in Step 1)

**Interfaces:**
- Produces:
```python
def normalise_spike(log_lines: list[str], tohost: int) -> list[str]   # normalised form lines
def normalise_core(trace_lines: list[str]) -> list[str]
def first_mismatch(spike: list[str], core: list[str]) -> int | None   # index, None = equal
def main(argv) -> int   # spike_diff.py --elf E --trace T [--context N] ; exit 0 clean, 1 mismatch, 2 usage/tool error
```
- `main` runs Spike itself (command line from Global Constraints), gets `tohost` with `riscv-none-elf-nm`, writes `<trace>.spike.norm` and `<trace>.core.norm` next to the trace, and on mismatch prints: `MISMATCH at instruction <i>`, then `N` lines of context from both sides with the differing line marked; on success `DIFF CLEAN <n> instructions`.

- [x] **Step 1: Capture fixtures.** Run Spike with `--log-commits` on a short rv32ui program (e.g. `add`) and the core with a trace; keep the first ~30 relevant lines of each plus the `tohost` store and a few spin-loop lines after it. Record in a fixture README the Spike commit and command used.
- [x] **Step 2: Write tests**: `test_normalise_spike_alu` (rd write line), `test_normalise_spike_load_store`, `test_boot_rom_dropped` (no PC below `0x80000000`), `test_x0_write_omitted`, `test_cut_after_tohost`, `test_fixture_equal` (the two fixtures normalise to identical lists), `test_first_mismatch_named` (core fixture with one `rd` value changed → index of that line), `test_truncated_core_trace` (core shorter → index = its length), `test_extra_core_lines` (core longer → mismatch at Spike's length).
- [x] **Step 3: Run** `python3 -m unittest py/tests/test_spike_diff.py` → fails (module missing).
- [x] **Step 4: Implement** `py/spike_diff.py`.
- [x] **Step 5: Run** tests → pass. Run `python3 py/spike_diff.py --elf build/sw/rv32ui/add.elf --trace build/trace/fwd/rv32ui/add.trace` → `DIFF CLEAN`.
- [x] **Step 6: Commit** `git commit -m "Add Spike commit-log normaliser and trace diff"`.

---

### Task 4: Make targets, negative self-test, CI

**Files:**
- Create: `tools/tests/spike_diff_negative.sh`
- Modify: `Makefile` (`diff`, `test-diff`, `help`, and the CI list: targets `ci` and `ci-profile`), `CLAUDE.md` (make-target table), `docs/arch/background/spike-diff.md` §7 if names changed

**Interfaces:**
- Produces: `make diff TEST=<name> [CFG=...] [MEM_LAT=...]` (runs the program with a trace like `make run`, then `spike_diff.py`); `make test-diff [CFG=...] [MEM_LAT=...] [SEEDS=...]` (every rv32ui program and every hazard program except those that halt; a summary line per program; non-zero exit if any mismatch). The list of compared suites is one make variable, `DIFF_ELF`, that plan 1c extends with the kernels.

- [x] **Step 1: Write `spike_diff_negative.sh`**: builds `rv32ui/add`, runs it with a trace, flips one hex digit of one `x<rd>=` value in a copy of the trace, runs `spike_diff.py` on the copy → asserts exit 1 and that the output names the PC of the changed line.
- [x] **Step 2: Run** it → fails (targets missing or script not wired).
- [x] **Step 3: Implement** the make targets; `test-diff` runs programs in parallel like the runner.
- [x] **Step 4: Run** `make test-diff CFG=stall`, `make test-diff CFG=fwd`, and both with `MEM_LAT=random SEEDS=3` → all clean. `tools/tests/spike_diff_negative.sh` → passes. If a program mismatches, it is a core bug (or a normaliser bug shown by the fixtures): debug with `superpowers:systematic-debugging`; never mask it.
- [x] **Step 5: CI**: the CI command list lives in the Makefile targets `ci` and `ci-profile`, and CI runs `make ci`. Extend `ci-profile` with `make test-diff` for `stall` and `fwd` (fixed latency) and `ci` with the negative self-test; leave `ci.yml` as it is.
- [x] **Step 6: Commit** `git commit -m "Add Spike diff targets and CI"`.

---

### Task 5: Completion

- [x] **Step 1: Docs**: `README.md` (root) lists Spike among the standards used; roadmap Phase 1 row marks 1b done; `make help` lists `diff`, `test-diff`.
- [x] **Step 2: Full local run**: `make doctor lint test-ip`, `make test-isa test-diff` for `stall` and `fwd` → all pass.
- [ ] **Step 3: Squash** to one commit naming the concept (Spike as reference model, trace comparison) and the outcome.
- [ ] **Step 4: Push and open the PR** after the author agrees; PR description names the concept.

## Execution notes

### Decisions

- Task 1: Spike is installed only in Task 2, and no tool may be installed by hand, so no real commit log exists when the concept doc is written — the Spike lines in `spike-diff.md` §2.2–2.3 are written from Spike's source (`commit_log_print_insn` in `riscv/execute.cc`, the boot ROM in `riscv/sim.cc`); Task 3 Step 1 replaces them with captured lines where they differ — if wrong, the author reads examples that differ in detail from Spike's real output until Task 3. Checked in Task 2 against the installed Spike: the boot ROM lines and the three example lines are identical to its output, so nothing is replaced.
- Task 2: Spike's commit-log stamp alone does not show that Spike can run: without dtc it fails at start-up with `Failed to run dtc` — `make doctor` gains a functional line `spike-run` (a minimal program linked with `sw/env/link.ld` must reach its `tohost` store with exit 0), and `doctor_negative.sh` checks that a failing dtc makes it fail — if wrong, doctor takes about a second longer.
- Task 2: `SPIKE_COMMIT` is `7d673bdd2582a39e39d128167c80d0e068124f5d`, the head of `master` on 2026-12-29; it builds on macOS (Apple silicon). Ubuntu is checked by CI on the PR — if it does not build there, the pin moves to the newest commit that builds on both.
- Task 3: the plan does not say what a Spike run that fails means — a non-zero Spike exit (the program fails on the reference), a run past 120 s (no `tohost` store, Spike would run forever) and a Spike log that does not end with the store to `tohost` are tool errors with exit 2, not mismatches, because no reference log exists to compare with — if wrong, a program that fails on Spike shows a message, not a line-by-line comparison.
- Task 3: a commit-log line with a field the script does not know (for example a CSR write, which Phase 2 brings) is an error with exit 2 rather than ignored, and other lines on Spike's standard error are ignored — if wrong, Phase 2 must extend the normaliser before its first comparison, which it has to do anyway.
- Task 4: CI runs `test-diff` for `stall` and `fwd` at the fastest memory, as the plan says, and also with `MEM_LAT=random SEEDS=3`, so that Review Focus 5 (clean at every seed) is checked in CI and not only locally; Spike takes milliseconds per program — if wrong, CI takes about a minute longer per profile.
- Task 4: `test-diff` writes each call's traces into a new directory `build/diff/<profile>-<mem_lat>-<date>-<time>/`, as `test-trace-eq` does, instead of emptying one directory, so no command of the target deletes anything — if wrong, old trace directories pile up under `build/` until deleted by hand.
- Task 4: the pre-flight risk (Spike's boot ROM leaves `x5` and `x11` non-zero) did not occur: all 51 programs compare clean.
- R4 (whole-branch review, no Critical or Important findings as graded by the reviewer) — re-graded by effect, four findings fixed, each with a check in `tools/tests/spike_diff_negative.sh` that failed first and then passed, and the whole CI sequence green after: (1) `make diff` and `make test-diff` ran any `spike` on the path, so after a move of `SPIKE_COMMIT` they compared against a stale Spike (Review Focus 4 asks for a stop): `spike-present` now accepts only `tools/install/bin/spike` built from `SPIKE_COMMIT`; (2) `make diff` on a program that does not pass (such as `illegal`, `hang`) waited 120 s or buffered hundreds of MB of Spike log: such a program is now refused before anything is built; (3) with several seeds, `make diff` printed reports that did not say which run they belong to: each now follows a line `== <suite>/<run>`; (4) `docs/setup.md` said `make test-py` shows a changed Spike log format, which it cannot (it reads a stored log): it now names `make test-diff` and how to capture the fixture again — if a re-grade is wrong, the cost is these small changes.

### Deviations from the plan

- Task 1, Step 1: `make test-isa` writes no traces; the trace path `build/trace/<profile>/<suite>/<name>.trace` was confirmed with `make run TEST=rv32ui/add CFG=fwd`.
- Task 2, Step 2: Spike's softfloat library is a git submodule (`berkeley-softfloat-3`), which the plan did not mention; `install_spike` checks it out at the commit Spike records (`git submodule update --init --depth 1`), so the pin still covers it.
- Task 2, Step 5: `docs/setup.md` §2 listed the CI steps of Phase 0; it now names `make ci` as `ci.yml` runs it.
- Task 3, Step 2: tests beyond the plan's list: `test_other_stderr_lines_ignored`, `test_unknown_commit_field_is_an_error`, `test_normalise_core_forms`, `test_malformed_core_line_is_an_error`, `test_empty_logs_are_not_clean_against_content`, and two mask tests (`apply_masks` with an example mask; `MASKS` empty in Phase 1b).
- Task 4, Step 2: the self-test passed at once, because it uses only `make run` and `py/spike_diff.py`, which exist after Task 3. It was then run against a copy of the script whose comparison never reports a difference, and failed (`FAIL: exit 0 for a changed trace, expected 1`); the script was restored.
- Task 4, Step 3: `test-diff` runs the programs without `--expect`: the runner rejects an expectation file that names programs not in the run (the halting hazard programs), and every compared program must print `TEST PASS`, as in `test-trace-eq`.
- Task 5, Step 2: the full local run is everything CI runs — `make doctor`, `make lint`, `make test-ip`, `tools/tests/doctor_negative.sh` and `make ci` (which holds `test-isa` and `test-diff` for both pipeline profiles) — rather than only the plan's list; all passed.
- Task 5, Step 1: the roadmap's Phase 1 concepts said "Spike lockstep"; the design chose offline comparison, so the row now says "Spike as reference model (offline trace comparison)".

### Deferred review findings

- Spike's log is read whole, not as a stream stopped at the `tohost` store: a compared program logs about 5000 lines, so this costs nothing until a long program is compared (plan 1c's kernels may be one) — deferred to plan 1c.
- An `OSError` reading the trace or writing the `.norm` files ends with a traceback and exit 1, which §3.4 reserves for a mismatch; `--context` accepts negative values — both need a broken file system or a wrong option.
- The script does not check that a trace line's `<order>` equals its index, as §3.4 says it is; the testbench checks the order of every run (test-flow.md §5, rule 10).
- `spike-diff.md` §3.4 lists only examples of exit-status-2 causes (Spike's own failure, the 120 s limit, a log without the `tohost` store, an unknown commit-log field and a malformed trace line are not named).
- No unit test of the exit-2 paths of `main`, and `test_extra_core_lines` checks only the index, not Spike's `(end of log)` marker (it works when run by hand).
- `make doctor`'s `spike-run` check has no time limit: a Spike that hangs would hang doctor.
