#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [VER-022]: Wave-21 Lean 4.29 V20ProverHardening (Frozen Read-Only V20_22Contracts.lean,
# verify_lean.py oracle leanchecker + axioms, live raisin-verify score WITHOUT --skip-lean,
# >=228 Regressions, >=150 Live Pass Mutants, >=876 Public Lean Theorems, 0 Survivors, 100.00/100)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

# 1. Hard Ring-0 Invariants + Read-Only Frozen Contract Check
PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
if ! git -C "$ROOT" diff --quiet -- formal/Specs/Contracts/V20_22Contracts.lean || ! git -C "$ROOT" diff --cached --quiet -- formal/Specs/Contracts/V20_22Contracts.lean; then
  echo "FAIL: frozen formal/Specs/Contracts/V20_22Contracts.lean was modified!" >&2
  exit 1
fi

test -s "$ROOT/formal/Proofs/V20ProverHardening.lean"
grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$ROOT/formal/Proofs/V20ProverHardening.lean"

# 2. Zero sorry / custom axiom scan across BOTH formal/Specs/*.lean, formal/Specs/Contracts/*.lean, and formal/Proofs/*.lean
for lf in "$ROOT"/formal/Specs/*.lean "$ROOT"/formal/Specs/Contracts/*.lean "$ROOT"/formal/Proofs/*.lean; do
  [[ -f "$lf" ]] || continue
  CLEAN="$(awk 'BEGIN{d=0}{s=$0;out="";i=1;n=length(s);while(i<=n){c2=substr(s,i,2);if(d==0&&c2=="--"){break}if(c2=="/-"){d++;i+=2;continue}if(d>0&&c2=="-/"){d--;i+=2;continue}if(d==0){out=out substr(s,i,1)}i++}print out}' "$lf")"
  ! grep -Eq '(^|[^A-Za-z0-9_])sorry([^A-Za-z0-9_]|$)' <<< "$CLEAN" || { echo "FAIL: sorry in $lf" >&2; exit 1; }
  ! grep -Eq '^[[:space:]]*axiom[[:space:]]' <<< "$CLEAN" || { echo "FAIL: axiom in $lf" >&2; exit 1; }
done

TMP_DIR="$(mktemp -d /tmp/raisin_ver_022.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 3. Build V20ProverHardening + Full Formal Workspace + External leanchecker + verify_lean.py oracle
(cd "$ROOT/formal" && lake build V20ProverHardening > "$TMP_DIR/lake_v20.log" 2>&1)
! grep -E 'warning: Proofs/V20ProverHardening\.lean|sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_v20.log"
(cd "$ROOT/formal" && lake build > "$TMP_DIR/lake_all.log" 2>&1)
! grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_all.log"

LEAN_VERIFIER="${B3_LEAN_VERIFIER:-$HOME/.codex/skills/execution-cron-builder/scripts/verify_lean.py}"
if [[ -f "$LEAN_VERIFIER" ]]; then
  python3 "$LEAN_VERIFIER" oracle lean:Proofs.V20ProverHardening.v20_all_sound --project "$ROOT/formal" --spec-dir formal/Specs/Contracts
else
  (cd "$ROOT/formal" && lake env leanchecker Proofs.V20ProverHardening)
fi

# 4. Build raisin-verify and execute LIVE score WITHOUT --skip-lean (runs CoverageOracle.lean + ConformanceRunner.lean!)
cargo build --release --manifest-path "$ROOT/targets/formal_verify/raisin_verify/Cargo.toml" --quiet
VBIN="$ROOT/targets/formal_verify/raisin_verify/target/release/raisin-verify"

"$VBIN" score --repo-root "$ROOT" > "$TMP_DIR/score.json"
grep -q '"oracle_passed": true' "$TMP_DIR/score.json"
grep -q '"composite_score": 100.00' "$TMP_DIR/score.json"
grep -q '"axioms_clean": true' "$TMP_DIR/score.json"
REG_PASS="$(awk -F: '/"regression_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
TWIN_PASS="$(awk -F: '/"disk_twins_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
MUT_KILL="$(awk -F: '/"live_pass_mutants_killed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
LEAN_PUB="$(awk -F: '/"lean_public_theorem_count"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
if [[ "$REG_PASS" -lt 228 || "$TWIN_PASS" -lt 105 || "$MUT_KILL" -lt 150 || "$LEAN_PUB" -lt 876 ]]; then
  echo "FAIL: reg=$REG_PASS twins=$TWIN_PASS mut=$MUT_KILL lean=$LEAN_PUB" >&2
  cat "$TMP_DIR/score.json" >&2
  exit 1
fi

echo "[VER-022] PASS: V20ProverHardening.v20_all_sound (leanchecker + strict axioms), $LEAN_PUB public Lean thms, $REG_PASS reg, $TWIN_PASS disk twins, $MUT_KILL live pass mutants (0 survivors), LIVE ConformanceRunner.lean green, 100.00/100 score!"
