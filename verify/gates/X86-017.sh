#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-017]: Wave-16 Raisin v0.15 True N-D NumPy 4-Mode Cross-Compile, ISA Hygiene & Diff Corpus
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
if [[ ! -x "$BIN" ]]; then
  cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
fi

TMP="$(mktemp -d /tmp/raisin_x86_017.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::math;
import stdlib::ndarray_nd;
import stdlib::ndarray_ops;
@verify(strict)
fn main() -> u64 effect(io) {
    arena a(262144u64) {
        let mut s1: MutSlice<u64> = a.alloc_slice::<u64>(3u64);
        s1[0u64] = 2u64; s1[1u64] = 2u64; s1[2u64] = 3u64;
        let mut s2: MutSlice<u64> = a.alloc_slice::<u64>(3u64);
        s2[0u64] = 1u64; s2[1u64] = 3u64; s2[2u64] = 2u64;
        let lhs: ndarray_nd::NdF64 = ndarray_nd::nd_ones_f64(a, 3u64, s1);
        let rhs: ndarray_nd::NdF64 = ndarray_nd::nd_ones_f64(a, 3u64, s2);
        let mm: ndarray_nd::NdF64 = ndarray_ops::nd_matmul_batched_f64(a, lhs, rhs);
        if math::abs_f64(ndarray_nd::fget(mm.data, 0u64) - 3.0) < 1.0e-12 { return 0u64; }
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
echo "=== [X86-017] PASSED ==="
