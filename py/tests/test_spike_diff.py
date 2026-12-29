# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

"""Unit tests of py/spike_diff.py, on excerpts of a real Spike commit log and a
real core retire trace of rv32ui/add (fixtures/spike/README.md says how they were
made), and on single real lines of rv32ui/lb and rv32ui/sb. No simulator runs.

  python3 -m unittest py/tests/test_spike_diff.py
"""

import io
import re
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import spike_diff  # noqa: E402

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "spike"
SPIKE_LOG = (FIXTURES / "add.spike.log").read_text().splitlines()
CORE_TRACE = (FIXTURES / "add.core.trace").read_text().splitlines()
TOHOST = 0x80000540


class NormaliseSpike(unittest.TestCase):
    def test_normalise_spike_alu(self):
        line = "core   0: 3 0x80000000 (0x00200193) x3  0x00000002"
        self.assertEqual(spike_diff.normalise_spike([line], TOHOST), ["80000000 00200193 x3=00000002"])

    def test_normalise_spike_load_store(self):
        # lb a4, 0(sp) from rv32ui/lb; sb ra, 0(sp) from rv32ui/sb.
        lines = [
            "core   0: 3 0x80000010 (0x00010703) x14 0xffffffff mem 0x80000310",
            "core   0: 3 0x80000018 (0x00110023) mem 0x80000510 0xaa",
        ]
        self.assertEqual(
            spike_diff.normalise_spike(lines, TOHOST),
            ["80000010 00010703 x14=ffffffff mem 80000310", "80000018 00110023 mem 80000510 000000aa"],
        )

    def test_boot_rom_dropped(self):
        norm = spike_diff.normalise_spike(SPIKE_LOG, TOHOST)
        self.assertEqual(norm[0], "80000000 00200193 x3=00000002")
        self.assertTrue(all(int(n.split()[0], 16) >= 0x80000000 for n in norm))

    def test_x0_write_omitted(self):
        # Spike does not log x0 writes; a line that names x0 is still dropped
        # to the form without a register field.
        line = "core   0: 3 0x80000010 (0x00000013) x0  0x00000000"
        self.assertEqual(spike_diff.normalise_spike([line], TOHOST), ["80000010 00000013"])

    def test_cut_after_tohost(self):
        norm = spike_diff.normalise_spike(SPIKE_LOG, TOHOST)
        self.assertEqual(norm[-1], "80000508 023f2e23 mem 80000540 00000001")
        self.assertNotIn("8000050c 0000006f", norm)

    def test_other_stderr_lines_ignored(self):
        lines = ["warning: something Spike says", "core   0: 3 0x80000000 (0x00200193) x3  0x00000002"]
        self.assertEqual(spike_diff.normalise_spike(lines, TOHOST), ["80000000 00200193 x3=00000002"])

    def test_unknown_commit_field_is_an_error(self):
        line = "core   0: 3 0x80000000 (0x30001073) c768_mstatus 0x00000000"
        with self.assertRaises(ValueError):
            spike_diff.normalise_spike([line], TOHOST)


class NormaliseCore(unittest.TestCase):
    def test_normalise_core_forms(self):
        lines = [
            "0 80000000 00200193 x3=00000002",
            "4 80000010 00010703 x14=ffffffff mem r 80000310 000000ff",
            "6 80000018 00110023 mem w 80000510 000000aa",
            "5 80000014 4c771663",
        ]
        self.assertEqual(
            spike_diff.normalise_core(lines),
            [
                "80000000 00200193 x3=00000002",
                "80000010 00010703 x14=ffffffff mem 80000310",
                "80000018 00110023 mem 80000510 000000aa",
                "80000014 4c771663",
            ],
        )

    def test_malformed_core_line_is_an_error(self):
        with self.assertRaises(ValueError):
            spike_diff.normalise_core(["0 80000000 00200193 x3=2"])


class Compare(unittest.TestCase):
    def setUp(self):
        self.spike = spike_diff.normalise_spike(SPIKE_LOG, TOHOST)
        self.core = spike_diff.normalise_core(CORE_TRACE)

    def test_fixture_equal(self):
        self.assertEqual(len(self.spike), 33)
        self.assertEqual(self.spike, self.core)
        self.assertIsNone(spike_diff.first_mismatch(self.spike, self.core))

    def test_first_mismatch_named(self):
        # Instruction 10 of the excerpt: "10 80000028 00200393 x7=00000002".
        bad = list(CORE_TRACE)
        self.assertEqual(bad[10], "10 80000028 00200393 x7=00000002")
        bad[10] = "10 80000028 00200393 x7=00000003"
        core = spike_diff.normalise_core(bad)
        self.assertEqual(spike_diff.first_mismatch(self.spike, core), 10)
        out = io.StringIO()
        with redirect_stdout(out):
            spike_diff.report(self.spike, core, 10, context=3)
        text = out.getvalue()
        self.assertTrue(text.startswith("MISMATCH at instruction 10\n"))
        self.assertIn("  > 10 80000028 00200393 x7=00000002", text)
        self.assertIn("  > 10 80000028 00200393 x7=00000003", text)
        self.assertIn("     7 ", text)  # context before, index right-aligned
        self.assertNotIn(" 6 ", text)

    def test_truncated_core_trace(self):
        core = self.core[:20]
        self.assertEqual(spike_diff.first_mismatch(self.spike, core), 20)
        out = io.StringIO()
        with redirect_stdout(out):
            spike_diff.report(self.spike, core, 20, context=2)
        self.assertRegex(out.getvalue(), re.compile(r"^core:\n(.*\n)*  > 20 \(end of log\)$", re.M))

    def test_extra_core_lines(self):
        core = self.core + ["8000050c 0000006f"]
        self.assertEqual(spike_diff.first_mismatch(self.spike, core), len(self.spike))

    def test_empty_logs_are_not_clean_against_content(self):
        self.assertEqual(spike_diff.first_mismatch(self.spike, []), 0)
        self.assertEqual(spike_diff.first_mismatch([], self.core), 0)


class Masks(unittest.TestCase):
    def test_mask_applied_to_both_sides(self):
        masks = [(re.compile(r"^(80000004 00000593) x11=[0-9a-f]{8}$"), r"\1 x11=MASKED", "example")]
        lines = ["80000000 00200193 x3=00000002", "80000004 00000593 x11=12345678"]
        self.assertEqual(
            spike_diff.apply_masks(lines, masks),
            ["80000000 00200193 x3=00000002", "80000004 00000593 x11=MASKED"],
        )

    def test_phase_1b_has_no_masks(self):
        self.assertEqual(spike_diff.MASKS, [])


if __name__ == "__main__":
    unittest.main()
