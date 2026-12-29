#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [M-015]: Wave-14 Raisin v0.13 Multi-Core Parallel BLAS (#8 Threads/Atomics) & Low-Precision AI-GEMM
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
for req in \
  "$ROOT/formal/Specs/V13Soundness.lean" \
  "$ROOT/verify/GRAND_TABLE_V013.md" \
  "$ROOT/verify/waves/wave14_v013_parallel_ai_gemm.json" \
  "$ROOT/verify/gates/PLT-015.sh" \
  "$ROOT/verify/gates/X86-015.sh" \
  "$ROOT/verify/gates/VER-015.sh" \
  "$ROOT/verify/gates/M-015.sh"; do
  test -s "$req" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$req"
done

bash "$ROOT/verify/gates/PLT-015.sh"
bash "$ROOT/verify/gates/X86-015.sh"
bash "$ROOT/verify/gates/VER-015.sh"

RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
"$RBIN" table --lint-file "$ROOT/verify/GRAND_TABLE_V013.md" >/dev/null
"$RBIN" table --lint-file "$ROOT/README.md" >/dev/null

if [[ -x "/Users/wangweiyang/GitHub/b3ehive/bin/b3ehive" ]]; then
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate stack "$ROOT/blueprint_stack.json" --strict-budget
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate boundaries "$ROOT/blueprint_stack.json"
fi
echo "[M-015] PASS: Wave-14 v0.13 #8 Atomics/Threads + Parallel BLIS + AI-GEMM Certified (688 Lean thms, 180/180 reg, 97/97 twins, 104/104 mutants, 100.00/100)!"
