# sparecore

sparecore is a RISC-V (RV32) CPU written in SystemVerilog and verified with the standard RISC-V test suites and against Spike, the RISC-V reference simulator. It is a learning project: first a simple non-pipelined core, then a 5-stage in-order pipeline, then caches on an AXI4 memory side.

## Status

Phase 0 is complete: reproducible tool setup, a simple multi-cycle RV32I core, a program testbench with a configurable-latency memory model, and riscv-tests `rv32ui` passing on the core with fixed and random memory latency.

Phase 1 is under way. Its first two parts, the pipeline and the comparison with Spike, are done. There are three *build profiles*, chosen with `CFG=<profile>`:

| Profile | Core |
|---|---|
| `simple` | The multi-cycle core of Phase 0 |
| `stall` | A 5-stage in-order pipeline that resolves data hazards by stalling |
| `fwd` | The same pipeline with forwarding (the default) |

On every profile the smoke programs, the hazard programs (small programs with known cycle counts) and `rv32ui` pass, at fixed and at random memory latency. The two pipeline profiles also give the same retire traces as the simple core, and those traces agree instruction by instruction with the commit log of Spike, the RISC-V reference simulator, running the same programs. CI runs all of this.

Still to come in Phase 1: a Yosys synthesis check, and a C runtime with performance counters and a CPI table. Later phases add the privileged ISA, branch prediction and caches.

## Quick start

On macOS with Homebrew, or on Ubuntu 24.04:

```sh
git clone <repository URL> sparecore
cd sparecore
make setup              # install the pinned tools, check out riscv-tests (builds Verilator and Spike: several minutes)
make doctor             # check every tool against tools/versions.env
make test-isa           # run riscv-tests rv32ui on the core
```

The make targets find the tools by themselves. To call a tool by hand (`spike`, `verilator`, `riscv-none-elf-objdump`), run `source tools/env.sh` in that shell first.

Programs run on the `fwd` core unless you choose another profile: `make test-isa CFG=simple` (or `stall`). Each profile has its own simulator build, so switching does not rebuild.

All profiles use the same compiled programs in `build/sw/`. Never run make commands of different profiles at the same time.

## Make targets

| Target | Purpose |
|---|---|
| `make setup` | Install the tools at the versions pinned in `tools/versions.env` |
| `make doctor` | Check the installed tools against `tools/versions.env` |
| `make docs` | Render the WaveDrom figures (timing and instruction formats) of the docs to SVG |
| `make lint` | Verilator `-Wall` and verible over `hw/` |
| `make test-ip` | Run every block's unit testbench (`SEED=<n>` sets the memory-model seed) |
| `make sw` | Build every test program to an ELF under `build/sw/` |
| `make sim-build` | Build the program testbench |
| `make run TEST=<name>` | Run one program with the retire trace on, for example `TEST=rv32ui/add` |
| `make test-smoke` | Run the smoke programs, a quick end-to-end check |
| `make test-hazard` | Run the hazard programs, with cycle counts |
| `make test-isa` | Run riscv-tests `rv32ui` |
| `make test-pipe-numbering CFG=<stall\|fwd>` | Check that the pipe log of each hazard program agrees with its retire trace |
| `make test-py` | Run the unit tests of the Python tools |
| `make docs-check` | Check the links and heading anchors in the docs |
| `make ci` | Run what CI runs after `doctor`, `lint` and `test-ip`: `docs-check`, `test-py`, and the program tests of every profile, one after the other (about a minute with warm builds) |
| `make test-trace-eq CFG=<stall\|fwd>` | Check that the pipeline core gives the same retire traces as the simple core |
| `make diff TEST=<name>` | Run one program and compare its retire trace with Spike's commit log |
| `make test-diff` | Compare the retire traces of rv32ui and the hazard programs that do not halt with Spike |
| `make pipeview TEST=<name> CFG=<stall\|fwd>` | Show a run of the pipeline core as a table of instructions by cycles, for example `TEST=load_use` (`CYCLES=<from>:<to>` selects cycles) |

`run`, `pipeview`, `diff`, `test-smoke`, `test-hazard`, `test-isa`, `test-trace-eq` and `test-diff` take `CFG=simple|stall|fwd` (build profile; `pipeview` and `test-trace-eq` need a pipeline profile), `MEM_LAT=fixed|random` (memory-latency model) and `SEEDS=<n>` (run each program with seeds 1 to n), for example `make test-isa MEM_LAT=random SEEDS=3`.

## Documentation

- [docs/arch/README.md](docs/arch/README.md): the architecture docs, in reading order.
- [docs/setup.md](docs/setup.md): how the tools are installed and pinned.
- [docs/plans/](docs/plans/): the strategy, the roadmap and the plan of each phase.

## Standards used so far

- RV32I, the RISC-V 32-bit base integer instruction set.
- A classic 5-stage pipeline: hazards, stalls, flushes and forwarding.
- OBI (Open Bus Interface), the memory interface on both ports of the core.
- riscv-tests, the RISC-V community's self-checking instruction tests.
