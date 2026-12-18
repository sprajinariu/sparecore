# Phase 1a — 5-Stage Pipeline Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A 5-stage in-order pipelined RV32I core, selectable as profile `stall` (no forwarding) or `fwd` (forwarding) next to the Phase 0 core (`simple`), passing smoke, hazard and rv32ui programs with fixed and random memory latency and producing the same retire trace as the Phase 0 core.

**Architecture:** IF/ID/EX/MEM/WB. Every memory access spans two stages: fetch request in IF, instruction in ID; data request in MEM, response in WB. A fetch unit keeps requests in flight back to back and owns a two-entry buffer. A hazard unit decides ID stalls and EX forwarding. Branches resolve in EX with predict-not-taken. Faults travel with their instruction and halt the core at WB, precisely. A config package selects the core and its features at build time (`CFG=<profile>`).

**Tech Stack:** SystemVerilog, Verilator 5, FuseSoC, verible, Python 3 (runner, pipeview), xPack RISC-V GCC.

**Spec:** [2026-12-11-phase1-pipeline-design.md](2026-12-11-phase1-pipeline-design.md), sections "Contracts" (C1–C4) and "1a". Strategy: [2026-12-03-riscv-core-strategy-design.md](2026-12-03-riscv-core-strategy-design.md).

**Branch:** `feat/phase1a-pipeline` from up-to-date `main` (which must contain the Phase 1 design and plans). Squash to one commit at the end; no `Co-Authored-By` trailers.

## New concepts (author reads these before any RTL is written — Task 1 checkpoint)

| Concept | Where it is taught |
|---|---|
| Pipelining, pipeline registers, CPI, pipeline fill | `docs/arch/background/pipelining.md` |
| Structural, data and control hazards; stalls, bubbles, flushes; forwarding; load-use hazard; predict-not-taken | `docs/arch/background/pipelining.md` |
| This core's pipeline: stages, memory timing, hazard handling, precise halt, profiles | `docs/arch/core-pipeline.md` |
| Fetch unit: requests in flight, fetch buffer, discarding after a redirect | `docs/arch/blocks/fetch.md` |
| Hazard unit: stall and forwarding decisions | `docs/arch/blocks/hazard.md` |
| Build-time configuration profiles | `docs/arch/core-pipeline.md` §6 |

## Global Constraints

- Everything in `CLAUDE.md` and `.claude/skills/{rtl-writing,hardware-testing,doc-writing}/SKILL.md`. Read them first.
- RTL: `logic` only, `always_ff`/`always_comb`, `unique case` + `default`, named ports, `_i`/`_o`, `clk_i`, `rst_ni`, SPDX header, lint-clean under `verilator -Wall -Wno-UNUSED` and verible.
- Profile names, exactly: `simple`, `stall`, `fwd`. Default `CFG=fwd`.
- Core interface unchanged (contract C1): `clk_i`, `rst_ni`, `obi_if.manager instr_obi`, `obi_if.manager data_obi`, `output sparecore_pkg::rvfi_t rvfi_o`, parameter `BOOT_ADDR`. The pipeline core adds only parameter `CFG`.
- Retire trace format unchanged (C3, `docs/arch/background/test-flow.md` §3.3). Expected results in `sw/smoke/expected.txt` unchanged for every profile (C4).
- `hw/ip/rv_common/*` blocks are reused unchanged. `rv_regfile` keeps "no write-to-read bypass"; the pass-through needed by the pipeline lives in the pipeline core.
- No test may be weakened or excluded to make the pipeline pass. `sw/isa/exclusions.txt` is not touched.
- Every new make target goes in `make help` and the `CLAUDE.md` make-target table; every new doc in `docs/arch/README.md`.

## Review Focus

1. **A taken branch whose fetch request is still waiting for its grant** (random latency): the held request must stay stable until granted and its response must be discarded, not executed. Pinned by: Task 2 test `redirect_while_ungranted`.
2. **A store in the shadow of a halting instruction** (illegal instruction, misaligned address, data error): the store must never reach the data port. Pinned by: Task 4 hazard programs `halt_shadow_store` and `err_shadow_store`, judged by the leaked-access check in `tb_top` (Task 4 Step 3). The result line alone cannot show the bug: the halt record ends the run with the expected trap line whether or not the store leaked.
3. **A load followed directly by its use while the load's response is late** (random latency): the use must see the loaded value. Pinned by: Task 5 program `load_use`, run with `MEM_LAT=random SEEDS=3`.
4. **A one-instruction loop** (`1: j 1b`, the end of every test): pipeview and the trace must still identify each dynamic instance. Pinned by: Task 7 test `test_selfloop`.
5. **An unknown profile name** (`CFG=fast`): must fail before building, naming the valid profiles. Pinned by: Task 4 step "unknown profile".
6. **EX held by a slow grant in MEM while the WB instruction it forwards from retires** (random latency): the forwarded value must not be lost. Pinned by: Task 6 Step 2 and program `fwd_held`, run with `MEM_LAT=random SEEDS=3`.

---

### Task 1: Re-read main, concept docs — read-before-build checkpoint

**Files:**
- Create: `sw/hazard/*.S` (the hazard programs listed in Step 3; sources only, Task 4 adds the build rule)
- Create: `docs/arch/background/pipelining.md` (background template), `docs/arch/core-pipeline.md`, `docs/arch/blocks/fetch.md`, `docs/arch/blocks/hazard.md` (design template), WaveDrom sources and SVGs in `docs/arch/figures/` as needed
- Modify: `docs/arch/README.md` (rows 5–8, "Phase 1")

**Interfaces:**
- Produces: `core-pipeline.md` §5 is the contract for Tasks 4–6, including the **hand-derived cycle counts** of every hazard program at `MEM_LAT=fixed` for `stall` and `fwd` (Task 5 pins them). `fetch.md` §3 is the contract for Task 2, `hazard.md` §3 for Task 3.

- [ ] **Step 1: Re-read `main`.** `git checkout main && git pull && git checkout -b feat/phase1a-pipeline` (or branch from `feat/phase1-plans` if it is not merged yet). Confirm the C1 port list in `hw/ip/core_simple/rtl/sparecore_core_simple.sv`, the trace format in `dv/sv/tb_top.sv`, and that `make test-isa` passes. If any differs from this plan, stop and report.
- [ ] **Step 2: Write `pipelining.md`.** Background template, all 8 sections. Concept: the laundry analogy is not used; start from the simple core's 3–5 cycles per instruction and show five instructions overlapping. Then each hazard kind with an instruction × cycle markdown table on *this* design's timing: data hazard at distance 1 (stall-only: 2 bubbles; forwarding: 0), load-use (stall-only: 2; forwarding: 1), taken branch (2 bubbles, both profiles). Define CPI, bubble, stall, flush, forwarding before use. §6 compares stall-only, forwarding, and branch resolution in ID vs EX. §7 points to `core-pipeline.md`.
- [ ] **Step 3: Write the hazard programs**, because the cycle counts below are counts of real programs. Each is a few instructions around one hazard, using `sw/env/riscv_test.h`, self-checking, with a distinct `TESTNUM` per check: `raw_dist1`, `raw_dist2`, `raw_dist3` (an `add` consumed 1, 2, 3 instructions later), `load_use`, `load_store` (load then store of the loaded value), `branch_dep` (branch on a register written by the previous instruction), `jalr_dep` (`jalr` through a register computed by the previous instruction), `branch_shadow_store` (taken branch followed by a store of a fail value to `tohost`, which must be flushed), `fwd_held` (a producer, a store, then a consumer of the producer's result, repeated, so that random grants hold EX while the producer retires), `halt_shadow_store` (an illegal instruction `.word 0` directly followed by a store of 1 to `tohost`; not `unimp`, which assembles to `c0001073`) and `err_shadow_store` (a load from `0x100`, which gets an error response, directly followed by a store of 1 to `tohost`). Assemble them by hand into `build/` and run them on the simple core to check their results and count their retired instructions from the trace.
- [ ] **Step 3b: Write `core-pipeline.md`.** Design template, all 9 sections. §3 port table (C1 + `CFG`). §4 Mermaid block diagram (fetch unit, ID with decoder and register file, hazard unit, EX with ALU and branch compare, MEM with load/store alignment and data port, WB) and the choices of this plan (memory timing, WB→ID register pass-through, branch in EX, fault handling). §5: per-stage table of what happens; how a fault becomes a halt (rules of Task 4 Step 4); a WaveDrom figure of `add`, `lw`, dependent `add`, taken `beq` at fixed latency for `fwd`; a CPI table per instruction class for each profile; and a table **"Hazard programs: expected cycles"** with one row per passing hazard program and columns: retired instructions N, data-hazard bubbles and control bubbles for `stall` and for `fwd`, and the resulting cycles. The rule, derived once in the doc with a full pipeline table for one program: the first instruction retires in cycle 4 (cycles numbered from 0), so a run takes `N + 4 + bubbles` cycles. §6 the `cfg_t` fields and the three profiles. §7 what forwarding costs (muxes in front of the ALU) and buys. §8 limitations (no traps, predict-not-taken only, fence no-op, one outstanding data access).
- [ ] **Step 4: Write `fetch.md` and `hazard.md`.** Design template each. `fetch.md`: credit rule (request only while responses in flight + buffered entries < 2), same-cycle pass-through when the buffer is empty, redirect and halt behaviour, WaveDrom of a redirect with a response in flight. `hazard.md`: the stall table and forwarding table of Task 3 as decision tables.
- [ ] **Step 5: Update `README.md`** reading path: `pipelining` → `core-pipeline` → `fetch` → `hazard`, each "Phase 1".
- [ ] **Step 6: Render and review.** `make docs`; every new JSON has an SVG. Dispatch a fresh reviewer per the `doc-writing` skill ("experienced digital designer new to CPUs") on the four docs; fix what it flags.
- [ ] **Step 7: Commit** `git commit -m "Add Phase 1a concept docs: pipelining, core pipeline, fetch, hazards"`.
- [ ] **Step 8: CHECKPOINT.** Stop. Hand the author the four docs in reading order, one line each. Do not start Task 2 until the author says to proceed; fold in feedback first.

---

### Task 2: Fetch unit

**Files:**
- Create: `hw/ip/core_pipeline/rtl/sparecore_fetch.sv`, `hw/ip/core_pipeline/core_pipeline.core` (name `sparecore:core:pipeline:0.1.0`, fileset `rtl` depending on `sparecore:pkg:pkg`, `sparecore:ip:obi`, `sparecore:ip:rv_common`; targets `sim_sparecore_fetch` with `MEM_LAT=random` and `sim_sparecore_fetch_fixed` with `MEM_LAT=fixed`; every `sim_*` target of this file lists the `MEM_SEED` parameter, because `make test-ip` passes it to all targets of a `.core` that mentions it)
- Test: `hw/ip/core_pipeline/tb/tb_sparecore_fetch.sv` (uses `dv/sv/obi_mem_model.sv` on its instruction port, random latency)

**Interfaces:**
- Produces:
```systemverilog
module sparecore_fetch #(parameter logic [31:0] BOOT_ADDR = sparecore_pkg::BOOT_ADDR) (
  input  logic clk_i, input logic rst_ni,
  obi_if.manager instr_obi,
  output logic valid_o,          // an instruction is presented to ID
  input  logic ready_i,          // ID takes it at the end of this cycle
  output logic [31:0] pc_o, output logic [31:0] insn_o,
  output logic err_o,            // fetch response had err (insn_o = 0)
  input  logic redirect_i,       // EX: taken branch/jump; drop everything, next fetch at redirect_pc_i
  input  logic [31:0] redirect_pc_i,
  input  logic halt_i            // stop issuing requests from the next cycle; valid_o goes 0
);
```
- Behaviour: requests at most while `in_flight + buffered < 2`; a response is presented on `valid_o` in the cycle it arrives if the buffer is empty; when `redirect_i` is high the presented instruction is dropped whatever `ready_i` is, every in-flight response is discarded, and the first request to `redirect_pc_i` goes out the next cycle (or after a held, ungranted request is granted — OBI rule 1). The data port is not touched.

- [ ] **Step 1: Write the testbench** `tb_sparecore_fetch` with a scoreboard: a reference model of the expected PC stream (sequential +4, replaced by the redirect target after each redirect) and the image word at each PC. `ready_i` random (50 %), `redirect_i` random (5 %) to random word-aligned in-RAM targets. Checks with `!==`: every accepted `{pc_o, insn_o}` equals the next expected; no PC skipped, duplicated or out of order; `instr_obi` address-phase signals stable while `req && !gnt`; after `halt_i`, no new `req` rises. Named sub-tests, each counted: `straight_line` (no redirects, ready always 1: in the `_fixed` target, one instruction per cycle after the first, asserted by cycle count), `random_ready`, `random_redirect`, `redirect_while_ungranted` (redirect asserted while `req && !gnt`; the held response must not be accepted), `halt`, `fetch_err` (an address outside RAM gives `err_o=1, insn_o=0`). Ends with `ALL TESTS PASSED` or `$fatal`.
- [ ] **Step 2: Run** `fusesoc run --build-root build/fusesoc --target sim_sparecore_fetch sparecore:core:pipeline` → fails to build (module missing).
- [ ] **Step 3: Implement `sparecore_fetch`** per the interface above and `fetch.md`.
- [ ] **Step 4: Run** the target with `--MEM_SEED=1`, `2`, `3` → `ALL TESTS PASSED` each. `make test-ip` picks it up and passes.
- [ ] **Step 5: Lint.** Add `sparecore_fetch` to `make lint` (its own `--top-module` run with the packages and `obi_if.sv`; add a plain-port lint top in `hw/ip/core_pipeline/lint/` if Verilator needs one for the interface port) → clean.
- [ ] **Step 6: Commit** `git commit -m "Add pipeline fetch unit with two-entry buffer"`.

---

### Task 3: Hazard unit

**Files:**
- Create: `hw/ip/core_pipeline/rtl/sparecore_pipe_pkg.sv` (add to `core_pipeline.core` before the RTL), `hw/ip/core_pipeline/rtl/sparecore_hazard.sv`
- Test: `hw/ip/core_pipeline/tb/tb_sparecore_hazard.sv`, target `sim_sparecore_hazard`

**Interfaces:**
- Produces:
```systemverilog
package sparecore_pipe_pkg;
  typedef enum logic [1:0] {FWD_NONE, FWD_MEM, FWD_WB} fwd_sel_e;
endpackage

module sparecore_hazard #(parameter bit FORWARDING = 1'b1) (
  // ID: source registers of the instruction in ID (0 = not used, per rv_decoder)
  input  logic       id_valid_i, input logic [4:0] id_rs1_i, input logic [4:0] id_rs2_i,
  // EX: the instruction in EX
  input  logic       ex_valid_i, input logic ex_rd_we_i, input logic [4:0] ex_rd_i,
  input  logic       ex_late_i,  // result known only in WB (load; 1c adds csr reads)
  input  logic [4:0] ex_rs1_i,   input logic [4:0] ex_rs2_i,
  // MEM, WB
  input  logic       mem_valid_i, input logic mem_rd_we_i, input logic [4:0] mem_rd_i,
  input  logic       wb_valid_i,  input logic wb_rd_we_i,  input logic [4:0] wb_rd_i,
  output logic       stall_id_o,              // hold ID, insert a bubble into EX
  output sparecore_pipe_pkg::fwd_sel_e fwd_rs1_o, fwd_rs2_o  // sources of the rs1 and rs2 values in EX (FWD_NONE when FORWARDING=0)
);
```
- Rules (a "match" requires valid, `rd_we`, `rd != 0`, and equal register numbers):
  - `FORWARDING=0`: `stall_id_o` if an ID source matches EX or MEM. `fwd_rs*_o = FWD_NONE`.
  - `FORWARDING=1`: `stall_id_o` only if an ID source matches EX and `ex_late_i`. `fwd_rs1_o` = `FWD_MEM` if `ex_rs1_i` matches MEM, else `FWD_WB` if it matches WB, else `FWD_NONE` (MEM wins: it is younger). Same for `fwd_rs2_o` with `ex_rs2_i`.
  - WB is never a stall reason: the pipeline core passes the WB write through to the ID register read.

- [ ] **Step 1: Write `tb_sparecore_hazard`**: one directed case per row of the two decision tables in `hazard.md` for each `FORWARDING` value (two instances), plus: `x0_never_hazard` (rd = 0 with `rd_we`), `invalid_stage_ignored`, `mem_beats_wb` (both match), `rs1_and_rs2_differ` (rs1 from MEM, rs2 from WB). (That a late instruction in MEM is never a forwarding source cannot be seen at this interface; the core asserts it in Task 6.) Then 10 000 random cases against a reference function written from the rules above.
- [ ] **Step 2: Run** `fusesoc run --build-root build/fusesoc --target sim_sparecore_hazard sparecore:core:pipeline` → fails (module missing).
- [ ] **Step 3: Implement** `sparecore_pipe_pkg` and `sparecore_hazard` (combinational).
- [ ] **Step 4: Run** → `ALL TESTS PASSED`. Add to `make lint` → clean.
- [ ] **Step 5: Commit** `git commit -m "Add hazard unit: ID stall and EX forwarding decisions"`.

---

### Task 4: Pipeline core, stall-only, and build profiles

**Files:**
- Create: `hw/pkg/sparecore_cfg_pkg.sv` (add to `hw/pkg/pkg.core`), `hw/ip/core_pipeline/rtl/sparecore_core_pipeline.sv`, `hw/ip/core_pipeline/lint/sparecore_core_pipeline_lint_top.sv` (plain ports, `parameter bit FORWARDING`)
- Modify: `dv/sv/tb_top.sv`, `dv/dv.core` (depend on both cores; vlogparam `CFG_NAME`), `Makefile`, `py/run_tests.py` (trace dir per profile)

**Interfaces:**
- Consumes: Task 2 `sparecore_fetch`, Task 3 `sparecore_hazard`, `rv_common` blocks.
- Produces:
```systemverilog
package sparecore_cfg_pkg;
  typedef enum logic {CORE_SIMPLE, CORE_PIPELINE} core_e;
  typedef struct packed { core_e core; logic forwarding; } cfg_t;
  localparam cfg_t CFG_SIMPLE = '{core: CORE_SIMPLE,   forwarding: 1'b0};
  localparam cfg_t CFG_STALL  = '{core: CORE_PIPELINE, forwarding: 1'b0};
  localparam cfg_t CFG_FWD    = '{core: CORE_PIPELINE, forwarding: 1'b1};
  function automatic bit   cfg_name_known(string name);  // "simple" | "stall" | "fwd"
  function automatic cfg_t cfg_from_name(string name);   // unknown -> CFG_FWD (caller checks known)
endpackage

module sparecore_core_pipeline import rv32i_pkg::*; #(
  parameter logic [31:0] BOOT_ADDR = sparecore_pkg::BOOT_ADDR,
  parameter sparecore_cfg_pkg::cfg_t CFG = sparecore_cfg_pkg::CFG_FWD
) ( /* C1 ports, same as sparecore_core_simple */ );
```
- `tb_top`: `parameter string CFG_NAME = "fwd"`; `$fatal` at time 0 if `!cfg_name_known(CFG_NAME)`; `generate` instantiates `sparecore_core_simple` or `sparecore_core_pipeline #(.CFG(...))` by `cfg_from_name(CFG_NAME).core`. The instance name is `u_core` in both branches of the generate (Task 7 reads it hierarchically).
- Make: `CFG ?= fwd`; `SIM_DIR := build/sim/$(CFG)`; `sim-build` passes `--CFG_NAME=$(CFG)` to FuseSoC. Traces go to `build/trace/$(CFG)/<suite>/<name>.trace`. If FuseSoC/edalize does not quote a string vlogparam correctly for Verilator, use a vlogdefine `SPARECORE_CFG_NAME` instead and note it in `dv.core`.
- Internal signal names Task 7 reads hierarchically (keep them): `id_valid`, `id_pc` (fetch output), `ex_valid_q`, `ex_pc_q`, `mem_valid_q`, `mem_pc_q`, `wb_valid_q`, `wb_pc_q`, and a per-stage "advanced this cycle" or sequence-tag signal of the builder's choice, documented in a comment.

- [ ] **Step 1: Unknown profile.** Add to `Makefile`: any target using `CFG` first checks `$(CFG)` is one of `simple stall fwd`, else `$(error unknown CFG '$(CFG)': use simple, stall or fwd)`. Run `make sim-build CFG=fast` → that error, exit non-zero.
- [ ] **Step 2: Profiles with the simple core.** Write `sparecore_cfg_pkg`, the `tb_top` generate (the pipeline branch may be stubbed with `$fatal` until Step 4), the make plumbing. Run `make test-smoke test-isa CFG=simple` and `make test-isa CFG=simple MEM_LAT=random SEEDS=3` → all pass, as on `main`.
- [ ] **Step 3: Write the failing check for precise halt.** `tb_top` counts granted data requests and retired loads and stores. At the halt record (counting that cycle's grant too), granted minus retired must be 0, or 1 when that cycle carries a data response with `err` (the halting instruction's own access). The testbench then keeps running for 16 cycles, in which a data grant or a further `rvfi.valid` is an error, and only then prints the unchanged `TEST FAIL trap` line; `end_sim` still reports the cycle of the halt record. A violation is `$fatal` with the message `data access younger than the halting instruction`, and no result line, so the runner reports ERROR. Note the check in `test-flow.md` §5. Add the build rule for `sw/hazard/` and `sw/hazard/expected.txt` with the trap lines of `halt_shadow_store` and `err_shadow_store`. Once the pipeline passes (Step 5), prove the check works: two temporary mutations, each reverted afterwards. (a) MEM sends its request while WB still waits for a response: `err_shadow_store` must be reported as ERROR. (b) As (a), and a faulting instruction leaving EX no longer flushes ID or stops fetching: `halt_shadow_store` must be reported as ERROR too. Mutation (a) alone cannot trip `halt_shadow_store`, because its store is flushed in ID.
- [ ] **Step 4: Implement `sparecore_core_pipeline`** with `CFG.forwarding` ignored (stall-only; hazard unit at `FORWARDING=0`):
  - ID: decoder on the fetch output; register file read with WB pass-through (if WB writes `rd` this cycle and `rd` is a source, use the WB value).
  - EX: ALU, branch compare, jump target, misalignment checks; a taken branch/`jal`/`jalr` raises `redirect` and flushes ID (bubble into EX next cycle).
  - MEM: `rv_lsu_align` builds `be`/`wdata`; data request held until granted. **At most one data access in flight:** MEM sends a request only when WB is not waiting for a data response, or its response arrives this cycle without `err`.
  - WB: waits for the data response of a load or store; writes `rd`; drives `rvfi_o` exactly as `core-simple.md` §3 defines the fields (`pc_wdata` = actual next PC; `rs*_rdata` = the operand values EX used).
  - Faults: fetch error and illegal instruction are attached in ID, misaligned access or target in EX, data `err` in WB. A faulting instruction in EX raises `halt` to the fetch unit and flushes ID; a faulting instruction does not send a data request; at WB it produces the halt record (`valid=1, trap=1`, fields as in `core-simple.md` §5.1) and the core stops (no further requests, no further retirements; responses to requests already granted are accepted and ignored).
  - Stall/flush priority: a redirect from EX wins over an ID stall; a WB wait or MEM grant wait holds every stage behind it. EX acts (redirect, halt) only in the cycle its instruction leaves EX, so a held instruction acts once and only on valid operands.
- [ ] **Step 5: Run** `make lint` (pipeline lint top with `-GFORWARDING=0` and `-GFORWARDING=1`) → clean. `make test-smoke CFG=stall` → every smoke program gives its expected line. `make test-isa CFG=stall` and `make test-isa CFG=stall MEM_LAT=random SEEDS=3` → all pass. `make run TEST=halt_shadow_store CFG=stall` and `TEST=err_shadow_store` → the expected trap lines. Then the mutation check of Step 3.
- [ ] **Step 6: Commit** `git commit -m "Add stall-only 5-stage pipeline core and CFG build profiles"`.

---

### Task 5: Hazard programs and cycle-count checks

**Files:**
- Create: `sw/hazard/cycles.txt`
- Modify: `sw/sw.mk` (suite `hazard`, `HAZARD_ELF`, target `sw-hazard`), `Makefile` (target `test-hazard`), `dv/sv/tb_top.sv` (prints `CYCLES <n>`), `py/run_tests.py` (`--cfg`, `--cycles`)

**Interfaces:**
- Produces: `tb_top` prints `CYCLES <n>` on its own line just before the result line, `n` = number of cycles from reset release to the end of the run. `run_tests.py --cfg <profile> --cycles <file>`: when `--mem-lat fixed`, a test listed in the file for that profile must print exactly that `CYCLES` value, else status `CYCLES` (non-zero exit) with expected and actual in the result column. File format: `<name> <profile> <cycles>`, `#` comments.

- [ ] **Step 1: Write `cycles.txt`** from the "Hazard programs: expected cycles" table of `core-pipeline.md` (Task 1) for `stall` (and `fwd`, used from Task 6). The programs that halt have no cycle entry.
- [ ] **Step 2: Run** `make test-hazard CFG=stall` → fails: `CYCLES` lines missing (status `CYCLES` or ERROR).
- [ ] **Step 3: Implement** the `CYCLES` line, the runner options and `test-hazard` (`$(RUNNER) --cfg $(CFG) --expect sw/hazard/expected.txt --cycles sw/hazard/cycles.txt --elf 'build/sw/hazard/*.elf'`; `cycles.txt` is only applied at `MEM_LAT=fixed`).
- [ ] **Step 4: Run** `make test-hazard CFG=stall` → all ok. If a cycle count differs, decide with `make run` and the trace whether the doc's hand derivation or the RTL is wrong; fix the wrong one, never the check. `make test-hazard CFG=stall MEM_LAT=random SEEDS=3` → all pass. `make test-hazard CFG=simple` → all pass (no cycle entries for `simple`).
- [ ] **Step 5: Program order and loose ends** (from the Task 4 review). `tb_top` checks on every record, the halt record included, that `pc_rdata` equals the `pc_wdata` of the record before (the first equals `BOOT_ADDR`) and that `order` counts up from 0 without a gap; a violation is `$fatal` with the message `retired out of program order` and no result line. `order` alone cannot show a lost instruction, because the core counts it itself. Add `sw/hazard/err_shadow_fault.S`: a load with an error response, a `nop`, then `.word 0`, so that a faulting instruction is in EX in the cycle of the data error; the load must be the one reported. `CFG` must be a single name: `CFG="stall fast"` is an error. State in the comment of the leaked-access check that its allowance of 1 assumes one data access in flight.
- [ ] **Step 6: Commit** `git commit -m "Check hazard programs against expected cycle counts and program order"`.

---

### Task 6: Forwarding (profile `fwd`)

**Files:**
- Modify: `hw/ip/core_pipeline/rtl/sparecore_core_pipeline.sv`, `sw/hazard/cycles.txt` (only if Task 1's `fwd` column was missing; values come from the doc)

**Interfaces:**
- Consumes: `sparecore_hazard #(.FORWARDING(CFG.forwarding))`, `fwd_sel_e`.
- Produces: the `rs1` and `rs2` values in EX (used by the ALU, the branch comparator and the store data), taken from MEM's result or WB's write value per `fwd_rs1_o`/`fwd_rs2_o`. Loads are `ex_late_i`.

- [ ] **Step 1: Run** `make test-hazard CFG=fwd` → fails on `CYCLES` for the hazard programs (forwarding not wired yet, so the `fwd` counts are not met).
- [ ] **Step 2: Implement** the forwarding muxes and connect `CFG.forwarding`. When EX is held (MEM waits for its grant) while the WB instruction it forwards from retires, the value is gone the next cycle: EX captures forwarded values into its operand registers while it is held. Add an immediate assertion in the core: a late instruction in MEM is never selected as a forwarding source.
- [ ] **Step 3: Run** `make test-hazard CFG=fwd`, `make test-smoke CFG=fwd`, `make test-isa CFG=fwd`, each also with `MEM_LAT=random SEEDS=3` → all pass. Re-run the `stall` set → still passes. `make lint` → clean.
- [ ] **Step 4: Commit** `git commit -m "Add EX forwarding from MEM and WB (profile fwd)"`.

---

### Task 7: Trace equality and pipeview

**Files:**
- Create: `py/pipeview.py`, `py/tests/test_pipeview.py` (stdlib `unittest`)
- Modify: `dv/sv/tb_top.sv` (`+PIPE=<file>`), `py/run_tests.py` (`--pipe-dir`), `Makefile` (`test-trace-eq`, `pipeview`)

**Interfaces:**
- Produces:
  - `make test-trace-eq CFG=<stall|fwd> [MEM_LAT=...] [SEEDS=...]`: runs rv32ui and the hazard suite (except the programs that halt) with traces for `CFG` and for `simple`, then `diff -r build/trace/simple build/trace/$(CFG)`; any difference fails.
  - `+PIPE=<file>`: one line per cycle with the PC (or `-`) in IF, ID, EX, MEM, WB, read hierarchically from `u_core`, plus whatever per-stage tag the builder chose in Task 4 to identify dynamic instances.
  - `make pipeview TEST=<name> [CFG=stall|fwd] [CYCLES=<from>:<to>]` (`CFG=simple` is an error: it has no stages): writes `build/pipeview/$(CFG)/<suite>/<name>.md`, an instruction × cycle markdown table: one row per dynamic instruction (PC and disassembly from `riscv-none-elf-objdump`), one column per cycle, cells `IF ID EX MEM WB`, a stalled cycle repeats the stage name, flushed instructions marked `(flushed)`. Default window: the whole run, capped at 200 cycles.
- [ ] **Step 1: Write `test_pipeview.py`**: from a hand-written 8-cycle `+PIPE` log fixture, `test_straight_line` (5 instructions give the diagonal), `test_stall_repeats_stage`, `test_flush_marked`, `test_selfloop` (a one-instruction loop `j .` fetched 4 times gives 4 distinct rows, not 1).
- [ ] **Step 2: Run** `python3 -m unittest py/tests/test_pipeview.py` → fails (module missing).
- [ ] **Step 3: Implement** `py/pipeview.py`, `+PIPE` in `tb_top`, the make targets.
- [ ] **Step 4: Run** the unit tests → pass. `make pipeview TEST=load_use CFG=stall` and `CFG=fwd` → two tables showing two bubbles vs one, as in `pipelining.md`. `make test-trace-eq CFG=stall` and `CFG=fwd`, each also with `MEM_LAT=random SEEDS=3` → no differences.
- [ ] **Step 5: Add the explore step to the docs:** `pipelining.md` §7 ends with the two `make pipeview` commands and what to look for.
- [ ] **Step 6: Commit** `git commit -m "Add pipeview and trace equality against the simple core"`.

---

### Task 8: CI, conventions, completion

**Files:**
- Modify: `.github/workflows/ci.yml`, `CLAUDE.md` (make-target table, `CFG`, layout line mentions `hw/ip/core_pipeline`), `Makefile` (`help`), `docs/arch/background/test-flow.md` (trace path `build/trace/<profile>/...`, `CYCLES` line, `+PIPE`), `docs/arch/core-simple.md` §6 (points to the profiles), `docs/plans/2026-12-03-roadmap.md` (Phase 1 row: 1a done)

- [ ] **Step 1: CI.** For each profile in `simple stall fwd`: `test-smoke`, `test-hazard`, `test-isa`, and `test-smoke` and `test-isa` with `MEM_LAT=random SEEDS=3`; `test-hazard MEM_LAT=random SEEDS=10` (`fwd_held` needs the seeds to reach all its cases); for `stall` and `fwd`: `test-trace-eq` (fixed, and `MEM_LAT=random SEEDS=3`). Once, not per profile: `docs-check` and the `unittest` tests in `py/tests/`. Run the profiles one after the other, because they share `build/sw/`. Use a matrix over `CFG` or a loop in one step, builder's choice; the toolchain cache stays shared.
- [ ] **Step 2: Docs and conventions** as listed above, and the points collected by the task reviews:
  - `CLAUDE.md`: the layout line says only `core_simple` uses a lint top; `core_pipeline` does too. `make help` and the target table say that profiles share `build/sw/` and must not run at the same time.
  - `.claude/skills/rtl-writing/SKILL.md`: unused outputs are connected to `unused_*` signals, not left as `()`, which warns under `-Wall`.
  - `sw/hazard/fwd_held.S`: the header states the number of seeds it needs. `sw/hazard/err_shadow_fault.S`: the header states the cycle arithmetic that puts the illegal word in EX at the error.
  - `dv/sv/obi_mem_model.sv`: a comment where `rdata` is 0 outside a response says that `fault_held` relies on it.
  - `hw/ip/core_pipeline/rtl/sparecore_fetch.sv`: the assertion comment on `rvalid` in reset matches what the memory model does; `docs/arch/blocks/fetch.md` says what `req` does during reset.
  - `tb_top.sv`: an assertion per OBI port that a request stays high with the same address-phase signals until it is granted (OBI rule 1), since only the fetch unit's own testbench checks it today.
- [ ] **Step 2b: pipeview follow-ups** from the Task 7 review:
  - `make pipeview` checks `CYCLES` before it builds anything, and writes the table also when the program fails or halts unexpectedly; the target still exits non-zero then.
  - A check that the testbench's numbering of instructions in IF is right, run by `make` and CI: for a few hazard programs, at fixed latency and with `MEM_LAT=random`, the rows that reach WB have the same PCs in the same order as the retire trace, and the last WB column is `CYCLES` − 1.
  - `pipelining.md` §7: say how many cycles the `addi` is in ID instead of "repeats ID twice"; explain the second row of the final jump (its target is itself); point to `core-pipeline.md` §5.2 for why slow memory holds MEM and WB; say where the table is written and show the form of `CYCLES`. `test-flow.md` §3.4: link "halt record" to `core-pipeline.md` §5.3.
- [ ] **Step 3: Full local run**: `make lint test-ip`, then the CI command list for all three profiles → all pass. Paste the summary tables into the PR description.
- [ ] **Step 4: Squash** to one commit whose message names the concepts (pipelining, hazards, stalls/flushes, forwarding, precise halt, build profiles) and the outcome (profiles, test results). No `Co-Authored-By`.
- [ ] **Step 5: Push and open the PR** after the author agrees. The PR description names the concepts introduced. Then hand over to plan 1b or 1d.
