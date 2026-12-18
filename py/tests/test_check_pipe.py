# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Unit tests of py/check_pipe.py, on a hand-written run of two instructions.

  python3 -m unittest py/tests/test_check_pipe.py
"""

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import check_pipe  # noqa: E402

# Two instructions, the fastest memory; the second leaves WB in cycle 5.
PIPE = """\
0 0:80000000 - - - -
1 1:80000004 0:80000000 - - -
2 - 1:80000004 0:80000000 - -
3 - - 1:80000004 0:80000000 -
4 - - - 1:80000004 0:80000000
5 - - - - 1:80000004
"""
TRACE = "0 80000000 00000013\n1 80000004 00000013\n"
LOG = "CYCLES 6\nTEST PASS\n"


def check(pipe=PIPE, trace=TRACE, log=LOG) -> str:
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "pipe" / "s").mkdir(parents=True)
        (root / "trace" / "s").mkdir(parents=True)
        (root / "elf" / "s").mkdir(parents=True)
        (root / "pipe" / "s" / "p.pipe").write_text(pipe)
        (root / "trace" / "s" / "p.trace").write_text(trace)
        (root / "elf" / "s" / "p.log").write_text(log)
        return check_pipe.check_run(root / "elf" / "s" / "p.elf", "p", root / "pipe", root / "trace")


class CheckRun(unittest.TestCase):
    def test_consistent_run(self):
        self.assertEqual(check(), "")

    def test_row_missing_from_the_trace(self):
        self.assertIn("differ", check(trace="0 80000000 00000013\n"))

    def test_other_pc(self):
        self.assertIn("differ", check(trace="0 80000000 00000013\n1 80000008 00000013\n"))

    def test_last_cycle_not_logged(self):
        short = "\n".join(PIPE.splitlines()[:5]) + "\n"
        self.assertIn("differ", check(pipe=short))

    def test_cycles_line_disagrees(self):
        self.assertIn("CYCLES is 7", check(log="CYCLES 7\nTEST PASS\n"))

    def test_halt_record(self):
        halted = PIPE.replace("5 - - - - 1:80000004", "5 - - - - 1:80000004!")
        trace = "0 80000000 00000013\n"
        self.assertEqual(check(pipe=halted, trace=trace, log="CYCLES 6\nTEST FAIL trap pc=80000004\n"), "")
        self.assertIn("0 halt cells", check(log="CYCLES 6\nTEST FAIL trap pc=80000004\n"))
        self.assertIn("1 halt cells", check(pipe=halted, trace=trace))


if __name__ == "__main__":
    unittest.main()
