# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a store directly behind a load that gets an error response.
# The load reads 0x100, outside RAM, so the error is known only when the
# response arrives, after the store could have sent its request. The core must
# stop on the load and the store must never reach the data port.
# Expected: TEST FAIL trap with the address and encoding of the load. This line
# alone does not prove that the store was held back: a pipeline could send the
# store and still report the halt first. The testbench's check for data accesses
# younger than the halting instruction shows a leaked store.
#
# The nops make the registers of both ready: nothing but the halt keeps the
# store from memory.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  la   t1, tohost
  li   t0, 1
  li   t2, 0x100
  nop
  nop

  lw   t3, 0(t2)          # error response: the core stops here
  sw   t0, 0(t1)          # must not happen
1:
  j    1b

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
