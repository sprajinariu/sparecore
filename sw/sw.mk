# Copyright 2026 Sebastian Prajinariu
# Licensed under the Apache License, Version 2.0, see LICENSE for details.
# SPDX-License-Identifier: Apache-2.0

# Build of the test programs: step 1, build, of docs/arch/background/test-flow.md
# section 4. Included from the top-level Makefile; paths are relative to the
# repository root. Every program is assembled with the test environment
# sw/env/riscv_test.h and linked with sw/env/link.ld into an ELF under
# build/sw/, mirroring its path under sw/.

RISCV_PREFIX ?= riscv-none-elf-
SW_CC        := $(RISCV_PREFIX)gcc
SW_BUILD     := build/sw
SW_ENV       := sw/env/riscv_test.h sw/env/link.ld
SW_CFLAGS    := -march=rv32i -mabi=ilp32 -static -mcmodel=medany \
                -nostdlib -nostartfiles -Wl,--no-warn-rwx-segments \
                -T sw/env/link.ld -I sw/env

# Recipe shared by every program rule: $< is the source, $@ the ELF.
# SW_EXTRA_CFLAGS lets a rule add include paths (e.g. for test_macros.h).
define sw_build_elf
@mkdir -p $(@D)
@echo "[build] $< -> $@"
@$(SW_CC) $(SW_CFLAGS) $(SW_EXTRA_CFLAGS) -o $@ $<
endef

# Smoke programs: sw/smoke/<name>.S -> build/sw/smoke/<name>.elf
SMOKE_SRC := $(wildcard sw/smoke/*.S)
SMOKE_ELF := $(patsubst sw/%.S,$(SW_BUILD)/%.elf,$(SMOKE_SRC))

$(SW_BUILD)/smoke/%.elf: sw/smoke/%.S $(SW_ENV)
	$(sw_build_elf)

# Hazard programs: sw/hazard/<name>.S -> build/sw/hazard/<name>.elf
HAZARD_SRC := $(wildcard sw/hazard/*.S)
HAZARD_ELF := $(patsubst sw/%.S,$(SW_BUILD)/%.elf,$(HAZARD_SRC))

$(SW_BUILD)/hazard/%.elf: sw/hazard/%.S $(SW_ENV)
	$(sw_build_elf)

# riscv-tests rv32ui (docs/arch/background/test-flow.md section 2.3), from the submodule
# third_party/riscv-tests, unmodified:
#   third_party/riscv-tests/isa/rv32ui/<name>.S -> build/sw/rv32ui/<name>.elf
# Each rv32ui/<name>.S is a wrapper that includes ../rv64ui/<name>.S, the test
# cases. Their riscv_test.h is ours (sw/env, first on the include path); their
# test_macros.h is upstream's. Tests listed in sw/isa/exclusions.txt (first
# word of each non-comment line) are not built.
RISCV_TESTS     := third_party/riscv-tests
RV32UI_DIR      := $(RISCV_TESTS)/isa/rv32ui
ISA_EXCLUSIONS  := sw/isa/exclusions.txt
RV32UI_EXCLUDED := $(shell sed 's/\#.*//' $(ISA_EXCLUSIONS) | awk 'NF {print $$1}')
RV32UI_SRC      := $(filter-out $(addprefix $(RV32UI_DIR)/,$(addsuffix .S,$(RV32UI_EXCLUDED))), \
                     $(wildcard $(RV32UI_DIR)/*.S))
RV32UI_ELF      := $(patsubst $(RV32UI_DIR)/%.S,$(SW_BUILD)/rv32ui/%.elf,$(RV32UI_SRC))

$(SW_BUILD)/rv32ui/%.elf: SW_EXTRA_CFLAGS := -I $(RISCV_TESTS)/isa/macros/scalar
$(SW_BUILD)/rv32ui/%.elf: $(RV32UI_DIR)/%.S $(RISCV_TESTS)/isa/rv64ui/%.S \
                          $(RISCV_TESTS)/isa/macros/scalar/test_macros.h $(SW_ENV)
	$(sw_build_elf)

# Every program; later suites add their ELFs here.
SW_ELF := $(SMOKE_ELF) $(HAZARD_ELF) $(RV32UI_ELF)

.PHONY: sw sw-smoke sw-hazard sw-isa
sw: $(SW_ELF)
sw-smoke: $(SMOKE_ELF)
sw-hazard: $(HAZARD_ELF)
sw-isa: $(RV32UI_ELF)
