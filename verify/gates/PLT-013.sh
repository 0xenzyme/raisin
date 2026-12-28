#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-013]: Wave-12 Raisin v0.11 Platform Prover/MIR/RefEval (19 issues #23,#26-#36,#40-#44,#46,#48),
# v4f64/SimdOp/Sqrt/CpuCaps, BLAS const_product_bounds & SIMD copy-coalescing, and Pure-.rsn Numerical Stdlib
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi

echo "[PLT-013] 1. Checking MITNC SPDX headers, zero Python, zero crates.io, zero IoUring..."
for f in \
  "$ROOT/docs/V011_BLAS_BLUEPRINT.md" \
  "$ROOT/docs/learn/blas_numpy_scipy_pandas_jedec_1to1.md" \
  "$ROOT/platform/raisin_core/src/ast.rs" \
  "$ROOT/platform/raisin_core/src/mir.rs" \
  "$ROOT/platform/raisin_core/src/ref_eval.rs" \
  "$ROOT/platform/raisin_prove_opt/src/prover.rs" \
  "$ROOT/platform/raisin_prove_opt/src/opt.rs" \
  "$ROOT/stdlib/math.rsn" \
  "$ROOT/stdlib/hashmap.rsn" \
  "$ROOT/stdlib/blas.rsn" \
  "$ROOT/stdlib/ndarray.rsn" \
  "$ROOT/stdlib/linalg.rsn" \
  "$ROOT/stdlib/dataframe.rsn" \
  "$ROOT/tests/v011/pos_v011_blas_and_issues.rsn" \
  "$ROOT/verify/gates/PLT-013.sh"; do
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
if grep -rnE 'IoUring|iouring|io_uring' \
  "$ROOT/platform/raisin_core/src" \
  "$ROOT/platform/raisin_prove_opt/src" \
  "$ROOT/platform/raisin_tt/src" \
  "$ROOT/stdlib" \
  "$ROOT/targets/x86_backend/raisin_x86/src" >/dev/null 2>&1; then
  echo "FAIL: forbidden IoUring symbol found!" >&2
  exit 1
fi

echo "[PLT-013] 2. Running raisin_core, raisin_tt, and raisin_prove_opt Cargo test suites..."
cargo test --manifest-path "$ROOT/platform/raisin_core/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_tt/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_prove_opt/Cargo.toml" --quiet

echo "[PLT-013] PASS: Wave-12 v0.11 platform prover/MIR/opt & 6 numerical stdlibs verified!"
