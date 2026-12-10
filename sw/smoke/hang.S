# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Smoke program: jumps to itself forever and never writes tohost.
# Expected: TEST FAIL timeout.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  j .

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
