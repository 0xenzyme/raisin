#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-021]: Wave-20 Raisin v1.0-sci DataFrame v2 & SIMD I/O 4-Mode Cross-Compile, ISA Hygiene & Full Diff Corpus
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
if [[ ! -x "$BIN" ]]; then
  cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
fi

TMP="$(mktemp -d /tmp/raisin_x86_021.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
cat >"$TMP/drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::math;
import stdlib::dataframe_v2;
import stdlib::io_table;
@verify(checked)
fn main() -> u64 effect(io) {
    arena a(262144u64) {
        let csv: Slice<u8> = b"a,b\n1.0,2.5\n3.0,\n";
        let mut cols: MutSlice<f64> = a.alloc_slice::<f64>(8u64);
        let mut valid: MutSlice<u64> = a.alloc_slice::<u64>(2u64);
        let nr: u64 = io_table::csv_parse_f64_table(csv, 44u8, true, 2u64, 4u64, cols, valid);
        let fsz: u64 = io_table::arrow_ipc_frame_size(nr, 2u64);
        let mut frm: MutSlice<u8> = a.alloc_slice::<u8>(fsz);
        let wb: u64 = io_table::arrow_ipc_write_f64_table(cols, valid, nr, 2u64, 4u64, frm);
        let dt: dataframe_v2::CivilDateTime = dataframe_v2::dt_civil_from_epoch_sec(1709210096i64);
        if nr == 2u64 && wb == fsz && dt.year == 2024i64 { return 0u64; }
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
echo "=== [X86-021] PASSED ==="
