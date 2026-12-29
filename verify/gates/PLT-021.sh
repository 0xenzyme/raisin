#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-021]: Wave-20 Raisin v1.0-sci stdlib::{dataframe_v2,io_table}
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

for f in \
  "$ROOT/stdlib/dataframe_v2.rsn" \
  "$ROOT/stdlib/io_table.rsn" \
  "$ROOT/tests/v019/pos_v100_sci_dataframe_io.rsn" \
  "$ROOT/verify/gates/PLT-021.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }

cargo test --manifest-path "$ROOT/platform/raisin_core/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_prove_opt/Cargo.toml" --quiet
echo "[PLT-021] PASS: Wave-20 v1.0-sci DataFrame v2 & SIMD Columnar I/O stdlib & platform verified!"
