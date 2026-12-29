<!-- SPDX-License-Identifier: LicenseRef-MITNC-1.0 -->
# Raisin Open & Unresolved Issues Summary (as of `v1.0-sci`, `2026-12-29`)

This document tracks all **13 currently open GitHub issues** on `weiyangzen/raisin` following the completion of the 8-wave Scientific Computing Stack (**Wave-13 `v0.12` → Wave-20 `v1.0-sci`**, commits `a1d188b`–`21e6f50`, `51` pure-`.rsn` stdlib modules, `856` public Lean 4.29 theorems, `75/75` `b3ehive v3.3` gates).

> **Issue Closure Policy**: Issues with any unimplemented requirement or open repro remain **OPEN** until fixed, regression-tested, and verified end-to-end. Partially shipped issues transparently record both what landed and what remains.

---

## 1. Summary Index of All 13 Open Issues

| Issue | Category | Priority | Status | Reporter | Summary | Target Track |
| :--- | :--- | :---: | :--- | :--- | :--- | :--- |
| [#52](https://github.com/weiyangzen/raisin/issues/52) | Prover Regression | **P0** | Open (Unresolved) | `0xenzyme` | `v0.11` regression (follow-up to `#46`): struct bindings add 2 DBM relation-graph nodes per field, hitting the 128-node cap after 15 four-field bindings | **Wave-21** (Prover & Stdlib Hardening) |
| [#49](https://github.com/weiyangzen/raisin/issues/49) | Prover Bug | **P1** | Open (Unresolved) | `0xenzyme` | Calling a callee on an `inout` struct under an `if` drops `slice_lens` at CFG meet and misreports `E_CONTRACT_UNSUPPORTED` | **Wave-21** (Prover & Stdlib Hardening) |
| [#50](https://github.com/weiyangzen/raisin/issues/50) | Prover Bug | **P1** | Open (Unresolved) | `0xenzyme` | Lower bound learned from a guard (`len == 0` / `len < 12`) stays in `intervals` and is not combined with `requires(wire.len >= len)` in `diffs` | **Wave-21** (Prover & Stdlib Hardening) |
| [#51](https://github.com/weiyangzen/raisin/issues/51) | Prover Bug | **P1** | Open (Unresolved) | `0xenzyme` | `>>` and `<<` fall through to full-type-range in `apply_binary_transfer` (`v < 256` does not prove `v >> 4 < 16`) | **Wave-21** (Prover & Stdlib Hardening) |
| [#53](https://github.com/weiyangzen/raisin/issues/53) | Prover Bug | **P1** | Open (Unresolved) | `0xenzyme` | Variable-to-variable `if at == s.len { return }` / `at != s.len` does not refine `at <= s.len` into `at < s.len` | **Wave-21** (Prover & Stdlib Hardening) |
| [#56](https://github.com/weiyangzen/raisin/issues/56) | Prover Bug | **P1** | Open (Unresolved) | `0xenzyme` | Order of `requires` clauses (`doc.len >= len` first vs last) changes provability of `at + i` in `ingest_contract` | **Wave-21** (Prover & Stdlib Hardening) |
| [#55](https://github.com/weiyangzen/raisin/issues/55) | Stdlib Interop Bug/Feature | **P1** | Open (Unresolved) | `0xenzyme` | `crypto_tls13::tls13_client_build_hello` hard-codes ALPN `["h2", "http/1.1"]`, breaking HTTP/1.1 clients against HTTP/2 servers | **Wave-21** (Prover & Stdlib Hardening) |
| [#54](https://github.com/weiyangzen/raisin/issues/54) | Stdlib Ergonomics | **P2** | Open (Unresolved) | `0xenzyme` | `stdlib::json` only provides `json_scan` token counting; needs zero-alloc value readers (`json_find`, `json_member`, `json_number`, `json_string_copy`, `json_array_numbers`) and JSON writers | **Wave-21** (Prover & Stdlib Hardening) |
| [#8](https://github.com/weiyangzen/raisin/issues/8) | Language Feature | **P1** | Partially Resolved (`v0.9`/`v0.11`/`v0.13`) | `zzc0208` | Atomics, threads/futex, `stdlib::sync`/`parallel`, `@must_use`, and context structs shipped; **fixed-size inline struct arrays (`[T; N]` fields)** remain open | **Wave-22** (Toolchain, Language & Linux OS) |
| [#9](https://github.com/weiyangzen/raisin/issues/9) | Toolchain / FFI | **P2** | Partially Resolved (`v0.9`–`v0.12`) | `zzc0208` | `--symbols`, `--emit header`, PIE `ET_REL`, `--debug-info` DWARF v4 `.debug_line`, and 64B `.rodata` shipped; **`ET_DYN` (static-PIE / shared objects) and `.eh_frame` unwind tables** remain open | **Wave-22** (Toolchain, Language & Linux OS) |
| [#25](https://github.com/weiyangzen/raisin/issues/25) | Linux OS Syscalls | **P2** | Partially Resolved (`v0.5`/`v0.13`) | `zzc0208` | `SO_REUSEPORT`, `sendmmsg`/`recvmmsg`, `MSG_NOSIGNAL`, and `SYS_clone`/`futex` shipped; **`signalfd`, `SIGPIPE` suppression on TCP writes, `eventfd`, `timerfd`, UDP GSO/GRO, generic `setsockopt`/`getsockopt`** remain open | **Wave-22** (Toolchain, Language & Linux OS) |
| [#7](https://github.com/weiyangzen/raisin/issues/7) | x86-64 Crypto ISA | **P2** | Partially Resolved (`v0.9`–`v0.13`) | `zzc0208` | Orthogonal `CpuFeatures`, AVX2 ChaCha20/AEAD, `vzeroupper`, `--cpu dispatch` (`CPUID`+`XGETBV`), `F16C`/`VNNI`/`BF16`/`vfmaddsub` shipped; **dedicated AES-NI / VAES + AES-GCM (`TLS_AES_128_GCM_SHA256`)** remains open | **Wave-23** (Crypto & Multi-Arch) |
| [#24](https://github.com/weiyangzen/raisin/issues/24) | Cross-Arch Backend | **P2** | Open (Unresolved) | `zzc0208` | Dedicated **Native AArch64 (`arm64`) backend** (`targets/arm64_backend/`: AAPCS64, NEON, ARMv8 Crypto, Linux ELF64 & Apple Silicon Mach-O `.o`) | **Wave-23** (Crypto & Multi-Arch) |

---

## 2. Detailed Technical Breakdown

### Group A — Wave-21 Priority: Prover Regression, Completeness Bugs & Stdlib Interop (`#52`, `#49`, `#50`, `#51`, `#53`, `#56`, `#55`, `#54`)

1. **`#52` [P0 Regression] Prover DBM Node Bloat on By-Value Struct Bindings (`platform/raisin_prove_opt/src/prover.rs`)**
   - **Symptom**: Introduced in `v0.11` (`cd4c440`). Binding a 4-field struct return (`let m: Msg = pmsg(...)`) adds 8 nodes (`+2` per field) to `env.diffs` that persist even when dead; after 15 calls (137 nodes > 128 cap), `ensure_dbm_consistent` returns `NodeLimitExceeded` and subsequent `requires(buf.len >= len)` fail.
   - **Root Cause**: `build_call_contract_maps` / returned-struct field-length binding (`prover.rs:4103`, `:4179–4202`) inserts diff edges for every struct field unconditionally, even when the callee has no `ensures` referencing those fields or the binding is no longer live.
   - **Planned Fix**: Only bind/insert DBM diff edges for returned struct fields that are actually constrained by callee `ensures` (or have slice-length contracts), plus dead-VReg DBM pruning and a dedicated diagnostic if DBM node capacity is ever exceeded.
   - **Current Workaround**: Keep fewer than 15 struct-returning bindings per function, or split helper functions.

2. **`#49` [P1 Bug] `inout` Struct Field Length Dropped Across Conditional Call Merge (`platform/raisin_prove_opt/src/prover.rs`)**
   - **Symptom**: Two-level call chain (`caller_a` -> `take` -> `seal`) with an `inout` struct call inside an `if` drops `env.slice_lens[vreg]` at the CFG merge (`self.slice_lens.retain(|s, l1| other.slice_lens.get(s) == Some(l1))`), causing `ensures(sa.keys.len >= 16)` at `Return` to fail with a misleading `E_CONTRACT_UNSUPPORTED`.
   - **Planned Fix**: Preserve per-field length lower/upper bounds across CFG joins when predecessor length VRegs differ (meet their intervals/diffs onto a unified join fact instead of dropping the key entirely), and emit a dedicated `E_POSTCONDITION_UNPROVEN` (not `E_CONTRACT_UNSUPPORTED`) whenever a post-state binding cannot be resolved.
   - **Current Workaround**: Avoid conditional nested calls on `inout` structs carrying slice-length `ensures`, or guard the slice length locally.

3. **`#50` [P1 Bug] Guard-Learned Lower Bounds Not Combined with `requires` Diff Relations (`platform/raisin_prove_opt/src/prover.rs`)**
   - **Symptom**: Given `requires(wire.len >= len)` and `if len == 0u64 { return; }` (or `if len < 12u64 { return; }`), `wire[0]` / `doc[7u64]` fails `E_BOUNDS_UNPROVEN`, and passing constant `end = 7u64` to a callee with `requires(end <= len)` fails, even though `wire[len - 1]` passes in the same state.
   - **Root Cause**: `refine_edge_guard` (`Ne` / `Ge` / `Gt` arms) updates `env.intervals` via `tighten_with_aliases`, but does not propagate raised lower bounds along outgoing `diffs` edges (`diffs[(x, v)] = c` => `x >= v.lo + c`) or materialize zero-node edges for multi-hop Bellman-Ford.
   - **Planned Fix**: Propagate interval `lo`/`hi` tightenings across `diffs` neighbors inside `tighten_with_aliases` (bounded 1–2 hops or fixpoint on affected component).
   - **Current Workaround**: Place the equality/inequality guard before the relation guard, index relative to `len` (`doc[len - 5u64]`), or route constant indices through a helper with `requires(at < len)`.

4. **`#51` [P1 Bug] Bit-Shift Transfer Functions (`>>` and `<<`) Yield Full Type Range (`platform/raisin_prove_opt/src/prover.rs`)**
   - **Symptom**: `v < 256` does not prove `v >> 4 < 16` (`apply_binary_transfer` handles `BitAnd`, `Div`, `Rem`, but `Shr`/`Shl` fall through to the full-type-range default arm).
   - **Planned Fix**: Add sound transfer arms in `apply_binary_transfer`:
     - Unsigned `Shr` with constant shift `k ∈ [0, width)`: `[li.lo >> k, li.hi >> k]` + `set_diff(dst, lhs, 0)` (`dst <= lhs`).
     - Unsigned `Shl` with constant shift `k ∈ [0, width)` when `(li.hi as u128) << k <= type_max`: `[li.lo << k, li.hi << k]` + `set_diff(lhs, dst, 0)` (`lhs <= dst`).
   - **Current Workaround**: Use `(v >> 4u64) & 15u64` or `v / 16u64`.

5. **`#53` [P1 Bug] Variable Equality Guard `at == s.len` Does Not Refine `at <= s.len` to `at < s.len` (`platform/raisin_prove_opt/src/prover.rs`)**
   - **Symptom**: Under `requires(at <= doc.len)`, `if at == doc.len { return 0u8; } return doc[at];` (and `if at != doc.len { return doc[at]; }`) fails `E_BOUNDS_UNPROVEN`.
   - **Root Cause**: The `BinOp::Ne` arm in `refine_edge_guard` only narrows when one operand is a singleton constant interval (`lo == hi`).
   - **Planned Fix**: In the `Ne(lhs, rhs)` arm, if `proves_diff_fast(lhs, rhs, 0)` (`lhs <= rhs`), assert `set_diff(lhs, rhs, -1)` (`lhs < rhs`); symmetrically if `proves_diff_fast(rhs, lhs, 0)`, assert `set_diff(rhs, lhs, -1)`.
   - **Current Workaround**: Use `if at >= doc.len { return 0u8; }`.

6. **`#56` [P1 Bug] `requires` Clause Order Sensitivity (`platform/raisin_prove_opt/src/prover.rs`)**
   - **Symptom**: `requires(doc.len >= len); requires(at <= end); requires(end <= len)` proves `at + i`, whereas placing `requires(doc.len >= len)` last fails `E_ARITH_OVERFLOW`.
   - **Root Cause**: The two passes over `f.requires` in `ingest_contract` fail to narrow an existing interval entry (or need fixed-point closure over `(requires, intervals, diffs)` once all slice lengths are resolved).
   - **Planned Fix**: Ensure `insert_interval` intersects (`lo.max`, `hi.min`) existing intervals during contract ingestion and run `ingest_contract` to a short fixpoint (at most `requires.len` passes, terminating on no change) so `requires` ordering is strictly invariant.
   - **Current Workaround**: Place `requires(buf.len >= len)` before relational bounds between index variables.

7. **`#55` [P1 Stdlib Interop] `crypto_tls13::tls13_client_build_hello` Hard-Codes ALPN `["h2", "http/1.1"]` (`stdlib/crypto_tls13.rsn`)**
   - **Symptom**: Offering `h2` ahead of `http/1.1` causes HTTP/2-capable servers (GitHub, Cloudflare, nginx) to negotiate `h2` per RFC 7301, breaking HTTP/1.1 callers (since Raisin stdlib has no HTTP/2 framing yet). Also, hand-built ClientHello workarounds currently depend on undocumented offsets (`st[112..144]` X25519 private key, `st[472..504]` session ID).
   - **Planned Fix**: Add `tls13_client_build_hello_ex(st, sni, alpn, rand96, out, out_off)` accepting caller-controlled wire-format ALPN (empty = omit ALPN), update default `tls13_client_build_hello` to offer `http/1.1` (or preserve clean migration), and expose public state constants / `tls13_client_set_x25519_priv` helper.
   - **Current Workaround**: Construct the ClientHello manually with ALPN `http/1.1` and feed `tls13_init` + `tls13_transcript_update`.

8. **`#54` [P2 Stdlib Ergonomics] Full Zero-Alloc JSON Reader & Writer in `stdlib::json` (`stdlib/json.rsn`)**
   - **Symptom**: `stdlib/json.rsn` currently provides only `json_scan(src) -> JsonStats`. While Wave-20 added `io_table::ndjson_extract_f64_field` for tabular numeric NDJSON, general hierarchical JSON value extraction and serialization remain unimplemented.
   - **Planned Fix**: Add zero-alloc, slice-offset-based JSON value readers (`json_value_end`, `json_member`, `json_find`, `json_number`, `json_string_copy`, `json_array_numbers`) and streaming writers (`json_put_u64`, `json_put_string`, `json_copy_members_except`) to `stdlib/json.rsn`.
   - **Current Workaround**: Custom application-level scanner/writer layered over `json_scan(doc).valid`.

---

### Group B — Wave-22: Language, Toolchain & Linux Daemon Syscalls (`#8`, `#9`, `#25`)

9. **`#8` [P1 Partial] Fixed-Size Inline Struct Arrays (`[T; N]` Fields)**
   - **Already Shipped**: `@must_use` & bidirectional integer literal inference (`v0.9`), non-escaping slice-handle context structs (`v0.11`), native hardware atomics (`atomic::{load,store,fetch_add,cas}_{u32,u64}`, `atomic::fence` -> `lock xadd`/`lock cmpxchg`/`mfence`), freestanding Linux threads/futex (`os::thread_spawn_raw`/`thread_exit`/`futex_wait`/`futex_wake`), `stdlib::sync`, and multi-core `stdlib::parallel` (`v0.13`, `b4a21b1`).
   - **Remaining**: Fixed-size inline array fields `[T; N]` inside `struct` and `Table<T>` (value-typed inline storage with static bounds proving).

10. **`#9` [P2 Partial] `ET_DYN` (Static-PIE / Shared Objects) & `.eh_frame` Unwind Tables**
    - **Already Shipped**: `--symbols` on `ET_EXEC`, PIE-clean `.note.GNU-stack` `ET_REL` with `STB_LOCAL` private helpers, `--emit header` C99 FFI generation (`v0.9`/`v0.10`), `--debug-info` DWARF v4 `.debug_line` on both `ET_EXEC` and `ET_REL` + Rust `build.rs` guide (`v0.11`), and 64B-aligned `.rodata` on `ET_EXEC` & `ET_REL` (`v0.12`).
    - **Remaining**: `ET_DYN` static-PIE / shared-library emission and `.eh_frame` DWARF CFI unwind tables for full `perf`/`gdb` stack unwinding.

11. **`#25` [P2 Partial] Linux Daemon & High-Throughput Networking Syscalls (`stdlib::os`)**
    - **Already Shipped**: `SO_REUSEPORT` (`os::udp_bind`), batched `os::udp_sendmmsg`/`os::udp_recvmmsg`, `MSG_NOSIGNAL`-safe socket paths (`v0.5`), and `SYS_clone`/`SYS_futex`/`SYS_exit` (`v0.13`).
    - **Remaining**: `signalfd` + explicit `SIGPIPE` suppression (`MSG_NOSIGNAL` on `tcp_write`/`tcp_writev2`), `eventfd`, `timerfd_create`/`timerfd_settime`, `UDP_SEGMENT` (GSO) / `UDP_GRO`, and curated/generic `setsockopt`/`getsockopt`.

---

### Group C — Wave-23: Dedicated Crypto ISA & Cross-Architecture Backend (`#7`, `#24`)

12. **`#7` [P2 Partial] Hardware AES-NI / VAES + AES-GCM (`TLS_AES_128_GCM_SHA256`)**
    - **Already Shipped**: Orthogonal `CpuFeatures` (`--cpu auto|scalar|avx2|avx512`, `--cpu-features`), 0-spill AVX2 4-block ChaCha20/AEAD (`v0.9`), `vzeroupper` SHA-NI uplift (`v0.10`), runtime single-binary `--cpu dispatch` (`CPUID`+`OSXSAVE`+`XGETBV`, `v0.11`), `vfmaddsub231ps`/`pd` & `rsqrtss` (`v0.12`), and 9-bit `CPUID` dispatch with `F16C`/`AVX512_VNNI`/`AVX512_BF16` (`v0.13`).
    - **Remaining**: Hardware `AES-NI` / `VAES` + `PCLMULQDQ` AES-GCM intrinsics and `TLS_AES_128_GCM_SHA256` cipher suite integration in `stdlib::crypto_tls13`.

13. **`#24` [P2 Open] Native AArch64 (`arm64`) Backend (`targets/arm64_backend/`)**
    - **Scope**: Three-phase cross-architecture leaf target:
      1. Core AAPCS64 codegen + Linux `aarch64` ELF64 (`ET_EXEC` & PIE-clean `ET_REL` + `--emit header`) matching `RefEval` parity.
      2. 128-bit NEON + ARMv8 Crypto (`sha256*`, `crc32c`, `pmull`, `aes`) & `eq_mask_u8`/`ctz64`/`prefetch_r0` lowering.
      3. Mach-O `arm64` `.o` FFI object export for Apple Silicon macOS / iOS / Android hosts.
    - **Leverage from `v1.0-sci`**: All **51 pure-`.rsn` stdlib modules** (BLAS/LAPACK/NumPy/SciPy/DataFrame/I/O/Crypto) sit cleanly above MIR and will automatically inherit native AArch64 codegen once the backend lands.
