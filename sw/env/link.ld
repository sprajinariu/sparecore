/* Copyright 2026 Sebastian Prajinariu
 * Licensed under the Apache License, Version 2.0, see LICENSE for details.
 * SPDX-License-Identifier: Apache-2.0
 */

/* Linker script for test programs (docs/arch/background/test-flow.md section 2.2).
 * One RAM region at 0x80000000, 1 MiB. .text.init comes first so that _start
 * lands on the reset address; .tohost follows, then code and data. A program
 * that does not fit in RAM fails to link.
 */

OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 1M
}

SECTIONS
{
  .text.init : { *(.text.init) } > RAM
  .tohost    : { *(.tohost) } > RAM
  .text      : { *(.text .text.*) } > RAM
  .data      : { *(.data .data.* .sdata .sdata.* .rodata .rodata.* .srodata .srodata.*) } > RAM
  .bss       : { *(.bss .bss.* .sbss .sbss.* COMMON) } > RAM
  _end = .;
}
