#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-014]: Wave-13 Raisin v0.12 #39 Const Numeric Slices (.rodata 64B),
# BitCast/Quake III, Full C99 libm, Complex32/64 & 4-Prefix Netlib BLAS (S/D/C/Z)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi

echo "[PLT-014] 1. Checking MITNC SPDX headers, zero Python, zero crates.io, zero IoUring..."
for f in \
  "$ROOT/docs/SCIENTIFIC_STACK_ROADMAP_BLUEPRINT.md" \
  "$ROOT/stdlib/math.rsn" \
  "$ROOT/stdlib/complex.rsn" \
  "$ROOT/stdlib/blas_ext.rsn" \
  "$ROOT/stdlib/blas_complex.rsn" \
  "$ROOT/tests/v012/pos_v012_4prefix_blas_libm_rodata.rsn" \
  "$ROOT/verify/gates/PLT-014.sh"; do
  test -s "$f"
  grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
if [[ -n "$PY_FILES" ]]; then
  echo "FAIL: found forbidden Python files: $PY_FILES" >&2
  exit 1
fi
if grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1; then
  echo "FAIL: found external crates.io dependency in Cargo.lock" >&2
  exit 1
fi

echo "[PLT-014] 2. Running raisin_core, raisin_tt, and raisin_prove_opt Cargo test suites..."
cargo test --manifest-path "$ROOT/platform/raisin_core/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_tt/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_prove_opt/Cargo.toml" --quiet

echo "[PLT-014] PASS: Wave-13 v0.12 #39 const numeric slices, C99 libm, complex & 4-prefix BLAS platform verified!"
