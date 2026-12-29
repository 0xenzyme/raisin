#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-020]: Wave-19 Raisin v0.18 SciPy-5 4-Mode Cross-Compile, ISA Hygiene & Diff Corpus
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
if [[ ! -x "$BIN" ]]; then
  cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
fi

TMP="$(mktemp -d /tmp/raisin_x86_020.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::math;
import stdlib::optimize;
import stdlib::integrate;
import stdlib::interpolate;
import stdlib::signal;
import stdlib::spatial;
@verify(strict)
fn main() -> u64 effect(io) {
    arena a(131072u64) {
        let mut p: MutSlice<f64> = a.alloc_slice::<f64>(2u64);
        p[0u64] = 1.0; p[1u64] = 1.0;
        let r: optimize::OptResult = optimize::brentq(optimize::OPT_OBJ_COS_MINUS_X, p, 0.0, 1.0, 1.0e-12, 64u64);
        let q: integrate::QuadResult = integrate::quad_gk15(integrate::QUAD_FN_INV_1PX2, p, 0.0, 1.0, 1.0e-12, 1.0e-12, 32u64);
        let mut sos: MutSlice<f64> = a.alloc_slice::<f64>(6u64);
        signal::butter2_lowpass_sos(0.25, sos);
        let mut pts: MutSlice<f64> = a.alloc_slice::<f64>(6u64);
        pts[0u64]=0.0; pts[1u64]=0.0; pts[2u64]=3.0; pts[3u64]=0.0; pts[4u64]=0.0; pts[5u64]=4.0;
        let mut pd: MutSlice<f64> = a.alloc_slice::<f64>(3u64);
        let _n: u64 = spatial::pdist_f64(3u64, 2u64, pts, spatial::DIST_EUCLIDEAN, pd);
        if r.converged && q.value > 0.78 && sos[0u64] > 0.0 && pd[2u64] > 4.9 { return 0u64; }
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
echo "=== [X86-020] PASSED ==="
