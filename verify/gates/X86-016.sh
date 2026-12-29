#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-016]: Wave-15 Raisin v0.14 Core LAPACK 4-Mode Cross-Compile, ISA Hygiene & Diff Corpus
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

TMP="$(mktemp -d /tmp/raisin_x86_016.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::linalg_factor;
import stdlib::linalg_svd;
import stdlib::linalg_eig;
import stdlib::linalg_high;

@verify(strict)
fn main() -> u64 effect(io) {
    arena a(262144u64) {
        let mut mat: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        let mut s: MutSlice<f64> = a.alloc_slice::<f64>(4u64);
        let mut evals: MutSlice<f64> = a.alloc_slice::<f64>(4u64);
        let mut evec: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        let mut exp_out: MutSlice<f64> = a.alloc_slice::<f64>(16u64);
        for i in 0..4u64 {
            for j in 0..4u64 {
                mat[i * 4u64 + j] = 1.0 / (1.0 + (i + j) as f64);
                evec[i * 4u64 + j] = mat[i * 4u64 + j];
            }
        }
        let ok_chol = linalg_factor::dpotrf(false, 4u64, evec, 4u64);
        let ok_svd = linalg_svd::svdvals(4u64, 4u64, mat, 4u64, s);
        let ok_eig = linalg_eig::dsyevd(4u64, mat, 4u64, evals, evec, 4u64);
        let c = linalg_high::cond(4u64, 4u64, mat, 4u64);
        linalg_high::expm(4u64, mat, 4u64, exp_out, 4u64);
        if ok_chol == 0i64 && ok_svd == 0i64 && ok_eig == 0i64 && s[0u64] > 1.0 && evals[3u64] > 1.0 && c > 1000.0 && exp_out[0u64] > 1.0 {
            return 0u64;
        }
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
echo "=== [X86-016] PASSED ==="
