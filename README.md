# sparecore

sparecore is a RISC-V (RV32) CPU written in SystemVerilog and verified with the standard RISC-V test suites. It is a learning project: first a simple non-pipelined core, then a 5-stage in-order pipeline, then caches on an AXI4 memory side.

## Status

Phase 0 is complete: reproducible tool setup, a simple multi-cycle RV32I core, a program testbench with a configurable-latency memory model, and riscv-tests `rv32ui` passing on the core with fixed and random memory latency.

## Quick start

On macOS with Homebrew, or on Ubuntu 24.04:

```sh
git clone <repository URL> sparecore
cd sparecore
make setup              # install the pinned tools, check out riscv-tests (builds Verilator: several minutes)
source tools/env.sh     # put the tools on PATH, in every new shell
make doctor             # check every tool against tools/versions.env
make test-isa           # run riscv-tests rv32ui on the core
```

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
| `make test-isa` | Run riscv-tests `rv32ui` |

`run`, `test-smoke` and `test-isa` take `MEM_LAT=fixed|random` (memory-latency model) and `SEEDS=<n>` (run each program with seeds 1 to n), for example `make test-isa MEM_LAT=random SEEDS=3`.

## Documentation

- [docs/arch/README.md](docs/arch/README.md): the architecture docs, in reading order.
- [docs/setup.md](docs/setup.md): how the tools are installed and pinned.
- [docs/plans/](docs/plans/): the strategy, the roadmap and the plan of each phase.

## Standards used so far

- RV32I, the RISC-V 32-bit base integer instruction set.
- OBI (Open Bus Interface), the memory interface on both ports of the core.
- riscv-tests, the RISC-V community's self-checking instruction tests.
