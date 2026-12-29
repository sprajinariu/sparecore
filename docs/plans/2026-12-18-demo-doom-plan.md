# Demo — Doom on sparecore Implementation Plan (basic)

> Execute with the plan-workflow skill (`.claude/skills/plan-workflow/SKILL.md`). Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** basic plan. The tasks and decisions are fixed; the numbers marked *estimate* are measured in Task 4 and written back here before Tasks 5 and 6 start.

**Goal:** The original, unmodified Doom source code (doomgeneric) runs on the core in simulation, plays back the demo recorded in the shareware game data, and `make demo` turns the frames into a GIF for the README, with the cycles of each profile shown under the picture.

**Architecture:** The core and its RTL do not change. The program is doomgeneric plus a thin platform layer (the handful of `DG_*` functions doomgeneric asks of a platform, and the system-call stubs of the C library newlib), linked with the game data file as read-only data. A store of a buffer address to a new memory-mapped word `FRAME_ADDR` makes the memory model write that frame, with the cycle count, to a file. A Python script encodes the frames as a GIF.

**Tech Stack:** C (doomgeneric, newlib from the pinned xPack GCC), the 1c C runtime, SystemVerilog testbench, Python 3 stdlib, make.

**Spec:** none yet; the decisions in Global Constraints are the spec of this plan.

**Branch:** `feat/demo-doom` from up-to-date `main` after plan 1c is merged (it needs 1c's startup code, console and counter CSRs; 1b's Spike is used in Task 4). Squash to one commit at the end; no `Co-Authored-By` trailers.

## New concepts (Task 1 checkpoint)

| Concept | Where it is taught |
|---|---|
| A C library on bare metal: what newlib provides, and the system-call stubs (`_sbrk`, `_write`, `_open`, `_read`, `_lseek`, `_exit` …) through which it reaches the machine | `docs/arch/background/c-library.md` |
| The heap: how `malloc` gets memory from `_sbrk`, and how heap and stack share RAM | `docs/arch/background/c-library.md` |
| A platform layer: running an existing program on new hardware without changing it | `docs/arch/background/c-library.md` |
| A framebuffer and a frame-done signal as memory-mapped output | `docs/arch/background/c-library.md`, `docs/arch/background/test-flow.md` |
| Deterministic playback: a virtual clock so every run renders the same frames | `docs/arch/background/c-library.md` |

## Global Constraints

- Everything in `CLAUDE.md`. Python stdlib only.
- **No core change.** Nothing under `hw/ip/` changes. The only `hw/` change is in `hw/pkg/sparecore_pkg.sv`: `MEM_SIZE` and `FRAME_ADDR`.
- **Doom source and data stay outside the repo.** doomgeneric is fetched at a pinned commit (`DOOMGENERIC_COMMIT` in `tools/versions.env`) and used unmodified. The game data is the shareware `doom1.wad` v1.9, unmodified, checked against `DOOM1_WAD_SHA256` in `tools/versions.env`. Both go to `tools/install/demo/` through an opt-in `make demo-setup` (`install_demo` in `tools/install-pinned.sh`); `make setup` and CI do not fetch them. `make doctor` reports the demo as `not installed (optional)` when absent, and checks the commit and checksum when present.
- **Platform layer only.** The repo's code for the demo is the platform layer in `sw/demo/doom/`: `platform.c` (the `DG_*` functions), `syscalls.c` (newlib stubs), `link_demo.ld`. It carries the repo's license header.
- **Memory.** `MEM_SIZE = 32'h0100_0000` (16 MiB). `link_demo.ld` is `sw/crt/link_c.ld` with RAM of 16 MiB and a 256 KiB stack reserve. The existing asm and C programs keep their own linker scripts (RAM 1 MiB) and must give identical traces, pipe logs and `CYCLES` lines before and after the change.
- **Frame output.** `FRAME_ADDR = 32'h4000_0004` in `sparecore_pkg`, next to `CONSOLE_ADDR`. A word store to it gives the address of a 320×200 buffer of 32-bit pixels (`0x00RRGGBB`, as doomgeneric produces). The memory model then appends one record to the file named by `+FRAMES=<file>`: magic `SCFR`, frame index (u32), cycles since reset release (u64), then 320×200×3 bytes RGB. A read of `FRAME_ADDR` gets an error response; a buffer outside RAM is a `$fatal`. Without `+FRAMES` the store is ignored.
- **Build.** doomgeneric is compiled with `DOOMGENERIC_RESX=320`, `DOOMGENERIC_RESY=200` (no scaling) and without sound. C flags: 1c's `-march=rv32i_zicsr -mabi=ilp32 -O2 -mcmodel=medany`, but linked with newlib: `-specs=nano.specs -nostartfiles`, 1c's `crt0.S`, `syscalls.c`, `-lc -lgcc`. No `libgloss`, `libsim` or `libsemihost` (the core has no `ecall`). The WAD is linked in as `.rodata.wad` with `objcopy -I binary`.
- **Game data access.** `_open("doom1.wad")` returns a descriptor on the linked-in WAD; `_read`, `_lseek`, `_fstat`, `_close` work on it. Any other file name fails with `ENOENT`. `_write` to descriptors 1 and 2 goes to the console. `_sbrk` grows from `_end` and fails with `ENOMEM` at the stack reserve. `_exit(n)` writes the 1c result encoding (`1` for 0, `(n << 1) | 1` otherwise) to `tohost`.
- **Playback and time.** `main` calls `doomgeneric_Create` with `doom -iwad doom1.wad -playdemo demo1`, then `doomgeneric_Tick` in a loop. The clock is virtual: `DG_GetTicksMs` returns a millisecond counter that only `DG_SleepMs` advances, so the game runs exactly one tic per displayed frame, whatever the core's speed. `DG_GetKey` reports no key. `DG_DrawFrame` stores `DG_ScreenBuffer` to `FRAME_ADDR` and calls `exit(0)` after `DEMO_FRAMES` frames (compile-time, default 350, 10 s at 35 tics/s).
- **Make targets.** `make demo-setup`; `make demo CFG=<p>` builds and runs the program and writes `build/demo/<profile>/frames.bin` and `build/demo/<profile>/doom.gif`; `make demo-compare` runs `stall` and `fwd` and writes `build/demo/compare.gif` (both side by side, the cycles of each under its picture). Variables `DEMO_FRAMES`, `MEM_LAT`, `SEEDS` as for the other program targets. Tracing is off in demo runs.
- **GIF.** `py/gif.py`: a GIF89a encoder (LZW, one palette per frame built from the frame's colours, at most 256 since Doom draws from a 256-colour palette), looping, frame delay 3/100 s. `py/demo_gif.py`: reads `frames.bin`, adds a caption bar (profile, frame, cycles, CPI) drawn with a built-in 5×7 digit-and-letter font.

## Review Focus

1. **Frames differ between profiles or memory-latency models**: a core bug, since the frames depend only on the program. The first frames must be identical for `simple`, `stall` and `fwd`, at fixed latency and at random latency with 3 seeds. Pinned by: Task 6 Step 2.
2. **A misaligned access or an unsupported instruction inside Doom or newlib**: the core halts with a fault; the run must fail with the halt report, not hang. Pinned by: Task 4 Step 2 (Spike first, then simulation, both to the first frame).
3. **The heap running into the stack**: `_sbrk` must fail with `ENOMEM` and Doom must stop with its error message on the console. Pinned by: Task 4 Step 1 (`ctest/heap_full`).
4. **The bigger memory changing the existing runs**: traces, pipe logs and `CYCLES` lines must be identical. Pinned by: Task 3 Step 4.
5. **Demo not set up, or wrong game data**: `make demo` fails with a message naming `make demo-setup`; a checksum mismatch fails `demo-setup` and `doctor`. Pinned by: Task 2 Step 3.

---

### Task 1: Re-read main, survey, concept doc — checkpoint

**Files:** Create `docs/arch/background/c-library.md` (background template); modify `docs/arch/README.md`, this plan.

- [ ] **Step 1: Re-read `main`.** Branch `feat/demo-doom`. Confirm 1c's `crt0.S`, `link_c.ld`, console and counter CSRs exist and `make ci` passes. Stop and report if not.
- [ ] **Step 2: Survey doomgeneric** at the newest commit; pin it as `DOOMGENERIC_COMMIT`. Confirm and record in this plan: the `DG_*` functions it needs; that `DOOMGENERIC_RESX/RESY` set the buffer size; that the main loop sleeps through `DG_SleepMs` while waiting for the next tic; the zone heap size it asks for; which C library functions it calls. Correct the Global Constraints where the source differs.
- [ ] **Step 3: Write `c-library.md`**: what newlib is and what it leaves to the platform; each stub and what it does here, with a `printf` traced down to a console store; the memory map (code, data, WAD, heap, stack) for this program as a table; what a platform layer is; the framebuffer record; why a virtual clock makes playback deterministic. §7 ends with `make demo CFG=fwd DEMO_FRAMES=5`.
- [ ] **Step 4: Readability review**, fix, commit `git commit -m "Add C library and platform layer concept doc"`.
- [ ] **Step 5: CHECKPOINT.** Hand the doc to the author; wait for "proceed".

---

### Task 2: Fetch doomgeneric and the game data, pinned and opt-in

**Files:** Modify `tools/versions.env`, `tools/install-pinned.sh` (`install_demo`), `tools/doctor.sh`, `Makefile` (`demo-setup`), `docs/setup.md`, `tools/tests/doctor_negative.sh`.

- [ ] **Step 1: Doctor first**: add the two entries; `make doctor` reports `not installed (optional)` and exits 0.
- [ ] **Step 2: Implement `install_demo`**: clone at the commit, download the WAD from a stable mirror, check the SHA-256, skip when already installed. `make demo-setup && make doctor` → both `ok`.
- [ ] **Step 3: Negative checks** in `doctor_negative.sh`: a wrong `DOOM1_WAD_SHA256` fails `doctor`. `make demo` without `demo-setup` fails naming `make demo-setup`.
- [ ] **Step 4: `docs/setup.md`** section (what is fetched, why it is not in the repo, the shareware licence allows unmodified copies). Commit `git commit -m "Fetch doomgeneric and the shareware game data on request"`.

---

### Task 3: Bigger memory and the frame output

**Files:** Modify `hw/pkg/sparecore_pkg.sv` (`MEM_SIZE`, `FRAME_ADDR`), `dv/sv/obi_mem_model.sv`, `dv/tb/tb_obi_mem_model.sv`, `dv/sv/tb_top.sv` (`+FRAMES`), `docs/arch/background/test-flow.md`.

- [ ] **Step 1: Memory-model tests**: `frame_write` (a store of a buffer address to `FRAME_ADDR` writes one record with the expected header and RGB bytes of a known pattern), `frame_read_err` (a load from `FRAME_ADDR` gets `err`), `frame_no_file` (without `+FRAMES` the store is granted and nothing is written). Run `make test-ip` → fails.
- [ ] **Step 2: Implement** the frame output and `MEM_SIZE`. Run `make test-ip` → passes. Planted bug (swap R and B) → `frame_write` fails.
- [ ] **Step 3: `test-flow.md`**: the frame word and record format.
- [ ] **Step 4: Reference comparison**: traces, pipe logs and `CYCLES` lines of all programs and profiles identical before and after, at fixed latency and random latency with 5 seeds (method in the hardware-testing skill). Note the change in run time of `make test-isa`. Commit `git commit -m "Add 16 MiB memory and frame output to the testbench"`.

---

### Task 4: Platform layer and first frame

**Files:** Create `sw/demo/doom/{platform.c,syscalls.c,link_demo.ld}`, `sw/demo/demo.mk`, `sw/ctest/heap_full.c`; modify `sw/sw.mk`, `sw/ctest/expected.txt`, `Makefile` (`demo`).

- [ ] **Step 1: Stubs first**: `ctest/heap_full` (built with `syscalls.c` and newlib) allocates until `malloc` returns `NULL`, then prints `heap full` and returns 0. `make test-c` → passes.
- [ ] **Step 2: First frame**: build doomgeneric with the platform layer. Run on Spike to the first frame (`DEMO_FRAMES=1`), with 1c's console memory region on Spike extended to cover `FRAME_ADDR`: no trap. Then `make demo CFG=fwd DEMO_FRAMES=1` → `tohost` pass, one record in `frames.bin`.
- [ ] **Step 3: Measure** with the counter CSRs and the frame records, and write back into this plan and `c-library.md`: program size, heap used, instructions and cycles to the first frame, instructions and cycles per frame over 35 frames, wall time per frame. Replace the *estimates*: startup 100–300 M instructions, 5–20 M instructions per frame, 15–30 min for 350 frames.
- [ ] **Step 4: Tic check**: over the first 35 frames the console shows one game tic per frame (`gametic` printed by `platform.c` when built with `DEMO_DEBUG=1`). Commit `git commit -m "Run doomgeneric on the core through a platform layer"`.

---

### Task 5: GIF encoder and the demo picture

**Files:** Create `py/gif.py`, `py/demo_gif.py`, `py/tests/test_gif.py`, `py/tests/test_demo_gif.py`; modify `Makefile` (`demo`, `demo-compare`).

**Interfaces:**
- `gif.write(path: str, frames: list[bytes], width: int, height: int, delay_cs: int) -> None`, each frame `width*height*3` bytes RGB.
- `demo_gif.read_frames(path: str) -> list[Frame]` with `Frame(index: int, cycles: int, rgb: bytes)`.

- [ ] **Step 1: Tests**: `test_roundtrip` (encode three frames, decode them with a small LZW decoder in the test, pixels equal), `test_palette_limit` (a frame with 257 colours raises `ValueError`), `test_read_frames` (a two-record fixture parses to the right index and cycles), `test_caption` (the caption bar of a fixture frame contains the profile name's glyph pixels). Run `make test-py` → fails.
- [ ] **Step 2: Implement** both scripts. `make test-py` → passes.
- [ ] **Step 3: `make demo CFG=fwd DEMO_FRAMES=35`** → `doom.gif` opens in a browser and shows one second of the demo. Commit `git commit -m "Encode demo frames as a GIF"`.

---

### Task 6: Full run, determinism, README and completion

**Files:** Modify `README.md` (demo section), `CLAUDE.md` (make-target table), `Makefile` (`help`), `docs/plans/2026-12-03-roadmap.md`.

- [ ] **Step 1: Full runs**: `make demo-compare` (350 frames, `stall` and `fwd`). Record cycles, instructions, CPI and wall time per profile.
- [ ] **Step 2: Determinism**: the first 5 frames of `simple`, `stall` and `fwd`, at fixed latency and at `MEM_LAT=random SEEDS=3`, have identical RGB bytes (`make demo-check`, which compares frame checksums and prints `FRAMES MATCH`).
- [ ] **Step 3: README**: the GIF (where it lives is the author's decision, see below), one paragraph on what it shows, the table of cycles and CPI per profile with the memory-latency model, and the commands that reproduce it.
- [ ] **Step 4: Docs**: make targets in `CLAUDE.md` and `make help`; roadmap row.
- [ ] **Step 5: Squash** (message names the concepts: C library on bare metal, platform layer, framebuffer output, deterministic playback), push and open the PR after the author agrees.

## Open questions for the author

- **Where the GIF lives.** A 10-second 320×200 GIF is several MB. Options: commit a shorter or every-second-frame GIF, or attach it to a GitHub release and link it from the README.
- **CI.** `make demo-check` needs the game data and about a minute of startup per run. Options: not in CI; or a weekly workflow that runs `demo-setup` and `demo-check`.
- **Showing the game's art in the README.** The frames are id Software's shareware art; decide whether the README shows them.

## Execution notes

### Decisions

None yet.

### Deviations from the plan

None yet.

### Deferred review findings

None yet.
