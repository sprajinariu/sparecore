# Phase 1c — C Runtime, Counters and CPI Implementation Plan

> Execute with the plan-workflow skill (`.claude/skills/plan-workflow/SKILL.md`). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** C programs run on every core profile; software reads `mcycle`, `minstret` and four lost-cycle counters with `csrr`; in-repo kernels produce a committed CPI table per profile with its cost column and memory-latency model.

**Architecture:** A startup file and linker script give C programs a stack, initialised data and a `tohost` result; a write-only console word in the simulation memory model prints characters. The decoder accepts `csrr` of the counter CSRs only. A shared counter block counts cycles, retirements and, for every cycle without a retirement, exactly one cause (a CPI stack). Kernels read the counters around their measured region and print them; a script turns the logs and the synthesis summaries into the results table.

**Tech Stack:** xPack RISC-V GCC (C, `libgcc`), SystemVerilog, Verilator, Spike (from 1b), Yosys report (from 1d), Python 3 stdlib.

**Spec:** [2026-12-11-phase1-pipeline-design.md](2026-12-11-phase1-pipeline-design.md), sections "Contracts" (C2–C7) and "1c".

**Branch:** `feat/phase1c-software` from up-to-date `main` after plans 1a, 1b and 1d are merged. Squash to one commit at the end; no `Co-Authored-By` trailers.

## New concepts (Task 1 checkpoint)

| Concept | Where it is taught |
|---|---|
| C runtime: startup code, `.data`/`.bss`, stack, `ilp32` calling convention, `libgcc` for operations RV32I lacks | `docs/arch/background/c-runtime.md` |
| Memory-mapped I/O (the console word) | `docs/arch/background/c-runtime.md` |
| CSRs and the `Zicsr` read instruction, limited to counters | `docs/arch/background/counters.md` |
| Standard counters (`Zicntr`, `Zihpm`); reading a 64-bit counter on RV32 | `docs/arch/background/counters.md` |
| CPI stack: every lost cycle attributed to one cause | `docs/arch/background/counters.md` |
| Measurement method: fixed workload, memory-latency model, counters from the core, cost column | `docs/arch/background/counters.md` |

## Global Constraints

- Everything in `CLAUDE.md`. Python stdlib only.
- `CONSOLE_ADDR = 32'h4000_0000` in `sparecore_pkg` (C7). A byte store to it prints the byte as a character; a read of it is an error response.
- Counter CSRs (C7), readable only as `csrrs rd, csr, x0`: `mcycle 0xB00`, `minstret 0xB02`, `mhpmcounter3..6 0xB03..0xB06`, high halves `0xB80, 0xB82, 0xB83..0xB86`, aliases `cycle 0xC00`, `instret 0xC02`, `cycleh 0xC80`, `instreth 0xC82`. Every other CSR instruction or address, and any CSR write (`csrrw`, `csrrs`/`csrrc` with `rs1 != x0`, immediate forms), stays illegal and halts.
- Lost-cycle causes: `mhpmcounter3` data hazard, `mhpmcounter4` control (flush and the refetch after a redirect), `mhpmcounter5` instruction-fetch wait, `mhpmcounter6` data-memory wait. Identity for every run: `mcycle == minstret + hpm3 + hpm4 + hpm5 + hpm6`, exactly.
- C result (C7): `main` returns 0 for pass, n > 0 for failure n; startup code writes `1` or `(n << 1) | 1` to `tohost`.
- C flags: `-march=rv32i_zicsr -mabi=ilp32 -O2 -ffreestanding -nostdlib -nostartfiles -static -mcmodel=medany`, linked with `-lgcc` and `sw/crt/link_c.ld`.
- Every CPI number is reported with the memory-latency model and the cost columns (C6 `cells_total`, `logic_depth`).

## Review Focus

1. **A 64-bit counter whose low half wraps between the two reads**: the read sequence must return a consistent value. Pinned by: Task 3 `tb_sparecore_counters` test `high_half_carry` (with `INIT` near `2^32`) and `counters.h` using the high/low/high loop.
2. **A CSR write or an unlisted CSR** (`csrw mcycle, x0`, `csrr a0, mstatus`): must halt as illegal, not read 0. Pinned by: Task 3 smoke programs `csr_write`, `csr_unknown`.
3. **A cycle with no retirement and no cause, or two causes**: breaks the CPI stack. Pinned by: Task 3 assertion in `sparecore_counters` and the runner's identity check on every program of every suite.
4. **A deep call chain overflowing the stack into data**: must fail visibly, not corrupt silently. Pinned by: Task 2 link-time `ASSERT` on the stack reserve and `ctest/stack` checking a guard word.
5. **A console store from a kernel run on Spike**: must not trap in Spike. Pinned by: Task 5 Step 2 (`test-diff` on `ctest/hello`).

---

### Task 1: Re-read main, concept docs — checkpoint

**Files:** Create `docs/arch/background/c-runtime.md`, `docs/arch/background/counters.md` (background template each); modify `docs/arch/README.md`.

- [ ] **Step 1: Re-read `main`.** Branch `feat/phase1c-software`. Confirm: profiles `simple stall fwd`; `make test-diff` (1b) and `make synth CFG=all` with `summary.json` keys of C6 (1d) exist and pass; `DIFF_ELF` variable exists; `sparecore_hazard` has `ex_late_i`. Stop and report on any difference.
- [ ] **Step 2: Write `c-runtime.md`**: what runs before `main` (worked through `crt0.S` line by line in prose, not code narration), sections and the linker script symbols, the stack and why it grows down from the top of RAM, the `ilp32` calling convention (argument/return/saved/temporary registers, a call and return traced in a pipeline-free table), why `a * b` becomes a call to `__mulsi3`, memory-mapped I/O and the console word, the result convention. §7 ends with `make run TEST=hello`.
- [ ] **Step 3: Write `counters.md`**: what a CSR is (separate 4096-entry space, special instructions), `csrr` as `csrrs rd, csr, x0`, the counters of C7 and the user aliases, why `cycle` reading needs high/low/high on RV32 (worked example of the wrap), the CPI stack with the four causes and exactly how each pipeline situation is attributed (Task 3 rules), the identity, and the measurement method. §6 compares with the testbench-only option the author rejected.
- [ ] **Step 4: Readability review**, fix, commit `git commit -m "Add C runtime and counters concept docs"`.
- [ ] **Step 5: CHECKPOINT.** Hand both docs to the author; wait for "proceed".

---

### Task 2: Console and C runtime

**Files:**
- Modify: `hw/pkg/sparecore_pkg.sv` (`CONSOLE_ADDR`), `dv/sv/obi_mem_model.sv` (console), `dv/tb/tb_obi_mem_model.sv` (test `console_write`, `console_read_err`), `sw/sw.mk` (C rules, suite `ctest`), `Makefile` (`test-c`)
- Create: `sw/crt/crt0.S`, `sw/crt/link_c.ld`, `sw/crt/console.h`, `sw/crt/console.c`, `sw/ctest/{hello,ret3,stack,data_bss,libgcc}.c`, `sw/ctest/expected.txt`

**Interfaces:**
- Produces:
```c
/* console.h */
void con_putc(char c);
void con_puts(const char *s);          /* no newline added */
void con_put_dec(unsigned long long v);
void con_put_hex(unsigned int v);      /* 8 digits, no prefix */
```
- `crt0.S`: `_start` in `.text.init` sets `gp` (`__global_pointer$`), `sp = __stack_top`, zeroes `[__bss_start, __bss_end)`, calls `main`, writes the result encoding to `tohost`, spins; defines `tohost`/`fromhost` in `.tohost` like `sw/env/riscv_test.h`. `.data` is loaded by the hex image (no copy needed; RAM is the load address) — say so in a comment.
- `link_c.ld`: `link.ld` plus `__global_pointer$`, `__bss_start/__bss_end`, `__stack_top = ORIGIN(RAM) + LENGTH(RAM)`, a 16 KiB stack reserve with `ASSERT(_end <= __stack_top - 0x4000, "program overlaps stack")`.
- C build rule: `sw/<suite>/<name>.c` + `crt0.S` + `console.c` → `build/sw/<suite>/<name>.elf`.

- [ ] **Step 1: Memory-model tests**: `console_write` (byte stores of `'h','i','\n'` to `CONSOLE_ADDR` are granted, answered without `err`, and print `hi`); `console_read_err` (a load from `CONSOLE_ADDR` gets `err`). Run `make test-ip` → fails.
- [ ] **Step 2: Implement** the console in `obi_mem_model` (`$write("%c", ...)`, output flushed at newline). Run `make test-ip` → passes.
- [ ] **Step 3: Write the C tests**: `hello` prints `hello, sparecore\n`, returns 0; `ret3` returns 3; `stack` recurses 200 deep summing, checks the sum and a guard word placed at `__stack_top - 0x4000`; `data_bss` checks an initialised global and that a 1 KiB `.bss` array is zero; `libgcc` checks `*`, `/`, `%` on signed and unsigned values against constants. `expected.txt`: `ret3 TEST FAIL test 3`.
- [ ] **Step 4: Run** `make test-c CFG=simple` → fails (no rules).
- [ ] **Step 5: Implement** `crt0.S`, `link_c.ld`, `console.c`, the `sw.mk` rules and `make test-c` (runner over `build/sw/ctest/*.elf` with `sw/ctest/expected.txt`; the target also checks the `hello` log contains `hello, sparecore`).
- [ ] **Step 6: Run** `make test-c` for `simple`, `stall`, `fwd`, fixed and `MEM_LAT=random SEEDS=3` → all ok. `riscv-none-elf-gcc -march=rv32i_zicsr -mabi=ilp32 -print-libgcc-file-name` names an rv32i/ilp32 multilib.
- [ ] **Step 7: Commit** `git commit -m "Add C runtime, console and C test programs"`.

---

### Task 3: Counter CSRs and the CPI stack

**Files:**
- Create: `hw/ip/core_common/rtl/sparecore_counters.sv`, `hw/ip/core_common/tb/tb_sparecore_counters.sv` (target `sim_sparecore_counters` in `core_common.core`; the module is `sparecore_*` in `core_common` because its lost-cycle causes are this project's, see the naming rules of the RTL skill), `sw/smoke/{csr_counters,csr_write,csr_unknown}.S`
- Modify: `hw/pkg/rv32i_pkg.sv`, `hw/ip/rv_common/rtl/rv_decoder.sv`, `hw/ip/rv_common/tb/tb_rv_decoder.sv`, `hw/ip/core_simple/rtl/sparecore_core_simple.sv`, `hw/ip/core_pipeline/rtl/sparecore_core_pipeline.sv` (and fetch unit if it must expose "waiting for first instruction after a redirect"), `dv/sv/tb_top.sv` (`COUNTERS` line), `py/run_tests.py` (identity check), `sw/smoke/expected.txt`, `sw/sw.mk` (`-march=rv32i_zicsr`), `Makefile` (add `sparecore_counters` to `LINT_COMMON`), `docs/arch/blocks/hazard.md` §2 and §3 ("only loads are late" becomes loads and CSR reads; `ex_late_i` description), `docs/arch/blocks/fetch.md` §7 (the bubbles of a redirect are counted as control)

**Interfaces:**
- Produces:
```systemverilog
// rv32i_pkg: decoded_t gains `logic is_csr; logic [11:0] csr_addr;`; wb_sel_e gains WB_CSR.
module sparecore_counters #(parameter logic [63:0] MCYCLE_INIT = '0) (  // INIT for the unit TB only
  input  logic clk_i, input logic rst_ni,
  input  logic count_en_i,           // 0 once the core has halted
  input  logic retire_i,             // an instruction retires this cycle
  input  logic [3:0] lost_i,         // when !retire_i: one-hot cause [0]=hpm3 data hazard [1]=hpm4 control [2]=hpm5 fetch wait [3]=hpm6 data memory
  input  logic [11:0] raddr_i,       // CSR address of the reading instruction
  output logic [31:0] rdata_o        // value before this cycle's increment
);
```
- Both cores instantiate it as `u_counters`.
- `count_en_i`: the simple core has a `HALT` state to drive it. The pipeline core has no halted state, on purpose (see the comment above `u_retire_report`); this task adds one, a register set by the halt record, to drive `count_en_i`.
- Read point: the pipeline reads in WB (`csrr` is a late result: `ex_late_i` = load or csr); the simple core reads in `EXEC`. So `minstret` read by an instruction equals the number of instructions retired before it, in both cores. The assertion `a_late_in_mem_not_forwarded` in the pipeline core tests only `mem_pipe.is_load`; with CSR reads late as well it must cover them too (a `csrr` in MEM is never a forwarding source either).
- `tb_top` prints, before `CYCLES`, `COUNTERS mcycle=<n> minstret=<n> hpm3=<n> hpm4=<n> hpm5=<n> hpm6=<n>` read hierarchically from `u_core.u_counters` after the final cycle's update. `run_tests.py` checks on every run that ends in `TEST PASS`: the identity, `mcycle == CYCLES`, and `minstret ==` number of trace lines when a trace was written; a failure is status `COUNTERS`.
- **Attribution rules (pipeline)**, applied each cycle without retirement: WB holds an instruction waiting for its data response → data memory. Otherwise WB holds a bubble, and the bubble carries the cause given when it was created: ID→EX bubble from a hazard stall → data hazard; ID→EX bubble from a redirect flush, or because fetch is still waiting for the first instruction after a redirect → control; ID→EX bubble because fetch has nothing otherwise (including after reset) → fetch wait; MEM→WB bubble because MEM waits for its grant → data memory. A bubble keeps its cause as it moves. A redirect and an ID stall can fall in the same cycle (seen in profile `stall`): control wins, following `core-pipeline.md` §5.2 rule 3, so the bubble is counted as control.
- **Attribution rules (simple core)**: `FETCH`, `FETCH_WAIT` → fetch wait; non-retiring `EXEC`, `MEM`, `MEM_WAIT` cycles of a load or store → data memory; hpm3 and hpm4 stay 0.

- [ ] **Step 1: Unit tests.** `tb_rv_decoder`: each listed CSR address decodes legal with `is_csr`, `rd_we`, `wb_sel=WB_CSR`; `csrrw`, `csrrs` with `rs1=x1`, `csrrsi`, `csrrc`, address `0x300` → `illegal`. `tb_sparecore_counters`: `counts` (mcycle every enabled cycle, minstret on retire, each hpm on its bit), `read_before_increment`, `high_half_carry` (`MCYCLE_INIT = 64'hFFFF_FFFE`, reads across the wrap), `count_en_low_freezes`, and an assertion test: `retire_i=0, lost_i=0` with `count_en_i=1` triggers the module's assertion (run in a separate target or checked by expecting the `$error`; builder's choice, documented).
- [ ] **Step 2: Smoke programs**: `csr_counters` (straight-line from `_start`: reads `minstret` at a fixed position and checks it equals the number of instructions before it; reads `mcycle` twice and checks the second is larger; reads `cycleh`/`mcycleh` = 0; passes), `csr_write` (`csrw mcycle, x0` → expected `TEST FAIL trap pc=... insn=...`), `csr_unknown` (`csrr a0, mstatus` → trap). Add the two trap lines to `sw/smoke/expected.txt`. `SW_CFLAGS` in `sw/sw.mk` uses `-march=rv32i`, and the assembler rejects `csrr` with it: the smoke programs need `-march=rv32i_zicsr` (add `sw/sw.mk` to the modified files and run `make test-isa` after the change).
- [ ] **Step 3: Run** `make test-ip` and `make test-smoke` → fail.
- [ ] **Step 4: Implement** decoder, `sparecore_counters` (with the assertion: when `count_en_i && !retire_i`, `$onehot(lost_i)`; when `retire_i`, `lost_i == 0`), both cores' wiring and attribution, `tb_top` line, runner checks.
- [ ] **Step 5: Run** `make lint test-ip`; for each profile `make test-smoke test-hazard test-isa test-c`, fixed and `MEM_LAT=random SEEDS=3` → all ok, identity holds on every passing run. For each hazard program at fixed latency on `stall` and `fwd`, count the data-hazard and control bubbles by hand in its `make pipeview` table and check they equal `hpm3` and `hpm4` of its `COUNTERS` line; add these values as two columns to the "Hazard programs: expected cycles" table in `core-pipeline.md` §5. A taken branch costs exactly 2 control cycles at fixed latency.
- [ ] **Step 6: Commit** `git commit -m "Add read-only counter CSRs and CPI-stack counters"`.

---

### Task 4: Kernels

**Files:**
- Create: `sw/crt/counters.h`, `sw/kernels/perf.h`, `sw/kernels/{dep_chain,array_sum,sort,fib,mul_loop}.c`
- Modify: `sw/sw.mk` (suite `kernels`), `Makefile` (`test-kernels`)

**Interfaces:**
- Produces:
```c
/* counters.h */
typedef struct { unsigned long long cycles, instret, hpm[4]; } perf_t;   /* hpm[0..3] = mhpmcounter3..6 */
void perf_read(perf_t *p);             /* high/low/high read of each 64-bit counter */
/* perf.h */
void perf_report(const char *name, const perf_t *begin, const perf_t *end);
/* prints exactly: "PERF <name> cycles=<d> instret=<d> hpm3=<d> hpm4=<d> hpm5=<d> hpm6=<d>\n" (deltas, decimal) */
```
- Each kernel: fixed input, `perf_read` before and after the measured region only, self-checks its result (return non-zero on a wrong result), calls `perf_report` once, runs in under 1 000 000 cycles on `simple` at fixed latency. A header comment states which hazard it stresses: `dep_chain` (back-to-back dependent ALU ops: forwarding upper bound), `array_sum` (load-use), `sort` (insertion sort of 64 words: branches), `fib` (recursive, depth ~15: calls and stack), `mul_loop` (multiply through `__mulsi3`: call overhead).

- [ ] **Step 1: Write the kernels** and `make test-kernels` (runner over `build/sw/kernels/*.elf`; also checks every log has exactly one `PERF` line).
- [ ] **Step 2: Run** `make test-kernels` → fails (no build rule / missing headers), then implement `counters.c`/`perf.c` (or header-only) and the build rule.
- [ ] **Step 3: Run** `make test-kernels` for every profile, fixed and `MEM_LAT=random SEEDS=3` → all pass, identity holds.
- [ ] **Step 4: Commit** `git commit -m "Add CPI kernels"`.

---

### Task 5: Spike comparison for C programs and counters

**Files:** Modify `py/spike_diff.py`, `py/tests/test_spike_diff.py`, `Makefile` (`DIFF_ELF`), `docs/arch/background/spike-diff.md` (masking rule, console region).

- [ ] **Step 1: Tests**: `test_counter_read_masked` (a `csrrs` with `rs1=x0` of a C7 address: rd compared, value not); `test_other_csr_not_masked`.
- [ ] **Step 2: Implement**: Spike ISA `rv32i_zicsr_zicntr_zihpm`; memory regions add `0x40000000:0x1000`. Check with `spike --dump-dts` (same ISA and regions) that no Spike device overlaps `0x40000000`; if one does, stop and report (C7 would change). Add the masking rule; `DIFF_ELF` += `ctest` (except `ret3`), `kernels`, smoke `csr_counters`.
- [ ] **Step 3: Run** unit tests; `make test-diff CFG=stall` and `CFG=fwd` → clean.
- [ ] **Step 4: Commit** `git commit -m "Compare C programs and counter reads against Spike"`.

---

### Task 6: CPI table and results

**Files:**
- Create: `py/cpi_table.py`, `py/tests/test_cpi_table.py`, `docs/plans/<date>-phase1-results.md`
- Modify: `Makefile` (`cpi`)

**Interfaces:**
- Produces: `make cpi` → for each profile: `make synth CFG=<p>`, kernels at `MEM_LAT=fixed`, kernels at `MEM_LAT=random` seed 1; then `python3 py/cpi_table.py --logs build/sw/kernels --synth build/synth --out build/results/cpi.md`. Logs per profile and latency go to separate directories (builder's layout). Table 1 (fixed) and Table 2 (random, seed 1), each: header line naming the memory model (`fixed: grant in the request cycle, response the next cycle` / `random: grant after 0–3 cycles, response 1–4 cycles after grant, seed 1`); rows kernel × profile; columns `instret`, `cycles`, `CPI` (2 decimals), `hpm3 data`, `hpm4 control`, `hpm5 fetch`, `hpm6 mem`, `cells`, `depth`. A final row per profile: geometric mean CPI.
- [ ] **Step 1: Write `test_cpi_table.py`** from fixture logs and a fixture `summary.json`: `test_parse_perf_line`, `test_cpi_two_decimals`, `test_cost_columns_from_summary`, `test_memory_model_in_header`, `test_missing_perf_line_is_error`.
- [ ] **Step 2: Run** → fail. **Step 3: Implement** `cpi_table.py` and `make cpi`. **Step 4: Run** tests → pass; `make cpi` → `build/results/cpi.md` with both tables.
- [ ] **Step 5: Results doc** `docs/plans/<date>-phase1-results.md`: the command, the Spike/Yosys/tool versions from `versions.env`, both tables copied from `build/results/cpi.md`, and a short reading: what forwarding buys per kernel (with `dep_chain` as the upper bound), what it costs in cells and depth, how much of the gain survives random latency, and which lost-cycle cause dominates per kernel. No claim without a number from the table.
- [ ] **Step 6: Commit** `git commit -m "Add CPI table generation and Phase 1 results"`.

---

### Task 7: CI and completion

- [ ] **Step 1: CI**: the CI command list lives in the Makefile targets `ci` and `ci-profile`, and CI runs `make ci`; extend these targets, not `ci.yml`. In `ci-profile`: for every profile `test-c`, `test-kernels`; for `stall` and `fwd` the extended `test-diff`; in `ci`: `make cpi` (checks the table is produced, not its numbers).
- [ ] **Step 2: Docs**: `CLAUDE.md` make-target table (`test-c`, `test-kernels`, `cpi`), `make help`, `docs/arch/core-pipeline.md` §7 and §8 (counters exist now; reads only), `docs/arch/core-simple.md` §7 and §8 (the paragraph on missing counters in §7, "No performance counters" in §8), `docs/arch/background/test-flow.md` (`COUNTERS` line, console), roadmap Phase 1 row complete.
- [ ] **Step 3: Full local run** of the CI command list → all pass.
- [ ] **Step 4: Squash** (message names the concepts: C runtime, memory-mapped console, read-only counter CSRs, CPI stack, measurement method; outcome: the table's headline numbers), push and open the PR after the author agrees.

## Execution notes

### Decisions

None yet.

### Deviations from the plan

None yet.

### Deferred review findings

None yet.
