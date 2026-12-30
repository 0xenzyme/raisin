#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-023]: Wave-22A v1.1-mem Compiler Core — #8 MirType::Array Runtime Indexing + Strided Table,
# ExtentPool/with_extent Lexical Leases & ArenaFreeze (F02 Sibling-Alias & All-Mutation Prover)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

# 1. Hard Ring-0 Invariants: 0 Python, 0 external crates, 0 IoUring
PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
! grep -rn 'IoUring' "$ROOT/platform" "$ROOT/targets" --include='*.rs' >/dev/null 2>&1 || { echo "FAIL: IoUring found" >&2; exit 1; }

# 2. Verify Frozen Read-Only Contracts Untouched
for frozen in formal/Specs/Contracts/V20_22Contracts.lean verify/conformance/slab_abi_v1.tsv; do
  if git -C "$ROOT" status --porcelain -- "$frozen" | grep -q '^ M'; then
    echo "FAIL: frozen $frozen was modified!" >&2
    exit 1
  fi
done

# 3. Required Wave-22A Compiler Deliverables & SPDX Headers
for f in \
  "$ROOT/platform/raisin_core/src/mir.rs" \
  "$ROOT/platform/raisin_core/src/ref_eval.rs" \
  "$ROOT/platform/raisin_prove_opt/src/prover.rs" \
  "$ROOT/platform/raisin_prove_opt/src/opt.rs" \
  "$ROOT/tests/v110/compiler/pos_v110_compiler_core.rsn" \
  "$ROOT/verify/gates/PLT-023.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

TWIN_COUNT="$(find "$ROOT/tests/v110/compiler/twins" -name '*_err.rsn' | wc -l | tr -d ' ')"
(( TWIN_COUNT >= 9 )) || { echo "FAIL: expected >= 9 twin pairs in tests/v110/compiler/twins, got $TWIN_COUNT" >&2; exit 1; }
for tf in "$ROOT"/tests/v110/compiler/twins/*.rsn; do
  grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$tf"
done

# 4. Run Platform Cargo Tests (raisin_core + raisin_prove_opt)
cargo test --manifest-path "$ROOT/platform/raisin_core/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_prove_opt/Cargo.toml" --quiet

# 5. Build raisin CLI and run Wave-22A compiler test suite with --diff
cargo build --release --manifest-path "$ROOT/targets/x86_backend/raisin_x86/Cargo.toml" --quiet
RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
"$RBIN" test "$ROOT/tests/v110/compiler" --stdlib "$ROOT/stdlib" --diff

echo "[PLT-023] PASS: #8 [T; N] runtime+strided Table, ExtentPool/with_extent, ArenaFreeze F02 sibling-alias & $TWIN_COUNT twin pairs verified!"
