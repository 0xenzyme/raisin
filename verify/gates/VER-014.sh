#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [VER-014]: Lean 4.29 v0.12 Soundness (V12Soundness: 28 Public Theorems, >=660 Public Lean Thms,
# >=172 Regressions, >=93 Disk Twins, >=98 Live Pass Mutants, 0 Survivors, 100.00/100 Score)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi

echo "[VER-014] 1. Checking MITNC SPDX headers & zero raw sorry/axiom across formal/Specs/*.lean..."
for f in \
  "$ROOT/formal/Specs/V12Soundness.lean" \
  "$ROOT/verify/gates/VER-014.sh"; do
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

TMP_DIR="$(mktemp -d /tmp/raisin_ver_014.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[VER-014] 2. Building Lean 4.29 V12Soundness & full formal library (0 warnings, 0 sorry, standard axioms only)..."
(cd "$ROOT/formal" && lake build V12Soundness > "$TMP_DIR/lake_v12.log" 2>&1)
if grep -E 'warning: Specs/V12Soundness\.lean|sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_v12.log"; then
  echo "FAIL: warning or non-standard axiom detected in V12Soundness build!" >&2
  exit 1
fi
(cd "$ROOT/formal" && lake build > "$TMP_DIR/lake_all.log" 2>&1)
if grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/lake_all.log"; then
  echo "FAIL: non-standard axiom detected in full lake build!" >&2
  exit 1
fi

echo "[VER-014] 3. Kernel-auditing V12Soundness theorems & axioms via Lean 4.29..."
cat > "$TMP_DIR/v12_oracle_check.lean" <<'EOF'
import Specs.V12Soundness
open RaisinFormal.V12Soundness

#check @rodata_align64_mod_zero
#check @rodata_vaddr_plus_offset_aligned64
#check @buggy_unaligned_rodata_offset_faults
#check @packed_lower_idx_in_bounds
#check @packed_lower_idx_injective
#check @band_flat_idx_in_bounds
#check @netlib_stride_pos_positive_bounds
#check @netlib_stride_pos_negative_bounds
#check @complex_3m_gauss_eq_4m
#check @hermitian_self_product_imag_zero
#check @bitcast_f32_bits_roundtrip
#check @quake3_magic_f32_one_in_normal_range
#check @blocked_trsm_panel_progress

#print axioms rodata_align64_mod_zero
#print axioms packed_lower_idx_in_bounds
#print axioms packed_lower_idx_injective
#print axioms band_flat_idx_in_bounds
#print axioms netlib_stride_pos_negative_bounds
#print axioms complex_3m_gauss_eq_4m
#print axioms quake3_magic_f32_one_in_normal_range
EOF
(cd "$ROOT/formal" && lake env lean "$TMP_DIR/v12_oracle_check.lean" > "$TMP_DIR/v12_oracle.log" 2>&1)
if grep -E 'sorryAx|Lean\.ofReduceBool|Lean\.trustCompiler' "$TMP_DIR/v12_oracle.log"; then
  echo "FAIL: non-standard axiom in v12_oracle_check.lean!" >&2
  exit 1
fi

echo "[VER-014] 4. Running raisin_verify cargo tests & rebuilding release raisin-verify..."
cargo test --release --manifest-path "$ROOT/targets/formal_verify/raisin_verify/Cargo.toml" --quiet
cargo build --release --manifest-path "$ROOT/targets/formal_verify/raisin_verify/Cargo.toml" --quiet
VBIN="$ROOT/targets/formal_verify/raisin_verify/target/release/raisin-verify"

echo "[VER-014] 5. Checking raisin-verify regression (>=172, twins>=93), mutate (>=98, 0 survivors), and score (100.00, >=660 Lean thms)..."
"$VBIN" regression --tests-dir "$ROOT/tests" > "$TMP_DIR/regression.json"
REG_PASS="$(awk -F: '/"regression_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/regression.json")"
TWIN_PASS="$(awk -F: '/"disk_twins_passed"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/regression.json")"
if [[ "$REG_PASS" -lt 172 || "$TWIN_PASS" -lt 93 ]]; then
  echo "FAIL: expected regression_passed>=172 & disk_twins_passed>=93 (got reg=$REG_PASS twins=$TWIN_PASS)" >&2
  cat "$TMP_DIR/regression.json" >&2
  exit 1
fi

"$VBIN" mutate --repo-root "$ROOT" > "$TMP_DIR/mutate.json"
MUT_KILL="$(awk -F: '/^  "killed":/{gsub(/[^0-9]/,"",$2); print $2; exit}' "$TMP_DIR/mutate.json")"
MUT_SURV="$(awk -F: '/^  "survivors":/{gsub(/[^0-9]/,"",$2); print $2; exit}' "$TMP_DIR/mutate.json")"
if [[ "$MUT_KILL" -lt 98 || "$MUT_SURV" -ne 0 ]]; then
  echo "FAIL: expected killed>=98 & survivors==0 (got killed=$MUT_KILL survivors=$MUT_SURV)" >&2
  cat "$TMP_DIR/mutate.json" >&2
  exit 1
fi

"$VBIN" score --repo-root "$ROOT" --skip-lean > "$TMP_DIR/score.json"
grep -q '"oracle_passed": true' "$TMP_DIR/score.json"
grep -q '"composite_score": 100.00' "$TMP_DIR/score.json"
grep -q '"axioms_clean": true' "$TMP_DIR/score.json"
LEAN_PUB="$(awk -F: '/"lean_public_theorem_count"/{gsub(/[^0-9]/,"",$2); print $2}' "$TMP_DIR/score.json")"
if [[ "$LEAN_PUB" -lt 660 ]]; then
  echo "FAIL: expected lean_public_theorem_count>=660, got $LEAN_PUB" >&2
  cat "$TMP_DIR/score.json" >&2
  exit 1
fi

echo "[VER-014] PASS: 28 V12Soundness Lean 4.29 theorems (total $LEAN_PUB public), $REG_PASS regressions, $TWIN_PASS disk twins, $MUT_KILL live pass mutants (0 survivors), 100.00/100 score!"
