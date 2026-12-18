# Phase 1b — Spike Comparison Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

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

- [ ] **Step 1: Re-read `main`.** `git checkout main && git pull && git checkout -b feat/phase1b-spike`. Confirm: `make test-isa CFG=fwd` passes; traces land in `build/trace/<profile>/<suite>/<name>.trace`; the trace format matches `test-flow.md` §3.3. If not, stop and report.
- [ ] **Step 2: Write `spike-diff.md`.** Concept: what an ISS is, why a reference model catches bugs self-checking tests miss (a wrong value in a register the test never checks); Spike's boot ROM at `0x1000`; its commit log (show three real lines: an ALU op, a load, a store); the normalised form; offline vs lockstep (§6 comparison table: setup cost, speed, what each catches, why offline is enough for Phase 1); a worked mismatch example (one wrong `rd` value: both logs side by side, the report). §7: the make targets.
- [ ] **Step 3: Readability review** by a fresh reviewer per the `doc-writing` skill; fix; commit `git commit -m "Add Spike comparison concept doc"`.
- [ ] **Step 4: CHECKPOINT.** Hand the doc to the author with a one-line reading note; wait for "proceed".

---

### Task 2: Install Spike, pinned

**Files:**
- Modify: `tools/versions.env` (`SPIKE_COMMIT`), `tools/install-pinned.sh` (`install_spike`), `tools/Brewfile` (`dtc`), `tools/setup-ubuntu.sh` (`device-tree-compiler`), `tools/doctor.sh` (`spike` line), `docs/setup.md` (Spike section)

**Interfaces:**
- Produces: `tools/install/bin/spike`; the installer writes `tools/install/share/spike.commit` containing the commit it built; `doctor.sh` compares that file with `SPIKE_COMMIT` and checks `command -v spike` resolves into `tools/install/bin` (like `check_path`).

- [ ] **Step 1: Write the doctor check first**: `tools/doctor.sh` gets a `spike` line. Run `make doctor` → `spike MISSING`, exit non-zero.
- [ ] **Step 2: Implement `install_spike`**: clone `riscv-software-src/riscv-isa-sim` into `tools/install/cache/spike-src`, check out `SPIKE_COMMIT`, configure with `--prefix=$PREFIX`, build with `$JOBS`, install, write the stamp file; skip when the stamp matches. Add `dtc` / `device-tree-compiler` to the host prerequisites.
- [ ] **Step 3: Run** `make setup && make doctor` → every line `ok`. Run `spike --isa=rv32i -m0x80000000:0x100000 --log-commits build/sw/rv32ui/add.elf; echo $?` → exit 0 (Spike ends on `tohost = 1`) and commit-log lines on stderr.
- [ ] **Step 4: Negative check**: `tools/tests/doctor_negative.sh` still passes; with `SPIKE_COMMIT` changed in a temp versions file, `VERSIONS_FILE=<tmp> tools/doctor.sh` reports `spike` MISMATCH. Extend `doctor_negative.sh` to cover it.
- [ ] **Step 5: `docs/setup.md`**: what Spike is, why the project needs it, how it is built, where it is pinned.
- [ ] **Step 6: Commit** `git commit -m "Install Spike at a pinned commit"`.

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

- [ ] **Step 1: Capture fixtures.** Run Spike with `--log-commits` on a short rv32ui program (e.g. `add`) and the core with a trace; keep the first ~30 relevant lines of each plus the `tohost` store and a few spin-loop lines after it. Record in a fixture README the Spike commit and command used.
- [ ] **Step 2: Write tests**: `test_normalise_spike_alu` (rd write line), `test_normalise_spike_load_store`, `test_boot_rom_dropped` (no PC below `0x80000000`), `test_x0_write_omitted`, `test_cut_after_tohost`, `test_fixture_equal` (the two fixtures normalise to identical lists), `test_first_mismatch_named` (core fixture with one `rd` value changed → index of that line), `test_truncated_core_trace` (core shorter → index = its length), `test_extra_core_lines` (core longer → mismatch at Spike's length).
- [ ] **Step 3: Run** `python3 -m unittest py/tests/test_spike_diff.py` → fails (module missing).
- [ ] **Step 4: Implement** `py/spike_diff.py`.
- [ ] **Step 5: Run** tests → pass. Run `python3 py/spike_diff.py --elf build/sw/rv32ui/add.elf --trace build/trace/fwd/rv32ui/add.trace` → `DIFF CLEAN`.
- [ ] **Step 6: Commit** `git commit -m "Add Spike commit-log normaliser and trace diff"`.

---

### Task 4: Make targets, negative self-test, CI

**Files:**
- Create: `tools/tests/spike_diff_negative.sh`
- Modify: `Makefile` (`diff`, `test-diff`, `help`, and the CI list: targets `ci` and `ci-profile`), `CLAUDE.md` (make-target table), `docs/arch/background/spike-diff.md` §7 if names changed

**Interfaces:**
- Produces: `make diff TEST=<name> [CFG=...] [MEM_LAT=...]` (runs the program with a trace like `make run`, then `spike_diff.py`); `make test-diff [CFG=...] [MEM_LAT=...] [SEEDS=...]` (every rv32ui program and every hazard program except those that halt; a summary line per program; non-zero exit if any mismatch). The list of compared suites is one make variable, `DIFF_ELF`, that plan 1c extends with the kernels.

- [ ] **Step 1: Write `spike_diff_negative.sh`**: builds `rv32ui/add`, runs it with a trace, flips one hex digit of one `x<rd>=` value in a copy of the trace, runs `spike_diff.py` on the copy → asserts exit 1 and that the output names the PC of the changed line.
- [ ] **Step 2: Run** it → fails (targets missing or script not wired).
- [ ] **Step 3: Implement** the make targets; `test-diff` runs programs in parallel like the runner.
- [ ] **Step 4: Run** `make test-diff CFG=stall`, `make test-diff CFG=fwd`, and both with `MEM_LAT=random SEEDS=3` → all clean. `tools/tests/spike_diff_negative.sh` → passes. If a program mismatches, it is a core bug (or a normaliser bug shown by the fixtures): debug with `superpowers:systematic-debugging`; never mask it.
- [ ] **Step 5: CI**: the CI command list lives in the Makefile targets `ci` and `ci-profile`, and CI runs `make ci`. Extend `ci-profile` with `make test-diff` for `stall` and `fwd` (fixed latency) and `ci` with the negative self-test; leave `ci.yml` as it is.
- [ ] **Step 6: Commit** `git commit -m "Add Spike diff targets and CI"`.

---

### Task 5: Completion

- [ ] **Step 1: Docs**: `README.md` (root) lists Spike among the standards used; roadmap Phase 1 row marks 1b done; `make help` lists `diff`, `test-diff`.
- [ ] **Step 2: Full local run**: `make doctor lint test-ip`, `make test-isa test-diff` for `stall` and `fwd` → all pass.
- [ ] **Step 3: Squash** to one commit naming the concept (Spike as reference model, trace comparison) and the outcome.
- [ ] **Step 4: Push and open the PR** after the author agrees; PR description names the concept.
