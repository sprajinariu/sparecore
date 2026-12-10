# sparecore

## Project overview

sparecore is a learning project in processor architecture: an RV32 RISC-V core written in SystemVerilog, first as a simple non-pipelined core, then as a 5-stage in-order pipeline, then with caches on an AXI4 memory side. It is verified with the community-standard suites (`riscv-tests`, `riscv-arch-test`, Spike as reference) rather than homegrown models, and uses standard protocols (OBI on the core side, AXI4 on the memory side) wherever one exists. The author is an experienced RTL designer new to processors and learns by reviewing; the builder (Claude) writes all code. The repo is self-contained: no convention, skill or doc depends on an external link.

Design and plans live in `docs/plans/`; the reading path for the architecture docs is `docs/arch/README.md`.

## Environment

- Host is macOS (Apple silicon) with Homebrew. CI runs on Ubuntu (GitHub Actions) with the same setup script and versions.
- Run `source tools/env.sh` before running any tool (puts the pinned toolchain on `PATH`).
- Simulator: Verilator 5.x. Lint: Verilator `-Wall` plus verible. Testbenches are SystemVerilog only (no UVM, no cocotb). Python is glue only (runners, trace diff, reports).
- CI (`.github/workflows/ci.yml`) runs the setup script and make targets on every push and pull request; it caches the pinned toolchain (`tools/install`) keyed on `tools/versions.env`.

## Git rules

- Do not include `Co-Authored-By` trailers in commit messages.
- **One branch per plan.** Every plan in `docs/plans/` gets its own fresh branch, created from up-to-date `main`. Do not reuse the branch of a previous plan. Naming: `feat/<topic>`, `refactor/<topic>`, `fix/<topic>`. Do not commit plan work directly to `main`. If a plan depends on an unmerged predecessor, branch from the predecessor and note the dependency in the PR description.
- **Squash at plan completion.** When a plan is implemented and its tests pass, squash its commits into one before the PR. Verify every commit on the branch belongs to the plan; move unrelated commits to their own branch first. The squashed message describes the outcome of the plan and names the concept introduced, not only the code changed.
- A PR description names the concept the plan introduced.
- **Allowed on any branch** without splitting out: doc updates for the plan's own changes, small general fixes (typos, formatting, one-line bug fixes, adjacent `.gitignore` tweaks).
- Do not commit large or generated files (waveforms, simulation outputs, binaries, `build/`, `tools/install/`).
- The initial bootstrap commit (conventions and docs only) was made on `main` as a one-time exception.

## RTL style

Full rules and a file template: `.claude/skills/rtl-writing/SKILL.md`. Summary:

- Synthesizable SystemVerilog; `logic` only (never `wire`/`reg`); `always_ff` and `always_comb` only.
- `unique case` with a `default` branch; never `casex`/`casez`.
- Named port connections only. Port suffixes `_i`/`_o`. Active-low asynchronous-assert reset named `rst_ni`; clock `clk_i`.
- Package and module prefix is `sparecore` (e.g. `sparecore_pkg`).
- Declarations at the top of the module; `always_comb` assigns defaults first.
- Lint-clean under Verilator `-Wall`; only `-Wno-UNUSED` may be suppressed.
- Every file starts with the license header (Apache-2.0, SPDX).
- Layout: `hw/ip/<block>/{rtl,tb}` with a FuseSoC `.core` per block; `hw/ip/<block>/lint/` may hold a lint-only wrapper top (used by `core_simple`); `dv/` for the program-running TB; `sw/` for test env, kernels, benchmarks.

## Testbench style

Full rules: `.claude/skills/hardware-testing/SKILL.md`. Summary:

- SystemVerilog, self-checking, error counter, `$fatal` at the end on any failure, `ALL TESTS PASSED` on success.
- Drive DUT inputs from registered intermediaries (`drv_*` set with blocking `=`, registered with `always_ff`) to avoid Verilator initial-block races.
- Compare with `!==` so X/Z are caught.
- Verilator only. Run through the FuseSoC-backed make targets; do not hand-write per-block Makefile rules.

## Documentation rules

Full rules, templates and review step: `.claude/skills/doc-writing/SKILL.md`. Summary:

- Two kinds of docs in `docs/arch/`. **Background docs** (standards and cross-cutting concepts): 1 Purpose, 2 Concept, 3 Signals/Interface, 4 Transfers/Behaviour, 5 Rules, 6 Comparison with alternatives, 7 Use in this project, 8 References. **Design docs** (one per design unit, same sections for every unit): 1 Purpose, 2 Concept, 3 Interface, 4 Architecture, 5 Behaviour and timing, 6 Configuration, 7 Performance, 8 Limitations, 9 References. Design docs are the contract for RTL and TB.
- Style: first sentence states what the thing is; numbered headers with a Contents list; no summary callouts; plain direct sentences; worked examples over abstract description; terms defined before use. Port and interface tables yes; internal signal names, register-by-register narration and RTL detail no.
- Figures: Mermaid for block diagrams, data flow, state machines (hand-written SVG for datapaths, where block placement matters); WaveDrom for timing (source committed, rendered to SVG); pipeline diagrams as markdown tables. No ASCII art.
- `docs/plans/` holds process artifacts (designs, plans, results). `docs/arch/README.md` is the reading path.
- Before a doc is handed over, a fresh reviewer reads it as "an experienced digital designer new to CPUs".
- `docs/arch/obi.md` is the approved sample of the style.

## Learning workflow

- Each plan opens with a **New concepts** section listing every standard, protocol or architectural idea it introduces.
- **Read before build.** For each new concept, a tutorial-style background doc (or the Concept section of a design doc) is written first, as the plan's first step, and handed to the author with a short reading note. Implementation starts only after the author has read it: an explicit checkpoint in each plan.
- Where cheap, a doc ends with a make target that shows the concept in the real design (waveform, pipeline trace, counter dump).
- Do not introduce a standard or architectural idea in RTL that the author has not been pointed to and given material to learn.
- Plans are broken into reviewable steps, one concept per step where possible.
- Do not pass tests by bending the test environment to hide core bugs; a custom test env may only omit features the core legitimately lacks, each exclusion documented with its reason.
- Performance claims need a repeatable method: fixed workload, fixed memory-latency model, counters read from the core.
- Performance features are switchable through a `CFG` profile; every CPI or performance result is reported with its cost column and the memory-latency model used.

## Reproducible setup

- No tool is installed by hand or by an undocumented command. Every install step is in the repo: `Brewfile` plus script on macOS, a script on Ubuntu (used by CI), invoked by `make setup`.
- Tools that need building or downloading (RISC-V GCC, Spike, Sail, Verilator where exact version matters) are fetched at pinned versions or commits by the same script. Plain `brew install` is not a pin.
- One file lists the expected version of every tool; `make doctor` checks the installed tools against it.
- CI uses the same script and versions as local.
- `docs/setup.md` explains each step in plain words. When a change adds a tool, update the script, the version file and `docs/setup.md` in the same change.

## Make targets

Run `source tools/env.sh` first. `make help` prints a short version.

| Target | Purpose | Variables |
|---|---|---|
| `make setup` | Install tools at pinned versions (`tools/setup-macos.sh` or `tools/setup-ubuntu.sh`) | |
| `make doctor` | Check installed tools against `tools/versions.env` | |
| `make docs` | Render WaveDrom figures to SVG (white background added by `tools/svg_bg.py`) | |
| `make lint` | Verilator `-Wall` and verible over `hw/` | |
| `make test-ip` | Run every `sim_*` unit testbench target of every `.core` | `SEED=<n>`: memory-model seed of the testbenches that take one (default 1) |
| `make sim-build` | Build the program testbench into `build/sim/` | |
| `make run TEST=<name>` | Run one program with the retire trace on (`TEST=<suite>/<name>` when the name is in several suites) | `TEST`, `MEM_LAT`, `SEEDS` |
| `make test-smoke` | Run the smoke programs (quick end-to-end check) | `MEM_LAT`, `SEEDS` |
| `make test-isa` | Run riscv-tests rv32ui | `MEM_LAT`, `SEEDS` |
| `make sw` | Build the test programs only (`sw-smoke`, `sw-isa` for one suite) | |

`MEM_LAT=fixed|random` selects the memory-latency model (default `fixed`); `SEEDS=<n>` runs each program with seeds 1 to n (default 1). `SEED` (unit testbenches) and `SEEDS` (program runs) are different variables.
