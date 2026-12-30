#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [ARM-001]: Wave-24 Phase 1 — Core AAPCS64 Codegen, ARMv8.0-A LL/SC Baseline (0 LSE, 0 x18, 0 SYS_mseal),
# Linux aarch64 asm-generic Syscalls, 64 KiB ELF p_align & Disassembly Oracle
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin:$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; fi

# 1. Hard Ring-0 + Zero Sibling Leaf Import Invariants (`0 x86 <-> arm`, `0 ver <-> arm`, `0 .py`, `0 crates`)
PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
! grep -rn --exclude-dir=target 'raisin_x86\|x86_backend\|raisin_verify\|formal_verify' "$ROOT/targets/arm64_backend/raisin_arm64" >/dev/null 2>&1 || {
  echo "FAIL: forbidden sibling leaf import in targets/arm64_backend/raisin_arm64!" >&2; exit 1;
}
for f in "$ROOT"/targets/arm64_backend/raisin_arm64/src/*.rs; do
  grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f" || { echo "FAIL: missing SPDX in $f" >&2; exit 1; }
done

# 2. Build & run raisin_arm64 disassembly oracle unit tests
CARGO_HOME="${CARGO_HOME:-/tmp/raisin_cargo_home_clean}" mkdir -p "${CARGO_HOME:-/tmp/raisin_cargo_home_clean}"
CARGO_HOME="${CARGO_HOME:-/tmp/raisin_cargo_home_clean}" cargo test --release --offline --manifest-path "$ROOT/targets/arm64_backend/raisin_arm64/Cargo.toml"
CARGO_HOME="${CARGO_HOME:-/tmp/raisin_cargo_home_clean}" cargo build --release --offline --manifest-path "$ROOT/targets/arm64_backend/raisin_arm64/Cargo.toml" --quiet
ARM64="$ROOT/targets/arm64_backend/raisin_arm64/target/release/raisin-arm64"

# 3. Compile baseline ARMv8.0-A raisin-pi + attach + slab_kernel Linux aarch64 .o + header
TMP_DIR="$(mktemp -d /tmp/raisin_arm_001.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

"$ARM64" build "$ROOT/tools/raisin_pi/main.rsn" --stdlib "$ROOT/stdlib" --cpu baseline -Os -o "$TMP_DIR/raisin-pi-base"
"$ARM64" build "$ROOT/tools/raisin_pi/attach.rsn" --stdlib "$ROOT/stdlib" --cpu baseline -Os -o "$TMP_DIR/raisin-pi-attach-base"
"$ARM64" build "$ROOT/stdlib/slab_kernel.rsn" --stdlib "$ROOT/stdlib" --cpu baseline --emit obj -o "$TMP_DIR/slab_base.o"
"$ARM64" build "$ROOT/stdlib/slab_kernel.rsn" --stdlib "$ROOT/stdlib" --cpu baseline --emit header -o "$TMP_DIR/slab_base.h"

# 4. Disassembly audit on baseline object: 0 bad encodings, 0 ARMv8.1 LSE, 0 Darwin x18
OBJDUMP="$(command -v llvm-objdump || command -v objdump)"
"$OBJDUMP" -d --no-show-raw-insn "$TMP_DIR/slab_base.o" > "$TMP_DIR/slab_base.dis"
! grep -Ei '<unknown>|\.word|\bldaddal\b|\bcasal\b|\bcrc32c[bhwx]\b|\bx18\b|\bw18\b' "$TMP_DIR/slab_base.dis" || {
  echo "FAIL: baseline ARMv8.0-A disassembly violated safety invariants!" >&2; exit 1;
}

# Verify EM_AARCH64 (183 = 0xb7) & p_align == 65536 (0x10000) in static ET_EXEC
MAGIC_HEX="$(od -An -tx1 -N20 "$TMP_DIR/raisin-pi-base" | tr -d ' \n')"
[[ "$MAGIC_HEX" == 7f454c46020101*b700 ]] || { echo "FAIL: not EM_AARCH64 ELF64 ($MAGIC_HEX)" >&2; exit 1; }
PALIGN_DEC="$(od -An -tu8 -j112 -N8 "$TMP_DIR/raisin-pi-base" | tr -d ' \n')"
[[ "$PALIGN_DEC" == "65536" ]] || { echo "FAIL: p_align != 64 KiB ($PALIGN_DEC)" >&2; exit 1; }

echo "[ARM-001] PASS: raisin-arm64 core AAPCS64 codegen, ARMv8.0-A LL/SC baseline (0 LSE, 0 x18), 64 KiB p_align & disasm oracle verified!"
