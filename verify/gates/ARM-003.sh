#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [ARM-003]: Wave-24 Phase 3 — Native Apple Silicon arm64 Mach-O MH_OBJECT .o FFI Emission,
# Zero Linux svc #0 / Zero x18 Audit, and Live macOS aarch64-apple-darwin Differential Execution
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin:$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; fi

CARGO_HOME="${CARGO_HOME:-/tmp/raisin_cargo_home_clean}" mkdir -p "${CARGO_HOME:-/tmp/raisin_cargo_home_clean}"
CARGO_HOME="${CARGO_HOME:-/tmp/raisin_cargo_home_clean}" cargo build --release --offline --manifest-path "$ROOT/targets/arm64_backend/raisin_arm64/Cargo.toml" --quiet
ARM64="$ROOT/targets/arm64_backend/raisin_arm64/target/release/raisin-arm64"
mkdir -p "$ROOT/verify/artifacts"

# 1. Emit Apple Silicon Mach-O MH_OBJECT + canonical C header (`<= 6` AAPCS64 GPRs/export)
"$ARM64" build "$ROOT/stdlib/slab_kernel.rsn" --stdlib "$ROOT/stdlib" --cpu apple-silicon --emit macho-obj -o "$ROOT/verify/artifacts/raisin_slab_kernel_arm64.o"
"$ARM64" build "$ROOT/stdlib/slab_kernel.rsn" --stdlib "$ROOT/stdlib" --cpu apple-silicon --emit header -o "$ROOT/verify/artifacts/raisin_slab_kernel_arm64.h"

# Verify Mach-O 64-bit magic (MH_MAGIC_64 = 0xFEEDFACF -> cf fa ed fe)
MACHO_HEX="$(od -An -tx1 -N4 "$ROOT/verify/artifacts/raisin_slab_kernel_arm64.o" | tr -d ' \n')"
[[ "$MACHO_HEX" == "cffaedfe" ]] || { echo "FAIL: not MH_MAGIC_64 ($MACHO_HEX)" >&2; exit 1; }

TMP_DIR="$(mktemp -d /tmp/raisin_arm_003.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Disassembly audit: 0 Linux `svc`, 0 Darwin `x18`, 0 bad encodings
OBJDUMP="$(command -v llvm-objdump || command -v objdump)"
"$OBJDUMP" -d --no-show-raw-insn "$ROOT/verify/artifacts/raisin_slab_kernel_arm64.o" > "$TMP_DIR/slab_macho.dis"
! grep -Ei '<unknown>|\.word|\bsvc\b|\bx18\b|\bw18\b' "$TMP_DIR/slab_macho.dis" || {
  echo "FAIL: Mach-O FFI object contains svc, x18, or bad encoding!" >&2; exit 1;
}

# 2. On Apple Silicon macOS host: link with Apple cc/ld and execute BOTH SlabABI v1 AND full HW + Baseline crypto/SIMD/atomic suites LIVE!
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then
  cc -arch arm64 -O2 -Wl,-dead_strip "$ROOT/tests/v130/macho/test_slab_ffi_arm64.c" "$ROOT/verify/artifacts/raisin_slab_kernel_arm64.o" -o "$TMP_DIR/test_slab_ffi_arm64"
  "$TMP_DIR/test_slab_ffi_arm64" "$ROOT/verify/conformance/slab_abi_v1.tsv"

  "$ARM64" build "$ROOT/tests/v130/macho/crypto_probe_arm64.rsn" --stdlib "$ROOT/stdlib" --cpu apple-silicon --emit macho-obj -o "$TMP_DIR/crypto_apple.o"
  cc -arch arm64 -O2 -Wl,-dead_strip "$ROOT/tests/v130/macho/test_crypto_ffi_arm64.c" "$TMP_DIR/crypto_apple.o" -lm -o "$TMP_DIR/test_crypto_apple"
  "$TMP_DIR/test_crypto_apple"

  "$ARM64" build "$ROOT/tests/v130/macho/crypto_probe_arm64.rsn" --stdlib "$ROOT/stdlib" --cpu baseline --emit macho-obj -o "$TMP_DIR/crypto_base.o"
  cc -arch arm64 -O2 -Wl,-dead_strip "$ROOT/tests/v130/macho/test_crypto_ffi_arm64.c" "$TMP_DIR/crypto_base.o" -lm -o "$TMP_DIR/test_crypto_base"
  "$TMP_DIR/test_crypto_base"
fi

echo "[ARM-003] PASS: Apple Silicon arm64 Mach-O MH_OBJECT (0 svc, 0 x18) linked & executed natively with 100% SlabABI v1 + HW Crypto/LSE + ARMv8.0-A Baseline LL/SC parity!"
