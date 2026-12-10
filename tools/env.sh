# Source from the repo root (bash or zsh): `source tools/env.sh`
# Puts the pinned toolchain on PATH.
if [ -n "${BASH_VERSION:-}" ]; then
    _sc_src="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
    _sc_src="${(%):-%x}"
else
    _sc_src="$0"
fi
SPARECORE_ROOT="$(cd "$(dirname "$_sc_src")/.." && pwd)"
export SPARECORE_ROOT
unset _sc_src
case ":$PATH:" in
    *":$SPARECORE_ROOT/tools/install/bin:"*) ;;
    *) export PATH="$SPARECORE_ROOT/tools/install/bin:$SPARECORE_ROOT/.venv/bin:$SPARECORE_ROOT/node_modules/.bin:$PATH" ;;
esac
