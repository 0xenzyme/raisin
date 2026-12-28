#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Executable Verification Gate: x86#X86-013 (Wave-12 v0.11 Unified YMM/ZMM 0-Spill Vector RegAlloc,
# #47 LICM Fix, f64 SIMD, #37 AVX2 Cmp+Select, #38 Sqrt, #7 --cpu dispatch CPUID+XGETBV + Static Pruning,
# #9 --debug-info DWARF v4 .debug_line on ET_EXEC & ET_REL, and Full BLAS/NumPy/SciPy/Pandas Corpus)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin
else
  unset CARGO_TARGET_DIR
fi
cd "$ROOT"

echo "=== [X86-013] Step 1: Cargo unit + disasm_oracle tests (raisin_x86) ==="
cargo test --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet

echo "=== [X86-013] Step 2: Release build of raisin compiler ==="
cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

TMP="$(mktemp -d /tmp/raisin_x86_013.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

echo "=== [X86-013] Step 3: Cross-compiling BLAS+NumPy+SciPy+Pandas driver across scalar/avx2/avx512/dispatch (+ --debug-info) ==="
cat >"$TMP/driver.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::math;
import stdlib::hashmap;
import stdlib::blas;
import stdlib::ndarray;
import stdlib::linalg;
import stdlib::dataframe;

@verify(strict)
fn main() -> u64 effect(pure) {
    let mut rc: u64 = 1u64;
    arena ar(131072u64) {
        let mut a: MutSlice<f32> = ar.alloc_slice::<f32>(4u64);
        let mut b: MutSlice<f32> = ar.alloc_slice::<f32>(4u64);
        let mut c: MutSlice<f32> = ar.alloc_slice::<f32>(4u64);
        a[0u64] = 1.0f32; a[1u64] = 2.0f32; a[2u64] = 3.0f32; a[3u64] = 4.0f32;
        b[0u64] = 5.0f32; b[1u64] = 6.0f32; b[2u64] = 7.0f32; b[3u64] = 8.0f32;
        blas::sgemm(false, false, 2u64, 2u64, 2u64, 1.0f32, a, 2u64, b, 2u64, 0.0f32, c, 2u64);

        let mut ad: MutSlice<f64> = ar.alloc_slice::<f64>(4u64);
        let mut bd: MutSlice<f64> = ar.alloc_slice::<f64>(4u64);
        let mut cd: MutSlice<f64> = ar.alloc_slice::<f64>(4u64);
        ad[0u64] = 1.0; ad[1u64] = 2.0; ad[2u64] = 3.0; ad[3u64] = 4.0;
        bd[0u64] = 5.0; bd[1u64] = 6.0; bd[2u64] = 7.0; bd[3u64] = 8.0;
        blas::dgemm(false, false, 2u64, 2u64, 2u64, 1.0, ad, 2u64, bd, 2u64, 0.0, cd, 2u64);

        let mut idx: MutSlice<u64> = ar.alloc_slice::<u64>(4u64);
        let cnt: u64 = dataframe::filter_gt_f64(ad, 2.0, idx);
        let s: f64 = math::sqrt_f64(cd[0u64]);
        if cnt == 2u64 && s > 4.0 {
            rc = 0u64;
        }
    }
    return rc;
}
EOF

for mode in scalar avx2 avx512 dispatch; do
  "$BIN" build "$TMP/driver.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info -o "$TMP/driver_$mode.elf"
  "$BIN" build "$TMP/driver.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info --emit obj -o "$TMP/driver_$mode.o"
done

echo "=== [X86-013] Step 4: Auditing 0-spill GEMM microkernels, ISA hygiene, CPUID+XGETBV dispatch & DWARF v4 .debug_line ==="
if command -v objdump >/dev/null 2>&1; then
  objdump -d -M intel "$TMP/driver_dispatch.elf" > "$TMP/dispatch.asm"
  grep -qi '\bcpuid\b' "$TMP/dispatch.asm"
  grep -qi '\bxgetbv\b' "$TMP/dispatch.asm"

  check_ukernel() {
    local sym="$1"
    local min_fma="$2"
    local stats
    stats="$(awk -v s="$sym" '
      index($0, s) && $0 ~ /<.*>:/ { found=1; next }
      found && /^[0-9a-f]+ </ { found=0 }
      found {
        if ($0 ~ /vfmadd231/) fma++
        if ($0 ~ /\[rbp/ && $0 ~ /(zmm|ymm)/) spills++
        if ($0 ~ /vmovap[sd][[:space:]]+(zmm|ymm)[0-9]+,[[:space:]]*(zmm|ymm)[0-9]+/) regmov++
      }
      END { printf "%d %d %d\n", fma+0, spills+0, regmov+0 }
    ' "$TMP/dispatch.asm")"
    local fma spills regmov
    read -r fma spills regmov <<< "$stats"
    echo "  $sym: vfmadd231=$fma spills=$spills reg_mov=$regmov"
    if [[ "$fma" -lt "$min_fma" || "$spills" -ne 0 || "$regmov" -ne 0 ]]; then
      echo "FAIL: $sym expected fma>=$min_fma spills=0 reg_mov=0, got fma=$fma spills=$spills reg_mov=$regmov" >&2
      exit 1
    fi
  }
  check_ukernel sgemm_ukernel_12x32_avx512 24
  check_ukernel dgemm_ukernel_12x16_avx512 24
  check_ukernel sgemm_ukernel_4x16_avx2 8
  check_ukernel dgemm_ukernel_4x8_avx2 8

  objdump -d -M intel "$TMP/driver_scalar.elf" > "$TMP/scalar.asm"
  ! grep -qiE '\b(ymm|zmm)[0-9]+\b' "$TMP/scalar.asm"
  objdump -d -M intel "$TMP/driver_avx2.elf" > "$TMP/avx2.asm"
  ! grep -qiE '\bzmm[0-9]+\b' "$TMP/avx2.asm"
fi

if command -v dwarfdump >/dev/null 2>&1; then
  dwarfdump --debug-line "$TMP/driver_dispatch.elf" > "$TMP/dwarf_elf.txt"
  dwarfdump --debug-line "$TMP/driver_dispatch.o" > "$TMP/dwarf_obj.txt"
  grep -q 'version: 4' "$TMP/dwarf_elf.txt"
  grep -q 'version: 4' "$TMP/dwarf_obj.txt"
elif command -v objdump >/dev/null 2>&1; then
  objdump --dwarf=decodedline "$TMP/driver_dispatch.elf" > "$TMP/dwarf_elf.txt"
  objdump --dwarf=decodedline "$TMP/driver_dispatch.o" > "$TMP/dwarf_obj.txt"
  grep -q 'driver.rsn' "$TMP/dwarf_elf.txt"
  grep -q 'driver.rsn' "$TMP/dwarf_obj.txt"
fi

echo "=== [X86-013] Step 5: Full corpus raisin test --diff (stdlib + tests incl. tests/v011) ==="
"$BIN" test stdlib tests --diff --recursion-limit 8192

echo "=== [X86-013] PASSED ==="
