# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Smoke program: reports pass at once. Expected: TEST PASS.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  RVTEST_PASS

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
