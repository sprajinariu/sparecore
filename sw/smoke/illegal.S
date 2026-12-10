# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Smoke program: executes the all-zero word, which is not a valid instruction,
# so the core stops. Expected: TEST FAIL trap. If the core executed the word
# anyway, the program would report TEST FAIL test 1.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .word 0

  li TESTNUM, 1
  RVTEST_FAIL

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
