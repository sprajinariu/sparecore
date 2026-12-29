# Architecture docs — reading path

This is the reading path through the architecture documents of sparecore, in recommended learning order. Each document teaches one concept; later documents build on earlier ones. The documents are of three kinds:

| Kind | Folder | Describes |
|---|---|---|
| Core | `docs/arch/` | One processor core as a whole: its stages or states, how its parts work together, its timing |
| Block | `docs/arch/blocks/` | One module with its own interface and testbench, inside a core or around it |
| Background | `docs/arch/background/` | A standard or a general concept, independent of any one design |

The core and block documents are design docs: they are the contract for the RTL and its testbench.

## Reading order

| # | Document | Kind | What it teaches | Introduced in |
|---|---|---|---|---|
| 1 | [rv32i-isa.md](background/rv32i-isa.md) | Background | The RISC-V base instruction set: naming, registers, the six instruction formats, immediates, how an instruction is encoded bit by bit, and the difference between exceptions, interrupts, traps and handlers | Phase 0 |
| 2 | [obi.md](background/obi.md) | Background | OBI, the request/response memory interface on both ports of the core, and why it lets the core work with any memory latency | Phase 0 |
| 3 | [test-flow.md](background/test-flow.md) | Background | How a test program becomes a pass/fail result: ELF, linker script and memory map, riscv-tests, `tohost`, testbench plusargs and the retire trace | Phase 0 |
| 4 | [core-simple.md](core-simple.md) | Core | The non-pipelined Phase 0 core: why multi-cycle, its interface, its state machine, and its cycles per instruction | Phase 0 |
| 5 | [pipelining.md](background/pipelining.md) | Background | How a processor overlaps instructions: pipeline stages, cycles per instruction, the three kinds of hazard, stalls, bubbles, flushes, forwarding and predict-not-taken | Phase 1 |
| 6 | [core-pipeline.md](core-pipeline.md) | Core | The 5-stage pipeline core: its stages, how it waits, flushes and halts precisely, its build profiles, and the expected cycle counts of the hazard programs | Phase 1 |
| 7 | [fetch.md](blocks/fetch.md) | Block | The fetch unit: overlapping requests, the two-entry buffer and its credit rule, and what happens to fetched instructions after a taken branch | Phase 1 |
| 8 | [hazard.md](blocks/hazard.md) | Block | The hazard unit: when an instruction waits for a register and from which stage an operand is forwarded, as decision tables | Phase 1 |
| 9 | [spike-diff.md](background/spike-diff.md) | Background | Checking the core against a reference model: the instruction-set simulator Spike, its commit log, the normalised form of both logs, what the comparison catches and misses, and offline comparison versus lockstep co-simulation | Phase 1 |
