# sparecore — RISC-V core & subsystem: project strategy

Date: 2026-12-03 · Status: approved 2026-12-03 · Scope: strategy (phases, standards, flow) — not per-block detail

## Intent

A learning project in processor architecture. The author is an experienced digital designer (prior project: an AXI4-Stream video pipeline in SystemVerilog/Verilator) with no processor experience. The goals are to (1) learn CPU micro-architecture and memory-system design, (2) verify with the community-standard RISC-V test suites instead of homegrown models, (3) produce measurable performance studies (pipeline features, cache configurations), and (4) use standardized protocols and methods wherever they exist, so the work translates into recognizable CV items.

## Goals

- Own RV32 core written in this repo: first a simple non-pipelined core (infrastructure vehicle), then a 5-stage in-order pipeline improved one feature at a time.
- ISA target: RV32IMC + Zicsr + Zifencei + Zicntr/Zihpm, machine mode only. F later via a vendored FPU.
- Machine timer and software interrupts (CLINT-style `mtime`/`mtimecmp`); `time`/`timeh` read `mtime`. External interrupts out of scope.
- Passes `riscv-tests` (rv32ui/um/uc/mi, later uf) and `riscv-arch-test` compliance.
- Subsystem with instruction/data caches on an AXI4 memory side; performance studies measured with hardware performance counters.
- Reproducible flow: explicit, scripted tool setup; Makefile front end; CI running the test suites on every PR.
- Each phase ends in a working, documented state. Stopping after any phase is a legitimate outcome.

## Non-goals (for the foreseeable future)

- Linux / OS support: no S/U-mode, MMU, atomics (A), PLIC/OpenSBI. Privileged-spec-correct M-mode CSRs keep this door open, nothing more.
- Out-of-order execution (possible much later, not planned).
- Timing closure, FPGA bring-up, ASIC flow. Synthesis is a synthesizability check plus a rough cost indicator.
- UVM / cocotb. Testbenches are SystemVerilog (author's choice).
- A Python golden model of the CPU — the standard suites and Spike are the references. Python is glue only (test runners, trace diff, perf reports).
- Certified benchmark scores. CoreMark/Embench are used for relative comparisons between configurations of this core.

## Anti-goals (would make the project a failure even if it "works")

- Using an existing open-source core instead of writing one.
- Inventing ad-hoc protocols where a standard exists.
- Passing tests by bending the test environment to hide core bugs (a custom test env may only omit features the core legitimately lacks, e.g. S-mode/PMP probes).
- Performance claims without a repeatable method (fixed workload, fixed memory latency model, counters read from the core).
- **Presenting complexity that isn't there**: features added for the CV with no workload that motivates them, or results that only restate a number we chose (see Reality check).
- **Concepts slipped in silently**: a new standard or architectural idea appearing in RTL without the author having been pointed to it and given material to learn it (see Learning workflow).

## Constraints

- Language: synthesizable SystemVerilog, Verilator 5.x as simulator. Lint with Verilator + verible.
- Host: macOS (Apple silicon) with Homebrew; CI on GitHub Actions (Ubuntu).
- Toolchain: RISC-V GNU GCC (bare-metal, `ilp32`), Spike (reference simulator), Sail RISC-V (needed by riscv-arch-test).
- **Self-contained repo.** No convention, skill or doc depends on an external link. The working conventions from the author's previous project are copied in and adapted during Phase 0; after that, this repo is the only source of truth.

## Reproducible setup

No tool is installed by hand or by an undocumented command.

- **Every install step is in the repo:** a setup script per host (macOS: `Brewfile` + script; Ubuntu: script used by CI), invoked by `make setup`. Tools that need building or downloading (e.g. RISC-V GCC, Spike, Sail) are fetched at **pinned versions/commits** by the same script.
- **Versions are recorded:** one file lists the expected version of every tool. `make doctor` checks the installed tools against it and reports mismatches.
- **CI uses the same script and versions** as the local machine (cached), so "passes in CI" and "passes locally" mean the same thing.
- **`docs/setup.md`** explains each step in plain words: what the tool is, why the project needs it, how it is installed.
- When a phase adds a tool, the plan updates the script, the version file and `docs/setup.md` in the same change.

Homebrew installs the latest version of a formula, not a pinned one; where an exact version matters (compiler, Spike, Sail, Verilator) the script uses a pinned release or source build instead of plain `brew install`.

## Learning workflow

The builder writes all code; the author learns by reading and reviewing. Every new concept is therefore made visible before it is used.

- **Each plan opens with a "New concepts" section** listing every standard, protocol or architectural idea the plan introduces (e.g. "OBI", "data hazards and forwarding", "precise exceptions").
- **Read before build.** For each new concept, a tutorial-style background doc (or the Concept section of a design doc) is written *first*, as the plan's first step, and handed to the author with a short reading note. Implementation starts after the author has read it — this is an explicit checkpoint in each plan.
- **Explore it.** Where cheap, a doc ends with a make target that shows the concept in the real design: a waveform of the handshake, a pipeline trace showing a stall, a counter dump.
- **`docs/arch/README.md` is the reading path:** all docs in recommended learning order, each with a one-line description and the phase that introduced it.
- **PRs and squashed commits name the concept introduced**, not only the code changed.
- Plans are broken into reviewable steps, one concept per step where possible (e.g. "add EX→EX forwarding" is its own step, with its own CPI delta).

## Documentation

The previous project's specs buried concepts under implementation detail and used ASCII figures. Calibrated on a sample doc (`docs/arch/background/obi.md`, approved in tone and figures):

- **Two kinds of docs in `docs/arch/`, each with a fixed numbered template:**
  - **Background docs** — standards and cross-cutting concepts that are not one design block (OBI, AXI4, RVFI, the trap model, hazards). Template: 1 Purpose · 2 Concept · 3 Signals/Interface · 4 Transfers/Behaviour · 5 Rules · 6 Comparison with alternatives · 7 Use in this project · 8 References.
  - **Design docs** — one per core and one per block (an RTL module with its own unit testbench: fetch unit, hazard unit, bridge, each cache), with the *same* numbered sections for each so they can be compared side by side. Template (draft): 1 Purpose · 2 Concept (problem, standard solution, trade-offs; links to background docs) · 3 Interface (port table, grouped by bundle) · 4 Architecture (block diagram, data flow, choices and why) · 5 Behaviour and timing (pipeline tables, waveforms) · 6 Configuration (switchable features) · 7 Performance (what it costs/buys, which counters show it) · 8 Limitations · 9 References. Design docs are also the contract for RTL and TB.
- **Style rules:** the first sentence states what the thing is ("OBI is …"); formal numbered headers with a Contents list; no summary callouts; plain direct sentences; worked examples over abstract description; terms defined before use. Port/interface tables yes; internal signal names, register-by-register narration and RTL coding detail no — those stay in RTL comments.
- **Figures:** Mermaid in the markdown for block diagrams, data flow and state machines; WaveDrom for timing/handshakes (source committed, rendered to SVG); pipeline diagrams (instruction × cycle) as markdown tables. No ASCII art.
- **Plans — `docs/plans/`.** Process artifacts (designs, plans, results); not reference material.
- **A project doc-writing skill** captures these rules, seeded from the feedback so far and refined on the first pipeline-stage doc. Before any doc is handed over, a fresh reviewer reads it as "an experienced digital designer new to CPUs" and flags anything confusing or implementation-heavy.

## Repo conventions (copied in and adapted during Phase 0)

- Layout: `hw/ip/<block>/{rtl,tb}` with FuseSoC `.core` files; `dv/` for the program-running TB; `sw/` for test env, kernels, benchmarks; `docs/` as above.
- Git: one branch per plan (`feat/`, `refactor/`, `fix/`), branched from up-to-date `main`; squash at plan completion; commit message describes the outcome; no `Co-Authored-By` trailers.
- RTL style: synthesizable SV, `logic` only, `always_ff`/`always_comb`, `unique case` + `default`, named port connections, `_i`/`_o` suffixes, active-low `rst_ni`, lint-clean under Verilator `-Wall`.
- TB style: SV, self-checking, error counter + `$fatal` on failure, DUT inputs driven from registered intermediaries to avoid Verilator initial-block races.
- Project skills under `.claude/skills/`: RTL writing, hardware testing, doc writing. CLAUDE.md records all of the above.

## Approaches considered

- **A — Simple core first, then pipeline.** A small non-pipelined RV32I core brings up all infrastructure (build, ELF loading, test runner, CI), then the core is rebuilt as a pipeline. Costs a throwaway core; buys a working end-to-end flow before any pipeline complexity.
- **B — 5-stage pipeline with AXI4 directly on the core.** Rejected by the author: mixes pipeline-hazard debugging with AXI handshakes, and AXI is not what real cores expose on fetch/load-store ports.
- **C — 5-stage pipeline, OBI on core side, AXI4 on memory side.** The core always talks OBI; behind it sits first a simple memory, then an OBI→AXI4 bridge, then caches. Pipeline features added one at a time, each producing a CPI data point.

**Chosen: A then C.** Both use OBI on the core boundary from day one, so the testbench memory, test runner and CI carry over unchanged from the simple core to the pipeline.

## Key decisions

- **Authorship:** the builder (Claude) writes everything — RTL, TBs, scripts, CI. The author reviews. "Own core" means written in this repo.
- **Performance features are switchable at build time** (author's decision): forwarding, branch prediction, cache parameters, and ISA options where they feed a study (e.g. C on/off changes code size and therefore I-cache behaviour). Parameters live in a config struct in an SV package with named profiles selected by `CFG=<profile>`. One make target on HEAD rebuilds every row of the results table.
- **Core-side protocol: OBI**, separate instruction and data ports. The core tolerates any response latency from day one.
- **Memory-side protocol: AXI4** with bursts (cache line refills). Peripherals (timer, console) sit on the data port's address map; they move behind AXI4-Lite only when the AXI4 fabric exists (Phase 4).
- **Test completion: `tohost`.** The TB loads an ELF, watches stores to the `tohost` symbol, and ends with pass/fail. Console output for benchmarks uses a simple memory-mapped character register (builder's choice of mechanism).
- **Retire trace (RVFI signal naming)** on every core version: one record per retired instruction (PC, instruction, register written, value, memory access). It feeds the Spike comparison and makes pipeline debugging readable. It is cheap; it is not a major deliverable.
- **Performance measurement:** standard counters (`mcycle`, `minstret`, `mhpmcounter*` for stalls, mispredicts, cache misses) implemented in the core, read by the benchmark software.
- **FPU: vendored CV-FPU (formerly FPnew).**
- **Testbenches: SystemVerilog only.** One generic program-running TB (ELF loader → memory model → `tohost` monitor → optional signature dump → cycle timeout) for all software-based tests; per-block SV TBs for bridge, caches, interconnect.

## Phases

Each phase gets its own design and plan in `docs/plans/`, opening with its New concepts list.

0. **Infrastructure + simple RV32I core.** Reproducible setup, repo skeleton, conventions/skills/CLAUDE.md, FuseSoC, Makefile, lint, CI. A non-pipelined RV32I core with OBI ports: a small multi-cycle FSM (fetch → wait → execute → memory → writeback), because OBI answers at the earliest one cycle after a request is accepted. Generic program TB; `riscv-tests` rv32ui passing locally and in CI; minimal M-mode CSRs the tests need.
   *New concepts:* RISC-V ISA basics (RV32I, encoding formats), OBI, ELF/linker scripts/`tohost` test flow, riscv-tests.
1. **5-stage pipeline.** Rebuild as IF/ID/EX/MEM/WB. Progression: stall-only → forwarding. rv32ui passing; Spike lockstep (offline retire-trace diff) as soon as rv32ui passes — it catches hazard bugs directed tests miss. `mcycle`/`minstret` and stall counters; CPI per step on in-repo kernels. Then a Yosys synthesizability check in CI.
   *New concepts:* pipelining, structural/data/control hazards, forwarding, stalls/flushes, CPI, Spike, lockstep comparison, C runtime (startup code, stack, calling convention).
2. **Privileged + ISA completion + compliance.** Zicsr, M-mode traps and precise exceptions (rv32mi), timer/software interrupts, M (multi-cycle divider), C (compressed decode, fetch realignment), Zifencei. `riscv-arch-test` passing for RV32IMC. The retire trace and the Spike comparison extend to CSR writes and trap entries.
   *New concepts:* CSRs, trap model, precise exceptions and interrupts in a pipeline, compressed instructions, riscv-arch-test/Sail.
3. **Branch prediction + benchmarks.** CoreMark and Embench running. Static prediction → BHT + BTB. Baseline numbers for all pipeline variants. Optional: Zba/Zbb bit-manipulation extensions as a small code-size/CPI study (switchable).
   *New concepts:* branch prediction, benchmark methodology, performance counters as an analysis tool.
4. **Memory subsystem (main performance study).** OBI→AXI4 bridge; AXI4 memory model with configurable latency; I-cache, then D-cache, parameterized in size/associativity/line size/replacement/write policy. Memory-stressing workloads (see Reality check). Extensions (L2, prefetcher, second AXI master) only if a workload motivates them.
   *New concepts:* AXI4 (channels, bursts), caches (mapping, replacement, write policies), miss penalty and AMAT, fence.i and cache coherence with self-modifying code.
5. **F extension (optional).** CV-FPU integration: FP register file, `fcsr`, multi-cycle variable-latency unit with a scoreboard for FP hazards. rv32uf + arch-test F.
   *New concepts:* IEEE 754 basics, scoreboarding, variable-latency execution units.

Later / optional: random instruction streams checked by the Spike lockstep, riscv-formal on the RVFI trace, out-of-order experiments, FPGA.

## Reality check

A skeptical review of this plan. These points are part of the strategy, not footnotes.

**Where results would be hollow unless handled:**

- **CoreMark barely exercises caches.** Its working set fits in a few KB; cache-size sweeps on CoreMark will show almost nothing. Embench-IoT targets microcontrollers and is similar. The cache study therefore needs its own workloads: parameterized kernels whose working set can be swept past the cache size (array traversal with varying stride, matrix multiply at several sizes, pointer chasing). CoreMark/Embench remain the pipeline-study workloads.
- **Cache results depend on a latency we choose.** In simulation, main-memory latency is a model parameter. "A bigger cache gives 30 % fewer cycles" is only meaningful next to the latency assumed. Every cache result is reported as a sweep over memory latency, or with the assumed latency stated explicitly.
- **Per-cycle improvements ignore clock speed.** Forwarding and branch prediction add logic to critical paths; without timing closure we cannot show that frequency is unaffected. Results are reported as CPI / iterations per cycle, with a rough cost column (Yosys cell count, and logic depth where available) so trade-offs show both sides.
- **Branch prediction gains will be modest.** In a 5-stage pipeline a mispredict costs ~2 cycles. Expect single-digit to low-double-digit percent CPI improvement on CoreMark. Elaborate predictors (gshare, tournament) are out of scope unless the simple ones leave a visible gap.
- **CoreMark/Embench numbers are not certified scores.** Simulation runs are shorter than the official rules require. They are used only to compare configurations of this core.
- **RVFI is a naming convention unless used with riscv-formal.** On the CV it counts as "retire trace + Spike lockstep", not as a standard interface implementation.

**Where the plan was too ambitious and has been cut back:**

- The old Phase 1 bundled pipeline, hazards, CSRs, traps, counters and lockstep. Traps, interrupts and CSRs moved to Phase 2, so Phase 1 is only the pipeline.
- L2, prefetcher and DMA were listed as Phase 4 extensions mainly for the CV. They stay optional and require a workload that shows a gap they close; a DMA master with no software using it is excluded.
- The FPU is not "just vendoring": integrating a multi-cycle, variable-latency unit needs a scoreboard and adds little to integer benchmarks. It is optional and last; its value is learning scoreboarding, not performance.
- riscv-arch-test currently uses a new framework (ACT4, which replaced RISCOF) and needs the Sail model; it may be immature or costly to install. `riscv-tests` stays the primary CI gate; arch-test is a Phase 2 compliance milestone, with fallback to the older RISCOF-based release if ACT4 is unusable.

**Rough size.** Phases 0–2 are the core of the project and the largest share of work; Phase 3 is moderate; Phase 4 is large; Phase 5 is moderate-to-large. Phases 0–3 alone are a complete, credible project.

## Success looks like

- `riscv-tests` and `riscv-arch-test` green in CI for RV32IMC (then F).
- A results table and plots: CPI per pipeline feature on CoreMark/Embench; cycles per cache configuration across a memory-latency sweep on memory-stressing kernels; each row with a cost column. Reproducible with one make target.
- `docs/arch/` readable as a learning path from "what is RV32I" to "why this cache configuration wins".
- A README an engineer can skim: standards used (RISC-V unprivileged + privileged spec, OBI, AXI4, riscv-tests/arch-test, Spike lockstep), architecture, results.

## Left to the builder

- Exact repo layout beyond the conventions above; Makefile target names.
- How the ELF is loaded (objcopy → hex + `$readmemh` vs. DPI-C) and how the `tohost` address reaches the TB.
- Custom minimal test env for M-only, and which tests (if any) are legitimately excluded — each exclusion documented with its reason.
- Pinning mechanism per tool (prebuilt release vs. source build vs. Homebrew), CI caching.
- Memory map, reset vector, peripheral set — minimal until a phase needs more.
- The in-repo CPI kernels and the memory-stressing kernels.
