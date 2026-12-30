#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-026]: Wave-23B v1.2-pi Freestanding Zygote tools/raisin_pi/ Shared-Overhead Agent Runtime
# & <= 96 KiB UDS-PTY Thin Attach Client (Arena.freeze() + ExtentPool + epoll /btw + post-fork FD/entropy isolation)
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

# 2. Required Wave-23B Deliverables & SPDX Headers
for f in \
  "$ROOT/tools/raisin_pi/session_slab.rsn" \
  "$ROOT/tools/raisin_pi/zygote.rsn" \
  "$ROOT/tools/raisin_pi/main.rsn" \
  "$ROOT/tools/raisin_pi/attach.rsn" \
  "$ROOT/tests/v120/raisin_pi/pos_v120_raisin_pi_e2e.rsn" \
  "$ROOT/verify/gates/PLT-026.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

# 3. Build raisin CLI, prove & test tools/raisin_pi/ + tests/v120/raisin_pi/, verify static binary sizes!
cargo build --release --manifest-path "$ROOT/targets/x86_backend/raisin_x86/Cargo.toml" --quiet
RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

"$RBIN" check "$ROOT/tools/raisin_pi/main.rsn" --stdlib "$ROOT/stdlib"
"$RBIN" check "$ROOT/tools/raisin_pi/attach.rsn" --stdlib "$ROOT/stdlib"
"$RBIN" test "$ROOT/tests/v120/raisin_pi" --stdlib "$ROOT/stdlib" --diff

TMP="$(mktemp -d /tmp/raisin_plt_026.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

"$RBIN" build "$ROOT/tools/raisin_pi/main.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch -o "$TMP/raisin-pi"
"$RBIN" build "$ROOT/tools/raisin_pi/attach.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch -o "$TMP/raisin-pi-attach"

PI_BYTES="$(wc -c < "$TMP/raisin-pi" | tr -d ' ')"
ATT_BYTES="$(wc -c < "$TMP/raisin-pi-attach" | tr -d ' ')"
echo "PLT-026 static ELF64 sizes: raisin-pi=${PI_BYTES} B, raisin-pi-attach=${ATT_BYTES} B"
(( ATT_BYTES <= 98304 )) || { echo "FAIL: raisin-pi-attach ${ATT_BYTES} B > 96 KiB (98304 B)" >&2; exit 1; }

# Run freestanding RefEval self-verification of both tools/raisin_pi/main.rsn and attach.rsn (assert Int(0)!)
PI_REF_OUT="$("$RBIN" run "$ROOT/tools/raisin_pi/main.rsn" --stdlib "$ROOT/stdlib" --ref)"
ATT_REF_OUT="$("$RBIN" run "$ROOT/tools/raisin_pi/attach.rsn" --stdlib "$ROOT/stdlib" --ref)"
echo "PLT-026 RefEval: raisin-pi=$PI_REF_OUT raisin-pi-attach=$ATT_REF_OUT"
[[ "$PI_REF_OUT" == "Int(0)" ]] || { echo "FAIL: raisin-pi RefEval returned $PI_REF_OUT" >&2; exit 1; }
[[ "$ATT_REF_OUT" == "Int(0)" ]] || { echo "FAIL: raisin-pi-attach RefEval returned $ATT_REF_OUT" >&2; exit 1; }

echo "[PLT-026] PASS: Freestanding Zygote tools/raisin_pi/ (${PI_BYTES} B) & UDS-PTY attach client (${ATT_BYTES} B <= 96 KiB) proven, built & RefEval verified!"
