#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-027]: Wave-24 Rule-of-Two Codegen Common Platform Promotion
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin:$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }

for f in \
  "$ROOT/platform/raisin_core/src/codegen_common.rs" \
  "$ROOT/platform/raisin_core/src/lib.rs" \
  "$ROOT/tests/v130/codegen_common/pos_v130_codegen_common.rsn" \
  "$ROOT/verify/gates/PLT-027.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

cargo test --release --manifest-path "$ROOT/platform/raisin_core/Cargo.toml"
cargo test --release --manifest-path "$ROOT/targets/x86_backend/raisin_x86/Cargo.toml" --quiet

BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
"$BIN" test "$ROOT/tests/v130/codegen_common/pos_v130_codegen_common.rsn" --stdlib "$ROOT/stdlib"

echo "[PLT-027] PASS: raisin_core::codegen_common (C99 header, EM_AARCH64/64K ELF64, DWARF v4, frozen-arena exclusion) verified!"
