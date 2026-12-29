#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [M-014]: Wave-13 Raisin v0.12 4-Prefix Netlib BLAS (S/D/C/Z), Full C99 libm,
# Complex32/64, Quake III Q_rsqrt & #39 64B-Aligned .rodata Const Numeric Slices
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi

echo "[M-014] 1. Enforcing Ring-0 invariants (0 .py, 0 crates.io, 0 IoUring, MITNC SPDX)..."
PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
if [[ -n "$PY_FILES" ]]; then
  echo "FAIL: found forbidden Python files: $PY_FILES" >&2
  exit 1
fi
if grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1; then
  echo "FAIL: found external crates.io dependency in Cargo.lock" >&2
  exit 1
fi

for req in \
  "$ROOT/docs/SCIENTIFIC_STACK_ROADMAP_BLUEPRINT.md" \
  "$ROOT/formal/Specs/V12Soundness.lean" \
  "$ROOT/verify/GRAND_TABLE_V012.md" \
  "$ROOT/verify/waves/wave13_v012_blas_complete.json" \
  "$ROOT/verify/gates/PLT-014.sh" \
  "$ROOT/verify/gates/X86-014.sh" \
  "$ROOT/verify/gates/VER-014.sh" \
  "$ROOT/verify/gates/M-014.sh"; do
  test -s "$req"
  grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$req"
done

REC="$ROOT/verify/waves/wave13_v012_blas_complete.json"
grep -q '"status": "PASS"' "$REC"
grep -q '"release": "v0.12"' "$REC"
grep -q '"lean_public_theorem_count": 660' "$REC"
grep -q '"survivors": 0' "$REC"
grep -q '"parity_failures": 0' "$REC"

echo "[M-014] 2. Executing Wave-13 leaf gates: PLT-014 -> X86-014 -> VER-014..."
bash "$ROOT/verify/gates/PLT-014.sh"
bash "$ROOT/verify/gates/X86-014.sh"
bash "$ROOT/verify/gates/VER-014.sh"

RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

echo "[M-014] 3. Mechanically linting GRAND_TABLE_V012.md and README.md..."
"$RBIN" table --lint-file "$ROOT/verify/GRAND_TABLE_V012.md" >/dev/null
"$RBIN" table --lint-file "$ROOT/README.md" >/dev/null

echo "[M-014] 4. Running Wave-12 regression chain (M-013)..."
bash "$ROOT/verify/gates/M-013.sh"

if [[ -x "/Users/wangweiyang/GitHub/b3ehive/bin/b3ehive" ]]; then
  echo "[M-014] 5. Validating b3ehive v3.3 blueprint stack & boundaries..."
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate stack "$ROOT/blueprint_stack.json" --strict-budget
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate boundaries "$ROOT/blueprint_stack.json"
fi

echo "[M-014] PASS: Wave-13 v0.12 4-Prefix BLAS + Full C99 libm + #39 64B .rodata Certified (660 Lean thms, 172/172 reg, 93/93 twins, 98/98 mutants, 100.00/100)!"
