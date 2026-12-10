# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Smoke program: loads a word from 0x80000002, an address that is not a
# multiple of 4, so the core stops. Expected: TEST FAIL trap. If the core
# executed the load anyway, the program would report TEST FAIL test 1.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li t0, 0x80000002
  lw t1, 0(t0)

  li TESTNUM, 1
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
