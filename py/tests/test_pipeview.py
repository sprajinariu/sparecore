# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Unit tests of py/pipeview.py, on hand-written pipe logs.

  python3 -m unittest py/tests/test_pipeview.py

The log format is described in docs/arch/background/test-flow.md section 3.4. Where
a log shows a case of docs/arch/background/pipelining.md, the expected rows are
those of the table there.
"""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import pipeview  # noqa: E402

# pipelining.md section 2.2, its first 8 cycles
STRAIGHT_LINE = """\
0 0:80000000 - - - -
1 1:80000004 0:80000000 - - -
2 2:80000008 1:80000004 0:80000000 - -
3 3:8000000c 2:80000008 1:80000004 0:80000000 -
4 4:80000010 3:8000000c 2:80000008 1:80000004 0:80000000
5 - 4:80000010 3:8000000c 2:80000008 1:80000004
6 - - 4:80000010 3:8000000c 2:80000008
7 - - - 4:80000010 3:8000000c
"""

# pipelining.md section 4.3, load-use hazard with forwarding
LOAD_USE = """\
0 0:80000000 - - - -
1 1:80000004 0:80000000 - - -
2 2:80000008 1:80000004 0:80000000 - -
3 2:80000008 1:80000004 - 0:80000000 -
4 - 2:80000008 1:80000004 - 0:80000000
5 - - 2:80000008 1:80000004 -
6 - - - 2:80000008 1:80000004
7 - - - - 2:80000008
"""

# pipelining.md section 4.4, taken branch: 80000000 jumps to 80000020
TAKEN_BRANCH = """\
0 0:80000000 - - - -
1 1:80000004 0:80000000 - - -
2 2:80000008! 1:80000004! 0:80000000 - -
3 3:80000020 - - 0:80000000 -
4 - 3:80000020 - - 0:80000000
5 - - 3:80000020 - -
6 - - - 3:80000020 -
7 - - - - 3:80000020
"""

# `j .` at 80000000, with the two instructions fetched behind it each time
SELF_LOOP = """\
0 0:80000000 - - - -
1 1:80000004 0:80000000 - - -
2 2:80000008! 1:80000004! 0:80000000 - -
3 3:80000000 - - 0:80000000 -
4 4:80000004 3:80000000 - - 0:80000000
5 5:80000008! 4:80000004! 3:80000000 - -
6 6:80000000 - - 3:80000000 -
7 7:80000004 6:80000000 - - 3:80000000
8 8:80000008! 7:80000004! 6:80000000 - -
9 9:80000000 - - 6:80000000 -
"""

# Slow memory: two requests wait in IF at once
SLOW_FETCH = """\
0 0:80000000 - - - -
1 0:80000000,1:80000004 - - - -
2 1:80000004 0:80000000 - - -
"""

# core-pipeline.md section 5.3: a load with an error response in front of a store
DATA_ERROR = """\
0 0:80000000 - - - -
1 1:80000004 0:80000000 - - -
2 2:80000008 1:80000004 0:80000000 - -
3 3:8000000c 2:80000008 1:80000004 0:80000000 -
4 4:80000010! 3:8000000c! 2:80000008! 1:80000004! 0:80000000!
"""


def rows(log: str) -> list[tuple[int, str, str]]:
    """(pc, mark, stages from the first to the last cycle) of every instruction,
    the stages preceded by the first cycle: '1: IF ID EX'."""
    result = []
    for ins in pipeview.parse_log(log).instrs:
        first = min(ins.stages)
        result.append((ins.pc, ins.mark,
                       f"{first}: " + " ".join(ins.stages[c] for c in sorted(ins.stages))))
    return result


def table(text: str) -> list[list[str]]:
    """The cells of the markdown table in text, without the separator line."""
    lines = [l for l in text.splitlines() if l.startswith("|")]
    return [[c.strip() for c in l.strip("|").split("|")]
            for n, l in enumerate(lines) if n != 1]


class ParseLog(unittest.TestCase):
    def test_straight_line(self):
        self.assertEqual(rows(STRAIGHT_LINE), [
            (0x80000000, "", "0: IF ID EX MEM WB"),
            (0x80000004, "", "1: IF ID EX MEM WB"),
            (0x80000008, "", "2: IF ID EX MEM WB"),
            (0x8000000C, "", "3: IF ID EX MEM WB"),
            (0x80000010, "", "4: IF ID EX MEM"),  # the log ends here
        ])

    def test_stall_repeats_stage(self):
        self.assertEqual(rows(LOAD_USE), [
            (0x80000000, "", "0: IF ID EX MEM WB"),
            (0x80000004, "", "1: IF ID ID EX MEM WB"),
            (0x80000008, "", "2: IF IF ID EX MEM WB"),
        ])

    def test_flush_marked(self):
        self.assertEqual(rows(TAKEN_BRANCH), [
            (0x80000000, "", "0: IF ID EX MEM WB"),
            (0x80000004, "flushed", "1: IF ID"),
            (0x80000008, "flushed", "2: IF"),
            (0x80000020, "", "3: IF ID EX MEM WB"),
        ])

    def test_selfloop(self):
        loop = [r for r in rows(SELF_LOOP) if r[0] == 0x80000000]
        self.assertEqual(loop, [
            (0x80000000, "", "0: IF ID EX MEM WB"),
            (0x80000000, "", "3: IF ID EX MEM WB"),
            (0x80000000, "", "6: IF ID EX MEM"),
            (0x80000000, "", "9: IF"),
        ])

    def test_several_in_if(self):
        self.assertEqual(rows(SLOW_FETCH), [
            (0x80000000, "", "0: IF IF ID"),
            (0x80000004, "", "1: IF IF"),
        ])

    def test_data_error(self):
        self.assertEqual(rows(DATA_ERROR), [
            (0x80000000, "", "0: IF ID EX MEM WB: halt record"),
            (0x80000004, "discarded", "1: IF ID EX MEM"),
            (0x80000008, "discarded", "2: IF ID EX"),
            (0x8000000C, "flushed", "3: IF ID"),
            (0x80000010, "flushed", "4: IF"),
        ])

    def check_rejected(self, log: str, message: str):
        with self.assertRaisesRegex(pipeview.LogError, message):
            pipeview.parse_log(log)

    def test_bad_logs_rejected(self):
        self.check_rejected("", "empty")
        self.check_rejected("0 - - - -\n", "line 1: expected 6 fields")
        self.check_rejected("0 80000000 - - - -\n", "line 1: bad entry '80000000'")
        self.check_rejected("1 - - - - -\n", "line 1: cycle 1, expected 0")
        # ID, EX, MEM and WB hold one instruction each
        self.check_rejected("0 0:80000000,1:80000004 - - - -\n1 - 0:80000000,1:80000004 - - -\n",
                            "line 2: 2 instructions in ID")

    def test_impossible_moves_rejected(self):
        self.check_rejected("0 0:80000000 - - - -\n1 - - 0:80000000 - -\n",
                            "line 2: instruction 0 goes from IF to EX")
        self.check_rejected("0 - 0:80000000 - - -\n", "line 1: instruction 0 starts in ID")
        self.check_rejected("0 0:80000000 - - - -\n1 - - - - -\n",
                            "line 2: instruction 0 vanishes from IF")
        self.check_rejected("0 0:80000000! - - - -\n1 - 0:80000000 - - -\n",
                            "line 2: instruction 0 goes on after its end")
        self.check_rejected("0 0:80000000 - - - -\n1 - 0:80000004 - - -\n",
                            "line 2: instruction 0 changes its pc")


class Render(unittest.TestCase):
    ASM = {0x80000000: "beq ra, sp, target", 0x80000004: "add t0, ra, sp",
           0x80000020: "and s0, ra, sp"}

    def test_table(self):
        text = pipeview.render(pipeview.parse_log(TAKEN_BRANCH), self.ASM, "title")
        self.assertEqual(table(text), [
            ["PC", "Instruction", *"01234567"],
            ["80000000", "`beq ra, sp, target`", "IF", "ID", "EX", "MEM", "WB", "", "", ""],
            ["80000004", "`add t0, ra, sp` (flushed)", "", "IF", "ID", "", "", "", "", ""],
            ["80000008", "not in the program code (flushed)", "", "", "IF", "", "", "", "", ""],
            ["80000020", "`and s0, ra, sp`", "", "", "", "IF", "ID", "EX", "MEM", "WB"],
        ])

    def test_window(self):
        """Only the cycles asked for, and only the rows that have a cell there."""
        text = pipeview.render(pipeview.parse_log(TAKEN_BRANCH), self.ASM, "title", (3, 4))
        self.assertEqual(table(text), [
            ["PC", "Instruction", "3", "4"],
            ["80000000", "`beq ra, sp, target`", "MEM", "WB"],
            ["80000020", "`and s0, ra, sp`", "IF", "ID"],
        ])

    def test_window_clipped_to_run(self):
        text = pipeview.render(pipeview.parse_log(TAKEN_BRANCH), self.ASM, "title", (6, 500))
        self.assertEqual(table(text)[0], ["PC", "Instruction", "6", "7"])

    def test_window_behind_the_run(self):
        with self.assertRaisesRegex(ValueError, "8 cycles"):
            pipeview.render(pipeview.parse_log(TAKEN_BRANCH), self.ASM, "title", (8, 9))

    def test_default_window_capped(self):
        idle = "".join(f"{c} - - - - -\n" for c in range(250))
        text = pipeview.render(pipeview.parse_log(idle), {}, "title")
        self.assertEqual(table(text)[0][2:], [str(c) for c in range(200)])
        self.assertIn("CYCLES=<from>:<to>", text)

    def test_unfinished_rows_explained(self):
        note = "still in the pipeline when the run ended"
        for log, expected in ((STRAIGHT_LINE, True), (TAKEN_BRANCH, False), (DATA_ERROR, False)):
            text = pipeview.render(pipeview.parse_log(log), {}, "title")
            self.assertEqual(note in text, expected)

    def test_parse_window(self):
        self.assertEqual(pipeview.parse_window("3:17"), (3, 17))
        for bad in ("3", "3:", "17:3", "a:b", "-1:3"):
            with self.assertRaises(ValueError):
                pipeview.parse_window(bad)


class Disassembly(unittest.TestCase):
    def test_parse_objdump(self):
        text = ("80000000 <_start>:\n"
                "80000000:\t00000517          \tauipc\ta0,0x0\n"
                "80000004:\t0d050513          \taddi\ta0,a0,208 # 800000d0 <src>\n"
                "80000024:\t01ce9c63          \tbne\tt4,t3,8000003c <fail>\n"
                "80000038:\t0000006f          \tj\t80000038 <_start+0x38>\n"
                "8000001c:\t00000013          \tnop\n")
        self.assertEqual(pipeview.parse_objdump(text), {
            0x80000000: "auipc a0, 0x0",
            0x80000004: "addi a0, a0, 208",
            0x80000024: "bne t4, t3, fail",
            0x80000038: "j 80000038",
            0x8000001C: "nop",
        })


if __name__ == "__main__":
    unittest.main()
