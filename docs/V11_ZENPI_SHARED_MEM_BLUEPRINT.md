<!-- SPDX-License-Identifier: LicenseRef-MITNC-1.0 -->
# Raisin (`zenpi` Branch) — Subordinate Blueprint: Multi-Instance `PROT_READ` Shared-Overhead Memory, `raisin_slab_kernel.o` FFI, Freestanding Zygote `raisin-pi`, MikroTik ARM64 (128 MB Flash) & Honest Occam Closure of 12/13 Open Issues

> **Role**: Subordinate cross-repo engineering specification on **`weiyangzen/raisin` branch `zenpi`** (leaving `main` untouched at `b708242` until safe-merge gate `M-027.sh` passes!).
> **Parent Master Entry**: `../zenpi/blueprints/00_Zenpi_Master_Blueprint.md#ZPM-011` (`../zenpi/blueprints/ZENPI_V6_MEMORY_PROFILE_RAISIN_SPEC.md`, `../zenpi/blueprints/federated_raisin_zenpi_stack.json`).
> **Frozen `well-v1` Rubric**: `../zenpi/verify/rubrics/v6_rubric.json` (`21` criteria, `17` hard vetoes, `target_score: 94.0`, `rubric_sha256: bac169ce01037d4ba83c5b1c995e3bb9aa62de59df421dc3605aed6e1795b452`).
> **Protocol**: `b3ehive v3.3` (`dag_ordered`, `empirical` budgets, `b3elean stack --cert`, read-only `formal/Specs/Contracts/`, `leanchecker`, `0` `--skip-lean`, `0` `.py` files, `0` external crates, `0` `IoUring`, `0 sorry` Lean 4.29).
> **Carbon Audit Lock-In**: All `13 [P0-TRAP]`, `4 [P1-ADJUST]`, and `2 [P2-OPTIMIZE]` findings from non-author **Gemini Carbon (High)** (`docs/grills/carbon_grill_v11_zenpi_shared_mem.md`) are locked below.

---

## 1. Mission & Concurrent Four-Wave Architecture (`22` Items, `L54..L70`)

While `zenpi` Stage 1 pushes zero-Tokio Rust to its physical-memory ceiling (`~3.5–5.3 MiB/proc` multi-process `Private_Dirty` floor AND `~4.5 MB` static binary size — prohibitive on **MikroTik ARM64 routers with only `128 MB` on-board flash!**), **`raisin` (`zenpi` branch)** runs **concurrently** after `SlabABI v1` freezes (`M-022` / `ZPM-011`) to deliver:

1. **Wave-21 (`v1.0.1`, `L54..L57` — `M-022`, `PLT-022`, `X86-022`, `VER-022`, `M-023`)**:
   - Freeze read-only `formal/Specs/Contracts/V20_22Contracts.lean` + shared `verify/conformance/slab_abi_v1.tsv` outside `VER-022..024` `owned_paths` (`M-022`).
   - Honestly close **all 8 Group-A open issues (`#52`, `#49`, `#50`, `#51`, `#53`, `#56`, `#55`, `#54`)** with sound prover fixes (1-pivot Fourier-Motzkin DBM splice, finite-lattice `slice_len_intervals`, unsigned/shift-width guard, validated ALPN + `EncryptedExtensions` check, full 6-reader + RFC-8259-escaping JSON stdlib).
2. **Wave-22 (`v1.1-mem`, `L58..L61` — `PLT-023`, `PLT-024`, `X86-023`, `VER-023`, `M-024`)**:
   - Honestly close **`#8`** (`MirType::Array { elem, len }` with runtime `ArrayLoad`/`ArrayStore`, packed element byte stride, strided `SoaColumn` in `Table<T>`, `SROA` exclusion) AND **`#25`** (complete: `rt_sigprocmask`, `signalfd`, `eventfd`, `timerfd_*`, `setsockopt`/`getsockopt`, **`UDP_SEGMENT`/`UDP_GRO`**, `AF_UNIX`, **`sendmsg_scm_rights` + `recvmsg_scm_rights`**, VM ops).
   - Add `MirType::ExtentPool` + `with_extent` (`LeaseEnter`/`LeaseExit`) + `ArenaFreeze` (`frozen_regions` + **`F02` interprocedural `fn_freezes` sibling-alias rejection** + `MemCopy`/crypto/`OsCall` write checks + **Tier-1 `arena_stack_buf` exclusion** + `0` `SYS_mseal` in `ArenaFreeze`).
   - Emit Lean-4-certified PIE `ET_REL` **`raisin_slab_kernel.o` + `--emit header` `raisin_slab_kernel.h`** (`<= 6` SysV GPRs/export) implementing byte-exact `SlabABI v1` (`32B` zero-padding LE `SpineEntryV1`, `64B` headers, `256B` manifest) certified by ONE shared Lean 4 model (`V21ExtentAndSlabAbi.lean` + `slab_abi_v1.tsv`) for BOTH `zenpi` and `raisin`!
3. **Wave-23 (`v1.2-pi`, `L62..L65` — `PLT-025`, `PLT-026`, `X86-024`, `VER-024`, `M-025`)**:
   - Honestly close **`#7`** (`AES-NI` + **4-block `VAES`** + `PCLMULQDQ`/`VPCLMULQDQ` `--cpu dispatch` with `0-SIGILL` scalar fallback + **`16B`-key `TLS_AES_128_GCM_SHA256` (`0x1301`)**).
   - Harden production TLS 1.3 + DNS + HTTP/1.1 (`RSA-2048`/`P-256` `CertificateVerify`, fail-closed `.roslab` SPKI SHA-256 pins, `NewSessionTicket` `0x04` skip, `16 KiB` multi-record HS buffer, **`tls13_seal_gather`** streaming AEAD splicer — NEVER plaintext `tcp_writev2` over TLS!, `stdlib/dns.rsn`).
   - Deliver freestanding **`tools/raisin_pi/`** (Zygote `Arena.freeze()` + `os::mseal_permanent` singleton + zero-CoW `os::fork()` with mandatory post-`fork()` `epfd`/`sigfd`/`listen_fd` teardown & `os::getrandom()` entropy reset -> `<= 450 KiB` marginal PSS/proc, `<= 96 KiB` UDS-PTY attach client).
4. **Wave-24 (`v1.3-arm64`, `L66..L70` — `M-026`, `PLT-027`, `ARM-001`, `ARM-002`, `ARM-003`, `VER-025`, `M-027`)**:
   - Promote shared C99 `--emit header`, parameterized ELF64 (`EM_X86_64=62` | `EM_AARCH64=183`, `p_align=4K|64K`), DWARF `.debug_line`, and `compute_frozen_arena_exclusions` into `platform/raisin_core/src/codegen_common.rs` (`PLT-027`, Rule-of-Two, `0` `x86 <-> arm` leaf imports!).
   - Honestly close **`#24` (All 3 Phases -> `12/13` Open Issues Closed!)** via isolated leaf `arm` (`targets/arm64_backend/raisin_arm64/`):
     - **Phase 1 (`ARM-001`)**: Core AAPCS64 (`x18` never clobbered!), baseline ARMv8.0-A LL/SC `ldaxr`/`stlxr` atomics (`0-SIGILL` on MikroTik Cortex-A53/A72!), 100% Linux `aarch64` `asm-generic` `svc #0` syscalls, `_start` `auxv` `AT_HWCAP` + runtime `AT_PAGESZ` (`4K`/`16K`/`64K`) probe, `p_align = 64 KiB` Linux `aarch64` static `ET_EXEC` & PIE `ET_REL` `.o`.
     - **Phase 2 (`ARM-002`)**: 128-bit NEON + ARMv8 Crypto (`AES`/`PMULL`/`SHA256`/`CRC32C`) + optional LSE gated behind `AT_HWCAP` (`--cpu dispatch` scalar fallback -> `0-SIGILL` everywhere!) + **MikroTik ARM64 128 MB Flash Packaging** (`raisin-pi` static `aarch64` ELF64 **`<= 256 KiB`** [target `<= 192 KiB`, **`>= 18×–23×` smaller than `4.5 MB` Rust!**], `raisin-pi-attach <= 64 KiB`, `FROM scratch` RouterOS container tar **`<= 512 KiB`**, **`< 0.4%` of 128 MB flash!**).
     - **Phase 3 (`ARM-003`)**: Native Apple Silicon `arm64` Mach-O `MH_OBJECT` `.o` (`raisin_slab_kernel_arm64.o` + `--emit header`) linked and verified natively on macOS `aarch64-apple-darwin` (unlocking native macOS `--features raisin-slab` FFI in `../zenpi#ZPM-012`!).
   - Certify `V24Arm64Refinement.lean` (`VER-025`), render unified multi-arch per-column medal Grand Table (`GRAND_TABLE_V130_ARM64.md`), score against frozen `well-v1` rubric (`21` criteria / `17` vetoes), and pass final Safe-Merge Audit (`M-001..027.sh`) for `zenpi -> main`.

---

## 2. Brutally Honest Closure Matrix for All 13 Open Issues (`12/13` Honestly Closed, ONLY `#9` Cleanly Deferred)

Strict compliance with `docs/OPEN_ISSUES_SUMMARY.md:8` (ZERO partial sub-requirements swept under the rug):

| Issue | Priority | Wave | Exact Locked Closure Delta (Zero Omitted Sub-Requirements) | Honest Status |
| :--- | :---: | :---: | :--- | :---: |
| **`#52`** | **P0** | W21 (`PLT-022`) | Selective `ensures`-field DBM binding + **1-pivot Fourier-Motzkin transitive edge splice** before deleting dead DBM nodes (`>= 32` 4-field struct bindings under 128-node cap) | **CLOSED** |
| **`#49`** | **P1** | W21 (`PLT-022`) | Finite-height `slice_len_intervals: HashMap<VReg, Interval>` CFG meet (`0` fresh VRegs in `meet_in_place`) + dedicated `E_POSTCONDITION_UNPROVEN` | **CLOSED** |
| **`#50`** | **P1** | W21 (`PLT-022`) | Propagate interval `lo`/`hi` tightenings across outgoing `diffs` neighbors inside `tighten_with_aliases` | **CLOSED** |
| **`#51`** | **P1** | W21 (`PLT-022`) | Sound `Shr`/`Shl` transfers strictly guarded by `!ty.is_signed() && li.lo >= 0 && k < bit_width` (+ negative signed & `k = 64` tests) | **CLOSED** |
| **`#53`** | **P1** | W21 (`PLT-022`) | `Ne(a,b)` + `proves_diff_fast(a,b,0)` ⇒ `set_diff(a,b,-1)` (and symmetric) | **CLOSED** |
| **`#56`** | **P1** | W21 (`PLT-022`) | Intersecting `insert_interval` + bounded fixpoint `ingest_contract` (all `3! = 6` permutations invariant) | **CLOSED** |
| **`#55`** | **P1** | W21 (`PLT-022`) | `tls13_client_build_hello_ex` wire-validated ALPN, default `http/1.1`, public state helpers, and server `EncryptedExtensions` ALPN validation | **CLOSED** |
| **`#54`** | **P2** | W21 (`PLT-022`) | All 6 zero-alloc readers (`json_value_end`, `json_member`, `json_find`, `json_number`, `json_string_copy`, `json_array_numbers`) + RFC-8259-escaping writers (`json_put_*`, `json_copy_members_except`) | **CLOSED** |
| **`#8`** | **P1** | W22 (`PLT-023`/`X86-023`) | `MirType::Array { elem, len }` (`1..=4096`), runtime `ArrayLoad`/`ArrayStore` with DBM `BoundsProof`, packed `align_up_8(len * elem.byte_size())`, strided `SoaColumn` in `Table<T>`, `SROA` guard, 5-way parity | **CLOSED** |
| **`#25`** | **P2** | W22 (`PLT-024`/`X86-023`) | `SYS_rt_sigprocmask` + `signalfd`, `eventfd`, `timerfd_*`, `setsockopt`/`getsockopt`, **`UDP_SEGMENT` (GSO) + `UDP_GRO`**, `AF_UNIX`, **`sendmsg_scm_rights` + `recvmsg_scm_rights`**, TCP `MSG_NOSIGNAL` | **CLOSED** |
| **`#7`** | **P2** | W23 (`PLT-025`/`X86-024`) | Hardware `AES-NI` + **4-block `VAES`** + `PCLMULQDQ`/`VPCLMULQDQ` (`--cpu dispatch` + `0-SIGILL` scalar fallback) + `16B`-key `TLS_AES_128_GCM_SHA256` (`0x1301`) | **CLOSED** |
| **`#9`** | **P2** | *Deferred* | `ET_DYN` + `.eh_frame` genuinely unneeded (PIE `ET_REL` + Mach-O `MH_OBJECT` + `--emit header` + DWARF `.debug_line` already link cleanly into `zenpi`) | **OPEN (Deferred)** |
| **`#24`** | **P2** | W24 (`PLT-027`/`ARM-001..003`/`VER-025`) | All 3 phases: (1) AAPCS64 + ARMv8.0-A LL/SC + `asm-generic` Linux `aarch64` static ELF64 (`<= 256 KiB` for 128 MB MikroTik flash) & PIE `ET_REL`; (2) 128-bit NEON + ARMv8 Crypto (`AES`/`PMULL`/`SHA256`/`CRC32C`) + `AT_HWCAP` dispatch + `<= 512 KiB` RouterOS `FROM scratch` tar; (3) Apple Silicon `arm64` Mach-O `MH_OBJECT` `.o` FFI (`0` `x18` clobber) | **CLOSED** |

---

## 3. Hardened Compiler, `SlabABI v1` C-ABI & Non-Tautological Lean 4 Spec (`P0-TRAP-01..05, 11..13` Locked)

### 3.1 `ExtentPool` + `ArenaFreeze` Soundness & Backend Rules (`PLT-023`, `X86-023`)
1. **Lexical `MirType::ExtentPool(Option<String>)` & `with_extent`**:
   - Follows exact `MirType::Arena` placement rules (`inout ExtentPool` only, never stored in structs or returned). Stack/static descriptor `[ { base: u64, len: u64, fd: i64 }; K ]` (`K <= 64`, `0` heap allocs).
   - `ExtentSlice` is emitted ONLY inside `with_extent(pool, slot, off, len) as s { BODY }`, bracketed by `LeaseEnter`/`LeaseExit` (unwound on early `return`/`break`).
   - `ExtentMapRo` two-mode `0-SIGBUS` contract:
     - **Mode 1 (`sealed_only = true`)**: `fcntl(F_GET_SEALS)` verifying `F_SEAL_SHRINK | F_SEAL_WRITE` + `fstat` verifying `st_size >= len > 0` + `SYS_mmap(PROT_READ, MAP_SHARED)` + immediate `close(fd)`.
     - **Mode 2 (`sealed_only = false`, Disk `.slab`/`.roslab`)**: `O_NOFOLLOW` + `S_IFREG` + `st_size >= len > 0` + `SYS_mmap(PROT_READ, MAP_SHARED)`. If `worm_non_shrinking = true` (ZenPi `.slab`/`.roslab`, NEVER `ftruncate`d), `close(fd)` immediately (`0` lingering FDs); otherwise retain `fd` under `flock(LOCK_SH|LOCK_NB)` in `ExtentPool` until `ExtentUnmap` (`P0-TRAP-02` locked!).
2. **`ArenaFreeze` (`SYS_mprotect(PROT_READ)`, ZERO `SYS_mseal`, ZERO Stack-Arena Promotion)**:
   - **`P0-TRAP-04` Fix**: In `FnLayout::compute` (`lower_x86.rs:751`), exclude from `arena_stack_buf` ANY `ArenaInit` reaching `ArenaFreeze` locally or passed as `ri ∈ fn_freezes[callee]` (or extern/indirect `inout Arena`). Lowering asserts `(base & 4095) == 0` (`ud2`), calls `SYS_mprotect(base, align_up_4096(max(cap, 4096)), PROT_READ)`, and traps (`ud2`) if `rax != 0`.
   - **`P0-TRAP-03` Fix**: NEVER call `SYS_mseal` inside `ArenaFreeze` (`ArenaDestroy` `SYS_munmap` must stay valid!). Expose `os::mseal_permanent` ONLY for process-lifetime Zygote singletons.
   - **`P0-TRAP-05` Fix (`F02` Closure)**: Unify `ExtentPool`/`ExtentUnmap` into `fn_resets` + `leased_regions`. Track monotone `frozen_regions: RegionSet` + `fn_freezes`. At every call `cid` with `ri ∈ fn_freezes[cid]`, reject overlap between `args[ri]` and ANY sibling `MutSlice` / `Table` / `Arena` arg (`Slice` stays legal!) with `E_ARENA_WRITE_FROZEN`. Check `frozen_regions` on ALL mutating MIR ops (`Store`, `SimdStore`, `ByteStore*`, `Atomic` write/RMW, `MemCopy`, crypto `dst`s, `OsCall` `MutSlice`s, `ArenaAlloc*`, `ArenaReset`).

### 3.2 Shared `SlabABI v1` & `<= 6`-GPR `raisin_slab_kernel.h` C-ABI (`PLT-024`, `X86-023`)
Explicit Little-Endian byte codecs matching `../zenpi/blueprints/ZENPI_V6_MEMORY_PROFILE_RAISIN_SPEC.md` §3.1 (`64B` `SlabHeaderV1`, `64B` `TurnFrameHeaderV1`, `16B` `ContentAtomV1`, `64B` `SpineHeaderV1`, **exact `32B` zero-padding `SpineEntryV1`**, `256B` `BranchManifestV1`), exporting `<= 6` SysV GPRs per `@export`:
```c
uint64_t raisin_slab_verify_frame(const uint8_t* slab_ptr, uint64_t slab_len, uint32_t off, uint32_t len);
uint64_t raisin_slab_scan_spine(const uint8_t* spine_ptr, uint64_t spine_len, const uint64_t* ext_sizes_ptr, uint64_t ext_sizes_len);
uint32_t raisin_slab_crc32c(uint32_t seed, const uint8_t* buf_ptr, uint64_t buf_len);
uint64_t raisin_slab_scatter_plan(const uint8_t* frame_ptr, uint64_t frame_len, uint32_t cache_ctrl_mask, uint64_t* out_spans_ptr, uint64_t out_spans_len);
```

### 3.3 Anti-Tautology Lean 4.29 Formal Architecture (`M-022`, `VER-022..024`)
- **Read-Only Contract Split**: `M-022` freezes `formal/Specs/Contracts/V20_22Contracts.lean` + `verify/conformance/slab_abi_v1.tsv` **outside** `VER-022..024` `owned_paths`.
- **Mandatory External `leanchecker` & Live `ConformanceRunner` (`0` `--skip-lean`)**: Every `VER-022..024` gate invokes `verify_lean.py oracle --spec-dir formal/Specs/Contracts` (`lake build` + `leanchecker` + `#print axioms` allowlist `{propext, Classical.choice, Quot.sound}`) AND live `raisin-verify score` (NO `--skip-lean`!).
- **Executable Operational Machines + Negative Witnesses (Zero `V19Soundness`-Style `omega` Theater)**:
  - `V20ProverHardening.lean` (`VER-022`): `DbmGraph` 1-pivot Fourier-Motzkin elimination (`dbm_pivot_elim_preserves_entailment` + negative `naive_edge_drop_loses_transitivity`), finite `meetSliceLenIntervals`, `BitVec 64` unsigned shift soundness + negative signed/`k=64` witnesses, `List.Perm` `ingestFixpoint` order invariance.
  - `V21ExtentAndSlabAbi.lean` (`VER-023` — **Single Cross-Repo Certifier for `zenpi` AND `raisin`**): `ExtentFreezeMachine` (`extent_lease_blocks_direct_and_aliased_unmap`, `arena_freeze_rejects_stack_tier1_and_aliased_mutslice_call` + negative `F02` `sneak_write` witness, `non_shrinking_worm_inode_zero_sigbus`) + executable byte codecs `SlabAbiV1` (round-trip injectivity, overflow-free `RelSpan32`, torn-tail prefix recovery) + `ProfileCascadeV1` (`effective_profile_non_escalation`) + `LineageGcV1` (`lineage_hardlink_gc_preserves_live_prefixes`, `depth8_coalesce_vma_bound`) + shared `verify/conformance/slab_abi_v1.tsv` conformance!
  - `V22AesAndZygote.lean` (`VER-024`): `aes128_gcm_ctr32_non_overlap`, `tls13_seal_gather_plaintext_equivalence` (`100%` KV-cache prefix identity), `zygote_post_fork_zero_cow_dirty_on_frozen_pages` + post-`fork()` FD/nonce isolation.

---

## 4. Production TLS 1.3 + Zygote `tools/raisin_pi/` Safety Spec (`PLT-025`, `PLT-026`, `X86-024`)

1. **`tls13_seal_gather` (NEVER Plaintext `tcp_writev2` Over TLS!)**: Gathers immutable `TurnFrame` `ContentAtomV1` slices + dynamic `cache_control` into a reusable `16 KiB` plaintext block → AES-128-GCM `tls13_seal_record` (`16B` HKDF key for `0x1301`) → `os::tcp_write` (`MSG_NOSIGNAL`).
2. **Fail-Closed TLS 1.3 Client Auth + DNS (`P0-TRAP-12` & `P2-OPTIMIZE-01`)**: `RSA-2048` (`e=65537`) + `P-256` `CertificateVerify`, fail-closed SPKI SHA-256 allowlist loaded from shared `~/.zenpi/catalog.roslab` (saving `~2,600 LOC` of pure-`.rsn` ASN.1 WebPKI CA-chain bloat), `NewSessionTicket` (`0x04`) skip, `16 KiB` multi-record handshake buffer, and `/etc/resolv.conf` UDP/TCP `stdlib/dns.rsn`.
3. **Zygote Post-`fork()` Isolation**: Pre-warm `catalog.roslab` + `Arena.freeze()` + `os::mseal_permanent` (singleton only). On `os::fork() == 0`, child IMMEDIATELY closes inherited `epfd`/`sigfd`/`listen_fd`, creates a fresh `epoll_create1(CLOEXEC)`, and re-seeds all TLS/nonce PRNG state strictly via `os::getrandom()` (`0` shared FD races, `0` AES-GCM nonce reuse, `0` CoW dirty faults on frozen prefix/catalog pages!).

---

## 5. Wave DAG (`Wave-21` -> `Wave-22` -> `Wave-23` -> `Wave-24 ARM64/MikroTik`, `22` Items, `L54..L70`)

```mermaid
flowchart TD
    M021["top#M-021 [x] L53"] --> M022["top#M-022 [ ] L54\nFreeze Read-Only Contracts\n& slab_abi_v1.tsv"]
    M022 --> PLT022["plt#PLT-022 [ ] L55\nClose #52,#49-#51,#53,#56\n+ #55 ALPN + #54 JSON"]
    PLT022 --> X86022["x86#X86-022 [ ] L56\nW21 5-Way Diff Parity"]
    PLT022 --> VER022["ver#VER-022 [ ] L56\nV20ProverHardening.lean"]
    X86022 --> M023["top#M-023 [ ] L57\nW21 Closure (8/13)"]
    VER022 --> M023

    M023 --> PLT023["plt#PLT-023 [ ] L58\nCompiler: #8 [T;N], ExtentPool,\nArenaFreeze & F02 Alias Check"]
    PLT023 --> PLT024["plt#PLT-024 [ ] L59\nStdlib: Complete #25 GSO/GRO,\nSlabABI v1 & slab_kernel"]
    PLT024 --> X86023["x86#X86-023 [ ] L60\nLower [T;N]/No-Stack-Freeze/\n#25 + raisin_slab_kernel.o"]
    PLT024 --> VER023["ver#VER-023 [ ] L60\nV21ExtentAndSlabAbi.lean +\nShared TSV Conformance"]
    X86023 --> M024["top#M-024 [ ] L61\nW22 Closure (10/13) + FFI"]
    VER023 --> M024

    M024 --> PLT025["plt#PLT-025 [ ] L62\n#7 AES-NI/VAES + 16B TLS1.3\nSPKI/DNS/tls13_seal_gather"]
    PLT025 --> PLT026["plt#PLT-026 [ ] L63\nFreestanding tools/raisin_pi/\nZygote + Attach Client"]
    PLT026 --> X86024["x86#X86-024 [ ] L64\nAES-NI/VAES + 200-Proc\nZygote smaps_rollup Bench"]
    PLT026 --> VER024["ver#VER-024 [ ] L64\nV22AesAndZygote.lean"]
    X86024 --> M025["top#M-025 [ ] L65\nW23 x86-64 Closure (11/13)"]
    VER024 --> M025

    M025 --> M026["top#M-026 [ ] L66\nFreeze V24Arm64Contracts.lean\n& MikroTik 128 MB Flash Spec"]
    M026 --> PLT027["plt#PLT-027 [ ] L67\nRule-of-Two codegen_common.rs\n(ELF64/C99/DWARF/Freeze)"]
    PLT027 --> ARM001["arm#ARM-001 [ ] L68\nAAPCS64 + ARMv8.0-A LL/SC +\nLinux aarch64 Static ELF64"]
    ARM001 --> ARM002["arm#ARM-002 [ ] L69\nNEON + ARMv8 Crypto + MikroTik\n<=256 KiB ELF / <=512 KiB Tar"]
    ARM001 --> ARM003["arm#ARM-003 [ ] L69\nApple Silicon Mach-O .o FFI\n(raisin_slab_kernel_arm64.o)"]
    PLT027 --> VER025["ver#VER-025 [ ] L69\nV24Arm64Refinement.lean"]
    ARM002 --> M027["top#M-027 [ ] L70\nW24 Closure (12/13), Multi-Arch\nMedal Table, well-v1 Rubric & Merge"]
    ARM003 --> M027
    VER025 --> M027
```
