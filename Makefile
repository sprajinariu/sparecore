.DEFAULT_GOAL := help
.PHONY: help setup doctor docs docs-check lint test-ip test-py sw sim-build run pipeview test-smoke test-hazard test-isa test-trace-eq test-pipe-numbering ci ci-profile

help:
	@echo "Targets: setup (install pinned tools), doctor (check tool versions), docs (render doc figures), docs-check (check links between docs), lint (Verilator + verible), test-ip (per-block unit testbenches)"
	@echo "         sw (build all test programs), sim-build (program testbench), run TEST=<name> (one program, trace on), test-smoke (smoke programs), test-hazard (hazard programs, with cycle counts)"
	@echo "         test-isa (riscv-tests rv32ui), test-trace-eq (retire traces of CFG equal those of the simple core; CFG=stall or fwd)"
	@echo "         test-pipe-numbering (the pipe log of the hazard programs agrees with their retire traces; CFG=stall or fwd)"
	@echo "         pipeview TEST=<name> [CYCLES=<from>:<to>] (one program as a pipeline table, instruction by cycle; CFG=stall or fwd)"
	@echo "         test-py (unit tests of the Python tools in py/tests)"
	@echo "         ci (what CI runs after lint and test-ip: docs-check, test-py and ci-profile for every profile), ci-profile CFG=<p> (the test runs of one profile)"
	@echo "         MEM_LAT=fixed|random, SEEDS=<n> apply to run, pipeview, test-smoke, test-hazard, test-isa and test-trace-eq"
	@echo "         CFG=simple|stall|fwd selects the build profile of the same targets and of sim-build (default fwd)"
	@echo "         The profiles share build/sw/ (programs, logs): never run two make commands of different profiles at the same time"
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

# Unit tests of the Python tools, on hand-written input (no simulator).
test-py:
	python3 -m unittest discover -s py/tests -p 'test_*.py'

# Check every relative link and heading anchor in the docs.
docs-check:
	@python3 tools/check_doc_links.py

# Lint: Verilator -Wall over the packages, OBI interface and shared RTL (not the
# testbenches), then verible over every SystemVerilog file under hw/. The cores
# and the fetch unit are linted through a top that drives their OBI interfaces
# from plain ports.
LINT_PKG := hw/pkg/rv32i_pkg.sv hw/pkg/sparecore_pkg.sv hw/pkg/sparecore_cfg_pkg.sv
LINT_MODS := rv_alu rv_branch_cmp rv_regfile rv_decoder rv_lsu_align
LINT_COMMON := sparecore_execute sparecore_retire_report
LINT_SHARED := $(LINT_MODS:%=hw/ip/rv_common/rtl/%.sv) $(LINT_COMMON:%=hw/ip/core_common/rtl/%.sv)

lint:
	verilator --lint-only -Wall -Wno-UNUSED $(LINT_PKG) hw/ip/obi/rtl/obi_if.sv
	@set -e; for m in $(LINT_MODS); do \
	  echo "verilator lint $$m"; \
	  verilator --lint-only -Wall -Wno-UNUSED --top-module $$m $(LINT_PKG) hw/ip/rv_common/rtl/$$m.sv; \
	done
	@set -e; for m in $(LINT_COMMON); do \
	  echo "verilator lint $$m"; \
	  verilator --lint-only -Wall -Wno-UNUSED --top-module $$m $(LINT_PKG) $(LINT_SHARED); \
	done
	@echo "verilator lint sparecore_core_simple"
	@verilator --lint-only -Wall -Wno-UNUSED --top-module sparecore_core_simple_lint_top $(LINT_PKG) \
	  hw/ip/obi/rtl/obi_if.sv $(LINT_SHARED) \
	  hw/ip/core_simple/rtl/sparecore_core_simple.sv hw/ip/core_simple/lint/sparecore_core_simple_lint_top.sv
	@echo "verilator lint sparecore_fetch"
	@verilator --lint-only -Wall -Wno-UNUSED --top-module sparecore_fetch_lint_top $(LINT_PKG) \
	  hw/ip/obi/rtl/obi_if.sv hw/ip/core_pipeline/rtl/sparecore_fetch.sv \
	  hw/ip/core_pipeline/lint/sparecore_fetch_lint_top.sv
	@echo "verilator lint sparecore_hazard"
	@verilator --lint-only -Wall -Wno-UNUSED --top-module sparecore_hazard $(LINT_PKG) \
	  hw/ip/core_pipeline/rtl/sparecore_pipe_pkg.sv \
	  hw/ip/core_pipeline/rtl/sparecore_hazard.sv
	@echo "verilator lint sparecore_hazard (FORWARDING=0)"
	@verilator --lint-only -Wall -Wno-UNUSED -GFORWARDING=0 --top-module sparecore_hazard $(LINT_PKG) \
	  hw/ip/core_pipeline/rtl/sparecore_pipe_pkg.sv \
	  hw/ip/core_pipeline/rtl/sparecore_hazard.sv
	@set -e; for f in 0 1; do \
	  echo "verilator lint sparecore_core_pipeline (FORWARDING=$$f)"; \
	  verilator --lint-only -Wall -Wno-UNUSED -GFORWARDING=$$f --top-module sparecore_core_pipeline_lint_top $(LINT_PKG) \
	    hw/ip/obi/rtl/obi_if.sv $(LINT_SHARED) \
	    $(addprefix hw/ip/core_pipeline/rtl/sparecore_,pipe_pkg.sv hazard.sv fetch.sv core_pipeline.sv) \
	    hw/ip/core_pipeline/lint/sparecore_core_pipeline_lint_top.sv; \
	done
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

# Build profile (docs/arch/core-pipeline.md section 6). The rules use
# CFG_CHECKED, which is expanded when a recipe needs it: an unknown name stops
# every target that uses the profile, and no other.
CFG         ?= fwd
CFG_NAMES   := simple stall fwd
CFG_CHECKED  = $(if $(filter 1,$(words $(CFG))),$(or $(filter $(CFG_NAMES),$(CFG)),$(error unknown CFG '$(CFG)': use simple, stall or fwd)),$(error CFG must be a single name, got '$(CFG)': use simple, stall or fwd))

# Program testbench (dv/sv/tb_top.sv): one Verilator binary per profile that
# py/run_tests.py runs once per program with plusargs. FuseSoC builds it in
# SIM_DIR (--work-root), so the path does not depend on the .core version.
SIM_DIR  = build/sim/$(CFG_CHECKED)
SIM_BIN  = $(SIM_DIR)/Vtb_top
MEM_LAT ?= fixed
SEEDS   ?= 1
RUNNER   = python3 py/run_tests.py --sim $(SIM_BIN) --cfg $(CFG_CHECKED) --mem-lat $(MEM_LAT) --seeds $(SEEDS)
# Expectation files of every suite; a program not listed must print TEST PASS.
EXPECT  := --expect sw/smoke/expected.txt --expect sw/hazard/expected.txt

sim-build:
	@mkdir -p build
	fusesoc run --work-root $(SIM_DIR) --target sim --build sparecore:dv:dv --CFG_NAME=$(CFG_CHECKED)

# One program, by name (e.g. TEST=fail) or by suite and name when the name is
# in several suites (e.g. TEST=rv32ui/add), with the retire trace in
# build/trace/<profile>/<suite>/<name>.trace.
ifneq ($(filter run pipeview,$(MAKECMDGOALS)),)
ifeq ($(TEST),)
$(error usage: make $(filter run pipeview,$(MAKECMDGOALS)) TEST=<name> or TEST=<suite>/<name>)
endif
endif
# Targets that need a pipeline core refuse CFG=simple before anything is built.
ifneq ($(filter pipeview test-trace-eq test-pipe-numbering,$(MAKECMDGOALS)),)
ifeq ($(strip $(CFG)),simple)
$(error $(filter pipeview test-trace-eq test-pipe-numbering,$(MAKECMDGOALS)) needs a pipeline core: use CFG=stall or CFG=fwd (the profile simple has no stages))
endif
endif
RUN_ELF := build/sw/$(if $(findstring /,$(TEST)),$(TEST),*/$(TEST)).elf

run: sim-build sw
	$(RUNNER) $(EXPECT) --single --elf '$(RUN_ELF)' --trace-dir build/trace/$(CFG_CHECKED)

# One program as a pipeline table, instruction by cycle (py/pipeview.py), in
# build/pipeview/<profile>/<suite>/<name>.md. CYCLES=<from>:<to> selects cycles.
PIPE_DIR = build/pipeview/$(CFG_CHECKED)

# CYCLES is checked before anything is built. The table is also written when the
# program does not give the expected result (exit status 1 of the runner, which
# is then the exit status of the target); other errors of the runner stop the
# target, because there is no pipe log then.
SQ := '
ifneq ($(filter pipeview,$(MAKECMDGOALS)),)
ifneq ($(CYCLES),)
PIPE_CYCLES_ERR := $(shell python3 py/pipeview.py --check-cycles '$(subst $(SQ),$(SQ)\$(SQ)$(SQ),$(CYCLES))' 2>&1)
ifneq ($(PIPE_CYCLES_ERR),)
$(error $(PIPE_CYCLES_ERR))
endif
endif
endif

pipeview: sim-build sw
	@rc=0; \
	$(RUNNER) $(EXPECT) --single --elf '$(RUN_ELF)' --pipe-dir $(PIPE_DIR) || rc=$$?; \
	if [ $$rc -gt 1 ]; then exit $$rc; fi; \
	python3 py/pipeview.py --elf '$(RUN_ELF)' --pipe-dir $(PIPE_DIR) --cfg $(CFG_CHECKED) \
	  --mem-lat $(MEM_LAT) --seeds $(SEEDS) $(if $(CYCLES),--cycles '$(CYCLES)') || exit 1; \
	exit $$rc

test-smoke: sim-build sw-smoke
	$(RUNNER) --expect sw/smoke/expected.txt --elf 'build/sw/smoke/*.elf'

# riscv-tests rv32ui from the submodule third_party/riscv-tests (make setup
# checks it out). Every built test must print TEST PASS.
.PHONY: riscv-tests-present
riscv-tests-present:
	@test -f $(RV32UI_DIR)/add.S || { echo "$(RISCV_TESTS) is not checked out: run make setup (or git submodule update --init $(RISCV_TESTS))"; exit 1; }

# Hazard programs (docs/arch/core-pipeline.md section 5.6): result line at every
# latency, and at MEM_LAT=fixed also the cycle count of sw/hazard/cycles.txt.
test-hazard: sim-build sw-hazard
	$(RUNNER) --expect sw/hazard/expected.txt --cycles sw/hazard/cycles.txt --elf 'build/sw/hazard/*.elf'

test-isa: riscv-tests-present sim-build sw-isa
	$(RUNNER) $(addprefix --elf ,$(RV32UI_ELF))

# Trace equality: rv32ui and the hazard programs give the same retire trace on
# the pipeline profile CFG as on the simple core. Programs that halt are left
# out: sw/hazard/expected.txt lists them with the result 'TEST FAIL trap ...'.
HAZARD_HALT  := $(shell sed 's/\#.*//' sw/hazard/expected.txt | awk '/ TEST FAIL trap / {print $$1}')
TRACE_EQ_ELF := $(RV32UI_ELF) $(filter-out $(HAZARD_HALT:%=$(SW_BUILD)/hazard/%.elf),$(HAZARD_ELF))

# Every call writes into a directory of its own, build/trace-eq/<date>-<time>/, so
# that traces of earlier runs cannot take part; mkdir fails if it exists. The
# profiles run one after the other, because both write to build/sw/.
test-trace-eq: riscv-tests-present sw-hazard sw-isa
	@mkdir -p build/trace-eq
	@set -e; dir=build/trace-eq/$$(date +%Y%m%d-%H%M%S); mkdir $$dir; \
	$(MAKE) --no-print-directory trace-eq-run CFG=simple TRACE_EQ_DIR=$$dir; \
	$(MAKE) --no-print-directory trace-eq-run CFG=$(CFG_CHECKED) TRACE_EQ_DIR=$$dir; \
	$(MAKE) --no-print-directory trace-eq-compare CFG=$(CFG_CHECKED) TRACE_EQ_DIR=$$dir

# Steps of test-trace-eq. The comparison first checks that every run has left a
# trace, because diff finds no difference between two empty directories.
.PHONY: trace-eq-run trace-eq-compare
trace-eq-run: sim-build
	$(RUNNER) $(addprefix --elf ,$(TRACE_EQ_ELF)) --trace-dir $(TRACE_EQ_DIR)/$(CFG_CHECKED)

trace-eq-compare:
	@want=$$(($(words $(TRACE_EQ_ELF)) * $(SEEDS))); \
	for p in simple $(CFG_CHECKED); do \
	  got=$$(find $(TRACE_EQ_DIR)/$$p -name '*.trace' -size +0 | wc -l); \
	  if [ $$want -eq 0 ] || [ $$got -ne $$want ]; then \
	    echo "trace-eq: $$((got)) traces with content in $(TRACE_EQ_DIR)/$$p, expected $$want"; exit 1; \
	  fi; \
	done; \
	if ! diff -r $(TRACE_EQ_DIR)/simple $(TRACE_EQ_DIR)/$(CFG_CHECKED) > $(TRACE_EQ_DIR)/differences.txt; then \
	  head -n 20 $(TRACE_EQ_DIR)/differences.txt; \
	  echo "trace-eq: the traces differ, see $(TRACE_EQ_DIR)/differences.txt"; exit 1; \
	fi; \
	echo "trace-eq: $$want traces of $(CFG_CHECKED) equal those of simple, in $(TRACE_EQ_DIR)"

# The pipe log (+PIPE) numbers the instructions in IF in the testbench. Runs
# every hazard program at fixed latency and with 3 random seeds, then compares
# each pipe log with the retire trace of its run (py/check_pipe.py). Every call
# writes into a directory of its own, build/pipe-check/<date>-<time>/.
PIPE_CHECK_ELF := build/sw/hazard/*.elf

test-pipe-numbering: sim-build sw-hazard
	@mkdir -p build/pipe-check
	@set -e; dir=build/pipe-check/$$(date +%Y%m%d-%H%M%S); mkdir $$dir; \
	for lat in fixed random; do \
	  seeds=1; if [ $$lat = random ]; then seeds=3; fi; \
	  echo "== pipe numbering, CFG=$(CFG_CHECKED), MEM_LAT=$$lat, SEEDS=$$seeds"; \
	  python3 py/run_tests.py --sim $(SIM_BIN) --cfg $(CFG_CHECKED) --mem-lat $$lat --seeds $$seeds \
	    --expect sw/hazard/expected.txt --elf '$(PIPE_CHECK_ELF)' \
	    --trace-dir $$dir/$$lat --pipe-dir $$dir/$$lat > $$dir/$$lat.out || { cat $$dir/$$lat.out; exit 1; }; \
	  grep 'runs as expected' $$dir/$$lat.out; \
	  python3 py/check_pipe.py --elf '$(PIPE_CHECK_ELF)' --seeds $$seeds \
	    --trace-dir $$dir/$$lat --pipe-dir $$dir/$$lat; \
	done

# CI: the commands of .github/workflows/ci.yml after doctor, lint and test-ip,
# and the same that a full local run uses. A profile is tested with the program
# testbench of its own build; the profiles run one after the other because they
# share build/sw/. Seeds: 3 for smoke, rv32ui and trace equality, 10 for the
# hazard programs (fwd_held needs them to reach all its cases, see the header of
# sw/hazard/fwd_held.S).
CI_CFGS := simple stall fwd

ci-profile:
	@echo "== ci-profile CFG=$(CFG_CHECKED)"
	$(MAKE) --no-print-directory test-smoke MEM_LAT=fixed SEEDS=1
	$(MAKE) --no-print-directory test-smoke MEM_LAT=random SEEDS=3
	$(MAKE) --no-print-directory test-hazard MEM_LAT=fixed SEEDS=1
	$(MAKE) --no-print-directory test-isa MEM_LAT=fixed SEEDS=1
	$(MAKE) --no-print-directory test-isa MEM_LAT=random SEEDS=3
	$(MAKE) --no-print-directory test-hazard MEM_LAT=random SEEDS=10
	$(if $(filter simple,$(CFG_CHECKED)),,$(MAKE) --no-print-directory test-trace-eq MEM_LAT=fixed SEEDS=1)
	$(if $(filter simple,$(CFG_CHECKED)),,$(MAKE) --no-print-directory test-trace-eq MEM_LAT=random SEEDS=3)
	$(if $(filter simple,$(CFG_CHECKED)),,$(MAKE) --no-print-directory test-pipe-numbering)

ci:
	$(MAKE) --no-print-directory docs-check
	$(MAKE) --no-print-directory test-py
	@set -e; for cfg in $(CI_CFGS); do \
	  $(MAKE) --no-print-directory ci-profile CFG=$$cfg; \
	done
