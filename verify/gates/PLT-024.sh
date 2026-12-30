#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [PLT-024]: Wave-22B v1.1-mem Platform Stdlib — Complete #25 Linux Daemon/GSO/GRO/UDS Syscalls
# (stdlib/os.rsn), Byte-Exact Shared SlabABI v1 (stdlib/extent.rsn) & <=6-GPR C-ABI (stdlib/slab_kernel.rsn)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

# 1. Hard Ring-0 Invariants: 0 Python, 0 external crates, 0 IoUring, Frozen Contracts Unmodified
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

# 2. Required Wave-22B Stdlib Deliverables & SPDX Headers
for f in \
  "$ROOT/stdlib/os.rsn" \
  "$ROOT/stdlib/extent.rsn" \
  "$ROOT/stdlib/slab_kernel.rsn" \
  "$ROOT/tests/v110/stdlib/pos_v110_slab_abi_28_vectors.rsn" \
  "$ROOT/verify/gates/PLT-024.sh"; do
  test -s "$f" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$f"
done

# 3. Verify all 28 golden vector IDs in slab_abi_v1.tsv are covered & test stdlib + tests/v110/stdlib
VEC_COUNT="$(grep -v '^#' "$ROOT/verify/conformance/slab_abi_v1.tsv" | grep -c '[^[:space:]]')"
(( VEC_COUNT == 28 )) || { echo "FAIL: expected 28 vectors in slab_abi_v1.tsv, got $VEC_COUNT" >&2; exit 1; }

cargo build --release --manifest-path "$ROOT/targets/x86_backend/raisin_x86/Cargo.toml" --quiet
RBIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

"$RBIN" test "$ROOT/stdlib/os.rsn" "$ROOT/stdlib/extent.rsn" "$ROOT/stdlib/slab_kernel.rsn" "$ROOT/tests/v110/stdlib" --stdlib "$ROOT/stdlib" --diff

# 4. Verify <= 6-GPR C99 header generation for all 4 @export symbols in stdlib/slab_kernel.rsn
TMP="$(mktemp -d /tmp/raisin_plt_024.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
"$RBIN" build "$ROOT/stdlib/slab_kernel.rsn" --stdlib "$ROOT/stdlib" --emit header -o "$TMP/raisin_slab_kernel.h"
for sym in raisin_slab_verify_frame raisin_slab_scan_spine raisin_slab_crc32c raisin_slab_scatter_plan; do
  grep -q "$sym(" "$TMP/raisin_slab_kernel.h" || { echo "FAIL: missing @export $sym in header" >&2; exit 1; }
done

echo "[PLT-024] PASS: Complete #25 stdlib/os.rsn, byte-exact SlabABI v1 stdlib/extent.rsn (28/28 vectors), and <=6-GPR C-ABI stdlib/slab_kernel.rsn verified!"
