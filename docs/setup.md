# Tool setup

This page explains how the development tools are installed and where each version is recorded. Every version lives in one file, `tools/versions.env`. `make setup` installs the tools and `make doctor` checks them against that file.

## Contents

1. Tools
2. How the scripts fit together
3. From a fresh clone to the first test
4. Changing or adding a tool

## 1. Tools

| Tool | What it is | Why the project needs it | How it is installed | Version pinned in |
|---|---|---|---|---|
| Verilator | Open-source SystemVerilog simulator and linter. It turns RTL into C++ and compiles it. | Runs every testbench and the program-running simulator; `-Wall` is the first lint gate. | Built from source at git tag `v$VERILATOR_VERSION` into `tools/install/` by `tools/install-pinned.sh`. | `VERILATOR_VERSION` in `tools/versions.env` |
| verible | Google/CHIPS Alliance SystemVerilog style linter and formatter. | Second lint gate, catches style problems Verilator does not. | Prebuilt release archive, SHA-256 verified, unpacked into `tools/install/bin`. | `VERIBLE_VERSION`, `VERIBLE_SHA256_*` |
| xPack RISC-V GCC (`riscv-none-elf-gcc`) | Cross compiler producing RISC-V code on a host machine. | Builds the test programs (`riscv-tests`, kernels, benchmarks) for `-march=rv32i -mabi=ilp32`. | Prebuilt xPack release, SHA-256 verified, symlinked into `tools/install/bin`. | `XPACK_GCC_VERSION`, `XPACK_GCC_SHA256_*` |
| Python and a virtualenv | Scripting language; the virtualenv `.venv` isolates project packages. | Glue only: runners, trace diff, reports. | Homebrew `python@3.13` (macOS) or system `python3` (Ubuntu), then `python -m venv .venv`. | `PYTHON_MIN` (floor only) |
| FuseSoC (and edalize) | Package manager and build driver for hardware cores; edalize drives the simulators. | Every block has a `.core` file; FuseSoC builds and runs its testbench. | `pip install -r requirements.txt` into `.venv`. | `FUSESOC_VERSION`, `requirements.txt` |
| wavedrom-cli | Renders WaveDrom timing-diagram source to SVG. | Timing figures in the docs are committed as source and rendered by `make docs`. | `npm ci` from `package-lock.json` into `node_modules/`. | `WAVEDROM_CLI_VERSION`, `package.json` |
| riscv-tests | The RISC-V community's self-checking instruction tests (source only, not a tool). | `make test-isa` builds and runs its `rv32ui` suite on the core. | Git submodule `third_party/riscv-tests`, checked out by `git submodule update --init third_party/riscv-tests` in both setup scripts. Its own nested submodules are not checked out: only `isa/` is used. | `RISCV_TESTS_COMMIT` (and the commit the repository records for the submodule) |

Build prerequisites and runtimes (autoconf, bison, flex, ccache, Node, Python) come from `tools/Brewfile` on macOS and from `apt-get` in `tools/setup-ubuntu.sh` on Ubuntu. They are not version-pinned because they do not change the results.

Homebrew installs the newest version of a formula, which is not a pin, so the three tools where the exact version matters (Verilator, verible, GCC) never come from `brew install`.

## 2. How the scripts fit together

- `make setup` picks `tools/setup-macos.sh` or `tools/setup-ubuntu.sh` from `uname`. CI uses the Ubuntu script.
- Both setup scripts install prerequisites, call `tools/install-pinned.sh`, check out the `third_party/riscv-tests` submodule, create `.venv` and run `npm ci`.
- `tools/install-pinned.sh` is shared by both hosts and is idempotent: a tool whose reported version already matches is skipped. GCC reports `15.2.0` without the xPack build number, so the script records the full version (`15.2.0-1`) in `tools/install/xpack-riscv-none-elf-gcc/.xpack-version` and compares that. Downloads are cached in `tools/install/cache/` and checked against the SHA-256 in `versions.env` before use. On macOS the Verilator build puts Homebrew's `bison` and `flex` first on `PATH`: Homebrew installs them keg-only (off `PATH`) because macOS ships older versions.
- `source tools/env.sh` (bash or zsh, from anywhere) puts `tools/install/bin`, `.venv/bin` and `node_modules/.bin` on `PATH`.
- `make doctor` runs `tools/doctor.sh`, which prints one line per tool: `ok`, `MISMATCH expected X got Y` or `MISSING`, and exits non-zero on any problem. It also prints `WRONG PATH` when the copy of a tool found first on `PATH` is not the one the setup installed (in `tools/install/bin`, `.venv/bin` or `node_modules/.bin`), for example a system Verilator of the right version. It checks that the riscv-tests submodule is checked out at `RISCV_TESTS_COMMIT`, and compiles a trivial assembly file with `-march=rv32i -mabi=ilp32` to prove the compiler works. `tools/tests/doctor_negative.sh` checks that doctor fails on a wrong Verilator version, on a wrong riscv-tests commit and on a Verilator earlier on `PATH` than `tools/install/bin`.
- Everything installed lands in `tools/install/`, `.venv/` and `node_modules/`; all three are git-ignored.
- CI (`.github/workflows/ci.yml`, Ubuntu 24.04) restores `tools/install/` from the GitHub Actions cache, keyed on the runner image and a hash of `tools/versions.env`, then runs `tools/setup-ubuntu.sh`. On a cache hit the script still installs the apt packages, `.venv` and `node_modules`, and `install-pinned.sh` skips every tool. A change to `versions.env` changes the key, so the next run rebuilds the toolchain and saves it. CI then runs `make doctor`, `make lint`, `make test-ip`, `make test-smoke`, `make test-isa`, `make test-isa MEM_LAT=random SEEDS=3` and `tools/tests/doctor_negative.sh`.

## 3. From a fresh clone to the first test

1. `git clone` the repository and `cd` into it.
2. macOS: install Homebrew, the macOS package manager, if it is missing. Ubuntu 24.04: nothing needed beyond `sudo`.
3. `make setup` (the Verilator source build takes several minutes).
4. `source tools/env.sh`
5. `make doctor` and confirm every line is `ok`.
6. `tools/tests/doctor_negative.sh` should print `doctor_negative: PASS`.

Then `make test-ip`, `make test-smoke` and `make test-isa` run the unit testbenches, the smoke programs and riscv-tests `rv32ui`.

To read the docs in VS Code, use a recent version (checked with 1.149): its Markdown preview renders Mermaid without an extension. Do not also install the `bierner.markdown-mermaid` extension; two Mermaid renderers in one preview leave diagrams blank. `.vscode/settings.json` and `.vscode/markdown-preview.css` draw Mermaid diagrams with the light theme on a white background, so they read the same in a dark colour theme. On GitHub, Mermaid renders without an extension.

## 4. Changing or adding a tool

Edit `tools/versions.env`, the install script and this page in the same change. For a prebuilt archive, record its SHA-256 for each platform. Run `make setup && make doctor`.

To move riscv-tests to another commit: `git -C third_party/riscv-tests fetch` and `git -C third_party/riscv-tests checkout <commit>`, set `RISCV_TESTS_COMMIT` to the same commit, then `make doctor` and `make test-isa`, and commit the submodule and `versions.env` together.
