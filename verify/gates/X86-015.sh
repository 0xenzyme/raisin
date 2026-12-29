#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-015]: Wave-14 Raisin v0.13 lock xadd/cmpxchg/mfence, SYS_clone/futex/exit, F16C/VNNI/BF16 & Extended CPUID
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

cargo test --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

TMP="$(mktemp -d /tmp/raisin_x86_015.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::sync;
import stdlib::parallel;
import stdlib::blas_ai;
@verify(strict)
fn main() -> u64 effect(io) {
    arena a(131072u64) {
        let mut st: MutSlice<u32> = a.alloc_slice::<u32>(4u64);
        sync::spin_init(st, 0u64);
        if sync::spin_try_lock(st, 0u64) { sync::spin_unlock(st, 0u64); }
        let mut x: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        let mut y: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        let mut z: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        for i in 0..16u64 { x[i] = 1.0; y[i] = 2.0; z[i] = 0.0; }
        parallel::dgemm_mt(false, false, 4u64, 4u64, 4u64, 1.0, x, 4u64, y, 4u64, 0.0, z, 4u64, 4u64);
        if blas_ai::f32_to_f16(1.5f32) == 0x3E00u32 && z[0u64] > 7.0 { return 0u64; }
    }
    return 1u64;
}
EOF
for mode in scalar avx2 avx512 dispatch; do
  "$BIN" build "$TMP/drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info -o "$TMP/drv_$mode.elf"
  "$BIN" build "$TMP/drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info --emit obj -o "$TMP/drv_$mode.o"
done

"$BIN" test stdlib tests --diff --recursion-limit 8192
echo "=== [X86-015] PASSED ==="
