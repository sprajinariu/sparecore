# Spike comparison fixtures

Excerpts of a real Spike commit log and a real core retire trace of the same program, `rv32ui/add`, used by `py/tests/test_spike_diff.py`. Both excerpts hold the same instructions, so they normalise to identical lists.

| File | What it is | How it was made |
|---|---|---|
| `add.spike.log` | Lines 1–35 (the five boot-ROM instructions, then program instructions 0–29) and lines 431–438 (instructions 425–427, the last of which is the store to `tohost`, then five iterations of the spin loop) of Spike's commit log | `spike --isa=rv32i -m0x80000000:0x100000 --log-commits build/sw/rv32ui/add.elf 2> add.spike.log`, Spike at commit `7d673bdd2582a39e39d128167c80d0e068124f5d` (`SPIKE_COMMIT`) |
| `add.core.trace` | Lines 1–30 (instructions 0–29) and 426–428 (instructions 425–427) of the core's retire trace | `make run TEST=rv32ui/add CFG=fwd`, file `build/trace/fwd/rv32ui/add.trace` |

The address of `tohost` in this ELF is `0x80000540` (`riscv-none-elf-nm build/sw/rv32ui/add.elf`).

When `SPIKE_COMMIT` moves, capture `add.spike.log` again the same way; if the unit tests then fail, Spike's log format has changed.
