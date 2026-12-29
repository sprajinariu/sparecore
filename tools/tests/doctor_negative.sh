#!/usr/bin/env bash
# doctor.sh must fail and name the tool when an expected version is wrong
# (the Verilator version, the riscv-tests submodule commit, the Spike commit),
# when a tool resolves to a copy outside tools/install/bin, and when Spike
# cannot run a program.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp)"
shadow="$(mktemp -d)"
trap 'rm -rf "$tmp" "$shadow"' EXIT

# expect_fail NAME SED_EXPR: doctor with versions.env edited by SED_EXPR must
# exit non-zero and mention NAME.
expect_fail() {
    local name="$1" expr="$2" out rc
    sed "$expr" "$ROOT/tools/versions.env" > "$tmp"
    out="$(VERSIONS_FILE="$tmp" "$ROOT/tools/doctor.sh" 2>&1)"
    rc=$?
    if [ "$rc" -eq 0 ]; then echo "FAIL: doctor exited 0 with a bad $name"; exit 1; fi
    if ! printf '%s' "$out" | grep -i "$name" | grep -q MISMATCH; then
        echo "FAIL: output has no MISMATCH line for $name"; exit 1
    fi
}

expect_fail verilator 's/^VERILATOR_VERSION=.*/VERILATOR_VERSION=0.000/'
expect_fail riscv-tests 's/^RISCV_TESTS_COMMIT=.*/RISCV_TESTS_COMMIT=0000000000000000000000000000000000000000/'
expect_fail spike 's/^SPIKE_COMMIT=.*/SPIKE_COMMIT=0000000000000000000000000000000000000000/'
# A verilator earlier on PATH than tools/install/bin (here a link to the
# pinned one, so only the path is wrong).
ln -s "$ROOT/tools/install/bin/verilator" "$shadow/verilator"
out="$(PATH="$shadow:$ROOT/tools/install/bin:$PATH" "$ROOT/tools/doctor.sh" 2>&1)"
rc=$?
if [ "$rc" -eq 0 ]; then echo "FAIL: doctor exited 0 with a shadowed verilator"; exit 1; fi
if ! printf '%s' "$out" | grep verilator | grep -q "WRONG PATH"; then
    echo "FAIL: output has no WRONG PATH line for verilator"; exit 1
fi
# A dtc that fails (as a missing one would): Spike cannot start, so the
# functional check must fail.
rm -f "$shadow/verilator"
printf '#!/bin/sh\nexit 1\n' > "$shadow/dtc"
chmod +x "$shadow/dtc"
out="$(PATH="$shadow:$PATH" "$ROOT/tools/doctor.sh" 2>&1)"
rc=$?
if [ "$rc" -eq 0 ]; then echo "FAIL: doctor exited 0 with a failing dtc"; exit 1; fi
if ! printf '%s' "$out" | grep spike-run | grep -q FAILED; then
    echo "FAIL: output has no FAILED line for spike-run"; exit 1
fi
echo "doctor_negative: PASS"
