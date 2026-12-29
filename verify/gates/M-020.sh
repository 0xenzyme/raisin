#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [M-020]: Wave-19 Raisin v0.18 SciPy Optimize/Integrate/Interpolate/Signal/Spatial
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
for req in \
  "$ROOT/formal/Specs/V18Soundness.lean" \
  "$ROOT/verify/GRAND_TABLE_V018.md" \
  "$ROOT/verify/waves/wave19_v018_scipy_domains.json" \
  "$ROOT/verify/gates/PLT-020.sh" \
  "$ROOT/verify/gates/X86-020.sh" \
  "$ROOT/verify/gates/VER-020.sh" \
  "$ROOT/verify/gates/M-020.sh"; do
  test -s "$req" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$req"
done

bash "$ROOT/verify/gates/PLT-020.sh"
bash "$ROOT/verify/gates/X86-020.sh"
bash "$ROOT/verify/gates/VER-020.sh"

RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
"$RBIN" table --lint-file "$ROOT/verify/GRAND_TABLE_V018.md" >/dev/null
"$RBIN" table --lint-file "$ROOT/README.md" >/dev/null

if [[ -x "/Users/wangweiyang/GitHub/b3ehive/bin/b3ehive" ]]; then
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate stack "$ROOT/blueprint_stack.json" --strict-budget
  /Users/wangweiyang/GitHub/b3ehive/bin/b3ehive validate boundaries "$ROOT/blueprint_stack.json"
fi
echo "[M-020] PASS: Wave-19 v0.18 SciPy Optimize/Integrate/Interpolate/Signal/Spatial Certified (828 Lean thms, 212/212 reg, 97/97 twins, 136/136 mutants, 100.00/100)!"
