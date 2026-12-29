#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-014]: Wave-13 Raisin v0.12 #39 64B .rodata Numeric Tables, vfmaddsub231ps/pd + rsqrtss,
# BitCast movd/movq Quake III Q_rsqrt, 4-Prefix BLAS Cross-Compile & Full Corpus Differential Test
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi
cd "$ROOT"

echo "=== [X86-014] Step 1: Cargo unit + disasm_oracle tests (raisin_x86) ==="
cargo test --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet

echo "=== [X86-014] Step 2: Release build of raisin compiler ==="
cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

TMP="$(mktemp -d /tmp/raisin_x86_014.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

echo "=== [X86-014] Step 3: Cross-compiling 4-prefix BLAS + C99 libm + #39 .rodata across scalar/avx2/avx512/dispatch ==="
cat >"$TMP/driver.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::math;
import stdlib::complex;
import stdlib::blas;
import stdlib::blas_ext;
import stdlib::blas_complex;

const T_F64: Slice<f64> = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0];

@verify(strict)
fn main() -> u64 effect(pure) {
    let mut rc: u64 = 1u64;
    arena ar(262144u64) {
        let mut za: MutSlice<f64> = ar.alloc_slice::<f64>(8u64);
        let mut zb: MutSlice<f64> = ar.alloc_slice::<f64>(8u64);
        let mut zc: MutSlice<f64> = ar.alloc_slice::<f64>(8u64);
        for i in 0..8u64 { za[i] = T_F64[i]; zb[i] = T_F64[i]; zc[i] = 0.0; }
        blas_complex::zgemm(0u64, 0u64, 2u64, 2u64, 2u64, complex::c64_one(), za, 2u64, zb, 2u64, complex::c64_zero(), zc, 2u64);
        let q: f32 = math::rsqrt_quake_f32(4.0f32);
        let d: f64 = blas_ext::ddot_strided(4u64, T_F64, 1i64, T_F64, 1i64);
        if q > 0.4f32 && d > 29.0 && zc[0u64] != 0.0 { rc = 0u64; }
    }
    return rc;
}
EOF

for mode in scalar avx2 avx512 dispatch; do
  "$BIN" build "$TMP/driver.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info -o "$TMP/driver_$mode.elf"
  "$BIN" build "$TMP/driver.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info --emit obj -o "$TMP/driver_$mode.o"
done

echo "=== [X86-014] Step 4: Full corpus raisin test --diff (stdlib + tests incl. tests/v012) ==="
"$BIN" test stdlib tests --diff --recursion-limit 8192

echo "=== [X86-014] PASSED ==="
