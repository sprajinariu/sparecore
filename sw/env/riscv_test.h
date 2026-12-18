// Copyright 2026 Sebastian Prajinariu
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Minimal riscv-tests environment for a machine-mode-only core without CSRs
// or exception handling (docs/arch/background/test-flow.md section 2.5).
//
// Same macro names and structure as the standard riscv-tests environment
// env/p/riscv_test.h, so the upstream test cases build unchanged against it
// together with the upstream test_macros.h. Left out: everything that needs
// CSRs or traps (trap vector, mtvec/satp/pmp set-up, mret into the test, ecall
// reporting). The test reports by storing to tohost directly.

#ifndef SPARECORE_RISCV_TEST_H
#define SPARECORE_RISCV_TEST_H

//-----------------------------------------------------------------------
// Begin Macro
//-----------------------------------------------------------------------

// RV32 user-level integer tests. Nothing to set up: the core runs every
// instruction in machine mode.
#define RVTEST_RV32U

// Register holding the number of the current test case.
#define TESTNUM gp

//-----------------------------------------------------------------------
// Code Section Macros
//-----------------------------------------------------------------------

// _start is the first word of .text.init, which link.ld places at the reset
// address 0x80000000. Execution falls straight into the first test case.
#define RVTEST_CODE_BEGIN                                               \
        .section .text.init;                                            \
        .globl _start;                                                  \
_start:

// Never reached: every test ends in RVTEST_PASS or RVTEST_FAIL, which spin.
#define RVTEST_CODE_END                                                 \
        unimp

//-----------------------------------------------------------------------
// Pass/Fail Macros
//-----------------------------------------------------------------------

// Report pass: store 1 to tohost, then wait for the testbench to end the run.
#define RVTEST_PASS                                                     \
        fence;                                                          \
        li TESTNUM, 1;                                                  \
        sw TESTNUM, tohost, t5;                                         \
1:      j 1b

// Report failure of test case TESTNUM: store (TESTNUM << 1) | 1 to tohost,
// then wait. As in riscv-tests, TESTNUM 0 (no case started) loops instead of
// reporting, because 1 would read as a pass.
#define RVTEST_FAIL                                                     \
        fence;                                                          \
1:      beqz TESTNUM, 1b;                                               \
        sll TESTNUM, TESTNUM, 1;                                        \
        or TESTNUM, TESTNUM, 1;                                         \
        sw TESTNUM, tohost, t5;                                         \
2:      j 2b

//-----------------------------------------------------------------------
// Data Section Macros
//-----------------------------------------------------------------------

#ifndef EXTRA_DATA
#define EXTRA_DATA
#endif

// tohost and fromhost live in their own section, each 64-byte aligned
// (riscv-tests and Spike convention). The testbench watches for the store to
// tohost; fromhost is unused but kept so the layout matches riscv-tests.
#define RVTEST_DATA_BEGIN                                               \
        EXTRA_DATA                                                      \
        .pushsection .tohost,"aw",@progbits;                            \
        .align 6; .global tohost; tohost: .dword 0; .size tohost, 8;    \
        .align 6; .global fromhost; fromhost: .dword 0; .size fromhost, 8; \
        .popsection;                                                    \
        .align 4; .global begin_signature; begin_signature:

#define RVTEST_DATA_END                                                 \
        .align 4; .global end_signature; end_signature:

#endif // SPARECORE_RISCV_TEST_H
