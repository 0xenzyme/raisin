#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-018]: Wave-17 Raisin v0.16 FFT, Sparse & Random 4-Mode Cross-Compile, ISA Hygiene & Diff Corpus
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
if [[ ! -x "$BIN" ]]; then
  cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
fi

TMP="$(mktemp -d /tmp/raisin_x86_018.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::math;
import stdlib::fft;
import stdlib::sparse;
import stdlib::random;
@verify(strict)
fn main() -> u64 effect(io) {
    arena a(262144u64) {
        let mut x: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        let mut y: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        let mut rng: random::Pcg64 = random::pcg64_seed(0u64, 42u64, 0u64, 7u64);
        for i in 0..16u64 { fft::fset(x, i, random::uniform01(rng)); }
        fft::fft_1d(8u64, x, y);
        let mut rr: MutSlice<u64> = a.alloc_slice::<u64>(2u64);
        let mut cc: MutSlice<u64> = a.alloc_slice::<u64>(2u64);
        let mut vv: MutSlice<f64> = a.alloc_slice::<f64>(2u64);
        rr[0u64]=0u64; cc[0u64]=0u64; vv[0u64]=2.0;
        rr[1u64]=1u64; cc[1u64]=1u64; vv[1u64]=4.0;
        let m: sparse::CsrF64 = sparse::coo_to_csr(a, 2u64, 2u64, rr, cc, vv, 2u64);
        if m.nnz == 2u64 && fft::fget(y, 0u64) > 0.0 { return 0u64; }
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
echo "=== [X86-018] PASSED ==="
