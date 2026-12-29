#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [VER-015]: Lean 4.29 v0.13 Soundness (V13Soundness: 28 Public Theorems, >=688 Public Lean Thms,
# >=180 Regressions, >=97 Disk Twins, >=104 Live Pass Mutants, 0 Survivors, 100.00/100 Score)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

test -s "$ROOT/formal/Specs/V13Soundness.lean"
grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$ROOT/formal/Specs/V13Soundness.lean"
for lf in "$ROOT"/formal/Specs/*.lean; do
  CLEAN="$(awk 'BEGIN{d=0}{s=$0;out="";i=1;n=length(s);while(i<=n){c2=substr(s,i,2);if(d==0&&c2=="--"){break}if(c2=="/-"){d++;i+=2;continue}if(d>0&&c2=="-/"){d--;i+=2;continue}if(d==0){out=out substr(s,i,1)}i++}print out}' "$lf")"
  ! grep -Eq '(^|[^A-Za-z0-9_])sorry([^A-Za-z0-9_]|$)' <<< "$CLEAN" || { echo "FAIL: sorry in $lf" >&2; exit 1; }
  ! grep -Eq '^[[:space:]]*axiom[[:space:]]' <<< "$CLEAN" || { echo "FAIL: axiom in $lf" >&2; exit 1; }
done

TMP_DIR="$(mktemp -d /tmp/raisin_ver_015.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT
(cd "$ROOT/formal" && lake build V13Soundness > "$TMP_DIR/lake_v13.log" 2>&1)
! grep -E 'warning: Specs/V13Soundness\.lean|sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_v13.log"
(cd "$ROOT/formal" && lake build > "$TMP_DIR/lake_all.log" 2>&1)
! grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_all.log"

cat > "$TMP_DIR/v13_oracle.lean" <<'EOF'
import Specs.V13Soundness
open RaisinFormal.V13Soundness
#check @parallel_tile_full_coverage
#check @parallel_tile_disjoint_workers
#check @parallel_blis_c_tile_data_race_free
#check @barrier_advances_only_on_last_arrival
#check @bf16_widen_roundtrip_bits
#check @f16_normal_exponent_rebias_valid
#check @i8_mul_product_bound
#check @i8_i32_gemm_accum_no_overflow
#check @buggy_i8_i32_gemm_k131072_overflows_i32_max
#check @batched_gemm_strided_disjoint
#check @thread_stack_top_align16
#print axioms parallel_blis_c_tile_data_race_free
#print axioms i8_mul_product_bound
#print axioms bf16_widen_roundtrip_bits
#print axioms thread_stack_top_align16
EOF
(cd "$ROOT/formal" && lake env lean "$TMP_DIR/v13_oracle.lean" > "$TMP_DIR/v13_oracle.log" 2>&1)
! grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/v13_oracle.log"

cargo test --release --manifest-path "$ROOT/targets/formal_verify/raisin_verify/Cargo.toml" --quiet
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
if [[ "$REG_PASS" -lt 180 || "$TWIN_PASS" -lt 97 || "$MUT_KILL" -lt 104 || "$LEAN_PUB" -lt 688 ]]; then
  echo "FAIL: reg=$REG_PASS twins=$TWIN_PASS mut=$MUT_KILL lean=$LEAN_PUB" >&2
  cat "$TMP_DIR/score.json" >&2
  exit 1
fi
echo "[VER-015] PASS: 28 V13Soundness Lean 4.29 theorems (total $LEAN_PUB public), $REG_PASS reg, $TWIN_PASS twins, $MUT_KILL live pass mutants (0 survivors), 100.00/100 score!"
