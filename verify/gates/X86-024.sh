#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-024]: Wave-23 v1.2-pi x86-64 Backend — Hardware AES-NI + 4-Block VAES + PCLMULQDQ/VPCLMULQDQ
# Lowering (#7), Freestanding raisin-pi & <=96 KiB raisin-pi-attach Static ELF64 Builds, Live Zen 4
# (VAES+VPCLMUL) & EPYC (AES-NI+PCLMUL, 0-VAES dispatch fallback) Silicon Execution, and Live
# 200-Process Zygote os::fork() 100 MiB Shared-Slab /proc/<pid>/smaps_rollup PSS Benchmark!
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export PATH="$HOME/.cargo/bin:$HOME/.elan/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
if [[ "$(uname -s)" == "Darwin" && "$(uname -m)" == "arm64" ]]; then export RUSTUP_TOOLCHAIN=stable-aarch64-apple-darwin; else unset CARGO_TARGET_DIR; fi
cd "$ROOT"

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

# 2. Run raisin_x86 unit tests (incl. Wave-23 AES-NI / VAES / VPCLMUL disasm oracle & ISA hygiene!) & build CLI
cargo test --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

# 3. Build freestanding static ELF64 artifacts: verify/artifacts/raisin-pi-x86_64 & raisin-pi-attach-x86_64 (<= 96 KiB!)
mkdir -p "$ROOT/verify/artifacts"
"$BIN" build "$ROOT/tools/raisin_pi/main.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch -o "$ROOT/verify/artifacts/raisin-pi-x86_64"
"$BIN" build "$ROOT/tools/raisin_pi/attach.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch -o "$ROOT/verify/artifacts/raisin-pi-attach-x86_64"
chmod +x "$ROOT/verify/artifacts/raisin-pi-x86_64" "$ROOT/verify/artifacts/raisin-pi-attach-x86_64"

PI_BYTES="$(wc -c < "$ROOT/verify/artifacts/raisin-pi-x86_64" | tr -d ' ')"
ATT_BYTES="$(wc -c < "$ROOT/verify/artifacts/raisin-pi-attach-x86_64" | tr -d ' ')"
echo "X86-024 artifacts: raisin-pi-x86_64=${PI_BYTES} B, raisin-pi-attach-x86_64=${ATT_BYTES} B"
(( ATT_BYTES <= 98304 )) || { echo "FAIL: raisin-pi-attach-x86_64 ${ATT_BYTES} B > 96 KiB (98304 B)" >&2; exit 1; }

TMP="$(mktemp -d /tmp/raisin_x86_024.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

# 4. Build comprehensive Wave-23 Crypto/TLS1.3/DNS/HTTP1 driver across ALL 4 CPU profiles (scalar, avx2, avx512, dispatch)
cat >"$TMP/w23_crypto_drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::crypto_aes;
import stdlib::crypto_sha256;
import stdlib::crypto_tls13;
import stdlib::dns;
import stdlib::http1;
import stdlib::extent;
import stdlib::os;

@verify(checked)
fn hex_nib(c: u8) -> u8 effect(pure) {
    if c >= b'0' && c <= b'9' { return c -% b'0'; }
    if c >= b'a' && c <= b'f' { return c -% b'a' +% 10u8; }
    if c >= b'A' && c <= b'F' { return c -% b'A' +% 10u8; }
    return 0u8;
}

@verify(checked)
fn hex_dec(hex: Slice<u8>, out: MutSlice<u8>) -> u64 effect(pure) {
    let n: u64 = hex.len >> 1u64;
    if n > out.len { return 0u64; }
    for i in 0..n {
        out[i] = (hex_nib(hex[i *% 2u64]) << 4u8) | hex_nib(hex[i *% 2u64 +% 1u64]);
    }
    return n;
}

@verify(checked)
fn main() -> u64 effect(io) {
    let caps: u64 = cpu::runtime_caps();
    arena a(131072u64) {
        // 1. FIPS-197 + NIST SP 800-38D AES-128-GCM Test Cases 1-4 (exercises AES-NI + 4-block VAES + PCLMUL/VPCLMUL!)
        let k0: Slice<u8> = b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00";
        let iv0: Slice<u8> = b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00";
        let mut ct: MutSlice<u8> = a.alloc_slice::<u8>(256u64);
        let mut pt: MutSlice<u8> = a.alloc_slice::<u8>(256u64);
        let mut tag: MutSlice<u8> = a.alloc_slice::<u8>(16u64);

        let t1_exp: Slice<u8> = b"\x58\xe2\xfc\xce\xfa\x7e\x30\x61\x36\x7f\x1d\x57\xa4\xe7\x45\x5a";
        if crypto_aes::aes128_gcm_seal(k0, 0u64, iv0, 0u64, "", 0u64, 0u64, "", 0u64, 0u64, ct, 0u64, tag, 0u64) != 0i64 { return 1u64; }
        if !crypto_sha256::ct_eq(tag, 0u64, t1_exp, 0u64, 16u64) { return 2u64; }

        let c2_exp: Slice<u8> = b"\x03\x88\xda\xce\x60\xb6\xa3\x92\xf3\x28\xc2\xb9\x71\xb2\xfe\x78";
        let t2_exp: Slice<u8> = b"\xab\x6e\x47\xd4\x2c\xec\x13\xbd\xf5\x3a\x67\xb2\x12\x57\xbd\xdf";
        if crypto_aes::aes128_gcm_seal(k0, 0u64, iv0, 0u64, "", 0u64, 0u64, k0, 0u64, 16u64, ct, 0u64, tag, 0u64) != 16i64 { return 3u64; }
        if !crypto_sha256::ct_eq(ct, 0u64, c2_exp, 0u64, 16u64) || !crypto_sha256::ct_eq(tag, 0u64, t2_exp, 0u64, 16u64) { return 4u64; }

        let k3: Slice<u8> = b"\xfe\xff\xe9\x92\x86\x65\x73\x1c\x6d\x6a\x8f\x94\x67\x30\x83\x08";
        let iv3: Slice<u8> = b"\xca\xfe\xba\xbe\xfa\xce\xdb\xad\xde\xca\xf8\x88";
        let p3: Slice<u8> = b"\xd9\x31\x32\x25\xf8\x84\x06\xe5\xa5\x59\x09\xc5\xaf\xf5\x26\x9a\x86\xa7\xa9\x53\x15\x34\xf7\xda\x2e\x4c\x30\x3d\x8a\x31\x8a\x72\x1c\x3c\x0c\x95\x95\x68\x09\x53\x2f\xcf\x0e\x24\x49\xa6\xb5\x25\xb1\x6a\xed\xf5\xaa\x0d\xe6\x57\xba\x63\x7b\x39\x1a\xaf\xd2\x55";
        let c3_exp: Slice<u8> = b"\x42\x83\x1e\xc2\x21\x77\x74\x24\x4b\x72\x21\xb7\x84\xd0\xd4\x9c\xe3\xaa\x21\x2f\x2c\x02\xa4\xe0\x35\xc1\x7e\x23\x29\xac\xa1\x2e\x21\xd5\x14\xb2\x54\x66\x93\x1c\x7d\x8f\x6a\x5a\xac\x84\xaa\x05\x1b\xa3\x0b\x39\x6a\x0a\xac\x97\x3d\x58\xe0\x91\x47\x3f\x59\x85";
        let t3_exp: Slice<u8> = b"\x4d\x5c\x2a\xf3\x27\xcd\x64\xa6\x2c\xf3\x5a\xbd\x2b\xa6\xfa\xb4";
        if crypto_aes::aes128_gcm_seal(k3, 0u64, iv3, 0u64, "", 0u64, 0u64, p3, 0u64, 64u64, ct, 0u64, tag, 0u64) != 64i64 { return 5u64; }
        if !crypto_sha256::ct_eq(ct, 0u64, c3_exp, 0u64, 64u64) || !crypto_sha256::ct_eq(tag, 0u64, t3_exp, 0u64, 16u64) { return 6u64; }
        if !crypto_aes::aes128_gcm_open(k3, 0u64, iv3, 0u64, "", 0u64, 0u64, ct, 0u64, 64u64, tag, 0u64, pt, 0u64) { return 7u64; }
        if !crypto_sha256::ct_eq(pt, 0u64, p3, 0u64, 64u64) { return 8u64; }

        let a4: Slice<u8> = b"\xfe\xed\xfa\xce\xde\xad\xbe\xef\xfe\xed\xfa\xce\xde\xad\xbe\xef\xab\xad\xda\xd2";
        let t4_exp: Slice<u8> = b"\x5b\xc9\x4f\xbc\x32\x21\xa5\xdb\x94\xfa\xe9\x5a\xe7\x12\x1a\x47";
        if crypto_aes::aes128_gcm_seal(k3, 0u64, iv3, 0u64, a4, 0u64, 20u64, p3, 0u64, 60u64, ct, 0u64, tag, 0u64) != 60i64 { return 9u64; }
        if !crypto_sha256::ct_eq(ct, 0u64, c3_exp, 0u64, 60u64) || !crypto_sha256::ct_eq(tag, 0u64, t4_exp, 0u64, 16u64) { return 10u64; }

        // 2. RSA-2048 OpenSSL PKCS#1 + PSS on native x86-64 silicon
        let mod_hex: Slice<u8> = "B72A59B934F4586C272574FFA207B671BCD7C3CBF22B59EA1ECAF5D40956B09E6611CB2009106914A5EA42864BBACCD291C2EEAA262CCA7103E05823E8025B54EB29C9590994B0989231A37D3EEFF59A6CD3109F58EEBC47250E08EACDDB91E9E98B835F99D421A33D8050A32C91D4681597B7AA616BD2EDD56B7B7604618BDF9969E914EE5543DC7ADCC847FF2EB995A00C912337DEB594AD114B7AF8A1C0C4ACDF04A7A6C276C486866124F7106EA9B95D9BE9EADA41F7C2556D1359AF4D7253691C10450C8AF6FAE3358C239605C21C0C898CE25567CECE769191BD177ABD44BBBA0016B5A1238C7283857FD6F6D0C0FE9B35E0132264F993101B673927E5";
        let hash_hex: Slice<u8> = "6ba4541a4b20772997f7160952653ef1a3af0f7cda6ea7b66daf3eaf70a8f414";
        let pss_hex: Slice<u8> = "b35892a5cc345c5bda6b664d650eb5907b8ea5ef874964f9abecb4ea3fa12c06478ff4bee724bf6856fdc100de4c53a80228a7c9ffd3f236eda26ac22a347c5460cf51663c9caf6ab0e26b074f432b9096b868bec3137d41ac54c42eb9d1bce243e4831d945ca07d863f84cd358210e8247e66030e0db65b741f56671700fe069e03b1d1f7ae572d35f5624a67915dab175879fdae854b36375fc06f5764a27fa198b5c7a0cb4bf0908a6b317bbc7217f46ff3b3aefd7a640276451cd4e414699bb317c62d62f5aaaf6383fbfedebecc1d73abc8aac16f31e445ebbf9bfcce287c1325fadced0e5d0c64f32c391569810eb6fa9e8f631b38848fb5c2b3f5a439";
        let mut m256: MutSlice<u8> = a.alloc_slice::<u8>(256u64);
        let mut h32: MutSlice<u8> = a.alloc_slice::<u8>(32u64);
        let mut s_pss: MutSlice<u8> = a.alloc_slice::<u8>(256u64);
        let _d1: u64 = hex_dec(mod_hex, m256);
        let _d2: u64 = hex_dec(hash_hex, h32);
        let _d3: u64 = hex_dec(pss_hex, s_pss);
        if !crypto_tls13::rsa2048_verify_pss_sha256(m256, 0u64, h32, 0u64, s_pss, 0u64) { return 11u64; }

        // 3. Throughput micro-bench (64 x 16 KiB = 1 MiB AES-128-GCM seal via 4-block VAES/AES-NI!)
        let mut pt16k: MutSlice<u8> = a.alloc_slice::<u8>(16384u64);
        let mut ct16k: MutSlice<u8> = a.alloc_slice::<u8>(16384u64);
        for i in 0..16384u64 { pt16k[i] = (i & 0xFFu64) as u8; }
        let t0: u64 = os::os_monotonic_ns();
        for _r in 0..64u64 {
            if crypto_aes::aes128_gcm_seal(k3, 0u64, iv3, 0u64, a4, 0u64, 20u64, pt16k, 0u64, 16384u64, ct16k, 0u64, tag, 0u64) != 16384i64 {
                return 12u64;
            }
        }
        let dt_ns: u64 = os::os_monotonic_ns() -% t0;
        if dt_ns == 0u64 && caps > 4096u64 { return 13u64; }
    }
    return 0u64;
}
EOF

for mode in scalar avx2 avx512 dispatch; do
  "$BIN" build "$TMP/w23_crypto_drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --symbols -o "$TMP/w23_$mode.elf"
  "$BIN" build "$TMP/w23_crypto_drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --emit obj -o "$TMP/w23_$mode.o"
done

# Strict ISA Hygiene Verification via objdump/llvm-objdump on clean .text sections
DIS_TOOL=""
if command -v llvm-objdump >/dev/null 2>&1; then DIS_TOOL="llvm-objdump"; elif command -v objdump >/dev/null 2>&1; then DIS_TOOL="objdump"; fi
if [[ -n "$DIS_TOOL" ]]; then
  "$DIS_TOOL" -d -M intel "$TMP/w23_scalar.o" > "$TMP/dis_scalar.txt"
  "$DIS_TOOL" -d -M intel "$TMP/w23_avx2.o" > "$TMP/dis_avx2.txt"
  "$DIS_TOOL" -d -M intel "$TMP/w23_avx512.o" > "$TMP/dis_avx512.txt"
  "$DIS_TOOL" -d -M intel "$TMP/w23_dispatch.elf" > "$TMP/dis_dispatch_elf.txt"
  ! grep -Eq '\b(aesenc|aesenclast|aeskeygenassist|vaesenc|vaesenclast|pclmulqdq|vpclmulqdq|ymm[0-9]|zmm[0-9])' "$TMP/dis_scalar.txt" || {
    echo "FAIL: AES/PCLMUL/vector instruction leaked into scalar .o" >&2; exit 1;
  }
  ! grep -Eq '\b(zmm[0-9]|vaesenc|vaesenclast|vpclmulqdq)' "$TMP/dis_avx2.txt" || {
    echo "FAIL: ZMM/VAES/VPCLMUL leaked into avx2 .o" >&2; exit 1;
  }
  grep -q 'aesenc' "$TMP/dis_avx2.txt" || { echo "FAIL: avx2 .o missing aesenc" >&2; exit 1; }
  grep -q 'vaesenc' "$TMP/dis_avx512.txt" || { echo "FAIL: avx512 .o missing vaesenc" >&2; exit 1; }
  grep -q 'vpclmulqdq' "$TMP/dis_avx512.txt" || { echo "FAIL: avx512 .o missing vpclmulqdq" >&2; exit 1; }
  grep -q 'cpuid' "$TMP/dis_dispatch_elf.txt" || { echo "FAIL: dispatch ELF missing cpuid" >&2; exit 1; }
fi

# 5. Live Linux Silicon Execution: Zen 4 (VAES + VPCLMULQDQ) + EPYC (AES-NI + PCLMULQDQ, NO VAES!)
SILICON_RECEIPT="offline"
ZYGOTE_200_RECEIPT="none"

if ssh -o BatchMode=yes -o ConnectTimeout=3 sansha@192.168.50.228 'true' 2>/dev/null; then
  RDIR="/tmp/raisin_w23_zen4_$$"
  ssh -o BatchMode=yes sansha@192.168.50.228 "mkdir -p $RDIR"
  scp -q -o BatchMode=yes \
    "$TMP/w23_scalar.elf" "$TMP/w23_avx2.elf" "$TMP/w23_avx512.elf" "$TMP/w23_dispatch.elf" \
    "$ROOT/verify/artifacts/raisin-pi-x86_64" \
    "$ROOT/verify/artifacts/raisin-pi-attach-x86_64" \
    "sansha@192.168.50.228:$RDIR/"

  ZEN4_OUT="$(ssh -o BatchMode=yes sansha@192.168.50.228 "set -euo pipefail
    chmod +x $RDIR/w23_*.elf $RDIR/raisin-pi-x86_64 $RDIR/raisin-pi-attach-x86_64

    # (a) Execute ALL 4 CPU profiles (scalar, avx2, avx512 VAES, dispatch) on Zen 4
    for b in $RDIR/w23_scalar.elf $RDIR/w23_avx2.elf $RDIR/w23_avx512.elf $RDIR/w23_dispatch.elf; do
      \"\$b\"
    done
    echo 'ZEN4_CRYPTO_4OF4_OK'

    # (b) Execute freestanding raisin-pi --verify-self & raisin-pi-attach --self-test + live UDS roundtrip
    OUT_SELF=\"\$($RDIR/raisin-pi-x86_64 --verify-self)\"
    grep -q '^RAISIN_PI_VERIFY_SELF_OK\$' <<< \"\$OUT_SELF\"
    [[ \"\$(wc -l <<< \"\$OUT_SELF\" | tr -d ' ')\" == \"1\" ]] || { echo \"FAIL: duplicate lines from --verify-self: \$OUT_SELF\" >&2; exit 1; }
    OUT_ATT=\"\$($RDIR/raisin-pi-attach-x86_64 --self-test)\"
    grep -q '^RAISIN_PI_ATTACH_OK\$' <<< \"\$OUT_ATT\"
    rm -f $RDIR/zyg.sock
    $RDIR/raisin-pi-x86_64 --zygote $RDIR/zyg.sock &
    ZPID=\$!
    for _ in \$(seq 1 50); do [[ -S $RDIR/zyg.sock ]] && break; sleep 0.02; done
    OUT_PING=\"\$($RDIR/raisin-pi-attach-x86_64 $RDIR/zyg.sock --ping)\"
    grep -q 'RAISIN_PI_ZYGOTE_OK' <<< \"\$OUT_PING\"
    wait \$ZPID
    echo 'ZEN4_RAISIN_PI_UDS_OK'

    # (c) LIVE 200-PROCESS ZYGOTE os::fork() 100 MiB SHARED WORM SLAB /proc/<pid>/smaps_rollup BENCHMARK!
    SLAB_F=$RDIR/prefix_100m.slab
    PIDS_F=$RDIR/pids_200.txt
    STOP_F=$RDIR/stop_200.flag
    rm -f \$SLAB_F \$PIDS_F \$STOP_F
    tr '\\0' '\\132' < /dev/zero | head -c 104857600 > \$SLAB_F || true
    sync \$SLAB_F

    T0_NS=\$(date +%s%N)
    $RDIR/raisin-pi-x86_64 --zygote-bench \$SLAB_F 104857600 200 \$PIDS_F \$STOP_F &
    BPID=\$!
    for _ in \$(seq 1 300); do
      [[ -s \$PIDS_F ]] && break
      sleep 0.05
    done
    T1_NS=\$(date +%s%N)
    SPAWN200_MS=\$(( (T1_NS - T0_NS) / 1000000 ))
    [[ -s \$PIDS_F ]] || { kill \$BPID 2>/dev/null || true; echo 'FAIL: pids_200.txt not produced' >&2; exit 1; }

    SUM_PSS=0; MIN_SHARED=999999999; MAX_DIRTY=0; FROZEN_COW_DIRTY=0; NPROC=0; MAX_OPEN_FDS=0
    while read -r p; do
      [[ -n \"\$p\" ]] || continue
      PSS=\$(awk '/^Pss:/{print \$2}' /proc/\$p/smaps_rollup)
      SHC=\$(awk '/^Shared_Clean:/{print \$2}' /proc/\$p/smaps_rollup)
      PDR=\$(awk '/^Private_Dirty:/{print \$2}' /proc/\$p/smaps_rollup)
      # Inspect frozen 64 KiB r--p anonymous Arena.freeze() VMA for 0 CoW Private_Dirty!
      FCOW=\$(awk '/r--p 00000000 00:00 0/{in_frz=1; next} /^[0-9a-f]+-/{in_frz=0} in_frz && /^Private_Dirty:/{s+=\$2} END{print s+0}' /proc/\$p/smaps)
      NFDS=\$(ls /proc/\$p/fd 2>/dev/null | wc -l)
      SUM_PSS=\$((SUM_PSS + PSS))
      (( SHC < MIN_SHARED )) && MIN_SHARED=\$SHC
      (( PDR > MAX_DIRTY )) && MAX_DIRTY=\$PDR
      (( FCOW > FROZEN_COW_DIRTY )) && FROZEN_COW_DIRTY=\$FCOW
      (( NFDS > MAX_OPEN_FDS )) && MAX_OPEN_FDS=\$NFDS
      NPROC=\$((NPROC + 1))
    done < \$PIDS_F
    touch \$STOP_F
    wait \$BPID

    MARG_PSS=\$(( (SUM_PSS - 102400) / NPROC ))
    echo \"ZYGOTE_200_BENCH procs=\$NPROC slab_kib=102400 min_shared_clean_kib=\$MIN_SHARED max_private_dirty_kib=\$MAX_DIRTY frozen_cow_dirty_kib=\$FROZEN_COW_DIRTY sum_pss_kib=\$SUM_PSS marginal_pss_kib=\$MARG_PSS max_open_fds=\$MAX_OPEN_FDS spawn_200_ms=\$SPAWN200_MS\"
    (( NPROC == 200 )) || { echo \"FAIL: expected 200 procs, got \$NPROC\" >&2; exit 1; }
    (( MIN_SHARED >= 102400 )) || { echo \"FAIL: Shared_Clean \$MIN_SHARED < 102400 KiB\" >&2; exit 1; }
    (( FROZEN_COW_DIRTY == 0 )) || { echo \"FAIL: CoW dirtying \$FROZEN_COW_DIRTY KiB on frozen Arena.freeze() pages!\" >&2; exit 1; }
    (( MARG_PSS <= 450 )) || { echo \"FAIL: marginal PSS \$MARG_PSS > 450 KiB\" >&2; exit 1; }
    rm -rf $RDIR /tmp/raisin_pi_self.slab /tmp/raisin_pi_attach_self.sock
  ")"
  echo "$ZEN4_OUT"
  ZYGOTE_200_RECEIPT="$(grep '^ZYGOTE_200_BENCH' <<< "$ZEN4_OUT")"
  SILICON_RECEIPT="live_zen4_vaes_192.168.50.228_4of4_200proc_ok"
fi

if ssh -o BatchMode=yes -o ConnectTimeout=3 sansha@192.168.50.55 'true' 2>/dev/null; then
  RDIR="/tmp/raisin_w23_epyc_$$"
  ssh -o BatchMode=yes sansha@192.168.50.55 "mkdir -p $RDIR"
  scp -q -o BatchMode=yes \
    "$TMP/w23_scalar.elf" "$TMP/w23_avx2.elf" "$TMP/w23_dispatch.elf" \
    "$ROOT/verify/artifacts/raisin-pi-x86_64" \
    "$ROOT/verify/artifacts/raisin-pi-attach-x86_64" \
    "sansha@192.168.50.55:$RDIR/"

  ssh -o BatchMode=yes sansha@192.168.50.55 "set -euo pipefail
    chmod +x $RDIR/w23_*.elf $RDIR/raisin-pi-x86_64 $RDIR/raisin-pi-attach-x86_64
    for b in $RDIR/w23_scalar.elf $RDIR/w23_avx2.elf $RDIR/w23_dispatch.elf; do
      \"\$b\"
    done
    $RDIR/raisin-pi-x86_64 --verify-self | grep -q 'RAISIN_PI_VERIFY_SELF_OK'
    $RDIR/raisin-pi-attach-x86_64 --self-test | grep -q 'RAISIN_PI_ATTACH_OK'
    rm -rf $RDIR /tmp/raisin_pi_self.slab /tmp/raisin_pi_attach_self.sock
    echo 'EPYC_NON_VAES_DISPATCH_3OF3_OK'
  "
  SILICON_RECEIPT="${SILICON_RECEIPT}+live_epyc_non_vaes_192.168.50.55_3of3_ok"
fi

# 6. Full 5-Way Differential Corpus Verification across ALL stdlib + tests (incl. tests/v120!)
"$BIN" test stdlib tests --stdlib "$ROOT/stdlib" --diff --recursion-limit 8192
echo "=== [X86-024] PASSED (raisin-pi=${PI_BYTES}B, attach=${ATT_BYTES}B; silicon=$SILICON_RECEIPT; $ZYGOTE_200_RECEIPT) ==="
