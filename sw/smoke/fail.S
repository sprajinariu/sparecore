# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Smoke program: test case 3 fails. Expected: TEST FAIL test 3
# (the program writes (3 << 1) | 1 = 7 to tohost).

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li TESTNUM, 3
  j fail

pass:
  RVTEST_PASS

fail:
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
