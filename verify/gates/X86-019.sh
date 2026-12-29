#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-019]: Wave-18 Raisin v0.17 Special & Stats 4-Mode Cross-Compile, ISA Hygiene & Diff Corpus
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
if [[ ! -x "$BIN" ]]; then
  cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
fi

TMP="$(mktemp -d /tmp/raisin_x86_019.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::math;
import stdlib::special;
import stdlib::stats;
@verify(strict)
fn main() -> u64 effect(io) {
    let e: f64 = special::erf(1.0);
    let g: f64 = special::gamma(5.0);
    let t: f64 = stats::t_cdf(1.8, 7.0);
    let k: f64 = special::ellipk(0.5);
    if math::abs_f64(e - 0.8427007929497149) < 1.0e-12 && math::abs_f64(g - 24.0) < 1.0e-11 && t > 0.9 && k > 1.8 {
        return 0u64;
    }
    return 1u64;
}
EOF
for mode in scalar avx2 avx512 dispatch; do
  "$BIN" build "$TMP/drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info -o "$TMP/drv_$mode.elf"
  "$BIN" build "$TMP/drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info --emit obj -o "$TMP/drv_$mode.o"
done

if command -v objdump >/dev/null 2>&1; then
  ! objdump -d "$TMP/drv_scalar.elf" | grep -Eq '\b(ymm|zmm)[0-9]' || { echo "FAIL: vector reg in scalar ELF" >&2; exit 1; }
  ! objdump -d "$TMP/drv_avx2.elf" | grep -Eq '\bzmm[0-9]' || { echo "FAIL: ZMM reg in avx2 ELF" >&2; exit 1; }
fi

"$BIN" test stdlib tests --diff --recursion-limit 8192
echo "=== [X86-019] PASSED ==="
