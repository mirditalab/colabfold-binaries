#!/usr/bin/env bash
set -euo pipefail

OUT="${1:-src/colabfold_binaries/bin}"
KALIGN_URL="${KALIGN_URL:-}"
KALIGN_SHA256="${KALIGN_SHA256:-8cf20ac4e1807dc642e7ffba8f42a117313beccaee4f87c5555d53a2eeac4cbb}"

here="$(pwd)"
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

verify_sha256() {
  [ -n "$2" ] || return 0
  local got
  if command -v sha256sum >/dev/null 2>&1; then
    got="$(sha256sum "$1" | cut -d' ' -f1)"
  else
    got="$(shasum -a 256 "$1" | cut -d' ' -f1)"
  fi
  if [ "$got" != "$2" ]; then
    echo "!! sha256 mismatch for $1: got $got, want $2" >&2
    exit 1
  fi
}

if [ -n "$KALIGN_URL" ]; then
  curl -fsSL "$KALIGN_URL" -o "$work/k.tgz"
else
  cp "$repo/vendor/kalign-2.04.tar.gz" "$work/k.tgz"
fi
verify_sha256 "$work/k.tgz" "$KALIGN_SHA256"

mkdir -p "$work/src"
tar xzf "$work/k.tgz" -C "$work/src"

shopt -s nullglob
entries=("$work/src"/*)
if [ "${#entries[@]}" -eq 1 ] && [ -d "${entries[0]}" ]; then
  cd "${entries[0]}"
else
  cd "$work/src"
fi
mkdir -p "$here/$OUT"

export CFLAGS="${CFLAGS:-} -O2 -fcommon -std=gnu89 -Wno-implicit-function-declaration -Wno-implicit-int -Wno-int-conversion -Wno-return-type"
./configure
make -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)"
BIN="$(find . -maxdepth 3 -type f -name kalign -perm -u+x | head -n1)"

if [ -z "${BIN:-}" ]; then
  echo "!! kalign not built" >&2
  exit 1
fi
cp "$BIN" "$here/$OUT/kalign"
strip "$here/$OUT/kalign" 2>/dev/null || true
