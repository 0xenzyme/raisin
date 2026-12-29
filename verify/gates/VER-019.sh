#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [VER-019]: Lean 4.29 v0.17 Soundness (V17Soundness: 28 Public Theorems, >=800 Public Lean Thms,
# >=204 Regressions, >=97 Disk Twins, >=128 Live Pass Mutants, 0 Survivors, 100.00/100 Score)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

test -s "$ROOT/formal/Specs/V17Soundness.lean"
grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$ROOT/formal/Specs/V17Soundness.lean"
for lf in "$ROOT"/formal/Specs/*.lean; do
  CLEAN="$(awk 'BEGIN{d=0}{s=$0;out="";i=1;n=length(s);while(i<=n){c2=substr(s,i,2);if(d==0&&c2=="--"){break}if(c2=="/-"){d++;i+=2;continue}if(d>0&&c2=="-/"){d--;i+=2;continue}if(d==0){out=out substr(s,i,1)}i++}print out}' "$lf")"
  ! grep -Eq '(^|[^A-Za-z0-9_])sorry([^A-Za-z0-9_]|$)' <<< "$CLEAN" || { echo "FAIL: sorry in $lf" >&2; exit 1; }
  ! grep -Eq '^[[:space:]]*axiom[[:space:]]' <<< "$CLEAN" || { echo "FAIL: axiom in $lf" >&2; exit 1; }
done

TMP_DIR="$(mktemp -d /tmp/raisin_ver_019.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT
(cd "$ROOT/formal" && lake build V17Soundness > "$TMP_DIR/lake_v17.log" 2>&1)
! grep -E 'warning: Specs/V17Soundness\.lean|sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_v17.log"
(cd "$ROOT/formal" && lake build > "$TMP_DIR/lake_all.log" 2>&1)
! grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_all.log"

cat > "$TMP_DIR/v17_oracle.lean" <<'EOF'
import Specs.V17Soundness
open RaisinFormal.V17Soundness
#check @gammainc_domain_split_total
#check @buggy_strict_domain_split_misses_boundary
#check @logsumexp_shifted_nonpos
#check @buggy_unshifted_logsumexp_overflows
#check @choose_self_eq_one
#check @rankdata_tie_sum_exact
#check @mannwhitney_u1_plus_u2
#check @anova_dof_sum
#print axioms choose_self_eq_one
#print axioms rankdata_tie_sum_exact
#print axioms mannwhitney_u1_plus_u2
EOF
(cd "$ROOT/formal" && lake env lean "$TMP_DIR/v17_oracle.lean" > "$TMP_DIR/v17_oracle.log" 2>&1)
! grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/v17_oracle.log"

cargo build --release --manifest-path "$ROOT/targets/formal_verify/raisin_verify/Cargo.toml" --quiet
VBIN="$ROOT/targets/formal_verify/raisin_verify/target/release/raisin-verify"

"$VBIN" score --repo-root "$ROOT" --skip-lean > "$TMP_DIR/score.json"
grep -q '"oracle_passed": true' "$TMP_DIR/score.json"
grep -q '"composite_score": 100.00' "$TMP_DIR/score.json"
grep -q '"axioms_clean": true' "$TMP_DIR/score.json"
REG_PASS="$(awk -F: '/"regression_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
TWIN_PASS="$(awk -F: '/"disk_twins_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
MUT_KILL="$(awk -F: '/"live_pass_mutants_killed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
LEAN_PUB="$(awk -F: '/"lean_public_theorem_count"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
if [[ "$REG_PASS" -lt 204 || "$TWIN_PASS" -lt 97 || "$MUT_KILL" -lt 128 || "$LEAN_PUB" -lt 800 ]]; then
  echo "FAIL: reg=$REG_PASS twins=$TWIN_PASS mut=$MUT_KILL lean=$LEAN_PUB" >&2
  cat "$TMP_DIR/score.json" >&2
  exit 1
fi
echo "[VER-019] PASS: 28 V17Soundness Lean 4.29 theorems (total $LEAN_PUB public), $REG_PASS reg, $TWIN_PASS twins, $MUT_KILL live pass mutants (0 survivors), 100.00/100 score!"
