# Phase 1 — 5-stage pipeline: design

Date: 2026-12-11 · Status: approved 2026-12-11 · Scope: Phase 1 of the [roadmap](2026-12-03-roadmap.md), split into four plans (1a–1d) · Parent: [strategy](2026-12-03-riscv-core-strategy-design.md)

## Intent

Phase 0 left a working multi-cycle RV32I core with a full program-running flow. Phase 1 rebuilds the core as a 5-stage in-order pipeline (IF, ID, EX, MEM, WB) and gives the project the tools to show *why* it is faster: a cycle-accurate comparison with the Spike reference simulator, a C runtime with in-repo kernels, hardware counters read by software, and a synthesis cost indicator. The author learns pipelining, hazards, forwarding, stalls and flushes by reviewing docs and RTL; every claim about CPI comes with a method and a cost.

Phase 1 is split into four plans so that each one can be picked up by a fresh agent with no access to the conversation that produced this design. This document is the shared reference for all four: it fixes the decisions and the contracts between the plans. Each plan restates what it needs from here.

## Goals

- A 5-stage in-order pipelined RV32I core with the same external interface as the Phase 0 core (two OBI ports, RVFI retire report).
- Two build-time profiles of the pipeline, **stall-only** and **forwarding**, selected with `CFG=<profile>`; the Phase 0 core stays available as a third profile.
- rv32ui passes on every profile with fixed and random memory latency.
- The retire trace of every passing rv32ui program matches Spike's commit log.
- C programs run on the core: startup code, stack, calling convention, a console for output.
- `mcycle`, `minstret` and a small set of stall counters, read by software with `csrr`.
- A CPI table over in-repo kernels for every profile, with a cost column from Yosys and the memory-latency model stated.
- Yosys synthesizability check of every profile in CI.

## Non-goals

- Traps, exceptions, interrupts, writable CSRs, M and C extensions, `fence.i` (Phase 2).
- Branch prediction beyond the fixed "predict not taken" (Phase 3).
- CoreMark, Embench (Phase 3). Caches, AXI4 (Phase 4).
- A deeper instruction prefetch queue (approach B below).
- Timing closure. Yosys gives a cell count and a logic depth, nothing more.

## Anti-goals

- Hazard bugs hidden by the test environment, e.g. inserting `nop`s in tests or excluding rv32ui bypass tests.
- A CPI number without its memory-latency model, workload and cost column.
- Counters whose values cannot be explained: the stall counters must account for every lost cycle (section 1c).
- A pipeline concept appearing in RTL before its doc has been read (read-before-build checkpoint in every plan).

## Constraints

Everything in `CLAUDE.md` and the project skills (`rtl-writing`, `hardware-testing`, `doc-writing`) applies. In particular: one branch per plan, squashed at completion; every new tool pinned in `tools/versions.env`, installed by the setup scripts, checked by `make doctor`, explained in `docs/setup.md`; CI runs the same make targets as a local machine. Each plan updates the make-target table in `CLAUDE.md`, `make help`, and the reading path `docs/arch/README.md` for what it adds.

## Approaches

### How the pipeline talks to memory (decided: A)

OBI answers at the earliest one cycle after a request is granted, so every memory access spans two cycles.

- **A. Request in one stage, response in the next.** Fetch requests in IF; the instruction arrives in ID. Loads and stores request in MEM; the response arrives in WB. A small fetch buffer (two entries) holds instructions that arrive while ID is stalled and drops instructions made useless by a redirect. Hazard penalties match the textbook: one bubble for a load followed by a use, two for a taken branch resolved in EX. **Chosen by the author:** keeps CPI comparable with standard material and keeps the focus on hazards.
- **B. Decoupled prefetch unit** with a deeper queue and several outstanding requests, as production cores have. Better under slow memory, but a sub-block of its own that distracts from hazards. Rejected for Phase 1.
- **C. One outstanding request**, each fetch waits for the previous response. Simplest, but CPI stays near 2 and the pipeline barely shows. Rejected.

### How software reads cycle and instruction counts (decided: A)

- **A. Read-only `csrr` of the counter CSRs**, brought forward from Phase 2. Software reads the counter before and after a kernel and subtracts, as real benchmarks do. **Chosen by the author.** Costs one early concept (CSRs) with its own short doc.
- **B. Counters visible to the testbench only**, printed at the end of a run. No ISA change, but counts cover startup code, software cannot see them, and Phase 3 would need A anyway. Rejected.

### How Phase 1 is split (decided: four plans)

The author asked for four plans: **1a pipeline**, **1b Spike comparison**, **1c software (C runtime, counters, kernels, CPI table)**, **1d Yosys**. Builder's call on order, from the dependencies (section "Plans and order").

## Plans and order

```mermaid
flowchart LR
    P["feat/phase1-plans<br/>this design + 4 plans"] --> A["1a pipeline<br/>feat/phase1a-pipeline"]
    A --> B["1b Spike comparison<br/>feat/phase1b-spike"]
    A --> D["1d Yosys check<br/>feat/phase1d-yosys"]
    B --> C["1c software + CPI<br/>feat/phase1c-software"]
    D --> C
```

- **1a** comes first: every other plan uses the `CFG` profiles it introduces.
- **1b** and **1d** need only 1a. They are independent of each other.
- **1c** comes last: its kernels must also pass the Spike comparison (1b), and its CPI table needs the cost column (1d).
- Execution order: 1a → 1b → 1d → 1c. The labels stay as the author named them.
- Each plan branches from up-to-date `main` after its predecessors are merged. If a predecessor is not merged yet, branch from it and say so in the PR description (`CLAUDE.md` git rules).
- This design and the four plans are committed on `feat/phase1-plans` and merged to `main` before 1a starts, so every agent finds them there. The roadmap row for Phase 1 is updated on the same branch to point at the four plans.
- Each plan's first task is "re-read `main`": check that the interfaces it inherits (section "Contracts") still hold, and stop and report if one does not.

## Contracts between the plans

These are fixed here so that the plans can be written and executed independently. A plan that needs to change one stops and reports to the author.

| # | Contract | Introduced by | Used by |
|---|---|---|---|
| C1 | Core interface unchanged from Phase 0: `clk_i`, `rst_ni`, `instr_obi`, `data_obi` (OBI manager modports), `rvfi_o` (`sparecore_pkg::rvfi_t`), parameter `BOOT_ADDR` | Phase 0 | all |
| C2 | Build profiles: `CFG=<profile>` on every simulation and synthesis make target | 1a | 1b, 1c, 1d |
| C3 | Retire trace format of `docs/arch/background/test-flow.md` §3.3, unchanged; identical for every profile on a passing program | Phase 0 | 1b, 1c |
| C4 | Halt behaviour of `docs/arch/core-simple.md` §5.1, unchanged at the core boundary, made precise in the pipeline | Phase 0, 1a | 1b, 1c |
| C5 | Spike comparison targets and the normalised trace form | 1b | 1c |
| C6 | Synthesis target and its per-profile report (cells, logic depth) | 1d | 1c |
| C7 | Counter CSRs, console address, C runtime result convention | 1c | Phase 2, 3 |

### C2 — Build profiles

- A package `sparecore_cfg_pkg` defines a packed struct `cfg_t` and one named `localparam cfg_t` per profile. Fields in Phase 1: which core (`simple` or `pipeline`) and whether forwarding is on. Later phases add fields (branch predictor, caches); a field added later must default to the Phase 1 behaviour in the existing profiles.
- Profiles in Phase 1: `simple` (the Phase 0 core), `stall` (pipeline, no forwarding), `fwd` (pipeline with forwarding). Default `CFG=fwd`.
- Make: `CFG` selects the profile for `sim-build`, `run`, `test-smoke`, `test-isa` (and, from later plans, the Spike, synthesis and CPI targets). Each profile builds into its own directory, `build/sim/<profile>/`, so profiles do not overwrite each other.
- The mechanism by which the profile name reaches the RTL (FuseSoC parameter, define, generate in `tb_top`) is left to 1a, as long as the core's port list does not change with the profile.
- CI runs `test-smoke` and `test-isa` (fixed, and random with 3 seeds) for every profile.

### C4 — Precise halt

The Phase 0 core stops on any condition that RISC-V would turn into an exception (illegal instruction, misaligned access or target, error response) and reports a halt record on `rvfi_o`. In the pipeline:

- A condition is attached to the instruction that caused it and acted on only when that instruction reaches the retire point. An instruction on a wrong path that is flushed never halts the core.
- When the halting instruction reaches the retire point, the halt record is reported exactly as in Phase 0 and every younger instruction is discarded.
- No instruction younger than the halting one changes architectural state: no register write, no retirement, and **no store sent to memory**. This is the property Phase 2's precise exceptions build on. The mechanism (for example, the data port sends no request while an older access is still waiting for a response that might carry an error) is left to 1a; the requirement is not.
- The smoke programs' expected results (`sw/smoke/expected.txt`) stay unchanged for every profile.
- The testbench's end-of-run rule (`docs/arch/background/test-flow.md` §5, rule 3: the run ends at the first retirement after the `tohost` write is granted, which is that store) must still hold. The data-port rule above guarantees it: when the store is granted, no older instruction is still waiting to retire after it.

### C5 — Spike comparison

- Spike runs the same ELF with RAM at `0x8000_0000`, 1 MiB, and the console region of C7 backed by memory so console stores succeed in Spike.
- A Python script brings Spike's commit log and the core's retire trace to one *normalised* form: per retired instruction, the PC, the encoding, the register written and its value, and for memory accesses the address and, for stores, the data. Spike's boot-ROM instructions before `0x8000_0000` are dropped; Spike's log is cut after the `tohost` store (Spike polls `tohost` and keeps executing the spin loop for a while).
- The script reports the first mismatching instruction with a few lines of context from both sides, and exits non-zero.
- Values that legitimately differ between Spike and the core are masked by rule, each rule documented: in Phase 1 only the result of a counter CSR read (added by 1c).
- Make targets: `make diff TEST=<name> [CFG=...]` for one program; `make test-diff [CFG=...]` for every passing program (rv32ui in 1b; 1c adds the kernels). CI runs `test-diff` for the pipeline profiles.

### C6 — Synthesis

- `make synth [CFG=...]` synthesizes the core of one profile with Yosys to generic gates and fails on any synthesis error, inferred latch, combinational loop, undriven or multiply-driven signal.
- It writes `build/synth/<profile>/report.txt` with the total cell count, the cell count per top-level submodule, and the logic depth (longest combinational path in cells). A machine-readable summary (`summary.json`) carries the same numbers for 1c.
- CI runs `make synth` for every profile.

### C7 — Counters, console, C runtime

- **Counter CSRs** (read with `csrr rd, <csr>`, that is `csrrs rd, csr, x0`): `mcycle`/`mcycleh` (`0xB00`/`0xB80`), `minstret`/`minstreth` (`0xB02`/`0xB82`), `mhpmcounter3..6` and their high halves (`0xB03..0xB06`, `0xB83..0xB86`), and the user-mode aliases `cycle`, `instret` (`0xC00`, `0xC02`, `0xC80`, `0xC82`). All 64 bits. Every other CSR access, and any CSR write, still halts as an illegal instruction.
- **Console**: a write-only word at `CONSOLE_ADDR = 0x4000_0000` (in `sparecore_pkg`); a byte store to it prints that character. Handled in the simulation memory model, outside RAM. The address must not clash with a default device of Spike; 1c checks this.
- **C result**: `main` returns 0 for pass and n > 0 for failure n; the startup code writes `1` or `(n << 1) | 1` to `tohost`, the same encoding as riscv-tests.

## 1a — Pipeline (`feat/phase1a-pipeline`)

**New concepts:** pipelining and pipeline registers; CPI and pipeline fill; structural, data and control hazards; stalls and bubbles; flushes; forwarding; load-use hazard; predict-not-taken; build-time configuration profiles.

**Docs written first** (read-before-build checkpoint before any RTL):
- `docs/arch/background/pipelining.md` (background): pipelining, CPI, the three hazard kinds, stalls, flushes, forwarding, with instruction × cycle tables for each case on this design's timing.
- `docs/arch/core-pipeline.md` (design): the core top, its stages, hazard and forwarding control, the profiles, halt behaviour, CPI per instruction class.
- A design doc for each RTL module that has its own unit testbench, at least the fetch unit (`docs/arch/blocks/fetch.md`): fetch buffer, outstanding requests, discarding after a redirect.

**Decisions:**
- Stages IF, ID, EX, MEM, WB. Memory timing per approach A: fetch request in IF, instruction in ID; data request in MEM, response in WB. Retire point is WB.
- The fetch unit keeps requests in flight back to back and owns a two-entry buffer. It sends a request only when there is room for its response, so OBI responses never need back-pressure. On a redirect, responses still in flight for the old path are discarded. A request waiting for its grant cannot be withdrawn (OBI rule 1): it waits for the grant and its response is discarded.
- Register file written in WB and read in ID; a write in WB is visible to a read in ID in the same cycle (the register file passes the written value through). This is the textbook "write in the first half, read in the second half" and is part of both pipeline profiles, not of forwarding.
- `stall` profile: an instruction in ID waits while an older instruction in EX or MEM will write one of its source registers.
- `fwd` profile: results are forwarded from MEM and WB to the EX operands (including store data and branch operands); a load followed directly by a use of its result stalls one cycle.
- Branches and jumps resolved in EX with predict-not-taken: a taken branch, `jal` or `jalr` flushes IF and ID (two bubbles at the fastest memory).
- `fence` is a no-op (single in-order memory port, no caches).
- Reuse `rv_alu`, `rv_branch_cmp`, `rv_regfile`, `rv_decoder`, `rv_lsu_align` from `hw/ip/rv_common`. The execute step and the retire report are shared by both cores, as `sparecore_execute` and `sparecore_retire_report` in `hw/ip/core_common`. The pipeline lives in `hw/ip/core_pipeline/`.
- The simple core stays in the repo as profile `simple`.

**Explore it:** `make pipeview TEST=<name> [CFG=...]` writes an instruction × cycle markdown table of the run (stage of each instruction in each cycle) from a per-cycle log the testbench writes on request (`+PIPE=<file>`), so a stall or a flush can be read directly. It shows the same program under `stall` and `fwd`. The testbench reads the stage contents through hierarchical references into the core (simulation only), so the core gets no extra ports and C1 holds.

**Tests:**
- Unit testbench of the fetch unit: random grant and response latency, random redirects, checks that the instruction stream equals the expected PC sequence with nothing lost, duplicated or out of order.
- Pipeline hazard smoke programs (assembly, self-checking): back-to-back dependencies at distance 1, 2, 3; load followed by use; load followed by store of the loaded value; branch and `jalr` depending on a just-computed register; taken branch with a store in its shadow that must not happen. rv32ui's bypass tests already cover much of this; these programs make each case readable on its own in `pipeview`.
- Cycle counts of the hazard programs: the testbench prints the cycle count of the run with its result. At `MEM_LAT=fixed`, each hazard program has an expected cycle count per profile, derived by hand in `core-pipeline.md` §5, and the runner checks it. This catches a pipeline that is correct but stalls more than it should, before the counters of 1c exist.
- For every rv32ui program and profile: the retire trace equals the `simple` profile's trace (fixed and random latency). This is the correctness reference until 1b brings Spike.

**Exit criteria:** lint clean; unit testbenches pass; smoke programs give their expected results and rv32ui passes for `simple`, `stall` and `fwd`, fixed and random latency (3 seeds); traces equal the `simple` traces; CI runs all of it; docs reviewed and in the reading path.

## 1b — Spike comparison (`feat/phase1b-spike`)

**New concepts:** instruction-set simulator (ISS) and reference model; Spike's commit log; comparing against a reference by trace (offline) versus in lockstep; why this catches bugs that self-checking tests miss.

**Docs written first:** `docs/arch/background/spike-diff.md` (background): what Spike is, its commit log, the normalised form (C5), what the comparison can and cannot catch, worked example of a mismatch. `docs/arch/background/test-flow.md` §2.6 updated to point to it.

**Decisions:**
- Spike installed from source at a pinned commit by `tools/install-pinned.sh` (prerequisite: device-tree compiler, via `Brewfile` and the Ubuntu script); `SPIKE_COMMIT` in `tools/versions.env`; `make doctor` checks it; `docs/setup.md` explains it; CI caches it with the rest of `tools/install`.
- Offline comparison of complete logs (C5), not lockstep co-simulation: simpler, enough for Phase 1, and the first mismatch is just as easy to find. Lockstep is noted in the doc as the alternative.
- A negative self-test (like `tools/tests/doctor_negative.sh`): a trace with one corrupted register value makes the diff fail and name that instruction.

**Exit criteria:** `make test-diff` clean on all rv32ui programs for `stall` and `fwd`; negative self-test passes; CI runs both; tool setup reproducible on macOS and Ubuntu.

## 1d — Yosys check (`feat/phase1d-yosys`)

**New concepts:** logic synthesis to generic cells; what a cell count and a logic depth tell you and what they do not (no technology, no timing, no area in µm²); synthesizability rules that simulation does not enforce (latches, loops, multiple drivers).

**Docs written first:** `docs/arch/background/synthesis.md` (background).

**Decisions:**
- Yosys pinned like the other tools. Its own SystemVerilog front end does not accept everything this project uses (packages, packed structs, interfaces); the pinned setup therefore includes either the `yosys-slang` front end or `sv2v` as a converter. Builder's choice, recorded in `docs/setup.md` with the reason.
- Synthesis top: a wrapper with plain ports (like the existing lint top), one per profile, so the interface ports do not reach Yosys.
- The register file (32 × 32 flip-flops) dominates the cell count. The per-submodule breakdown (C6) makes the cost of forwarding or hazard logic visible on its own.

**Exit criteria:** `make synth` passes for every profile and writes the C6 report; a negative test (a small module with an inferred latch) makes the check fail; CI runs it.

## 1c — Software, counters, CPI (`feat/phase1c-software`)

**New concepts:** C runtime (startup code, sections `.data`/`.bss`, stack, the `ilp32` calling convention, `libgcc` for operations RV32I lacks such as multiply); memory-mapped I/O (console); CSRs and the `Zicsr` read instruction, limited to counters; the standard counters (`Zicntr`, `Zihpm`) and reading a 64-bit counter on RV32; CPI stack (accounting for every lost cycle); performance measurement method.

**Docs written first:**
- `docs/arch/background/c-runtime.md` (background): startup code, linker script additions, stack, calling convention, console, result convention (C7).
- `docs/arch/background/counters.md` (background): CSRs, `csrr`, the counters of C7, the high/low read sequence, the CPI stack, how a measurement is taken.

**Decisions:**
- Decoder: CSR instructions become legal only in the C7 form. Implemented in both core kinds, so `simple` keeps running every program and gives the baseline row of the CPI table.
- `minstret` read by an instruction equals the number of instructions retired before it (checkable against the `order` field of its trace line). `mcycle` counts every cycle after reset release.
- **CPI stack.** Each cycle in which no instruction retires is attributed to exactly one cause, counted in one `mhpmcounter`: 3 data-hazard stall, 4 control-hazard flush, 5 instruction-fetch wait, 6 data-memory wait. Then `mcycle − minstret` equals the sum of the four counters exactly; the cycles before the first instruction arrives count as fetch wait. The runner checks this identity on every kernel run. For `simple`, the cause counters are defined as "cycles in each state" where they apply, or stay 0, documented.
- Kernels in `sw/kernels/`, C, each self-checking, each stating the hazard it stresses: for example a dependent arithmetic chain (forwarding), array sum (load-use), a branchy sort or search (control hazards), recursion (calls and stack), a multiply-heavy loop through `libgcc` (call overhead). Builder picks the set, 4 to 6 kernels, each running in well under a million cycles.
- Each kernel reads the counters around its measured region and prints them on the console in a fixed line format the runner parses.
- `make cpi` builds every profile, runs every kernel at `MEM_LAT=fixed`, and writes a markdown table: kernel × profile, instructions, cycles, CPI, the four lost-cycle counters, and the cost columns (cells, logic depth) from C6. The memory-latency model is stated in the table header. A second table at `MEM_LAT=random` with a fixed seed shows the effect of slow memory.
- The generated tables are committed in `docs/plans/<date>-phase1-results.md` with the command that regenerates them and a short reading of the numbers (what forwarding buys, what it costs).
- The Spike comparison (C5) masks counter-read values and runs on the kernels too.

**Exit criteria:** kernels pass on every profile, fixed and random latency; `make test-diff` clean on the kernels; CPI-stack identity holds on every run; `make cpi` regenerates the committed tables; CI runs kernels, diff and `make cpi` (it checks that the table is produced, not its numbers).

## Reality check

- **Forwarding's CPI gain depends on the workload.** Compiled code at `-O2` often spaces dependent instructions; the dependent-chain kernel exists to show the upper bound, the others the typical case. The results doc says which is which.
- **Fixed-latency memory is optimistic.** The fastest OBI memory answers in one cycle with no wait; the random-latency table shows how much of the pipeline's gain survives slow memory, which motivates the caches of Phase 4.
- **Cell count is not area or speed.** Forwarding adds multiplexers in front of the ALU, on the critical path. Logic depth is the only hint of that; the results doc says so.
- **The trace comparison sees only architectural state.** A pipeline that is correct but slower than it should be (an unnecessary stall) passes every trace comparison. The expected cycle counts of the hazard programs (1a), the CPI stack (1c) and `pipeview` are the tools for that.

## Left to the builder

- RTL module split inside the pipeline, and therefore which design docs exist beyond `core-pipeline.md` and `fetch.md`.
- How `CFG` reaches the RTL (C2), make variable plumbing, build directory names beyond `build/sim/<profile>/`.
- The `pipeview` log format and table window (whole run or a cycle range).
- Spike's exact command line and log parsing; Yosys front end (`yosys-slang` or `sv2v`); exact pinned versions (latest stable at execution time).
- The kernel set, within the guidance of 1c; the console line format.
- Whether the `simple` profile is removed at some later phase (not in Phase 1).
