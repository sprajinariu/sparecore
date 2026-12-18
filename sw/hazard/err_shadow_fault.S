# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Hazard program: a load that gets an error response, a nop, and an illegal
# instruction. The load reads 0x100, outside RAM, so the error is known only
# when the response arrives. By then the illegal instruction is in EX and
# would stop the core on its own. The core must report the load, which is the
# older instruction, and not the illegal instruction.
# Expected: TEST FAIL trap with the address and encoding of the load.
#
# The nops before the load keep its address register ready, so that the load
# is not held in ID.
#
# Cycles with the fastest memory (MEM_LAT=fixed), counted from 0 at the first
# fetch request. Each instruction is in IF in the cycle of its position in the
# program and moves one stage per cycle. The load is the fourth instruction, so
# it is in IF in cycle 3, in ID in 4, EX in 5 and MEM in 6. Its request is granted
# in cycle 6, the error response arrives in cycle 7, and the load is then in WB.
# The illegal word is the sixth instruction (the nop is the fifth): IF in cycle 5,
# ID in 6, EX in 7. It is in EX in the cycle of the error, which is the case under
# test. With random latencies it can be elsewhere; the result is the same.

#include "riscv_test.h"

RVTEST_RV32U
RVTEST_CODE_BEGIN

  li   t2, 0x100
  nop
  nop

  lw   t3, 0(t2)          # error response: the core must stop here
  nop
  .word 0                 # illegal, in EX when the error arrives: must not be reported
1:
  j    1b

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
RVTEST_DATA_END
