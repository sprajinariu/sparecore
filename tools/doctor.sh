#!/usr/bin/env bash
# Checks installed tools against tools/versions.env (or $VERSIONS_FILE).
# One line per tool: ok / MISMATCH expected X got Y / MISSING / WRONG PATH.
# Exit 1 on any problem.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATH_BEFORE_ENV="$PATH"
# shellcheck source=/dev/null
. "$ROOT/tools/env.sh"
# shellcheck source=/dev/null
. "${VERSIONS_FILE:-$ROOT/tools/versions.env}"

FAIL=0

# check NAME EXPECTED GOT   (GOT empty means the tool is missing)
check() {
    local name="$1" want="$2" got="$3"
    if [ -z "$got" ]; then
        printf '%-22s MISSING\n' "$name"; FAIL=1
    elif [ "$got" = "$want" ]; then
        printf '%-22s ok (%s)\n' "$name" "$got"
    else
        printf '%-22s MISMATCH expected %s got %s\n' "$name" "$want" "$got"; FAIL=1
    fi
}

have() { command -v "$1" >/dev/null 2>&1; }

# check_path NAME COMMAND DIR: COMMAND, when found, must be the copy the setup
# installs in DIR, not another copy earlier on PATH (a system install).
check_path() {
    local name="$1" cmd="$2" dir="$3" got
    got="$(command -v "$cmd" 2>/dev/null)" || return 0
    if [ "$got" != "$dir/$cmd" ]; then
        printf '%-22s WRONG PATH %s (expected %s/%s)\n' "$name" "$got" "$dir" "$cmd"; FAIL=1
    fi
}

got=""
have verilator && got="$(verilator --version 2>/dev/null | awk '{print $2}')"
check verilator "$VERILATOR_VERSION" "$got"
check_path verilator verilator "$ROOT/tools/install/bin"

got=""
have verible-verilog-lint && got="$(verible-verilog-lint --version 2>&1 | awk 'NR==1{print $NF}')"
check verible "$VERIBLE_VERSION" "$got"
check_path verible verible-verilog-lint "$ROOT/tools/install/bin"

# gcc -dumpversion has no xPack build number; install-pinned.sh records the
# full xPack version (e.g. 15.2.0-1) in a stamp file next to the compiler.
got=""
if have riscv-none-elf-gcc; then
    got="$(riscv-none-elf-gcc -dumpversion 2>/dev/null)"
    stamp="$ROOT/tools/install/xpack-riscv-none-elf-gcc/.xpack-version"
    xpack=""
    [ -f "$stamp" ] && xpack="$(cat "$stamp")"
    if [ "${xpack%-*}" = "$got" ]; then got="$xpack"; else got="$got (no matching xPack stamp)"; fi
fi
check riscv-none-elf-gcc "$XPACK_GCC_VERSION" "$got"
check_path riscv-none-elf-gcc riscv-none-elf-gcc "$ROOT/tools/install/bin"

# Spike has no version string that names its commit; install-pinned.sh records
# the commit it built in a stamp file, which is compared here.
got=""
if have spike; then
    stamp="$ROOT/tools/install/share/spike.commit"
    if [ -f "$stamp" ]; then got="$(cat "$stamp")"; else got="unknown (no stamp file $stamp)"; fi
fi
check spike "$SPIKE_COMMIT" "$got"
check_path spike spike "$ROOT/tools/install/bin"

# Python: floor check using the venv interpreter.
if [ -x "$ROOT/.venv/bin/python" ]; then
    got="$("$ROOT/.venv/bin/python" -c 'import sys;print("%d.%d"%sys.version_info[:2])')"
    if "$ROOT/.venv/bin/python" -c "import sys;sys.exit(0 if sys.version_info[:2]>=tuple(map(int,'$PYTHON_MIN'.split('.'))) else 1)"; then
        printf '%-22s ok (%s >= %s)\n' python "$got" "$PYTHON_MIN"
    else
        printf '%-22s MISMATCH expected >=%s got %s\n' python "$PYTHON_MIN" "$got"; FAIL=1
    fi
else
    printf '%-22s MISSING\n' python
    FAIL=1
fi

got=""
have fusesoc && got="$(fusesoc --version 2>/dev/null | head -1)"
check fusesoc "$FUSESOC_VERSION" "$got"
check_path fusesoc fusesoc "$ROOT/.venv/bin"

got=""
have wavedrom-cli && got="$(wavedrom-cli --version 2>/dev/null | head -1)"
check wavedrom-cli "$WAVEDROM_CLI_VERSION" "$got"
check_path wavedrom-cli wavedrom-cli "$ROOT/node_modules/.bin"

# riscv-tests submodule: checked out, at the pinned commit.
RT="$ROOT/third_party/riscv-tests"
if [ ! -e "$RT/.git" ]; then
    printf '%-22s MISSING (run make setup, or git submodule update --init third_party/riscv-tests)\n' riscv-tests
    FAIL=1
else
    got="$(git -C "$RT" rev-parse HEAD 2>/dev/null)"
    if [ "$got" = "$RISCV_TESTS_COMMIT" ]; then
        printf '%-22s ok (%s)\n' riscv-tests "$got"
    else
        printf '%-22s MISMATCH expected %s got %s (run git submodule update third_party/riscv-tests)\n' \
            riscv-tests "$RISCV_TESTS_COMMIT" "${got:-none}"
        FAIL=1
    fi
fi

# Functional check: the toolchain must build rv32i/ilp32 code.
if have riscv-none-elf-gcc; then
    tmp="$(mktemp -d)"
    printf '.globl _start\n_start:\n    addi x1, x0, 1\n    j _start\n' > "$tmp/t.S"
    if riscv-none-elf-gcc -march=rv32i -mabi=ilp32 -nostdlib -o "$tmp/t.elf" "$tmp/t.S" >/dev/null 2>&1; then
        printf '%-22s ok\n' "rv32i-compile"
    else
        printf '%-22s FAILED (riscv-none-elf-gcc -march=rv32i -mabi=ilp32)\n' "rv32i-compile"; FAIL=1
    fi
    rm -rf "$tmp"
else
    printf '%-22s MISSING (no compiler)\n' "rv32i-compile"; FAIL=1
fi

# Functional check: Spike must run a program to its tohost store and exit 0.
# This also needs dtc, which Spike runs at start-up.
if have spike && have riscv-none-elf-gcc; then
    tmp="$(mktemp -d)"
    cat > "$tmp/t.S" <<'ASM'
.section .text.init, "ax"
.globl _start
_start:
    li   x1, 1
    la   x2, tohost
    sw   x1, 0(x2)
1:  j    1b
.section .tohost, "aw"
.align 6
.globl tohost
tohost: .dword 0
.globl fromhost
fromhost: .dword 0
ASM
    if riscv-none-elf-gcc -march=rv32i -mabi=ilp32 -nostdlib -T "$ROOT/sw/env/link.ld" -o "$tmp/t.elf" "$tmp/t.S" >/dev/null 2>&1 \
        && spike --isa=rv32i -m0x80000000:0x100000 "$tmp/t.elf" >/dev/null 2>&1; then
        printf '%-22s ok\n' "spike-run"
    else
        printf '%-22s FAILED (spike on a minimal rv32i program; is dtc installed?)\n' "spike-run"; FAIL=1
    fi
    rm -rf "$tmp"
else
    printf '%-22s MISSING (no spike or no compiler)\n' "spike-run"; FAIL=1
fi

# The make targets put the tools on PATH themselves; a shell that calls them by
# hand needs tools/env.sh. CALLER_PATH is the PATH of the shell that ran make
# doctor (doctor.sh run directly: its own PATH before env.sh above).
case ":${CALLER_PATH:-$PATH_BEFORE_ENV}:" in
    *":$ROOT/tools/install/bin:"*) ;;
    *) echo "note: this shell does not have the tools on PATH; make targets work without it, but to run" \
            "a tool by hand (spike, verilator, riscv-none-elf-objdump, ...) run: source tools/env.sh" ;;
esac

if [ "$FAIL" -ne 0 ]; then echo "doctor: problems found"; exit 1; fi
echo "doctor: all ok"
