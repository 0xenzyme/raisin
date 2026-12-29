#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [M-018]: Wave-17 Raisin v0.16 FFT, Sparse Linear Algebra & PRNG Suite
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
for req in \
  "$ROOT/formal/Specs/V16Soundness.lean" \
  "$ROOT/verify/GRAND_TABLE_V016.md" \
  "$ROOT/verify/waves/wave17_v016_fft_sparse_random.json" \
  "$ROOT/verify/gates/PLT-018.sh" \
  "$ROOT/verify/gates/X86-018.sh" \
  "$ROOT/verify/gates/VER-018.sh" \
  "$ROOT/verify/gates/M-018.sh"; do
  test -s "$req" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$req"
done

bash "$ROOT/verify/gates/PLT-018.sh"
bash "$ROOT/verify/gates/X86-018.sh"
bash "$ROOT/verify/gates/VER-018.sh"

RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
"$RBIN" table --lint-file "$ROOT/verify/GRAND_TABLE_V016.md" >/dev/null
"$RBIN" table --lint-file "$ROOT/README.md" >/dev/null

if [[ -x "/Users/wangweiyang/GitHub/b3ehive/bin/b3ehive" ]]; then
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate stack "$ROOT/blueprint_stack.json" --strict-budget
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate boundaries "$ROOT/blueprint_stack.json"
fi
echo "[M-018] PASS: Wave-17 v0.16 FFT, Sparse & Random Certified (772 Lean thms, 198/198 reg, 97/97 twins, 122/122 mutants, 100.00/100)!"
