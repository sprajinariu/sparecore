# Architecture docs — reading path

This is the reading path through the architecture documents of sparecore, in recommended learning order. Each document teaches one concept; later documents build on earlier ones. Background docs explain standards and cross-cutting concepts; design docs describe one design unit of this project and are the contract for its RTL and testbench.

| # | Document | Kind | What it teaches | Introduced in |
|---|---|---|---|---|
| 1 | [rv32i-isa.md](rv32i-isa.md) | Background | The RISC-V base instruction set: naming, registers, the six instruction formats, immediates, and how an instruction is encoded bit by bit | Phase 0 |
| 2 | [obi.md](obi.md) | Background | OBI, the request/response memory interface on both ports of the core, and why it lets the core work with any memory latency | Phase 0 |
| 3 | [test-flow.md](test-flow.md) | Background | How a test program becomes a pass/fail result: ELF, linker script and memory map, riscv-tests, `tohost`, testbench plusargs and the retire trace | Phase 0 |
| 4 | [core-simple.md](core-simple.md) | Design | The non-pipelined Phase 0 core: why multi-cycle, its interface, its state machine, and its cycles per instruction | Phase 0 |
