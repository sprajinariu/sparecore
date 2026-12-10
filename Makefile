.DEFAULT_GOAL := help
.PHONY: help setup doctor docs lint test-ip sw sim-build run test-smoke test-isa

help:
	@echo "Targets: setup (install pinned tools), doctor (check tool versions), docs (render doc figures), lint (Verilator + verible), test-ip (per-block unit testbenches)"
	@echo "         sw (build all test programs), sim-build (program testbench), run TEST=<name> (one program, trace on), test-smoke (smoke programs)"
	@echo "         test-isa (riscv-tests rv32ui)"
	@echo "         MEM_LAT=fixed|random, SEEDS=<n> apply to run, test-smoke and test-isa"
	@echo "         SEED=<n> is the memory-model seed of the unit testbenches (test-ip); SEEDS=<n> runs each program with seeds 1..n"

setup:
	@case "$$(uname -s)" in \
	  Darwin) tools/setup-macos.sh ;; \
	  Linux)  tools/setup-ubuntu.sh ;; \
	  *) echo "unsupported OS"; exit 1 ;; \
	esac

doctor:
	@tools/doctor.sh

# Render every WaveDrom source in docs/arch/figures/ to an SVG next to it.
FIGURES_JSON := $(wildcard docs/arch/figures/*.json)
FIGURES_SVG  := $(FIGURES_JSON:.json=.svg)

docs: $(FIGURES_SVG)

docs/arch/figures/%.svg: docs/arch/figures/%.json
	wavedrom-cli -i $< -s $@
	python3 tools/svg_bg.py $@

# Lint: Verilator -Wall over the packages, OBI interface and shared RTL (not the
# testbenches), then verible over every SystemVerilog file under hw/. The core
# is linted through a top that drives its OBI interfaces from plain ports.
LINT_PKG := hw/pkg/sparecore_pkg.sv hw/pkg/rv32i_pkg.sv
LINT_MODS := rv_alu rv_branch_cmp rv_regfile rv_decoder rv_lsu_align

lint:
	verilator --lint-only -Wall -Wno-UNUSED $(LINT_PKG) hw/ip/obi/rtl/obi_if.sv
	@set -e; for m in $(LINT_MODS); do \
	  echo "verilator lint $$m"; \
	  verilator --lint-only -Wall -Wno-UNUSED --top-module $$m $(LINT_PKG) hw/ip/rv_common/rtl/$$m.sv; \
	done
	@echo "verilator lint sparecore_core_simple"
	@verilator --lint-only -Wall -Wno-UNUSED --top-module sparecore_core_simple_lint_top $(LINT_PKG) \
	  hw/ip/obi/rtl/obi_if.sv $(addprefix hw/ip/rv_common/rtl/,$(addsuffix .sv,$(LINT_MODS))) \
	  hw/ip/core_simple/rtl/sparecore_core_simple.sv hw/ip/core_simple/lint/sparecore_core_simple_lint_top.sv
	verible-verilog-lint --rules_config=.rules.verible_lint $$(find hw -name '*.sv')

# Run the unit testbench of every IP block: each sim_* target of each IP .core.
# The target list is read from the .core files, so new blocks are picked up.
# SEED=<n> sets the memory-model seed (+MEM_SEED) of the sims that take it.
SEED ?= 1
IP_CORES := $(wildcard hw/ip/*/*.core) $(wildcard dv/dv.core)

test-ip:
	@mkdir -p build
	@set -e; \
	for core in $(IP_CORES); do \
	  vlnv=$$(sed -n 's/^name: *\(.*\):[0-9.]*$$/\1/p' $$core); \
	  for t in $$(sed -n 's/^  \(sim_[A-Za-z0-9_]*\):.*/\1/p' $$core); do \
	    echo "== $$vlnv $$t"; \
	    seed=; grep -q 'MEM_SEED' $$core && seed="--MEM_SEED=$(SEED)"; \
	    fusesoc run --build-root build/fusesoc --target $$t $$vlnv $$seed > build/$$t.log 2>&1 || { cat build/$$t.log; exit 1; }; \
	    grep -q "ALL TESTS PASSED" build/$$t.log || { cat build/$$t.log; exit 1; }; \
	    grep -E "ALL TESTS PASSED" build/$$t.log; \
	  done; \
	done

# Test programs: sw/sw.mk builds every program into build/sw/ (step 1, build).
include sw/sw.mk

# Program testbench (dv/sv/tb_top.sv): one Verilator binary that
# py/run_tests.py runs once per program with plusargs. FuseSoC builds it in
# SIM_DIR (--work-root), so the path does not depend on the .core version.
SIM_DIR := build/sim
SIM_BIN := $(SIM_DIR)/Vtb_top
MEM_LAT ?= fixed
SEEDS   ?= 1
RUNNER  := python3 py/run_tests.py --sim $(SIM_BIN) --mem-lat $(MEM_LAT) --seeds $(SEEDS)
# Expectation files of every suite; a program not listed must print TEST PASS.
EXPECT  := --expect sw/smoke/expected.txt

sim-build:
	@mkdir -p build
	fusesoc run --work-root $(SIM_DIR) --target sim --build sparecore:dv:dv

# One program, by name (e.g. TEST=fail) or by suite and name when the name is
# in several suites (e.g. TEST=rv32ui/add), with the retire trace in
# build/trace/<suite>/<name>.trace.
ifneq ($(filter run,$(MAKECMDGOALS)),)
ifeq ($(TEST),)
$(error usage: make run TEST=<name> or TEST=<suite>/<name>)
endif
endif
RUN_ELF := build/sw/$(if $(findstring /,$(TEST)),$(TEST),*/$(TEST)).elf

run: sim-build sw
	$(RUNNER) $(EXPECT) --single --elf '$(RUN_ELF)' --trace-dir build/trace

test-smoke: sim-build sw-smoke
	$(RUNNER) --expect sw/smoke/expected.txt --elf 'build/sw/smoke/*.elf'

# riscv-tests rv32ui from the submodule third_party/riscv-tests (make setup
# checks it out). Every built test must print TEST PASS.
.PHONY: riscv-tests-present
riscv-tests-present:
	@test -f $(RV32UI_DIR)/add.S || { echo "$(RISCV_TESTS) is not checked out: run make setup (or git submodule update --init $(RISCV_TESTS))"; exit 1; }

test-isa: riscv-tests-present sim-build sw-isa
	$(RUNNER) $(addprefix --elf ,$(RV32UI_ELF))
