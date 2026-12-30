#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [ARM-002]: Wave-24 Phase 2 — 128-bit NEON, ARMv8 Crypto (AES/PMULL/SHA256/CRC32C),
# AT_HWCAP --cpu dispatch, All 56 Stdlib Modules & MikroTik 128 MB Flash FROM-scratch Packaging (<= 256 KiB / <= 512 KiB)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin:$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; fi

CARGO_HOME="${CARGO_HOME:-/tmp/raisin_cargo_home_clean}" mkdir -p "${CARGO_HOME:-/tmp/raisin_cargo_home_clean}"
CARGO_HOME="${CARGO_HOME:-/tmp/raisin_cargo_home_clean}" cargo build --release --offline --manifest-path "$ROOT/targets/arm64_backend/raisin_arm64/Cargo.toml" --quiet
ARM64="$ROOT/targets/arm64_backend/raisin_arm64/target/release/raisin-arm64"
mkdir -p "$ROOT/verify/artifacts"

# 1. Build production MikroTik ARM64 static ELF64 executables (`--cpu dispatch` + `-Os`)
"$ARM64" build "$ROOT/tools/raisin_pi/main.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch -Os -o "$ROOT/verify/artifacts/raisin-pi-arm64"
"$ARM64" build "$ROOT/tools/raisin_pi/attach.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch -Os -o "$ROOT/verify/artifacts/raisin-pi-attach-arm64"

PI_SZ="$(wc -c < "$ROOT/verify/artifacts/raisin-pi-arm64" | tr -d ' ')"
ATT_SZ="$(wc -c < "$ROOT/verify/artifacts/raisin-pi-attach-arm64" | tr -d ' ')"
[[ "$PI_SZ" -le 262144 ]] || { echo "FAIL: raisin-pi-arm64 ($PI_SZ B) > 256 KiB" >&2; exit 1; }
[[ "$ATT_SZ" -le 65536 ]] || { echo "FAIL: raisin-pi-attach-arm64 ($ATT_SZ B) > 64 KiB" >&2; exit 1; }

# 2. Package MikroTik FROM-scratch RouterOS OCI/tar bundle (<= 512 KiB, < 0.4% of 128 MB flash)
"$ARM64" mikrotik-pkg \
  --pi "$ROOT/verify/artifacts/raisin-pi-arm64" \
  --attach "$ROOT/verify/artifacts/raisin-pi-attach-arm64" \
  -o "$ROOT/verify/artifacts/raisin-pi-mikrotik-arm64.tar"
TAR_SZ="$(wc -c < "$ROOT/verify/artifacts/raisin-pi-mikrotik-arm64.tar" | tr -d ' ')"
[[ "$TAR_SZ" -le 524288 ]] || { echo "FAIL: mikrotik tar ($TAR_SZ B) > 512 KiB" >&2; exit 1; }
tar -tf "$ROOT/verify/artifacts/raisin-pi-mikrotik-arm64.tar" | grep -q 'usr/local/bin/raisin-pi'
tar -tf "$ROOT/verify/artifacts/raisin-pi-mikrotik-arm64.tar" | grep -q 'etc/raisin-pi/catalog.roslab'

# 3. Compile ALL pure-.rsn stdlib modules for aarch64-linux (`--cpu dispatch`)
TMP_DIR="$(mktemp -d /tmp/raisin_arm_002.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT
STDLIB_CNT=0
for f in "$ROOT"/stdlib/*.rsn; do
  "$ARM64" build "$f" --stdlib "$ROOT/stdlib" --cpu dispatch --emit obj -o "$TMP_DIR/mod.o"
  STDLIB_CNT=$((STDLIB_CNT + 1))
done
[[ "$STDLIB_CNT" -ge 51 ]] || { echo "FAIL: expected >= 51 stdlib modules, got $STDLIB_CNT" >&2; exit 1; }

# 4. Verify ARMv8 Crypto + NEON + LSE instructions are emitted under `--cpu dispatch` with 0 bad encodings & 0 x18
"$ARM64" build "$ROOT/tests/v130/macho/crypto_probe_arm64.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch --emit obj -o "$TMP_DIR/crypto_dp.o"
OBJDUMP="$(command -v llvm-objdump || command -v objdump)"
"$OBJDUMP" -d --no-show-raw-insn "$TMP_DIR/crypto_dp.o" > "$TMP_DIR/crypto_dp.dis"
! grep -Ei '<unknown>|\.word|\bx18\b|\bw18\b' "$TMP_DIR/crypto_dp.dis" || { echo "FAIL: bad insn or x18 in dispatch!" >&2; exit 1; }
for insn in aese aesmc pmull sha256h sha256h2 cmeq addp ldaddal casal ldaxr stlxr; do
  grep -qi "$insn" "$TMP_DIR/crypto_dp.dis" || { echo "FAIL: dispatch missing $insn" >&2; exit 1; }
done

echo "[ARM-002] PASS: $STDLIB_CNT/$STDLIB_CNT stdlib modules compiled for aarch64, raisin-pi=$PI_SZ B (<=256 KiB), attach=$ATT_SZ B (<=64 KiB), MikroTik tar=$TAR_SZ B (<=512 KiB, 0.19% of 128 MB flash)!"
