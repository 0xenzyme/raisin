#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-025]: Wave-23A v1.2-pi Crypto & Net Platform — Complete #7 (AES-NI + 4-Block VAES +
# PCLMULQDQ/VPCLMULQDQ GCM, NIST SP 800-38D KATs 1-4), Production TLS 1.3 (16B-Key 0x1301,
# RSA-2048 e=65537 PKCS#1+PSS / P-256 + Fail-Closed .roslab SPKI Pins, NewSessionTicket 0x04 Skip,
# 16 KiB Multi-Record HS Buffer, tls13_seal_gather), stdlib/dns.rsn & stdlib/http1.rsn
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

# 1. Hard Ring-0 Invariants + Frozen Read-Only Contract Check
PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }
! grep -rn 'IoUring' "$ROOT/platform" "$ROOT/targets" --include='*.rs' >/dev/null 2>&1 || { echo "FAIL: IoUring found" >&2; exit 1; }
for frozen in formal/Specs/Contracts/V20_22Contracts.lean verify/conformance/slab_abi_v1.tsv; do
  if git -C "$ROOT" status --porcelain -- "$frozen" | grep -q '^ M'; then
    echo "FAIL: frozen $frozen was modified!" >&2
    exit 1
  fi
done

# 2. Required Wave-23A Deliverables & SPDX Headers
for f in \
  "$ROOT/platform/raisin_core/src/mir.rs" \
  "$ROOT/platform/raisin_core/src/ref_eval.rs" \
  "$ROOT/platform/raisin_prove_opt/src/prover.rs" \
  "$ROOT/stdlib/crypto_aes.rsn" \
  "$ROOT/stdlib/crypto_tls13.rsn" \
  "$ROOT/stdlib/dns.rsn" \
  "$ROOT/stdlib/http1.rsn" \
  "$ROOT/tests/v120/net/pos_v120_aes_tls13_dns_http1.rsn" \
  "$ROOT/verify/gates/PLT-025.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

# Verify tls13_seal_gather NEVER invokes plaintext tcp_writev2!
! grep -v '^[[:space:]]*//' "$ROOT/stdlib/crypto_tls13.rsn" | grep -n 'tcp_writev2' >/dev/null 2>&1 || {
  echo "FAIL: plaintext tcp_writev2 call found in stdlib/crypto_tls13.rsn" >&2
  exit 1
}

# 3. Platform unit tests + CLI build + Differential tests on crypto_aes, crypto_tls13, dns, http1 & tests/v120/net
cargo test --manifest-path "$ROOT/platform/raisin_core/Cargo.toml" --quiet
cargo test --manifest-path "$ROOT/platform/raisin_prove_opt/Cargo.toml" --quiet
cargo build --release --manifest-path "$ROOT/targets/x86_backend/raisin_x86/Cargo.toml" --quiet
RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

"$RBIN" test \
  "$ROOT/stdlib/crypto_aes.rsn" \
  "$ROOT/stdlib/crypto_tls13.rsn" \
  "$ROOT/stdlib/dns.rsn" \
  "$ROOT/stdlib/http1.rsn" \
  "$ROOT/tests/v120/net" \
  --stdlib "$ROOT/stdlib" --diff

echo "[PLT-025] PASS: AES-NI/VAES/GHASH MIR+RefEval+Prover (NIST SP 800-38D TC1-4), 16B-Key 0x1301 TLS 1.3, RSA-2048 PKCS#1+PSS/P-256 + Fail-Closed .roslab SPKI Pins, NST 0x04 Skip, tls13_seal_gather, DNS & HTTP/1.1 verified!"
