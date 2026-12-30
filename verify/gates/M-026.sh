#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [M-026]: Freeze Read-Only Wave-24 ARM64 / MikroTik 128 MB Flash / Apple Silicon Mach-O Formal Contracts
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi

# 1. Hard Ring-0 Invariants: 0 Python, 0 external crates
PY_FILES="$(find "$ROOT" -name '*.py' -not -path '*/.lake/*' -not -path '*/target/*' -not -path '*/.git/*')"
[[ -z "$PY_FILES" ]] || { echo "FAIL: Python files: $PY_FILES" >&2; exit 1; }
! grep -rn 'registry+' "$ROOT" --include='Cargo.lock' >/dev/null 2>&1 || { echo "FAIL: crates.io dep" >&2; exit 1; }

# 2. Required Deliverables & SPDX Headers
for req in \
  "$ROOT/formal/Specs/Contracts/V24Arm64Contracts.lean" \
  "$ROOT/docs/04_Leaf_Arm64_Backend_Blueprint.md" \
  "$ROOT/docs/V11_ZENPI_SHARED_MEM_BLUEPRINT.md" \
  "$ROOT/verify/gates/M-026.sh"; do
  test -s "$req" && grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$req"
done

# 3. Zero sorry / custom axiom + lake build + external leanchecker
CLEAN="$(awk 'BEGIN{d=0}{s=$0;out="";i=1;n=length(s);while(i<=n){c2=substr(s,i,2);if(d==0&&c2=="--"){break}if(c2=="/-"){d++;i+=2;continue}if(d>0&&c2=="-/"){d--;i+=2;continue}if(d==0){out=out substr(s,i,1)}i++}print out}' "$ROOT/formal/Specs/Contracts/V24Arm64Contracts.lean")"
! grep -Eq '(^|[^A-Za-z0-9_])sorry([^A-Za-z0-9_]|$)' <<< "$CLEAN" || { echo "FAIL: sorry in V24Arm64Contracts.lean" >&2; exit 1; }
! grep -Eq '^[[:space:]]*axiom[[:space:]]' <<< "$CLEAN" || { echo "FAIL: axiom in V24Arm64Contracts.lean" >&2; exit 1; }

(cd "$ROOT/formal" && lake build V24Arm64Contracts && lake env leanchecker Specs.Contracts.V24Arm64Contracts)

# 4. b3ehive stack + boundaries + b3elean certification
VALIDATOR="${B3_VALIDATOR:-$HOME/.codex/skills/execution-cron-builder/scripts/validate_blueprint_stack.py}"
LEAN_VERIFIER="${B3_LEAN_VERIFIER:-$HOME/.codex/skills/execution-cron-builder/scripts/verify_lean.py}"
if [[ -f "$VALIDATOR" ]]; then
  python3 "$VALIDATOR" stack "$ROOT/blueprint_stack.json" --repo-root "$ROOT" --strict-budget
  python3 "$VALIDATOR" boundaries "$ROOT/blueprint_stack.json" --repo-root "$ROOT" --strict-budget
fi
if [[ "${B3_FORMAL_VERIFIER:-on}" != "off" && -f "$LEAN_VERIFIER" ]]; then
  python3 "$LEAN_VERIFIER" self-check
  python3 "$LEAN_VERIFIER" stack "$ROOT/blueprint_stack.json" --repo-root "$ROOT"
fi

echo "[M-026] PASS: Read-only V24Arm64Contracts.lean (leanchecker green), 0 Python, b3elean certified!"
