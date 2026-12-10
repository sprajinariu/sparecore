# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Smoke program: jumps to 0x100, outside RAM, so the instruction fetch
# response carries err and the core stops. Expected: TEST FAIL trap. If the
# core went on, the program would report TEST FAIL test 1 or run away.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li t0, 0x100
  jalr x0, 0(t0)

  li TESTNUM, 1
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
