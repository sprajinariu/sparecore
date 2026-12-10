# Phase 0 — Infrastructure + Simple RV32I Core Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A reproducible repo in which a simple non-pipelined RV32I core with OBI ports passes the `riscv-tests` rv32ui suite in simulation, locally and in CI.

**Architecture:** A multi-cycle FSM core (fetch → wait → execute → memory → writeback) built from reusable blocks (decoder, ALU, branch compare, register file, load/store alignment) that Phase 1's pipeline will reuse. The core talks OBI on two ports to a simulation memory model with fixed or random latency. A generic SystemVerilog testbench loads a program image, watches for the `tohost` store, emits a retire trace, and ends with PASS/FAIL. A Python runner builds programs, runs the simulator per test and summarizes.

**Tech Stack:** SystemVerilog, Verilator 5 (`--binary`), FuseSoC (CAPI2 `.core` files), verible lint, xPack `riscv-none-elf-gcc`, Python 3 (runner), Node + `wavedrom-cli` (doc figures), GitHub Actions.

**Spec:** [2026-12-03-riscv-core-strategy-design.md](2026-12-03-riscv-core-strategy-design.md) · Roadmap: [2026-12-03-roadmap.md](2026-12-03-roadmap.md)

## New concepts (author reads these before any RTL is written — Task 3 checkpoint)

| Concept | Where it is taught |
|---|---|
| RISC-V naming, RV32I registers, instruction formats and classes | `docs/arch/rv32i-isa.md` |
| OBI (request/response handshake) | `docs/arch/obi.md` |
| How a bare-metal program runs in simulation: ELF, linker script, reset address, `tohost`, riscv-tests, retire trace | `docs/arch/test-flow.md` |
| The simple multi-cycle core: why multi-cycle, its states, CPI | `docs/arch/core-simple.md` |

## Global Constraints

- RTL: synthesizable SystemVerilog only; `logic` only; `always_ff` / `always_comb`; `unique case` with `default`; named port connections; `_i`/`_o` port suffixes; active-low reset `rst_ni`; lint-clean under Verilator `-Wall` (only `-Wno-UNUSED` allowed as a suppression) and verible.
- Every `.sv` file starts with the SPDX header: `// Copyright 2026 Sebastian Prajinariu` / `// Licensed under the Apache License, Version 2.0, see LICENSE for details.` / `// SPDX-License-Identifier: Apache-2.0`.
- TBs: SystemVerilog, self-checking, error counter, `$fatal(1, ...)` on failure, `!==` comparisons.
- No tool installed by an undocumented command. Every tool version lives in `tools/versions.env`; `make doctor` checks it; CI uses the same scripts and versions.
- Where an exact version matters (GCC, Verilator, verible) install a pinned release or pinned source build, not plain `brew install`. Pin each to the latest stable release at execution time and record the exact value. Floors: Verilator ≥ 5.020, Python ≥ 3.10, FuseSoC ≥ 2.3.
- No convention, skill or doc depends on an external link. References to standards (specs) are allowed as citations.
- Docs: `docs/arch/` follows the templates and style rules in the strategy doc's Documentation section. Figures: Mermaid inline; WaveDrom JSON in `docs/arch/figures/`, rendered SVG committed. No ASCII art.
- Git: work on branch `feat/phase0-infra-simple-core`; squash to one commit at plan completion; no `Co-Authored-By` trailers.
- Memory map: RAM at `0x8000_0000`, size 1 MiB; reset/boot address `0x8000_0000`.
- Toolchain prefix `riscv-none-elf-`; programs compiled with `-march=rv32i -mabi=ilp32 -nostdlib -nostartfiles`.

## Review Focus

1. **Memory latency other than the fastest case** — the core must behave identically when grant and response are delayed randomly. Pinned by: Task 6 memory-model random-latency test; Task 9 runs all rv32ui with `MEM_LAT=random` for 3 seeds.
2. **A program that never finishes** — the run must end with `FAIL timeout` and the last retired PC, never hang CI. Pinned by: Task 7 smoke test `hang`.
3. **A failing test** — `tohost` odd value ≠ 1 must report which test number failed. Pinned by: Task 7 smoke test `fail` (expects `FAIL test 3`).
4. **An instruction the core does not support** — must stop with `FAIL trap` and the PC/instruction, not silently continue. Pinned by: Task 7 smoke test `illegal`; Task 8 misaligned-load smoke test `misaligned`.
5. **A machine with the wrong tool version** — `make doctor` must fail and name the tool. Pinned by: Task 2 doctor negative test.

---

### Task 1: Repository bootstrap and conventions

**Files:**
- Create: `.gitignore`, `LICENSE` (Apache-2.0 full text), `README.md` (stub: one paragraph + "see docs/"), `CLAUDE.md`
- Create: `.claude/skills/rtl-writing/SKILL.md`, `.claude/skills/hardware-testing/SKILL.md`, `.claude/skills/doc-writing/SKILL.md`
- Existing (commit as-is): `docs/plans/*.md`, `docs/arch/obi.md`, `docs/arch/figures/obi-*`

**Interfaces:**
- Produces: the conventions every later task follows; branch `feat/phase0-infra-simple-core`.

- [ ] **Step 1: Initialise git** in `~/sparecore` with default branch `main`. `.gitignore` covers `build/`, `tools/install/`, `.venv/`, `node_modules/`, `*.vcd`, `*.fst`, `__pycache__/`.
- [ ] **Step 2: Write `CLAUDE.md`** containing: project overview (2–3 sentences from the strategy Intent), the Git rules, RTL/TB style rules, documentation rules (doc kinds, templates, style, figures), the learning workflow rules (New concepts list, read-before-build checkpoint), the reproducible-setup rules, environment note (macOS host, `source tools/env.sh` before running tools), and the make targets added in this plan (filled in as tasks land).
- [ ] **Step 3: Write the three skills.** `rtl-writing` and `hardware-testing`: adapted from the author's previous project (fetch once from `sprajinariu/sparevideo` `.claude/skills/`, then copy in) — replace AXI4-Stream examples with OBI, drop Icarus remarks, keep the `drv_*` registered-intermediary TB pattern, point to FuseSoC targets instead of hand-written Makefile rules. `doc-writing`: new; encodes the strategy's Documentation section verbatim as rules, both templates, the figure rules, and the readability-review step (fresh reviewer reading as "experienced digital designer new to CPUs"). No skill contains an external link.
- [ ] **Step 4: Verify self-containment.** Run `grep -rn "sparevideo\|github.com" CLAUDE.md .claude/` → no output.
- [ ] **Step 5: Commit on `main`** (bootstrap exception: docs and conventions only): `git add -A && git commit -m "Bootstrap repo: strategy, roadmap, Phase 0 plan, conventions"`. Then `git checkout -b feat/phase0-infra-simple-core`.

---

### Task 2: Reproducible tool setup

**Files:**
- Create: `tools/versions.env`, `tools/Brewfile`, `tools/setup-macos.sh`, `tools/setup-ubuntu.sh`, `tools/install-pinned.sh`, `tools/doctor.sh`, `tools/env.sh`, `requirements.txt`, `package.json` + `package-lock.json`, `Makefile`, `docs/setup.md`
- Test: `tools/tests/doctor_negative.sh`

**Interfaces:**
- Produces: `source tools/env.sh` puts `tools/install/bin`, `.venv/bin`, `node_modules/.bin` on `PATH`. Make targets `setup`, `doctor`. Variables in `tools/versions.env`: `VERILATOR_VERSION`, `VERIBLE_VERSION`, `XPACK_GCC_VERSION`, `PYTHON_MIN`, `FUSESOC_VERSION`, `WAVEDROM_CLI_VERSION`.

- [ ] **Step 1: Write the negative doctor test** `tools/tests/doctor_negative.sh`: copies `tools/versions.env` to a temp file with `VERILATOR_VERSION` changed to `0.000`, runs `VERSIONS_FILE=<tmp> tools/doctor.sh`, asserts exit code ≠ 0 and output contains `verilator`.
- [ ] **Step 2: Run it** → fails (doctor.sh missing).
- [ ] **Step 3: Implement the setup scripts.**
  - `Brewfile`: only build prerequisites and runtimes (autoconf, bison, flex, ccache, python@3, node, gnu-tar if needed). No pinned-version tools here.
  - `install-pinned.sh` (shared by both hosts, idempotent, installs into `tools/install/`): Verilator built from source at tag `v$VERILATOR_VERSION`; verible prebuilt release (macOS / linux-x86_64 asset); xPack `riscv-none-elf-gcc` prebuilt release (darwin-arm64 / linux-x64 asset). Skips a tool if the installed version already matches.
  - `setup-macos.sh`: `brew bundle --file tools/Brewfile`, then `install-pinned.sh`, then `python3 -m venv .venv && .venv/bin/pip install -r requirements.txt`, then `npm ci`.
  - `setup-ubuntu.sh`: same with `apt-get` for prerequisites.
  - `requirements.txt` pins `fusesoc==$FUSESOC_VERSION` (and its edalize as resolved); `package.json` pins `wavedrom-cli`.
  - `doctor.sh`: reads `${VERSIONS_FILE:-tools/versions.env}`, checks each tool's reported version (exact match for pinned tools, floor for Python), prints one line per tool (`ok` / `MISMATCH expected X got Y` / `MISSING`), exits non-zero on any problem.
  - `Makefile` targets: `setup` (dispatches on `uname`), `doctor`.
- [ ] **Step 4: Run** `make setup && make doctor` → every line `ok`, exit 0. Run `tools/tests/doctor_negative.sh` → passes.
- [ ] **Step 5: Write `docs/setup.md`**: for each tool — what it is, why this project needs it, how it is installed, where the version is pinned. Plus "fresh clone to first test" steps.
- [ ] **Step 6: Commit** `git commit -m "Add reproducible tool setup and doctor check"`.

---

### Task 3: Concept docs and doc tooling — read-before-build checkpoint

**Files:**
- Create: `docs/arch/README.md`, `docs/arch/rv32i-isa.md`, `docs/arch/test-flow.md`, `docs/arch/core-simple.md`, WaveDrom sources/SVGs in `docs/arch/figures/` as needed
- Modify: `docs/arch/obi.md` (finalize: confirm template conformance; section 7 states Phase 0 memory = simulation model)
- Modify: `Makefile` (target `docs`: renders every `docs/arch/figures/*.json` to `.svg` with `wavedrom-cli`)

**Interfaces:**
- Produces: `docs/arch/core-simple.md` is the contract for Task 8 (states, port table, trace behaviour, halt conditions). `docs/arch/test-flow.md` is the contract for Tasks 7 and 9 (plusargs, `tohost` encoding, trace format).

- [ ] **Step 1: Write `rv32i-isa.md`** (background template): RISC-V naming (base, XLEN, extensions, Z-extensions, `G`, typical microcontroller configurations), the 32 registers and ABI names, the six instruction formats with an encoding figure per format, the RV32I instruction classes, immediate sign-extension, and what RV32I deliberately leaves out (multiply, flags, condition codes). Worked example: assemble `addi x1, x2, -1` to `0xfff10093` bit by bit.
- [ ] **Step 2: Write `test-flow.md`** (background template): what an ELF is and which parts matter (sections, symbols, entry point); the linker script and memory map (RAM at `0x8000_0000`, 1 MiB); how riscv-tests are structured (test macros, `TESTNUM` in `gp`, self-checking); the `tohost` convention (`1` = pass, `(n<<1)|1` = fail test n); why this project uses its own minimal env (M-only, no traps yet) and the exclusion list rule; the TB plusargs (`+HEX`, `+TOHOST`, `+TRACE`, `+TIMEOUT`, `+MEM_LAT`, `+MEM_SEED`) and the TB result lines (`TEST PASS`, `TEST FAIL test <n>`, `TEST FAIL timeout pc=<hex>`, `TEST FAIL trap pc=<hex> insn=<hex>`); the retire trace concept and its line format: `<order> <pc> <insn> [x<rd>=<val>] [mem <r|w> <addr> <data>]` (hex, `rd` omitted when 0 or not written, `mem` omitted for non-memory instructions). Mermaid flow: `.S` → GCC → ELF → objcopy/nm → hex + tohost → simulator → PASS/FAIL + trace.
- [ ] **Step 3: Write `core-simple.md`** (design template, all 9 sections): purpose; concept (single-cycle vs multi-cycle vs pipelined, why multi-cycle fits an OBI memory, CPI); interface table (see Task 8 Interfaces); architecture (Mermaid block diagram: OBI ports, decoder, register file, ALU, branch compare, load/store alignment, FSM); behaviour (Mermaid state diagram of `FETCH → FETCH_WAIT → EXEC → [MEM → MEM_WAIT] → FETCH`, `HALT`; a WaveDrom figure of one `add` and one `lw` with fastest memory; CPI table: 3 cycles for ALU/branch/jump, 5 for load/store at fastest memory); configuration (none yet — `BOOT_ADDR` only); performance (CPI as computed); limitations (no CSRs, no traps — unsupported instructions, misaligned accesses and bus errors halt; FENCE is a no-op); references.
- [ ] **Step 4: Write `docs/arch/README.md`**: reading path in order `rv32i-isa` → `obi` → `test-flow` → `core-simple`, one line each + phase introduced.
- [ ] **Step 5: Run** `make docs` → every JSON has a fresh SVG; open each doc in VS Code preview and confirm figures render.
- [ ] **Step 6: Readability review.** Dispatch a fresh reviewer subagent per the `doc-writing` skill on all four docs; fix what it flags.
- [ ] **Step 7: Commit** `git commit -m "Add Phase 0 concept docs"`.
- [ ] **Step 8: CHECKPOINT — stop and hand the reading path to the author.** Message lists the four docs in order with one line on what each teaches. Do not start Task 4 until the author says to proceed; fold any doc feedback in first.

---

### Task 4: Shared packages, OBI interface, ALU, branch compare, register file

**Files:**
- Create: `hw/pkg/sparecore_pkg.sv`, `hw/pkg/rv32i_pkg.sv`, `hw/pkg/pkg.core`
- Create: `hw/ip/obi/rtl/obi_if.sv`, `hw/ip/obi/obi.core`
- Create: `hw/ip/rv_common/rtl/rv_alu.sv`, `rv_branch_cmp.sv`, `rv_regfile.sv`, `hw/ip/rv_common/rv_common.core`
- Test: `hw/ip/rv_common/tb/tb_rv_alu.sv`, `tb_rv_branch_cmp.sv`, `tb_rv_regfile.sv`
- Create: `.rules.verible_lint`, `fusesoc.conf` (cores root = repo); Modify: `Makefile` (`lint`, `test-ip`)

**Interfaces:**
- Produces:
  - `sparecore_pkg`: `MEM_BASE = 32'h8000_0000`, `MEM_SIZE = 32'h0010_0000`, `BOOT_ADDR = MEM_BASE`; `typedef struct packed rvfi_t` with fields `valid, order[63:0], insn[31:0], trap, pc_rdata[31:0], pc_wdata[31:0], rs1_addr[4:0], rs2_addr[4:0], rs1_rdata[31:0], rs2_rdata[31:0], rd_addr[4:0], rd_wdata[31:0], mem_addr[31:0], mem_rmask[3:0], mem_wmask[3:0], mem_rdata[31:0], mem_wdata[31:0]` (RVFI names).
  - `rv32i_pkg`: opcode constants; `alu_op_e {ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU, ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR, ALU_AND}`; `branch_op_e {BR_EQ, BR_NE, BR_LT, BR_GE, BR_LTU, BR_GEU}`; `mem_size_e {MEM_B, MEM_H, MEM_W}`; `op_a_sel_e {OPA_RS1, OPA_PC, OPA_ZERO}`; `op_b_sel_e {OPB_RS2, OPB_IMM}`; `wb_sel_e {WB_ALU, WB_MEM, WB_PC4}`; `typedef struct packed decoded_t {illegal, rs1[4:0], rs2[4:0], rd[4:0], rd_we, imm[31:0], alu_op, op_a_sel, op_b_sel, wb_sel, is_load, is_store, mem_size, mem_unsigned, is_branch, branch_op, is_jal, is_jalr, is_fence}`.
  - `interface obi_if (input logic clk_i, input logic rst_ni)`: `req, gnt, addr[31:0], we, be[3:0], wdata[31:0], rvalid, rdata[31:0], err`; modports `manager`, `subordinate`, `monitor`.
  - `rv_alu (input alu_op_e op_i, input logic [31:0] a_i, b_i, output logic [31:0] result_o)` — combinational.
  - `rv_branch_cmp (input branch_op_e op_i, input logic [31:0] a_i, b_i, output logic taken_o)` — combinational.
  - `rv_regfile (input clk_i, rst_ni, input [4:0] raddr1_i, raddr2_i, output [31:0] rdata1_o, rdata2_o, input we_i, input [4:0] waddr_i, input [31:0] wdata_i)` — combinational read, write at clock edge, x0 always reads 0, no internal write-to-read bypass (reads in the write cycle return the old value; the pipeline's forwarding handles this later).
  - FuseSoC VLNVs: `sparecore:pkg:pkg`, `sparecore:ip:obi`, `sparecore:ip:rv_common`; each TB is target `sim_<block>` in its `.core`.

- [ ] **Step 1: Write the three TBs.** Required checks:
  - ALU: `ADD 0x7fffffff+1 = 0x80000000`; `SUB 0-1 = 0xffffffff`; `SLL 1<<31 = 0x80000000` and shift amount uses only `b[4:0]` (`1 << 33 = 2`); `SLT -1<0 = 1`, `SLTU 0xffffffff<0 = 0`; `SRL 0x80000000>>31 = 1`; `SRA 0x80000000>>31 = 0xffffffff`; `XOR/OR/AND` one case each.
  - Branch compare: each op true and false once; signed vs unsigned on `a=0xffffffff, b=1` (`BR_LT` taken, `BR_LTU` not taken).
  - Regfile: after reset-free write of `x5 = 0xdeadbeef` read back on both ports; write to `x0` then read `x0 = 0`; read of `x7` in the cycle it is written returns the old value, next cycle the new.
- [ ] **Step 2: Run** `make test-ip` → fails (modules missing).
- [ ] **Step 3: Implement** the packages, `obi_if`, and the three modules with the exact interfaces above.
- [ ] **Step 4: Run** `make test-ip` → all PASS; `make lint` → clean (Verilator `--lint-only -Wall` over `rv_common` + verible over `hw/**/*.sv`).
- [ ] **Step 5: Commit** `git commit -m "Add packages, OBI interface, ALU, branch compare, register file"`.

---

### Task 5: Decoder and load/store alignment

**Files:**
- Create: `hw/ip/rv_common/rtl/rv_decoder.sv`, `rv_lsu_align.sv`; Modify: `hw/ip/rv_common/rv_common.core`
- Test: `hw/ip/rv_common/tb/tb_rv_decoder.sv`, `tb_rv_lsu_align.sv`

**Interfaces:**
- Consumes: `rv32i_pkg` types from Task 4.
- Produces:
  - `rv_decoder (input logic [31:0] insn_i, output decoded_t dec_o)` — combinational; decodes all RV32I instructions; `FENCE` → `is_fence=1`, no register write; `ECALL`, `EBREAK`, `FENCE.I`, `CSR*` and any unknown encoding → `illegal=1`. LUI = `OPA_ZERO + imm`; AUIPC = `OPA_PC + imm`; JAL/JALR `wb_sel = WB_PC4`.
  - `rv_lsu_align (input [31:0] addr_i, input mem_size_e size_i, input mem_unsigned_i, input [31:0] store_data_i, output [3:0] be_o, output [31:0] wdata_o, output misaligned_o, input [31:0] rdata_i, output [31:0] load_data_o)` — combinational; word-aligned bus (byte lanes by `addr_i[1:0]`); `misaligned_o` for halfword at odd address or word at address not multiple of 4.

- [ ] **Step 1: Write the TBs.** Decoder cases (insn → required fields):

  | Insn | Encoding | Check |
  |---|---|---|
  | `addi x1, x2, -1` | `0xfff10093` | rd=1 rs1=2 imm=`0xffffffff` alu=ADD opb=IMM rd_we=1 |
  | `sra x3, x4, x5` | `0x405251b3` | rd=3 rs1=4 rs2=5 alu=SRA opb=RS2 |
  | `lui x10, 0x12345` | `0x12345537` | rd=10 imm=`0x12345000` opa=ZERO |
  | `lbu x7, -1(x8)` | `0xfff44383` | is_load size=B unsigned=1 imm=`0xffffffff` wb=MEM |
  | `sw x5, 8(x6)` | `0x00532423` | is_store size=W rs1=6 rs2=5 imm=8 rd_we=0 |
  | `beq x1, x2, -4` | `0xfe208ee3` | is_branch op=EQ imm=`0xfffffffc` rd_we=0 |
  | `jal x1, 8` | `0x008000ef` | is_jal rd=1 imm=8 wb=PC4 |
  | `fence` | `0x0ff0000f` | is_fence=1 rd_we=0 illegal=0 |
  | `ecall` | `0x00000073` | illegal=1 |
  | all-zero | `0x00000000` | illegal=1 |

  LSU align cases: `sb` at offset 3 → `be=4'b1000`, data in byte lane 3; `sh` at offset 2 → `be=4'b1100`; `sh` at offset 1 → misaligned; `lw` at offset 2 → misaligned; `lb` of `0x80` in lane 1 → `0xffffff80`; `lbu` same → `0x00000080`; `lh` of `0x8001` in upper half → `0xffff8001`.
- [ ] **Step 2: Run** `make test-ip` → new TBs fail.
- [ ] **Step 3: Implement** both modules.
- [ ] **Step 4: Run** `make test-ip` and `make lint` → all PASS, clean.
- [ ] **Step 5: Commit** `git commit -m "Add RV32I decoder and load/store alignment"`.

---

### Task 6: OBI memory model

**Files:**
- Create: `dv/sv/obi_mem_model.sv`, `dv/dv.core` (VLNV `sparecore:dv:dv`)
- Test: `dv/tb/tb_obi_mem_model.sv` (target `sim_obi_mem_model`)

**Interfaces:**
- Consumes: `obi_if`, `sparecore_pkg::MEM_BASE/MEM_SIZE`.
- Produces: `obi_mem_model #(parameter int unsigned BASE = MEM_BASE, SIZE = MEM_SIZE) (input clk_i, rst_ni, obi_if.subordinate instr_obi, obi_if.subordinate data_obi)`. Simulation-only. Plusargs: `+HEX=<file>` (byte hex from `objcopy -O verilog`, addresses relative to `BASE`), `+MEM_LAT=fixed|random` (default `fixed`), `+MEM_SEED=<n>`. `fixed`: grant in the request cycle, response next cycle. `random`: grant delayed 0–3 cycles, response 1–4 cycles after grant. Each port keeps a response queue so multiple outstanding requests return in order. Address outside `[BASE, BASE+SIZE)` → response with `err=1`. Writes honour `be`.

- [ ] **Step 1: Write the TB**: with `+MEM_LAT=random`, issue 200 random-address word/byte writes then reads on both ports, with up to 3 outstanding requests per port, checking every read against a shadow array and checking responses arrive in request order; one out-of-range read returns `err=1`; request signals held stable until grant (the TB itself obeys OBI rule 1).
- [ ] **Step 2: Run** `make test-ip` → fails.
- [ ] **Step 3: Implement** `obi_mem_model`.
- [ ] **Step 4: Run** `make test-ip` with seeds 1, 2, 3 → PASS.
- [ ] **Step 5: Commit** `git commit -m "Add OBI memory model with fixed/random latency"`.

---

### Task 7: Software env, smoke programs, program testbench, runner

**Files:**
- Create: `sw/env/riscv_test.h`, `sw/env/link.ld`, `sw/smoke/{pass,fail,hang,illegal,misaligned}.S`, `sw/smoke/expected.txt`, `sw/Makefile` (or `sw/sw.mk` included from top)
- Create: `dv/sv/tb_top.sv`, add target `sim` (toplevel `tb_top`, Verilator `mode: binary`) to `dv/dv.core`
- Create: `hw/ip/core_simple/rtl/sparecore_core_simple.sv` as a **stub** (ties OBI requests low, `rvfi_o` zero), `hw/ip/core_simple/core_simple.core` (VLNV `sparecore:core:simple`)
- Create: `py/run_tests.py`; Modify: `Makefile` (`sim-build`, `run`, `test-smoke`)

**Interfaces:**
- Consumes: `obi_mem_model`, `rvfi_t`, `obi_if`.
- Produces:
  - `riscv_test.h` defines the macros riscv-tests expect: `RVTEST_RV32U`, `RVTEST_CODE_BEGIN` (entry at `_start`, falls straight into the test, stays in M-mode), `RVTEST_CODE_END`, `RVTEST_PASS` (store `1` to `tohost`, spin), `RVTEST_FAIL` (store `(TESTNUM<<1)|1` to `tohost`, spin), `RVTEST_DATA_BEGIN/END` (with `tohost`/`fromhost` in section `.tohost`, 64-byte aligned), `TESTNUM` = `gp`. No CSR access, no trap vector.
  - `link.ld`: `.text.init` first at `0x8000_0000`, then `.tohost`, `.text`, `.data`, `.bss`.
  - `tb_top`: instantiates `sparecore_core_simple`, `obi_mem_model`, clock and reset; monitors `data_obi` for a granted write to the `+TOHOST` address and prints exactly one of the result lines defined in `docs/arch/test-flow.md`, then `$finish` (PASS) or `$fatal(1)` (FAIL); timeout default `+TIMEOUT=1000000` cycles reports the last retired PC; `rvfi_o.valid && rvfi_o.trap` → `TEST FAIL trap`; if `+TRACE=<file>` given, writes one trace line per retired instruction in the documented format.
  - `py/run_tests.py --sim <binary> --elf <glob> [--expect <file>] [--mem-lat fixed|random] [--seeds N] [--jobs N] [--trace-dir DIR]`: for each ELF runs `objcopy -O verilog` (address-adjusted to `MEM_BASE`) and `nm` for `tohost`, runs the sim, compares the result line with the expectation (default `TEST PASS`; `--expect` file lines are `<name> <expected result prefix>`), prints a table, exits non-zero on any mismatch.
  - Make targets: `sim-build` (FuseSoC build of `sparecore:dv:dv` target `sim`), `run TEST=<elf-name>` (single test, trace on), `test-smoke`.
  - Step names from `docs/arch/test-flow.md` section 4 — `build`, `extract`, `load_mem`, `run_sim`, `end_sim`, `report` — appear in code: the `sw/` Makefile echoes `[build] <src> -> <elf>` per program (also for the rv32ui build of Task 9); `run_tests.py` does the second step in a function `extract()` and logs `[extract] ...`; `tb_top` prints `[load_mem] ...`, `[run_sim] ...`, `[end_sim] ...` lines before the result line. The result line has no prefix. Follow the example log in that section.
- Smoke programs and expectations (`expected.txt`): `pass` → `TEST PASS`; `fail` (sets `TESTNUM=3`, executes `RVTEST_FAIL`) → `TEST FAIL test 3`; `hang` (`j .`) → `TEST FAIL timeout`; `illegal` (`.word 0`) → `TEST FAIL trap`; `misaligned` (`lw` from `0x8000_0002`) → `TEST FAIL trap`.

- [ ] **Step 1: Write** the env, linker script, smoke programs and `expected.txt`.
- [ ] **Step 2: Write** `tb_top`, the stub core, the runner and make targets.
- [ ] **Step 3: Run** `make test-smoke` → `hang` matches (stub never stores), the other four **mismatch** (they time out). This is the expected failing state.
- [ ] **Step 4: Commit** `git commit -m "Add program testbench, smoke tests and runner (stub core)"`.

---

### Task 8: Simple multi-cycle core

**Files:**
- Modify: `hw/ip/core_simple/rtl/sparecore_core_simple.sv` (replace stub), `hw/ip/core_simple/core_simple.core` (depends on `sparecore:ip:rv_common`, `sparecore:ip:obi`)

**Interfaces:**
- Consumes: Task 4/5 blocks; behaviour contract in `docs/arch/core-simple.md`.
- Produces: `sparecore_core_simple #(parameter logic [31:0] BOOT_ADDR = sparecore_pkg::BOOT_ADDR) (input logic clk_i, rst_ni, obi_if.manager instr_obi, obi_if.manager data_obi, output rvfi_t rvfi_o)`. FSM states `S_FETCH, S_FETCH_WAIT, S_EXEC, S_MEM, S_MEM_WAIT, S_HALT`. One `rvfi_o.valid` pulse per retired instruction with `order` incrementing from 0. Halts (one `valid` pulse with `trap=1`, then stays in `S_HALT`) on: `dec.illegal`, misaligned load/store, `err` on either port, misaligned jump/branch target. FENCE retires as a no-op. Requests held stable until granted.

- [ ] **Step 1: Implement** the core per the design doc.
- [ ] **Step 2: Run** `make lint` → clean.
- [ ] **Step 3: Run** `make test-smoke` → all five match.
- [ ] **Step 4: Run** `make test-smoke MEM_LAT=random SEEDS=3` → all match.
- [ ] **Step 5: Inspect** `make run TEST=pass` trace: one line per instruction, PCs start at `80000000`.
- [ ] **Step 6: Commit** `git commit -m "Add simple multi-cycle RV32I core"`.

---

### Task 9: riscv-tests integration

**Files:**
- Create: `third_party/riscv-tests` (git submodule, pinned commit recorded in `tools/versions.env` as `RISCV_TESTS_COMMIT`), `sw/isa/exclusions.txt`
- Modify: `sw/Makefile` (build rv32ui ELFs into `build/sw/rv32ui/`), `Makefile` (`test-isa`), `docs/setup.md` (submodule step), `tools/doctor.sh` (checks submodule commit)

**Interfaces:**
- Consumes: env + runner from Task 7.
- Produces: `make test-isa [MEM_LAT=random SEEDS=3]` builds every `third_party/riscv-tests/isa/rv32ui/*.S` not in `exclusions.txt` with `-I sw/env -I third_party/riscv-tests/isa/macros/scalar -T sw/env/link.ld` and runs them; `exclusions.txt` lines are `<test> <reason>`.

- [ ] **Step 1: Add the submodule** at the latest commit on its default branch; record the commit.
- [ ] **Step 2: Create `exclusions.txt`** with exactly: `fence_i  needs Zifencei (Phase 2)` and `ma_data  misaligned accesses trap in this core; needs trap support (Phase 2)` (the latter only if `ma_data` exists in the pinned commit). The core has no CSRs in Phase 0 — the custom env needs none, so the strategy's "minimal CSRs the tests need" resolves to zero. Any further exclusion requires a reason that is a missing feature, not a bug — stop and report to the author instead of adding one.
- [ ] **Step 3: Run** `make test-isa` → every remaining rv32ui test PASS. Debug failures with `make run TEST=<name>` and the trace.
- [ ] **Step 4: Run** `make test-isa MEM_LAT=random SEEDS=3` → all PASS.
- [ ] **Step 5: Commit** `git commit -m "Run riscv-tests rv32ui on the simple core"`.

---

### Task 10: CI, README, and plan close-out

**Files:**
- Create: `.github/workflows/ci.yml`
- Modify: `README.md`, `CLAUDE.md` (final make target list), `docs/arch/README.md` (if anything changed)

**Interfaces:**
- Consumes: every make target above.

- [ ] **Step 1: Write `ci.yml`** (Ubuntu 24.04, checkout with submodules): restore cache of `tools/install` keyed on `hashFiles('tools/versions.env')`; `tools/setup-ubuntu.sh`; `make doctor`; `make lint`; `make test-ip`; `make test-smoke`; `make test-isa`; `make test-isa MEM_LAT=random SEEDS=3`; `tools/tests/doctor_negative.sh`.
- [ ] **Step 2: Write `README.md`**: what the project is (2–3 sentences), status (Phase 0), quick start (`make setup`, `make doctor`, `make test-isa`), the make target table, links to `docs/arch/README.md` and `docs/setup.md`, standards used so far (RV32I, OBI, riscv-tests).
- [ ] **Step 3: Run the full local sequence** exactly as CI does → all green.
- [ ] **Step 4: Commit**, then **squash** the branch to one commit: message "Phase 0: reproducible infrastructure and simple RV32I core passing rv32ui" plus a body naming the concepts introduced (RV32I, OBI, tohost test flow, retire trace).
- [ ] **Step 5: Ask the author** to create the GitHub repository (and authorise the push); push the branch, open the PR, and confirm CI is green on it. Do not push before the author confirms.
