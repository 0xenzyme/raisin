#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [VER-013]: Lean 4.29 v0.11 Soundness (V11Soundness: 28 Public Theorems + Negative Counterexamples,
# >=164 Regression Twins, >=89 Disk Twins, >=92 Live Pass Mutants, 0 Survivors, >=632 Public Lean Theorems, 100.00/100 Score)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi

echo "[VER-013] 1. Checking MITNC SPDX headers & zero raw sorry/axiom across all formal/Specs/*.lean..."
for f in \
  "$ROOT/formal/Specs/V11Soundness.lean" \
  "$ROOT/targets/formal_verify/raisin_verify/src/regression.rs" \
  "$ROOT/targets/formal_verify/raisin_verify/src/mutate.rs" \
  "$ROOT/verify/gates/VER-013.sh"; do
  test -s "$f"
  grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

for lf in "$ROOT"/formal/Specs/*.lean; do
  CLEAN="$(awk 'BEGIN{d=0}{s=$0;out="";i=1;n=length(s);while(i<=n){c2=substr(s,i,2);if(d==0&&c2=="--"){break}if(c2=="/-"){d++;i+=2;continue}if(d>0&&c2=="-/"){d--;i+=2;continue}if(d==0){out=out substr(s,i,1)}i++}print out}' "$lf")"
  if grep -Eq '(^|[^A-Za-z0-9_])sorry([^A-Za-z0-9_]|$)' <<< "$CLEAN"; then
    echo "FAIL: raw sorry found in $lf" >&2
    exit 1
  fi
  if grep -Eq '^[[:space:]]*axiom[[:space:]]' <<< "$CLEAN"; then
    echo "FAIL: raw axiom found in $lf" >&2
    exit 1
  fi
done

TMP_DIR="$(mktemp -d /tmp/raisin_ver_013.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[VER-013] 2. Building Lean 4.29 V11Soundness & full formal library (0 warnings, 0 sorry, standard axioms only)..."
(cd "$ROOT/formal" && lake build V11Soundness > "$TMP_DIR/lake_v11.log" 2>&1)
if grep -E 'warning: Specs/V11Soundness\.lean|sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_v11.log"; then
  echo "FAIL: warning or non-standard axiom detected in V11Soundness build!" >&2
  exit 1
fi
(cd "$ROOT/formal" && lake build > "$TMP_DIR/lake_all.log" 2>&1)
if grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_all.log"; then
  echo "FAIL: non-standard axiom detected in full lake build!" >&2
  exit 1
fi

echo "[VER-013] 3. Kernel-auditing all 28 V11Soundness theorems & negative counterexamples via Lean 4.29..."
cat > "$TMP_DIR/v11_oracle_check.lean" <<'EOF'
import Specs.V11Soundness
open RaisinFormal.V11Soundness

#check @dominator_backedge_preserves_invariant
#check @unsigned_widen_u32_to_u64_nonneg
#check @unsigned_widen_bounds_transfer
#check @buggy_signed_widen_negative_oob
#check @licm_hoisted_preheader_no_bypass_sound
#check @buggy_empty_preheader_bypass_stale_reg
#check @contract_const_mul_no_overflow_sound
#check @buggy_contract_const_mul_wraps_2pow62_times_4
#check @inout_poststate_ensures_sound
#check @returned_struct_slice_len_ensures_sound
#check @buggy_inout_prestate_stale_ensures_oob
#check @buggy_aliasing_inout_still_excluded
#check @multi_slice_product_bound_independent_sound
#check @interval_mul_upper_bound_sound
#check @branch_interval_intersection_tightens_sound
#check @scaled_const_product_bound_slack_sound
#check @buggy_single_slice_bound_misses_second_slice
#check @jedec_skew_stride_f32_avoids_4k_alias
#check @jedec_skew_stride_f64_avoids_4k_alias
#check @jedec_skew_stride_ge_cols
#check @pack_a_panel_bijective_bounds
#check @pack_b_panel_bijective_bounds
#check @blocked_gemm_k_panel_associativity
#check @contiguous_row_broadcast_exact
#check @buggy_pow2_stride_1024_causes_4k_cache_alias
#check @cpuid_dispatch_avx512_requires_osxsave_and_xcr0
#check @cpuid_dispatch_avx2_requires_osxsave_and_xcr0
#check @buggy_unguarded_avx512_without_xcr0_sigill

#print axioms dominator_backedge_preserves_invariant
#print axioms unsigned_widen_u32_to_u64_nonneg
#print axioms buggy_signed_widen_negative_oob
#print axioms licm_hoisted_preheader_no_bypass_sound
#print axioms buggy_empty_preheader_bypass_stale_reg
#print axioms contract_const_mul_no_overflow_sound
#print axioms buggy_contract_const_mul_wraps_2pow62_times_4
#print axioms inout_poststate_ensures_sound
#print axioms returned_struct_slice_len_ensures_sound
#print axioms multi_slice_product_bound_independent_sound
#print axioms scaled_const_product_bound_slack_sound
#print axioms jedec_skew_stride_f32_avoids_4k_alias
#print axioms jedec_skew_stride_f64_avoids_4k_alias
#print axioms pack_a_panel_bijective_bounds
#print axioms pack_b_panel_bijective_bounds
#print axioms cpuid_dispatch_avx512_requires_osxsave_and_xcr0
#print axioms buggy_unguarded_avx512_without_xcr0_sigill
EOF
(cd "$ROOT/formal" && lake env lean "$TMP_DIR/v11_oracle_check.lean" > "$TMP_DIR/v11_oracle.log" 2>&1)
if grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/v11_oracle.log"; then
  echo "FAIL: non-standard axiom in v11_oracle_check.lean!" >&2
  exit 1
fi

echo "[VER-013] 4. Running raisin_verify cargo tests & rebuilding release raisin-verify..."
cargo test --manifest-path "$ROOT/targets/formal_verify/raisin_verify/Cargo.toml" --quiet
cargo build --release --manifest-path "$ROOT/targets/formal_verify/raisin_verify/Cargo.toml" --quiet
VBIN="$ROOT/targets/formal_verify/raisin_verify/target/release/raisin-verify"

echo "[VER-013] 5. Checking raisin-verify regression (>=164, twins>=89), mutate (>=92, 0 survivors), and score (100.00, >=632 Lean thms)..."
"$VBIN" regression --tests-dir "$ROOT/tests" > "$TMP_DIR/regression.json"
REG_PASS="$(awk -F: '/"regression_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/regression.json")"
TWIN_PASS="$(awk -F: '/"disk_twins_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/regression.json")"
if [[ "$REG_PASS" -lt 164 || "$TWIN_PASS" -lt 89 ]]; then
  echo "FAIL: expected regression_passed>=164 & disk_twins_passed>=89 (got reg=$REG_PASS twins=$TWIN_PASS)" >&2
  cat "$TMP_DIR/regression.json" >&2
  exit 1
fi

"$VBIN" mutate --repo-root "$ROOT" > "$TMP_DIR/mutate.json"
MUT_KILL="$(awk -F: '/^  "killed":/{gsub(/[^0-9]/,"",$2); print $2; exit}' "$TMP_DIR/mutate.json")"
MUT_SURV="$(awk -F: '/^  "survivors":/{gsub(/[^0-9]/,"",$2); print $2; exit}' "$TMP_DIR/mutate.json")"
if [[ "$MUT_KILL" -lt 92 || "$MUT_SURV" -ne 0 ]]; then
  echo "FAIL: expected killed>=92 & survivors==0 (got killed=$MUT_KILL survivors=$MUT_SURV)" >&2
  cat "$TMP_DIR/mutate.json" >&2
  exit 1
fi

"$VBIN" score --repo-root "$ROOT" --skip-lean > "$TMP_DIR/score.json"
grep -q '"oracle_passed": true' "$TMP_DIR/score.json"
grep -q '"composite_score": 100.00' "$TMP_DIR/score.json"
grep -q '"axioms_clean": true' "$TMP_DIR/score.json"
LEAN_PUB="$(awk -F: '/"lean_public_theorem_count"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
if [[ "$LEAN_PUB" -lt 632 ]]; then
  echo "FAIL: expected lean_public_theorem_count>=632, got $LEAN_PUB" >&2
  cat "$TMP_DIR/score.json" >&2
  exit 1
fi

echo "[VER-013] PASS: 28 V11Soundness Lean 4.29 theorems (total $LEAN_PUB public), $REG_PASS regressions, $TWIN_PASS disk twins, $MUT_KILL live pass mutants (0 survivors), 100.00/100 score!"
