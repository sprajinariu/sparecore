#!/usr/bin/env bash
# Installs Verilator and Spike (source builds), verible and xPack RISC-V GCC at
# the versions in tools/versions.env into tools/install/. Idempotent: a tool whose
# installed version already matches is skipped. Used by macOS and Ubuntu setup.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
. "${VERSIONS_FILE:-$ROOT/tools/versions.env}"
PREFIX="$ROOT/tools/install"
BIN="$PREFIX/bin"
CACHE="$PREFIX/cache"
mkdir -p "$BIN" "$CACHE"
export PATH="$BIN:$PATH"

OS="$(uname -s)"
ARCH="$(uname -m)"
case "$OS-$ARCH" in
    Darwin-arm64)
        VERIBLE_ASSET="verible-$VERIBLE_VERSION-macOS.tar.gz"
        VERIBLE_SHA="$VERIBLE_SHA256_MACOS"
        XPACK_PLATFORM="darwin-arm64"
        XPACK_SHA="$XPACK_GCC_SHA256_DARWIN_ARM64"
        JOBS="$(sysctl -n hw.ncpu)" ;;
    Linux-x86_64)
        VERIBLE_ASSET="verible-$VERIBLE_VERSION-linux-static-x86_64.tar.gz"
        VERIBLE_SHA="$VERIBLE_SHA256_LINUX"
        XPACK_PLATFORM="linux-x64"
        XPACK_SHA="$XPACK_GCC_SHA256_LINUX_X64"
        JOBS="$(nproc)" ;;
    *) echo "unsupported platform $OS-$ARCH" >&2; exit 1 ;;
esac

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# fetch URL FILE EXPECTED_SHA256
fetch() {
    local url="$1" file="$2" want="$3"
    if [ ! -f "$file" ] || [ "$(sha256_of "$file")" != "$want" ]; then
        echo "downloading $url"
        curl -fL --retry 3 -o "$file" "$url"
    fi
    local got
    got="$(sha256_of "$file")"
    if [ "$got" != "$want" ]; then
        echo "checksum mismatch for $file: expected $want got $got" >&2
        rm -f "$file"
        exit 1
    fi
}

install_verilator() {
    if [ -x "$BIN/verilator" ] && "$BIN/verilator" --version | grep -q "^Verilator $VERILATOR_VERSION "; then
        echo "verilator $VERILATOR_VERSION: already installed"; return
    fi
    echo "building verilator $VERILATOR_VERSION from source"
    local src="$CACHE/verilator-src"
    rm -rf "$src"
    git clone --quiet --depth 1 --branch "v$VERILATOR_VERSION" https://github.com/verilator/verilator.git "$src"
    (
        cd "$src"
        unset VERILATOR_ROOT
        # macOS ships an old bison and flex; Homebrew's are keg-only (not on
        # PATH by default), so put them first for the Verilator build.
        if [ "$OS" = Darwin ]; then
            PATH="$(brew --prefix bison)/bin:$(brew --prefix flex)/bin:$PATH"
            export PATH
        fi
        autoconf
        ./configure --prefix="$PREFIX"
        make -j"$JOBS"
        make install
    )
    rm -rf "$src"
}

install_verible() {
    if [ -x "$BIN/verible-verilog-lint" ] && [ "$("$BIN/verible-verilog-lint" --version 2>&1 | awk 'NR==1{print $NF}')" = "$VERIBLE_VERSION" ]; then
        echo "verible $VERIBLE_VERSION: already installed"; return
    fi
    echo "installing verible $VERIBLE_VERSION"
    fetch "https://github.com/chipsalliance/verible/releases/download/$VERIBLE_VERSION/$VERIBLE_ASSET" \
        "$CACHE/$VERIBLE_ASSET" "$VERIBLE_SHA"
    local tmp
    tmp="$(mktemp -d "$CACHE/verible.XXXXXX")"
    tar -xzf "$CACHE/$VERIBLE_ASSET" -C "$tmp" --strip-components=1
    cp "$tmp"/bin/* "$BIN/"
    rm -rf "$tmp"
}

# gcc -dumpversion has no xPack build number (15.2.0, not 15.2.0-1), so the
# full version is recorded in a stamp file after unpacking, and compared.
XPACK_DIR="$PREFIX/xpack-riscv-none-elf-gcc"
XPACK_STAMP="$XPACK_DIR/.xpack-version"

install_xpack_gcc() {
    if [ -x "$BIN/riscv-none-elf-gcc" ] && [ -f "$XPACK_STAMP" ] \
        && [ "$(cat "$XPACK_STAMP")" = "$XPACK_GCC_VERSION" ]; then
        echo "riscv-none-elf-gcc $XPACK_GCC_VERSION: already installed"; return
    fi
    echo "installing xPack riscv-none-elf-gcc $XPACK_GCC_VERSION"
    local asset="xpack-riscv-none-elf-gcc-$XPACK_GCC_VERSION-$XPACK_PLATFORM.tar.gz"
    fetch "https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases/download/v$XPACK_GCC_VERSION/$asset" \
        "$CACHE/$asset" "$XPACK_SHA"
    rm -rf "$XPACK_DIR"
    mkdir -p "$XPACK_DIR"
    tar -xzf "$CACHE/$asset" -C "$XPACK_DIR" --strip-components=1
    for f in "$XPACK_DIR"/bin/riscv-none-elf-*; do
        ln -sf "../xpack-riscv-none-elf-gcc/bin/$(basename "$f")" "$BIN/$(basename "$f")"
    done
    echo "$XPACK_GCC_VERSION" > "$XPACK_STAMP"
}

# Spike prints no version that names its commit, so the commit it was built
# from is recorded in a stamp file after the install, and compared.
SPIKE_STAMP="$PREFIX/share/spike.commit"

install_spike() {
    if [ -x "$BIN/spike" ] && [ -f "$SPIKE_STAMP" ] && [ "$(cat "$SPIKE_STAMP")" = "$SPIKE_COMMIT" ]; then
        echo "spike $SPIKE_COMMIT: already installed"; return
    fi
    echo "building spike $SPIKE_COMMIT from source"
    local src="$CACHE/spike-src"
    rm -rf "$src"
    mkdir -p "$src"
    (
        cd "$src"
        git init --quiet
        git remote add origin https://github.com/riscv-software-src/riscv-isa-sim.git
        git fetch --quiet --depth 1 origin "$SPIKE_COMMIT"
        git checkout --quiet FETCH_HEAD
        # The softfloat library is a submodule, at the commit Spike records.
        git submodule update --quiet --init --depth 1
        mkdir build
        cd build
        ../configure --prefix="$PREFIX"
        make -j"$JOBS"
        make install
    )
    rm -rf "$src"
    mkdir -p "$(dirname "$SPIKE_STAMP")"
    echo "$SPIKE_COMMIT" > "$SPIKE_STAMP"
}

install_verible
install_xpack_gcc
install_verilator
install_spike
echo "install-pinned: done"
