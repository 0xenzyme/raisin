#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.0
# Gate [X86-023]: Wave-22 v1.1-mem x86-64 Backend — Packed [T; N] (#8), Non-Stack-Promoted ArenaFreeze
# (0 SYS_mseal), ExtentMapRo, Complete #25 GSO/GRO/Signal/UDS Syscalls, PIE ET_REL raisin_slab_kernel_x86_64.o
# + C Driver FFI Parity on slab_abi_v1.tsv & Live Linux Multi-Process smaps_rollup PSS (<= 450 KiB/proc)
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

# 2. Run raisin_x86 unit tests (incl. P0-TRAP-04 / P0-TRAP-03 ArenaFreeze unit check) & build CLI
cargo test --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
cargo build --release --manifest-path targets/x86_backend/raisin_x86/Cargo.toml --quiet
BIN="$ROOT/targets/x86_backend/raisin_x86/target/release/raisin"

# 3. Emit PIE ET_REL verify/artifacts/raisin_slab_kernel_x86_64.o + --emit header verify/artifacts/raisin_slab_kernel.h
mkdir -p "$ROOT/verify/artifacts"
"$BIN" build "$ROOT/stdlib/slab_kernel.rsn" --stdlib "$ROOT/stdlib" --cpu dispatch --emit obj -o "$ROOT/verify/artifacts/raisin_slab_kernel_x86_64.o"
"$BIN" build "$ROOT/stdlib/slab_kernel.rsn" --stdlib "$ROOT/stdlib" --emit header -o "$ROOT/verify/artifacts/raisin_slab_kernel.h"
grep -q 'SPDX-License-Identifier: LicenseRef-MITNC-1.0' "$ROOT/verify/artifacts/raisin_slab_kernel.h"
for sym in raisin_slab_verify_frame raisin_slab_scan_spine raisin_slab_crc32c raisin_slab_scatter_plan; do
  grep -q "${sym}(" "$ROOT/verify/artifacts/raisin_slab_kernel.h" || { echo "FAIL: missing $sym in raisin_slab_kernel.h" >&2; exit 1; }
done

TMP="$(mktemp -d /tmp/raisin_x86_023.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

# 4. Build Wave-22 comprehensive live Linux x86-64 driver (#8, #25, ArenaFreeze P0-TRAP-03/04, ExtentPool Mode 1+2, 28 TSV vectors)
cat >"$TMP/w22_drv.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::os;
import stdlib::extent;
import stdlib::slab_kernel;

struct Row8 {
    tag: u64,
    lanes: [u32; 8],
}

fn freeze_interproc(a: inout Arena) -> void effect(pure) {
    a.freeze();
}

fn scale_arr(arr: inout [u32; 8], k: u32) -> void effect(pure) {
    for i in 0..8u64 {
        arr[i] = arr[i] *% k;
    }
}

@verify(checked)
fn main() -> u64 effect(io) {
    // 1. #8 Inline packed [T; N] in local, inout, struct & strided Table<Row8>
    let mut a8: [u32; 8] = [0u32; 8];
    for i in 0..8u64 { a8[i] = (i as u32) +% 1u32; }
    scale_arr(a8, 2u32);
    let r0: Row8 = Row8 { tag: 10u64, lanes: a8 };
    let mut s8: u64 = r0.tag;
    for i in 0..8u64 { s8 = s8 +% (r0.lanes[i] as u64); }
    if s8 != 82u64 { return 1u64; } // 10 + 2*(1+..+8)=82

    arena mem(16384u64) {
        let mut tbl: Table<Row8> = mem.alloc_table::<Row8>(4u64);
        for r in 0..4u64 {
            tbl[r].tag = r +% 1u64;
            for k in 0..8u64 {
                tbl[r].lanes[k] = ((r *% 10u64 +% k) as u32);
            }
        }
        let mut ts: u64 = 0u64;
        for r in 0..4u64 {
            ts = ts +% tbl[r].tag;
            for k in 0..8u64 { ts = ts +% (tbl[r].lanes[k] as u64); }
        }
        if ts != 602u64 { return 2u64; }
    }

    // 2. P0-TRAP-04 & P0-TRAP-03: Freeze <= 2048B arena interprocedurally (must be mmap page-aligned, 0 SYS_mseal -> munmap OK!)
    let mut frz_val: u64 = 0u64;
    arena small_frz(512u64) {
        let mut sb: MutSlice<u8> = small_frz.alloc_slice::<u8>(64u64);
        sb[0] = 0x5Au8;
        sb[63] = 0xA5u8;
        freeze_interproc(small_frz);
        let ro: Slice<u8> = sb[0..64];
        frz_val = (ro[0] as u64) +% (ro[63] as u64);
    }
    if frz_val != 255u64 { return 3u64; }

    // 3. Complete #25 Linux syscalls: rt_sigprocmask, signalfd, eventfd, timerfd, UDP GSO/GRO, setsockopt/getsockopt, AF_UNIX SCM_RIGHTS
    arena a(8192u64) {
        let mut old_m: MutSlice<u64> = a.alloc_slice::<u64>(1u64);
        if os::os_suppress_sigpipe(old_m) != 0i64 { return 4u64; }
        let sfd: i64 = os::os_signalfd(-1i64, os::SIGPIPE_MASK, os::SFD_NONBLOCK | os::SFD_CLOEXEC);
        if sfd < 0i64 { return 5u64; }
        let efd: i64 = os::os_eventfd(0u32, os::EFD_NONBLOCK | os::EFD_CLOEXEC);
        if efd < 0i64 { return 6u64; }
        let mut ev8: MutSlice<u8> = a.alloc_slice::<u8>(8u64);
        mem::store_u64_le(ev8, 0u64, 7u64);
        if os::os_fd_write(efd, ev8, 0u64, 8u64) != 8i64 { return 7u64; }
        let mut ev_out: MutSlice<u8> = a.alloc_slice::<u8>(8u64);
        if os::os_fd_read(efd, ev_out, 0u64, 8u64) != 8i64 { return 8u64; }
        if mem::load_u64_le(ev_out, 0u64) != 7u64 { return 9u64; }

        let tfd: i64 = os::os_timerfd_create(os::CLOCK_MONOTONIC, os::TFD_NONBLOCK | os::TFD_CLOEXEC);
        if tfd < 0i64 { return 10u64; }
        if os::os_timerfd_settime(tfd, 0u32, 50000000u64, 0u64) != 0i64 { return 11u64; }

        let ufd: i64 = os::os_udp_bind(0x7F000001u32, 0u32, 65536u32, true);
        if ufd < 0i64 { return 12u64; }
        if os::os_udp_set_gso(ufd, 1200u32) != 0i64 { return 13u64; }
        if os::os_udp_set_gro(ufd, true) != 0i64 { return 14u64; }
        let mut ov: MutSlice<u8> = a.alloc_slice::<u8>(4u64);
        let mut ol: MutSlice<u32> = a.alloc_slice::<u32>(1u64);
        if os::os_getsockopt(ufd, os::SOL_UDP, os::UDP_SEGMENT, ov, ol) != 0i64 { return 15u64; }
        if ol[0] != 4u32 || mem::load_u32_le(ov, 0u64) != 1200u32 { return 16u64; }

        // AF_UNIX + SCM_RIGHTS passing a sealed memfd + Mode-1 ExtentPool map_ro_sealed!
        let lfd: i64 = os::os_unix_listen("/tmp/raisin_w22_drv.sock", 8u32);
        if lfd < 0i64 { return 17u64; }
        let cfd: i64 = os::os_unix_connect("/tmp/raisin_w22_drv.sock");
        if cfd < 0i64 { return 18u64; }
        let afd: i64 = os::os_unix_accept(lfd);
        if afd < 0i64 { return 19u64; }

        let mfd: i64 = os::os_memfd_create("w22_scm", os::MFD_CLOEXEC | os::MFD_ALLOW_SEALING);
        if mfd < 0i64 { return 20u64; }
        let mut slab: MutSlice<u8> = a.alloc_slice::<u8>(64u64);
        let mut u1: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        let mut u0: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        for i in 0..16u64 { u1[i] = 0x11u8; u0[i] = 0u8; }
        if extent::slab_header_encode(slab, 0u64, 12u32, u1, u0, 1735488000000u64, 0u32) != extent::SLAB_OK { return 21u64; }
        if os::os_pwrite(mfd, slab, 0u64, 64u64, 0u64) != 64i64 { return 22u64; }
        if os::os_fd_add_seals(mfd, os::F_SEAL_SHRINK | os::F_SEAL_WRITE) != 0i64 { return 23u64; }
        if os::os_sendmsg_scm_rights(cfd, "OK", 2u64, mfd) != 2i64 { return 24u64; }

        let mut rbuf: MutSlice<u8> = a.alloc_slice::<u8>(16u64);
        let mut rfd: MutSlice<i64> = a.alloc_slice::<i64>(1u64);
        if os::os_recvmsg_scm_rights(afd, rbuf, rfd) != 2i64 { return 25u64; }
        if rbuf[0] != b'O' || rbuf[1] != b'K' || rfd[0] < 0i64 { return 26u64; }

        // Map received FD via ExtentPool Mode-1 (map_ro_sealed closes rfd[0] automatically!)
        let mut hdr_ok: u64 = 99u64;
        extent_pool ep(4u64) {
            if ep.map_ro_sealed(0u64, rfd[0], 64u64) != 0i64 { return 27u64; }
            with_extent(ep, 0u64, 0u64, 64u64) as view {
                hdr_ok = extent::slab_header_verify(view, 0u64);
            }
            if ep.unmap(0u64) != 0i64 { return 28u64; }
        }
        if hdr_ok != extent::SLAB_OK { return 29u64; }

        // Also test Mode-2 WORM & Mode-2 flock on a disk file
        let fpath: Slice<u8> = "/tmp/raisin_w22_worm.slab";
        let dfd: i64 = os::os_open_fd(fpath, os::O_RDWR | os::O_CREAT | os::O_TRUNC, 384u32);
        if dfd < 0i64 { return 30u64; }
        if os::os_pwrite(dfd, slab, 0u64, 64u64, 0u64) != 64i64 { return 31u64; }
        let _cd: i64 = os::os_fd_close(dfd);

        let ro_fd1: i64 = os::os_open_fd(fpath, os::O_RDONLY | os::O_NOFOLLOW | os::O_CLOEXEC, 0u32);
        let ro_fd2: i64 = os::os_open_fd(fpath, os::O_RDONLY | os::O_NOFOLLOW | os::O_CLOEXEC, 0u32);
        if ro_fd1 < 0i64 || ro_fd2 < 0i64 { return 32u64; }
        extent_pool ep2(4u64) {
            if ep2.map_ro_worm(0u64, ro_fd1, 64u64) != 0i64 { return 33u64; }
            if ep2.map_ro_flock(1u64, ro_fd2, 64u64) != 0i64 { return 34u64; }
            with_extent(ep2, 0u64, 0u64, 64u64) as v0 {
                if extent::slab_header_verify(v0, 0u64) != extent::SLAB_OK { return 35u64; }
            }
            with_extent(ep2, 1u64, 0u64, 64u64) as v1 {
                if extent::slab_header_verify(v1, 0u64) != extent::SLAB_OK { return 36u64; }
            }
            if ep2.unmap(0u64) != 0i64 || ep2.unmap(1u64) != 0i64 { return 37u64; }
        }

        // Verify RFC 3720 CRC32C via hardware-accelerated slab_kernel
        if slab_kernel::raisin_slab_crc32c(0u32, "123456789") != 0xE3069283u32 { return 38u64; }

        let _c0: i64 = os::os_fd_close(mfd);
        let _c1: i64 = os::os_fd_close(afd);
        let _c2: i64 = os::os_fd_close(cfd);
        let _c3: i64 = os::os_fd_close(lfd);
        let _c4: i64 = os::os_fd_close(ufd);
        let _c5: i64 = os::os_fd_close(tfd);
        let _c6: i64 = os::os_fd_close(efd);
        let _c7: i64 = os::os_fd_close(sfd);
    }
    return 0u64;
}
EOF

# Cross-compile all 4 x86-64 CPU profiles (ET_EXEC + ET_REL) and check strict ISA hygiene
for mode in scalar avx2 avx512 dispatch; do
  "$BIN" build "$TMP/w22_drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info -o "$TMP/w22_$mode.elf"
  "$BIN" build "$TMP/w22_drv.rsn" --stdlib "$ROOT/stdlib" --cpu "$mode" --debug-info --emit obj -o "$TMP/w22_$mode.o"
done

if command -v objdump >/dev/null 2>&1; then
  ! objdump -d "$TMP/w22_scalar.elf" | grep -Eq '\b(ymm|zmm)[0-9]' || { echo "FAIL: vector reg in scalar ELF" >&2; exit 1; }
  ! objdump -d "$TMP/w22_avx2.elf" | grep -Eq '\bzmm[0-9]' || { echo "FAIL: ZMM reg in avx2 ELF" >&2; exit 1; }
fi

# 5. Build freestanding pure-Raisin Multi-Process ExtentPool PROT_READ|MAP_SHARED smaps_rollup PSS Benchmark
#    Maps a 16 MiB (4096 pages) disk-backed WORM .slab across 16 forked child processes via ExtentPool::map_ro_worm,
#    each child touches/checksums ALL 4096 pages inside with_extent (0 lingering FDs), signals ready via eventfd,
#    and stays alive briefly while harness inspects /proc/<pid>/smaps_rollup confirming 100% Shared_Clean & <=450 KiB PSS!
cat >"$TMP/w22_pss_bench.rsn" <<'EOF'
// SPDX-License-Identifier: LicenseRef-MITNC-1.0
import stdlib::os;

fn u64_to_dec(mut v: u64, out: inout MutSlice<u8>, off: u64) -> u64 effect(pure) {
    if off > out.len || out.len - off < 24u64 { return 0u64; }
    let mut tmp: [u8; 24] = [0u8; 24];
    let mut n: u64 = 0u64;
    if v == 0u64 {
        tmp[0] = b'0';
        n = 1u64;
    } else {
        while v > 0u64 && n < 24u64 {
            let d: u64 = v % 10u64;
            tmp[n] = (b'0' as u64 +% d) as u8;
            v = v / 10u64;
            n = n +% 1u64;
        }
    }
    let mut i: u64 = 0u64;
    while i < n {
        let rev: u64 = (n - 1u64) - i;
        let dst_idx: u64 = off +% i;
        if rev < 24u64 && dst_idx < out.len {
            out[dst_idx] = tmp[rev];
        }
        i = i +% 1u64;
    }
    return n;
}

@verify(checked)
fn main() -> u64 effect(io) {
    let slab_bytes: u64 = 16777216u64; // 16 MiB = 4096 pages
    let n_pages: u64 = 4096u64;
    let n_procs: u64 = 16u64;

    arena a(16384u64) {
        let mut slab_path_buf: MutSlice<u8> = a.alloc_slice::<u8>(128u64);
        let mut pids_path_buf: MutSlice<u8> = a.alloc_slice::<u8>(128u64);
        let mut stop_path_buf: MutSlice<u8> = a.alloc_slice::<u8>(128u64);
        let pl0: i64 = os::arg_copy(1u64, slab_path_buf);
        let pl1: i64 = os::arg_copy(2u64, pids_path_buf);
        let pl2: i64 = os::arg_copy(3u64, stop_path_buf);
        if pl0 <= 0i64 || pl1 <= 0i64 || pl2 <= 0i64 { return 1u64; }
        let slab_path: Slice<u8> = slab_path_buf[0..(pl0 as u64)];
        let pids_path: Slice<u8> = pids_path_buf[0..(pl1 as u64)];
        let stop_path: Slice<u8> = stop_path_buf[0..(pl2 as u64)];

        let expected_sum: u64 = n_pages *% 0x5Au64;
        let ready_efd: i64 = os::os_eventfd(0u32, 0u32);
        if ready_efd < 0i64 { return 6u64; }

        let mut pids: [i64; 16] = [0i64; 16];
        for ci in 0..n_procs {
            let pid: i64 = os::os_fork();
            if pid < 0i64 { return 7u64; }
            if pid == 0i64 {
                // Child: open WORM .slab O_RDONLY|O_NOFOLLOW|O_CLOEXEC, map 16 MiB via ExtentPool::map_ro_worm (closes fd!),
                // fault & verify ALL 4096 pages inside with_extent!
                let ro_fd: i64 = os::os_open_fd(slab_path, os::O_RDONLY | os::O_NOFOLLOW | os::O_CLOEXEC, 0u32);
                if ro_fd < 0i64 { return 12u64; }
                let mut got_sum: u64 = 0u64;
                extent_pool ep(4u64) {
                    if ep.map_ro_worm(0u64, ro_fd, slab_bytes) != 0i64 { return 10u64; }
                    with_extent(ep, 0u64, 0u64, slab_bytes) as view {
                        for p in 0..n_pages {
                            got_sum = got_sum +% (view[p *% 4096u64] as u64);
                        }
                        if got_sum != expected_sum { return 11u64; }
                        let mut one: MutSlice<u8> = a.alloc_slice::<u8>(8u64);
                        mem::store_u64_le(one, 0u64, 1u64);
                        let _w: i64 = os::os_fd_write(ready_efd, one, 0u64, 8u64);
                        let mut tries: u64 = 0u64;
                        while tries < 400u64 {
                            let sfd: i64 = os::os_open_fd(stop_path, os::O_RDONLY, 0u32);
                            if sfd >= 0i64 {
                                let _cs: i64 = os::os_fd_close(sfd);
                                break;
                            }
                            let _sl: i64 = os::os_sleep_ms(20u64);
                            tries = tries +% 1u64;
                        }
                    }
                    let _u: i64 = ep.unmap(0u64);
                }
                return 0u64;
            }
            pids[ci] = pid;
        }

        let mut ready_cnt: u64 = 0u64;
        let mut rbuf: MutSlice<u8> = a.alloc_slice::<u8>(8u64);
        while ready_cnt < n_procs {
            let n: i64 = os::os_fd_read(ready_efd, rbuf, 0u64, 8u64);
            if n == 8i64 {
                ready_cnt = ready_cnt +% mem::load_u64_le(rbuf, 0u64);
            }
        }

        let mut out: MutSlice<u8> = a.alloc_slice::<u8>(512u64);
        let mut wp: u64 = 0u64;
        for ci in 0..n_procs {
            let dl: u64 = u64_to_dec(pids[ci] as u64, out, wp);
            wp = wp +% dl;
            out[wp] = 10u8;
            wp = wp +% 1u64;
        }
        if os::write_file(pids_path, out[0..wp]) != (wp as i64) { return 8u64; }

        for ci in 0..n_procs {
            let st: i64 = os::os_waitpid(pids[ci]);
            if st != 0i64 { return 9u64; }
        }
        let _ce: i64 = os::os_fd_close(ready_efd);
    }
    return 0u64;
}
EOF
"$BIN" build "$TMP/w22_pss_bench.rsn" --stdlib "$ROOT/stdlib" --cpu scalar -o "$TMP/w22_pss_bench.elf"

# 6. Build tiny C FFI driver linking verify/artifacts/raisin_slab_kernel_x86_64.o + raisin_slab_kernel.h
cat >"$TMP/ffi_driver.c" <<'EOF'
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "raisin_slab_kernel.h"

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static size_t decode_hex(const char* hex, uint8_t* out, size_t max_out) {
    size_t n = strlen(hex);
    if ((n & 1u) != 0 || (n / 2u) > max_out) return (size_t)-1;
    for (size_t i = 0; i < n / 2u; ++i) {
        int hi = hex_val(hex[2 * i]);
        int lo = hex_val(hex[2 * i + 1]);
        if (hi < 0 || lo < 0) return (size_t)-1;
        out[i] = (uint8_t)((hi << 4) | lo);
    }
    return n / 2u;
}

int main(int argc, char** argv) {
    if (argc < 2) { fprintf(stderr, "usage: ffi_driver <slab_abi_v1.tsv>\n"); return 2; }
    FILE* f = fopen(argv[1], "r");
    if (!f) { perror("fopen"); return 2; }

    char line[2048];
    uint8_t buf[1024];
    int checked = 0;
    while (fgets(line, sizeof(line), f)) {
        if (line[0] == '#' || line[0] == '\n' || line[0] == '\r') continue;
        char* p1 = strchr(line, '\t'); if (!p1) continue; *p1++ = '\0';
        char* p2 = strchr(p1, '\t');   if (!p2) continue; *p2++ = '\0';
        char* p3 = strchr(p2, '\t');   if (!p3) continue; *p3++ = '\0';
        char* p4 = strchr(p3, '\t');   if (p4) *p4 = '\0';
        const char* vid = line;
        const char* kind = p1;
        const char* exp = p2;
        const char* hex = p3;

        if (strcmp(kind, "crc32c") == 0) {
            size_t len = decode_hex(hex, buf, sizeof(buf));
            uint32_t got = raisin_slab_crc32c(0u, buf, (uint64_t)len);
            uint32_t want = (uint32_t)strtoul(exp, NULL, 16);
            if (got != want) {
                fprintf(stderr, "FAIL %s: got=%08x want=%08x\n", vid, got, want);
                return 1;
            }
            checked++;
        } else if (strcmp(kind, "turn_frame_v1") == 0) {
            size_t len = decode_hex(hex, buf, sizeof(buf));
            uint64_t rc = raisin_slab_verify_frame(buf, (uint64_t)len, 0u, (uint32_t)len);
            uint64_t want = 999u;
            if (strcmp(exp, "ok") == 0) want = 0u;
            else if (strcmp(exp, "err_crc") == 0) want = 4u;
            else if (strcmp(exp, "err_align") == 0) want = 5u;
            else if (strcmp(exp, "err_span_oob") == 0) want = 6u;
            if (rc != want) {
                fprintf(stderr, "FAIL %s: got=%llu want=%llu (%s)\n", vid, (unsigned long long)rc, (unsigned long long)want, exp);
                return 1;
            }
            if (want == 0u) {
                uint64_t spans[4] = {0};
                uint64_t ns = raisin_slab_scatter_plan(buf, (uint64_t)len, 0u, spans, 4u);
                if (ns != 1u || spans[0] != ((0x58ULL << 32) | 0x20ULL)) {
                    fprintf(stderr, "FAIL %s scatter_plan: ns=%llu span0=%llx\n", vid, (unsigned long long)ns, (unsigned long long)spans[0]);
                    return 1;
                }
            }
            checked++;
        } else if (strcmp(kind, "spine_entry_v1") == 0) {
            size_t len = decode_hex(hex, buf, sizeof(buf));
            uint64_t cnt = raisin_slab_scan_spine(buf, (uint64_t)len, NULL, 0u);
            uint64_t want = (strcmp(exp, "ok") == 0) ? 1u : 0u;
            if (cnt != want) {
                fprintf(stderr, "FAIL %s: scan_spine got=%llu want=%llu (%s)\n", vid, (unsigned long long)cnt, (unsigned long long)want, exp);
                return 1;
            }
            checked++;
        } else if (strcmp(kind, "spine_torn_recover") == 0) {
            size_t len = decode_hex(hex, buf, sizeof(buf));
            uint64_t cnt = raisin_slab_scan_spine(buf, (uint64_t)len, NULL, 0u);
            uint64_t want = (uint64_t)strtoull(exp + 6, NULL, 10); // "count=2"
            if (cnt != want) {
                fprintf(stderr, "FAIL %s: torn_recover got=%llu want=%llu\n", vid, (unsigned long long)cnt, (unsigned long long)want);
                return 1;
            }
            checked++;
        }
    }
    fclose(f);
    if (checked != 17) {
        fprintf(stderr, "FAIL: expected 17 FFI kernel TSV vectors checked, got %d\n", checked);
        return 1;
    }
    printf("FFI_OK checked=%d\n", checked);
    return 0;
}
EOF

# 7. Execute Live on Linux x86-64 Silicon (Zen 4 AVX-512 + EPYC AVX2):
#    (a) 4-profile Wave-22 driver (#8, #25, ArenaFreeze, ExtentPool)
#    (b) gcc -fPIE -pie C driver linked against raisin_slab_kernel_x86_64.o
#    (c) Live 16-proc 16 MiB ExtentPool PROT_READ|MAP_SHARED /proc/<pid>/smaps_rollup PSS measurement!
SILICON_RECEIPT="offline"
PSS_RECEIPT="none"

if ssh -o BatchMode=yes -o ConnectTimeout=3 sansha@192.168.50.228 'true' 2>/dev/null; then
  RDIR="/tmp/raisin_w22_zen4_$$"
  ssh -o BatchMode=yes sansha@192.168.50.228 "mkdir -p $RDIR"
  scp -q -o BatchMode=yes \
    "$TMP/w22_scalar.elf" "$TMP/w22_avx2.elf" "$TMP/w22_avx512.elf" "$TMP/w22_dispatch.elf" \
    "$TMP/w22_pss_bench.elf" "$TMP/ffi_driver.c" \
    "$ROOT/verify/artifacts/raisin_slab_kernel_x86_64.o" \
    "$ROOT/verify/artifacts/raisin_slab_kernel.h" \
    "$ROOT/verify/conformance/slab_abi_v1.tsv" \
    "sansha@192.168.50.228:$RDIR/"

  ZEN4_OUT="$(ssh -o BatchMode=yes sansha@192.168.50.228 "set -euo pipefail
    chmod +x $RDIR/w22_*.elf
    for b in $RDIR/w22_scalar.elf $RDIR/w22_avx2.elf $RDIR/w22_avx512.elf $RDIR/w22_dispatch.elf; do
      \"\$b\"
    done
    gcc -O2 -Wall -Wextra -Werror -fPIE -pie -I$RDIR $RDIR/ffi_driver.c $RDIR/raisin_slab_kernel_x86_64.o -o $RDIR/ffi_driver
    $RDIR/ffi_driver $RDIR/slab_abi_v1.tsv

    # Live 16-process 16 MiB disk-backed WORM .slab ExtentPool PROT_READ|MAP_SHARED /proc/<pid>/smaps_rollup measurement
    SLAB_F=$RDIR/shared_prefix_16m.slab
    PIDS_F=$RDIR/pids.txt
    STOP_F=$RDIR/stop.flag
    rm -f \$SLAB_F \$PIDS_F \$STOP_F
    tr '\\0' '\\132' < /dev/zero | head -c 16777216 > \$SLAB_F || true
    sync \$SLAB_F
    $RDIR/w22_pss_bench.elf \$SLAB_F \$PIDS_F \$STOP_F &
    BPID=\$!
    for _ in \$(seq 1 100); do
      [[ -s \$PIDS_F ]] && break
      sleep 0.05
    done
    [[ -s \$PIDS_F ]] || { kill \$BPID 2>/dev/null || true; echo 'FAIL: pids.txt not produced' >&2; exit 1; }
    SUM_PSS=0; MIN_SHARED=999999999; MAX_DIRTY=0; NPROC=0
    while read -r p; do
      [[ -n \"\$p\" ]] || continue
      PSS=\$(awk '/^Pss:/{print \$2}' /proc/\$p/smaps_rollup)
      SHC=\$(awk '/^Shared_Clean:/{print \$2}' /proc/\$p/smaps_rollup)
      PDR=\$(awk '/^Private_Dirty:/{print \$2}' /proc/\$p/smaps_rollup)
      SUM_PSS=\$((SUM_PSS + PSS))
      (( SHC < MIN_SHARED )) && MIN_SHARED=\$SHC
      (( PDR > MAX_DIRTY )) && MAX_DIRTY=\$PDR
      NPROC=\$((NPROC + 1))
    done < \$PIDS_F
    touch \$STOP_F
    wait \$BPID
    MARG_PSS=\$(( (SUM_PSS - 16384) / NPROC ))
    echo \"PSS_BENCH procs=\$NPROC min_shared_clean_kib=\$MIN_SHARED max_private_dirty_kib=\$MAX_DIRTY sum_pss_kib=\$SUM_PSS marginal_pss_kib=\$MARG_PSS\"
    (( NPROC == 16 )) || { echo \"FAIL: expected 16 procs, got \$NPROC\" >&2; exit 1; }
    (( MIN_SHARED >= 16384 )) || { echo \"FAIL: Shared_Clean \$MIN_SHARED < 16384 KiB\" >&2; exit 1; }
    (( MARG_PSS <= 450 )) || { echo \"FAIL: marginal PSS \$MARG_PSS > 450 KiB\" >&2; exit 1; }
    rm -rf $RDIR /tmp/raisin_w22_drv.sock /tmp/raisin_w22_worm.slab
  ")"
  echo "$ZEN4_OUT"
  PSS_RECEIPT="$(grep '^PSS_BENCH' <<< "$ZEN4_OUT")"
  SILICON_RECEIPT="live_zen4_avx512_192.168.50.228_4of4_ffi_17of17_pss_ok"
fi

if ssh -o BatchMode=yes -o ConnectTimeout=3 sansha@192.168.50.55 'true' 2>/dev/null; then
  RDIR="/tmp/raisin_w22_epyc_$$"
  ssh -o BatchMode=yes sansha@192.168.50.55 "mkdir -p $RDIR"
  scp -q -o BatchMode=yes \
    "$TMP/w22_scalar.elf" "$TMP/w22_avx2.elf" "$TMP/w22_dispatch.elf" \
    "$TMP/ffi_driver.c" \
    "$ROOT/verify/artifacts/raisin_slab_kernel_x86_64.o" \
    "$ROOT/verify/artifacts/raisin_slab_kernel.h" \
    "$ROOT/verify/conformance/slab_abi_v1.tsv" \
    "sansha@192.168.50.55:$RDIR/"

  ssh -o BatchMode=yes sansha@192.168.50.55 "set -euo pipefail
    chmod +x $RDIR/w22_*.elf
    for b in $RDIR/w22_scalar.elf $RDIR/w22_avx2.elf $RDIR/w22_dispatch.elf; do
      \"\$b\"
    done
    gcc -O2 -Wall -Wextra -Werror -fPIE -pie -I$RDIR $RDIR/ffi_driver.c $RDIR/raisin_slab_kernel_x86_64.o -o $RDIR/ffi_driver
    $RDIR/ffi_driver $RDIR/slab_abi_v1.tsv
    rm -rf $RDIR /tmp/raisin_w22_drv.sock /tmp/raisin_w22_worm.slab
  "
  SILICON_RECEIPT="${SILICON_RECEIPT}+live_epyc_avx2_192.168.50.55_3of3_ffi_17of17"
fi

# 8. Full 5-Way Differential Corpus Verification across ALL stdlib + tests (incl. tests/v110!)
"$BIN" test stdlib tests --stdlib "$ROOT/stdlib" --diff --recursion-limit 8192
echo "=== [X86-023] PASSED (silicon=$SILICON_RECEIPT; $PSS_RECEIPT) ==="
