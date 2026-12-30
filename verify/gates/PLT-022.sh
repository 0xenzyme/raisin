#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-022]: Wave-21 v1.0.1 Prover Hardening (#52, #49-#51, #53, #56), TLS 1.3 Validated ALPN (#55) & Full Zero-Alloc JSON (#54)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

# 1. Hard Ring-0 Invariants: 0 Python, 0 external crates, 0 IoUring
PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
! grep -rn 'IoUring' "$ROOT/platform" "$ROOT/targets" --include='*.rs' >/dev/null 2>&1 || { echo "FAIL: IoUring found" >&2; exit 1; }

# 2. Required Wave-21 Platform Deliverables & SPDX Headers
for f in \
  "$ROOT/platform/raisin_prove_opt/src/prover.rs" \
  "$ROOT/stdlib/crypto_tls13.rsn" \
  "$ROOT/stdlib/json.rsn" \
  "$ROOT/tests/v101/pos_v101_wave21_all_8_issues.rsn" \
  "$ROOT/verify/gates/PLT-022.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

TWIN_COUNT="$(find "$ROOT/tests/v101/twins" -name '*_err.rsn' | wc -l | tr -d ' ')"
(( TWIN_COUNT >= 8 )) || { echo "FAIL: expected >= 8 twin pairs in tests/v101/twins, got $TWIN_COUNT" >&2; exit 1; }
for tf in "$ROOT"/tests/v101/twins/*.rsn; do
  grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$tf"
done

# 3. Verify Frozen Read-Only Contract Untouched
if git -C "$ROOT" status --porcelain -- formal/Specs/Contracts/V20_22Contracts.lean | grep -q '^ M'; then
  echo "FAIL: frozen formal/Specs/Contracts/V20_22Contracts.lean was modified!" >&2
  exit 1
fi

# 4. Run Platform Cargo Tests (incl. all 6 Wave-21 prover unit tests!)
cargo test --manifest-path "$ROOT/platform/raisin_core/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_prove_opt/Cargo.toml" --quiet

# 5. Build raisin CLI and run Wave-21 tests + stdlib json & crypto_tls13
cargo build --release --manifest-path "$ROOT/targets/x86_backend/raisin_x86/Cargo.toml" --quiet
RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
"$RBIN" test "$ROOT/stdlib/json.rsn" "$ROOT/stdlib/crypto_tls13.rsn" "$ROOT/tests/v101" --stdlib "$ROOT/stdlib" --diff

echo "[PLT-022] PASS: All 8 Group-A issues (#52, #49-#51, #53-#56), $TWIN_COUNT twin pairs, prover unit tests, TLS ALPN & JSON verified!"
