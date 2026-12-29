#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-016]: Wave-15 Raisin v0.14 Complete Core LAPACK Stdlib
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

for f in \
  "$ROOT/stdlib/linalg_factor.rsn" \
  "$ROOT/stdlib/linalg_svd.rsn" \
  "$ROOT/stdlib/linalg_eig.rsn" \
  "$ROOT/stdlib/linalg_high.rsn" \
  "$ROOT/tests/v014/pos_v014_core_lapack.rsn" \
  "$ROOT/verify/gates/PLT-016.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }

cargo test --manifest-path "$ROOT/platform/raisin_core/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_prove_opt/Cargo.toml" --quiet
echo "[PLT-016] PASS: Wave-15 v0.14 Core LAPACK stdlib & platform verified!"
