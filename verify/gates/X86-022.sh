#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-022]: Wave-21 v1.0.1 5-Way Differential Parity (RefEval O0/O2/O3 == Native Scalar/AVX2/AVX-512/Dispatch),
# ISA Hygiene & Live Linux Silicon Verification for Issues #49-#56
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"
cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet

TMP="$(mktemp -d /tmp/raisin_x86_022.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

# Build standalone executable driver invoking all 8 Wave-21 issue kernels (#52, #49-#51, #53-#56)
cat >"$TMP/w21_drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::crypto_tls13;
import stdlib::json;

struct Msg4 { a: u64, b: u64, c: u64, d: u64 }
struct Ctx { keys: MutSlice<u8>, seq: u64 }

fn pmsg(buf: Slice<u8>, len: u64, tag: u64) -> Msg4 effect(pure)
    requires(buf.len >= len) ensures(result.a <= len)
{ return Msg4 { a: len, b: tag, c: tag +% 1u64, d: tag +% 2u64 }; }

fn chk_buf(buf: Slice<u8>, len: u64) -> u64 effect(pure) requires(buf.len >= len) { return len; }

fn run52(buf: Slice<u8>, len: u64) -> u64 effect(pure) requires(buf.len >= len) {
    let mut s: u64 = 0u64;
    let m0: Msg4 = pmsg(buf, len, 0u64); s = s +% m0.a +% m0.b;
    let m1: Msg4 = pmsg(buf, len, 1u64); s = s +% m1.a +% m1.b;
    let m2: Msg4 = pmsg(buf, len, 2u64); s = s +% m2.a +% m2.b;
    let m3: Msg4 = pmsg(buf, len, 3u64); s = s +% m3.a +% m3.b;
    let m4: Msg4 = pmsg(buf, len, 4u64); s = s +% m4.a +% m4.b;
    let m5: Msg4 = pmsg(buf, len, 5u64); s = s +% m5.a +% m5.b;
    let m6: Msg4 = pmsg(buf, len, 6u64); s = s +% m6.a +% m6.b;
    let m7: Msg4 = pmsg(buf, len, 7u64); s = s +% m7.a +% m7.b;
    let m8: Msg4 = pmsg(buf, len, 8u64); s = s +% m8.a +% m8.b;
    let m9: Msg4 = pmsg(buf, len, 9u64); s = s +% m9.a +% m9.b;
    let m10: Msg4 = pmsg(buf, len, 10u64); s = s +% m10.a +% m10.b;
    let m11: Msg4 = pmsg(buf, len, 11u64); s = s +% m11.a +% m11.b;
    let m12: Msg4 = pmsg(buf, len, 12u64); s = s +% m12.a +% m12.b;
    let m13: Msg4 = pmsg(buf, len, 13u64); s = s +% m13.a +% m13.b;
    let m14: Msg4 = pmsg(buf, len, 14u64); s = s +% m14.a +% m14.b;
    let m15: Msg4 = pmsg(buf, len, 15u64); s = s +% m15.a +% m15.b;
    let m16: Msg4 = pmsg(buf, len, 16u64); s = s +% m16.a +% m16.b;
    let m17: Msg4 = pmsg(buf, len, 17u64); s = s +% m17.a +% m17.b;
    let m18: Msg4 = pmsg(buf, len, 18u64); s = s +% m18.a +% m18.b;
    let m19: Msg4 = pmsg(buf, len, 19u64); s = s +% m19.a +% m19.b;
    let m20: Msg4 = pmsg(buf, len, 20u64); s = s +% m20.a +% m20.b;
    let m21: Msg4 = pmsg(buf, len, 21u64); s = s +% m21.a +% m21.b;
    let m22: Msg4 = pmsg(buf, len, 22u64); s = s +% m22.a +% m22.b;
    let m23: Msg4 = pmsg(buf, len, 23u64); s = s +% m23.a +% m23.b;
    let m24: Msg4 = pmsg(buf, len, 24u64); s = s +% m24.a +% m24.b;
    let m25: Msg4 = pmsg(buf, len, 25u64); s = s +% m25.a +% m25.b;
    let m26: Msg4 = pmsg(buf, len, 26u64); s = s +% m26.a +% m26.b;
    let m27: Msg4 = pmsg(buf, len, 27u64); s = s +% m27.a +% m27.b;
    let m28: Msg4 = pmsg(buf, len, 28u64); s = s +% m28.a +% m28.b;
    let m29: Msg4 = pmsg(buf, len, 29u64); s = s +% m29.a +% m29.b;
    let m30: Msg4 = pmsg(buf, len, 30u64); s = s +% m30.a +% m30.b;
    let m31: Msg4 = pmsg(buf, len, 31u64); s = s +% m31.a +% m31.b;
    return s +% chk_buf(buf, len);
}

fn seal(sa: inout Ctx) -> void effect(pure) requires(sa.keys.len >= 16u64) ensures(sa.keys.len >= 16u64) {
    sa.keys[15u64] = 0xA5u8;
    sa.keys = sa.keys[0u64..16u64];
    sa.seq = sa.seq +% 1u64;
}
fn take(sa: inout Ctx, fl: bool) -> void effect(pure) requires(sa.keys.len >= 16u64) ensures(sa.keys.len >= 16u64) {
    if fl { seal(sa); }
}
fn run50(wire: Slice<u8>, len: u64) -> u8 effect(pure) requires(wire.len >= len) {
    if len < 12u64 { return 0u8; }
    return wire[0u64] ^ wire[7u64];
}
fn run51(lut: Slice<u8>, v: u64) -> u8 effect(pure) requires(lut.len >= 64u64) requires(v < 256u64) {
    let hi: u64 = v >> 4u64;
    let lo: u64 = hi << 2u64;
    return lut[lo];
}
fn run53(doc: Slice<u8>, at: u64) -> u8 effect(pure) requires(at <= doc.len) {
    if at == doc.len { return 0u8; }
    return doc[at];
}
fn run56(doc: Slice<u8>, len: u64, at: u64, end: u64) -> u64 effect(pure)
    requires(end <= len) requires(at <= end) requires(doc.len >= len)
{
    let mut s: u64 = 0u64;
    let n: u64 = end - at;
    for i in 0..n {
        let idx: u64 = at + i;
        if idx < end { s = s +% (doc[idx] as u64); }
    }
    return s;
}

@verify(checked)
fn main() -> u64 effect(io) {
    arena a(16384u64) {
        let wire: Slice<u8> = "0123456789ABCDEF";
        if run52(wire, 12u64) != 892u64 { return 1u64; }
        let mut kb: MutSlice<u8> = a.alloc_slice::<u8>(32u64);
        let mut cx: Ctx = Ctx { keys: kb, seq: 0u64 };
        take(cx, true);
        if cx.keys[15u64] != 0xA5u8 || cx.seq != 1u64 { return 2u64; }
        if run50(wire, 16u64) != (b'0' ^ b'7') { return 3u64; }
        let mut lut: MutSlice<u8> = a.alloc_slice::<u8>(64u64);
        for i in 0..64u64 { lut[i] = i as u8; }
        if run51(lut, 0xABu64) != 40u8 { return 4u64; }
        if run53(wire, 15u64) != b'F' || run53(wire, 16u64) != 0u8 { return 5u64; }
        if run56(wire, 12u64, 2u64, 6u64) != 206u64 { return 6u64; }

        // #55 TLS 1.3 ALPN wire + EE validation
        let mut st: MutSlice<u8> = a.alloc_slice::<u8>(crypto_tls13::TLS13_STATE_SIZE);
        let mut r96: MutSlice<u8> = a.alloc_slice::<u8>(96u64);
        for i in 0..96u64 { r96[i] = (i +% 5u64) as u8; }
        let mut ch1: MutSlice<u8> = a.alloc_slice::<u8>(512u64);
        let mut ch0: MutSlice<u8> = a.alloc_slice::<u8>(512u64);
        let n1: u64 = crypto_tls13::tls13_client_build_hello(st, "zenpi.local", r96, ch1, 0u64);
        let n0: u64 = crypto_tls13::tls13_client_build_hello_ex(st, "zenpi.local", "", r96, ch0, 0u64);
        if n1 == 0u64 || n1 != n0 +% 15u64 { return 7u64; }

        // #54 JSON readers + escaping writer round-trip
        let doc: Slice<u8> = "{\"a\":{\"n\":-42,\"s\":\"x\\n\\\"y\"},\"v\":[1,2,3],\"rm\":0}";
        let sp: json::JsonSpan = json::json_find(doc, "a.n");
        if !sp.found { return 8u64; }
        let nr: json::JsonNumResult = json::json_number(doc, sp.start, sp.end);
        if !nr.ok || nr.val_i64 != -42i64 { return 9u64; }
        let mut out: MutSlice<u8> = a.alloc_slice::<u8>(256u64);
        let mut wp: u64 = 0u64;
        out[wp] = b'{'; wp = wp +% 1u64;
        let cp: i64 = json::json_copy_members_except(doc, 0u64, doc.len, "rm", out, wp, false);
        if cp <= 0i64 { return 10u64; }
        wp = wp +% (cp as u64);
        out[wp] = b'}'; wp = wp +% 1u64;
        let out_s: Slice<u8> = out[0u64..wp];
        if json::json_value_end(out_s, 0u64, out_s.len) != out_s.len { return 11u64; }
    }
    return 0u64;
}
EOF

# 1. Cross-compile all 4 x86-64 CPU profiles (ET_EXEC + ET_REL) and check strict ISA hygiene
for mode in scalar avx2 avx512 dispatch; do
  "$BIN" build "$TMP/w21_drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info -o "$TMP/w21_$mode.elf"
  "$BIN" build "$TMP/w21_drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info --emit obj -o "$TMP/w21_$mode.o"
done

if command -v objdump >/dev/null 2>&1; then
  ! objdump -d "$TMP/w21_scalar.elf" | grep -Eq '\b(ymm|zmm)[0-9]' || { echo "FAIL: vector reg in scalar ELF" >&2; exit 1; }
  ! objdump -d "$TMP/w21_avx2.elf" | grep -Eq '\bzmm[0-9]' || { echo "FAIL: ZMM reg in avx2 ELF" >&2; exit 1; }
fi

# 2. Live Linux x86-64 Silicon Execution (Zen 4 AVX-512 & EPYC AVX2) if reachable via SSH
SILICON_RECEIPT="offline_local_cross_compile_and_refeval"
if ssh -o BatchMode=yes -o ConnectTimeout=3 sansha@192.168.50.228 'true' 2>/dev/null; then
  RDIR="/tmp/raisin_w21_$$"
  ssh -o BatchMode=yes sansha@192.168.50.228 "mkdir -p $RDIR"
  scp -q -o BatchMode=yes "$TMP"/w21_scalar.elf "$TMP"/w21_avx2.elf "$TMP"/w21_avx512.elf "$TMP"/w21_dispatch.elf "sansha@192.168.50.228:$RDIR/"
  ssh -o BatchMode=yes sansha@192.168.50.228 "chmod +x $RDIR/w21_*.elf && rc=0; for b in $RDIR/w21_scalar.elf $RDIR/w21_avx2.elf $RDIR/w21_avx512.elf $RDIR/w21_dispatch.elf; do \"\$b\" || { rc=\$?; break; }; done; rm -rf $RDIR; exit \$rc"
  SILICON_RECEIPT="live_zen4_avx512_192.168.50.228_4of4_exit0"
fi
if ssh -o BatchMode=yes -o ConnectTimeout=3 sansha@192.168.50.55 'true' 2>/dev/null; then
  RDIR="/tmp/raisin_w21_55_$$"
  ssh -o BatchMode=yes sansha@192.168.50.55 "mkdir -p $RDIR"
  scp -q -o BatchMode=yes "$TMP"/w21_scalar.elf "$TMP"/w21_avx2.elf "$TMP"/w21_dispatch.elf "sansha@192.168.50.55:$RDIR/"
  ssh -o BatchMode=yes sansha@192.168.50.55 "chmod +x $RDIR/w21_*.elf && rc=0; for b in $RDIR/w21_scalar.elf $RDIR/w21_avx2.elf $RDIR/w21_dispatch.elf; do \"\$b\" || { rc=\$?; break; }; done; rm -rf $RDIR; exit \$rc"
  SILICON_RECEIPT="${SILICON_RECEIPT}+live_epyc_avx2_192.168.50.55_3of3_exit0"
fi

# 3. Full 5-Way Differential Corpus Verification across ALL stdlib + tests (incl. tests/v101)
"$BIN" test stdlib tests --stdlib "$ROOT/stdlib" --diff --recursion-limit 8192
echo "=== [X86-022] PASSED (silicon=$SILICON_RECEIPT) ==="
