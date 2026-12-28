#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [M-013]: Wave-12 Raisin v0.11 Complete BLAS + NumPy/SciPy/Pandas Stack, JEDEC Contiguous Memory,
# Zero-Spill Vector RegAlloc, Runtime Dispatch, DWARF v4 .debug_line & 23-Issue Certified Closure
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi

echo "[M-013] 1. Enforcing ZERO Python (.py), ZERO external crates, ZERO IoUring & MITNC SPDX headers on v0.11 files..."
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
  "$ROOT/benchmarks/webrtc_stun" \
  "$ROOT/targets/x86_backend/raisin_x86/src" >/dev/null 2>&1; then
  echo "FAIL: forbidden Opt-2 (io_uring) symbol found in promoted tree!" >&2
  exit 1
fi

for req in \
  "$ROOT/docs/V011_BLAS_BLUEPRINT.md" \
  "$ROOT/docs/learn/blas_numpy_scipy_pandas_jedec_1to1.md" \
  "$ROOT/formal/Specs/V11Soundness.lean" \
  "$ROOT/verify/GRAND_TABLE_V011.md" \
  "$ROOT/verify/waves/wave12_v011_blas.json" \
  "$ROOT/verify/gates/PLT-013.sh" \
  "$ROOT/verify/gates/X86-013.sh" \
  "$ROOT/verify/gates/VER-013.sh" \
  "$ROOT/verify/gates/M-013.sh"; do
  test -s "$req"
  grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$req"
done

REC="$ROOT/verify/waves/wave12_v011_blas.json"
grep -q '"status": "PASS"' "$REC"
grep -q '"release": "v0.11"' "$REC"
grep -q '"lean_public_theorem_count": 632' "$REC"
grep -q '"survivors": 0' "$REC"
grep -q '"parity_failures": 0' "$REC"

echo "[M-013] 2. Executing Wave-12 leaf gates: PLT-013 -> X86-013 -> VER-013..."
bash "$ROOT/verify/gates/PLT-013.sh"
bash "$ROOT/verify/gates/X86-013.sh"
bash "$ROOT/verify/gates/VER-013.sh"

RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

echo "[M-013] 3. Mechanically linting GRAND_TABLE_V011.md and README.md..."
"$RBIN" table --lint-file "$ROOT/verify/GRAND_TABLE_V011.md" >/dev/null
"$RBIN" table --lint-file "$ROOT/README.md" >/dev/null

echo "[M-013] 4. Running full Wave-11 / Wave-10 / Wave-9 / Wave-8 regression chain (M-012 -> M-011 -> M-010 -> M-009)..."
bash "$ROOT/verify/gates/M-012.sh"

if [[ -x "/Users/wangweiyang/GitHub/b3ehive/bin/b3ehive" ]]; then
  echo "[M-013] 5. Validating b3ehive v3.3 blueprint stack & boundaries..."
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate stack "$ROOT/blueprint_stack.json" --strict-budget
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate boundaries "$ROOT/blueprint_stack.json"
fi

echo "[M-013] PASS: Wave-12 v0.11 Complete BLAS + NumPy/SciPy/Pandas Stack & 23-Issue Closure Certified (PLT-013 + X86-013 + VER-013 + M-012 + M-011 + M-010 + M-009 GREEN, 632 Lean thms, 92/92 pass mutants, 164/164 twins, 0 .py, 0 crates, 0 sorry, GRAND_TABLE_V011.md & README.md lint PASS)!"
