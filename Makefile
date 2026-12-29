# The pinned tools (tools/install/bin, .venv/bin, node_modules/.bin) are put on
# PATH for every recipe and $(shell) call, as tools/env.sh does for a shell, so
# that make works in a shell that has not sourced it. Exporting PATH is not
# enough: GNU make 3.81 (macOS) looks up the command of a simple recipe line on
# its own PATH and does not pass exported variables to $(shell). So every
# command runs through env, which sets PATH, and /bin/sh. SHELL_PATH keeps the
# PATH of the calling shell, for the note of make doctor.
SHELL_PATH  := $(PATH)
export PATH := $(CURDIR)/tools/install/bin:$(CURDIR)/.venv/bin:$(CURDIR)/node_modules/.bin:$(PATH)
SHELL       := /usr/bin/env PATH=$(PATH) /bin/sh

.DEFAULT_GOAL := help
.PHONY: help setup doctor docs docs-check lint test-ip test-py sw sim-build run pipeview test-smoke test-hazard test-isa test-trace-eq test-pipe-numbering diff test-diff ci ci-profile

help:
	@printf '%s\n' \
	  'sparecore make targets. They put the pinned tools on PATH themselves; to run a tool by hand,' \
	  'run '\''source tools/env.sh'\'' first.' \
	  '' \
	  'Setup' \
	  '  setup                    install the pinned tools (tools/versions.env)' \
	  '  doctor                   check the installed tools against tools/versions.env' \
	  '' \
	  'Docs' \
	  '  docs                     render the WaveDrom figures to SVG' \
	  '  docs-check               check links and heading anchors in docs/ and README.md' \
	  '' \
	  'Lint and unit tests' \
	  '  lint                     Verilator -Wall and verible over hw/' \
	  '  test-ip                  every block'\''s unit testbench (SEED=<n>)' \
	  '  test-py                  unit tests of the Python tools in py/tests' \
	  '' \
	  'Programs' \
	  '  sw                       build every test program into build/sw/' \
	  '  sim-build                build the program testbench into build/sim/<profile>/' \
	  '  run TEST=<name>          one program, retire trace on' \
	  '  test-smoke               the smoke programs' \
	  '  test-hazard              the hazard programs, with cycle counts' \
	  '  test-isa                 riscv-tests rv32ui' \
	  '' \
	  'Pipeline checks (CFG=stall or fwd)' \
	  '  test-trace-eq            retire traces equal to those of the simple core' \
	  '  test-pipe-numbering      pipe logs of the hazard programs agree with their traces' \
	  '  pipeview TEST=<name>     one program as an instruction-by-cycle table (CYCLES=<from>:<to>)' \
	  '' \
	  'Comparison with Spike' \
	  '  diff TEST=<name>         one program, its retire trace compared with Spike' \
	  '  test-diff                rv32ui and the hazard programs that do not halt' \
	  '' \
	  'CI' \
	  '  ci                       what CI runs after doctor, lint and test-ip' \
	  '  ci-profile CFG=<p>       the program tests CI runs for one profile' \
	  '' \
	  'Variables' \
	  '  CFG=simple|stall|fwd     build profile (default fwd)' \
	  '  MEM_LAT=fixed|random     memory-latency model (default fixed)' \
	  '  SEEDS=<n>                run each program with seeds 1 to n (default 1)' \
	  '  TEST=<name>              a program; <suite>/<name> when the name is in several suites' \
	  '  SEED=<n>                 memory-model seed of the unit testbenches (default 1)' \
	  '' \
	  'CFG, MEM_LAT and SEEDS apply to every target that runs programs. The profiles share' \
	  'build/sw/: never run make commands of different profiles at the same time.'

setup:
	@case "$$(uname -s)" in \
	  Darwin) tools/setup-macos.sh ;; \
	  Linux)  tools/setup-ubuntu.sh ;; \
	  *) echo "unsupported OS"; exit 1 ;; \
	esac

doctor:
	@CALLER_PATH='$(SHELL_PATH)' tools/doctor.sh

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
ifneq ($(filter run pipeview diff,$(MAKECMDGOALS)),)
ifeq ($(TEST),)
$(error usage: make $(filter run pipeview diff,$(MAKECMDGOALS)) TEST=<name> or TEST=<suite>/<name>)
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

# Spike comparison (docs/arch/background/spike-diff.md): the retire trace of a
# run compared line by line with Spike's commit log of the same ELF
# (py/spike_diff.py). DIFF_ELF lists the programs test-diff compares: rv32ui and
# the hazard programs that do not halt, where Spike would take a trap instead
# of halting; plan 1c adds its kernels.
DIFF_ELF := $(TRACE_EQ_ELF)

# The comparison needs the pinned Spike: the one in tools/install/bin (first on
# the PATH of every recipe), built from SPIKE_COMMIT (tools/versions.env, or
# VERSIONS_FILE as for doctor.sh).
.PHONY: spike-present
spike-present:
	@. "$${VERSIONS_FILE:-tools/versions.env}"; \
	if [ "$$(command -v spike)" != "$(CURDIR)/tools/install/bin/spike" ]; then \
	  echo "spike is not installed in tools/install/bin: run make setup"; exit 1; \
	fi; \
	if [ "$$(cat tools/install/share/spike.commit 2>/dev/null)" != "$$SPIKE_COMMIT" ]; then \
	  echo "spike is not built from SPIKE_COMMIT $$SPIKE_COMMIT: run make setup"; exit 1; \
	fi

# DIFF_RUNS(elfs,dir,full): compare each ELF's traces under dir, for seeds
# 1..SEEDS (named as py/run_tests.py names them), with Spike. full=1 prints
# every report whole, under a line '== <suite>/<run>'; otherwise one line per run, and the report of a run that
# does not compare clean goes to <trace>.diff. Fails if any run is not clean.
define DIFF_RUNS
n=0; bad=0; \
for elf in $(1); do \
  suite=$$(basename $$(dirname $$elf)); name=$$(basename $$elf .elf); \
  for s in $$(seq 1 $(SEEDS)); do \
    tag=$$name; if [ $(SEEDS) -gt 1 ]; then tag=$$name.s$$s; fi; \
    trace=$(2)/$$suite/$$tag.trace; n=$$((n+1)); \
    out=$$(python3 py/spike_diff.py --elf $$elf --trace $$trace 2>&1); rc=$$?; \
    if [ $$rc -ne 0 ]; then bad=$$((bad+1)); fi; \
    if [ "$(3)" = 1 ]; then printf '== %s\n%s\n' "$$suite/$$tag" "$$out"; \
    else \
      printf '%-36s %s\n' "$$suite/$$tag" "$$(printf '%s\n' "$$out" | head -1)"; \
      if [ $$rc -ne 0 ]; then printf '%s\n' "$$out" > $$trace.diff; fi; \
    fi; \
  done; \
done; \
echo "$$((n - bad))/$$n runs clean against Spike"; \
[ $$bad -eq 0 ]
endef

# One program, as make run runs it, then compared with Spike. A run whose result
# line is not the expected one is still compared, and the target then fails.
# A program that is expected to end otherwise than with TEST PASS (the smoke and
# hazard expectation files) is refused before anything is built: Spike takes a
# trap or never ends there.
ifneq ($(filter diff,$(MAKECMDGOALS)),)
DIFF_NOT_PASS := $(shell sed 's/\#.*//' sw/smoke/expected.txt sw/hazard/expected.txt | \
  awk '$$1 == "$(notdir $(TEST))" && $$0 !~ /TEST PASS *$$/ { $$1 = ""; print }')
ifneq ($(strip $(DIFF_NOT_PASS)),)
$(error make diff: $(TEST) is expected to end with '$(strip $(DIFF_NOT_PASS))', not TEST PASS, so it is not compared with Spike (docs/arch/background/spike-diff.md section 7))
endif
endif

diff: spike-present sim-build sw
	@rc=0; \
	$(RUNNER) $(EXPECT) --single --elf '$(RUN_ELF)' --trace-dir build/trace/$(CFG_CHECKED) || rc=$$?; \
	if [ $$rc -gt 1 ]; then exit $$rc; fi; \
	$(call DIFF_RUNS,$(RUN_ELF),build/trace/$(CFG_CHECKED),1) && exit $$rc

# Every program of DIFF_ELF; each must print TEST PASS. Every call writes into a directory of its own,
# build/diff/<profile>-<mem_lat>-<date>-<time>/, so that no trace of an earlier
# run can take part; mkdir fails if it exists. A run without a trace fails.
test-diff: spike-present riscv-tests-present sim-build sw-isa sw-hazard
	@mkdir -p build/diff
	@dir=build/diff/$(CFG_CHECKED)-$(MEM_LAT)-$$(date +%Y%m%d-%H%M%S); mkdir $$dir || exit 1; rc=0; \
	$(RUNNER) $(addprefix --elf ,$(DIFF_ELF)) --trace-dir $$dir \
	  > $$dir/run.log 2>&1 || rc=$$?; \
	if [ $$rc -gt 1 ]; then cat $$dir/run.log; exit $$rc; fi; \
	if [ $$rc -ne 0 ]; then cat $$dir/run.log; else grep 'runs as expected' $$dir/run.log; fi; \
	echo "== Spike comparison, CFG=$(CFG_CHECKED), MEM_LAT=$(MEM_LAT), SEEDS=$(SEEDS), traces in $$dir"; \
	$(call DIFF_RUNS,$(DIFF_ELF),$$dir,0) && exit $$rc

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
# share build/sw/. Seeds: 3 for smoke, rv32ui, trace equality and the Spike
# comparison, 10 for the hazard programs (fwd_held needs them to reach all its
# cases, see the header of sw/hazard/fwd_held.S).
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
	$(if $(filter simple,$(CFG_CHECKED)),,$(MAKE) --no-print-directory test-diff MEM_LAT=fixed SEEDS=1)
	$(if $(filter simple,$(CFG_CHECKED)),,$(MAKE) --no-print-directory test-diff MEM_LAT=random SEEDS=3)

ci:
	$(MAKE) --no-print-directory docs-check
	$(MAKE) --no-print-directory test-py
	tools/tests/spike_diff_negative.sh
	@set -e; for cfg in $(CI_CFGS); do \
	  $(MAKE) --no-print-directory ci-profile CFG=$$cfg; \
	done
