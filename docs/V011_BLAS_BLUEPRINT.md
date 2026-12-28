<!-- SPDX-License-Identifier: LicenseRef-MITNC-1.0 -->
# Raisin v0.11 (Wave-12) Blueprint — Complete JEDEC-Aware BLAS, NumPy/SciPy/Pandas Ergonomics, YMM/ZMM Vector Regalloc, Runtime CPUID Dispatch & A+C Closure (`#23`, `#26`–`#38`, `#40`–`#48`, `#7` dispatch, `#9` DWARF)

> **Philosophy**: Occam's Razor — unify all **6 P0 bugs**, **13 Prover/Contract/Diagnostics P1s**, **`#7` runtime `--cpu dispatch`**, **`#9` minimal DWARF `.debug_line`**, and **3 minimal backend BLAS levers (YMM/ZMM vector regalloc, `f64` SIMD parity, `sqrtss`/`sqrtsd`)** to build a **Ring-0, zero-crate, zero-Python complete BLAS + NumPy/SciPy/Pandas pure-`.rsn` numerical stack** (`stdlib::blas`, `stdlib::ndarray`, `stdlib::linalg`, `stdlib::dataframe`, `stdlib::math`, `stdlib::hashmap`) grounded in our 1:1 learn canon (`docs/learn/blas_numpy_scipy_pandas_jedec_1to1.md`). Strictly non-BLAS issues (`#7` AES-NI, `#8` `[T; N]`/threads, `#9` `ET_DYN`, `#24` AArch64, `#25` Linux daemon syscalls, `#39` const slice literals) remain **OPEN** for dedicated follow-up waves.

## Architecture & Cut Plan

### Cut-1: Platform Prover, Contract, Frontend & Diagnostic Sealing (`plt#PLT-013`)
1. **P0 Fixes (`#43`, `#32`, `#48`, `#46`)**:
   - `#43`: Enforce `prim_int_bounds_i128` range validation inside `FnLower::lower_contract` constant folding (`E_LIT_OVERFLOW` on overflow; reject silent `*%` wrap-to-zero).
   - `#32` + `#48`: Replace `si <= bi` heuristic in `prover.rs` with exact iterative CFG dominators (`dominates(si, bi)`), AND clamp `widen_in_place` / `widen_to_top_in_place` to `prim_bounds(f.vreg_types[k])` so unsigned types (`u8`/`u32`/`u64`) can NEVER widen below `0`.
   - `#46`: Stop inserting dead constant-equality nodes into `env.diffs` during `refine_edge_guard`, check O(1) direct intervals BEFORE DBM node-cap abort, and run Bellman-Ford on the `(a, b)` connected component (raising cap from 128 global nodes to 256 component nodes + explicit diagnostic note if exceeded).
2. **P1 Prover & Contract Completeness (`#23`, `#26`, `#27`, `#29`, `#30`, `#31`, `#33`, `#34`, `#35`, `#36`, `#40`, `#41`, `#42`, `#44`)**:
   - `#23` (deferred!): Allow **post-state-only `ensures`** on `inout` parameters & struct fields (`ensures(self.rows * self.stride <= self.data.len)`, `ensures(x > 0u64)`): verify against final post-state VRegs at callee `return`, and inject into caller `ProofEnv` on non-aliased post-call VRegs/fields after invalidating pre-call facts.
   - `#26`: Filter `ProofEnv::product_bounds` against the indexed slice's target length (return all matching bounds / check target length compatibility).
   - `#31` + `#33`: Intersect `ProductBound` interval `[0, bound.hi]` with `interval_mul_checked(li, ri)` in `apply_binary_transfer` `Mul` arm.
   - `#36`: Insert target integer `prim_bounds(to)` for float→int `MirInst::Cast`.
   - `#34`: Tighten unsigned `Ne` against `0` (and false edge of `Eq` against `0`) to `[1, ..]` via `tighten_with_aliases`.
   - `#29`: Ingest `requires(len >= var + k)` by narrowing `var.hi <= MAX_CANONICAL_LEN - k` (so `var + j` proves non-overflowing), and propagate `SubSlice` same-offset difference relations `a[i..]` / `b[i..]`.
   - `#27`: Record `diff(dst, src, 0)` + `diff(src, dst, 0)` on fitting integer casts, handle `0 <= nx < len as i64`, and tie repeated casts of the same `(src, dst_ty)`.
   - `#40` + `#30`: Harvest loop comparison thresholds (constants & loop bounds) for sound threshold widening in `widen_in_place` so `while i < n { i = i + 1; }` converges at `i <= n` and flag-controlled loops stabilize cleanly, and ensure exit edge preserves negated guard (`i >= n`).
   - `#35`: Carry `span: Span` on `MirInst::Binary`, `MirInst::Unary`, `MirInst::Cast`; format `Interval::TOP` endpoints as `unbounded`; print the failing `requires(...)` expression in `E_PRECONDITION_UNPROVEN`.
   - `#41`: Extend `is_contract_supported` / `check_contract_entailed` / `ingest_contract` for `a + b <= K`, `len >= w * K`, `i < w * h`, `a || b`, and `ensures(result == w * h)`.
   - `#42`: Wire `agg_fields` for `MirType::Struct` return values at callee `Return` and caller `Call` dst so `ensures(result.data.len >= cap)` works identically to struct parameters.
   - `#44`: Interprocedural return-slice provenance summary (returning a `.rodata` literal or sub-slice of an `Owned` param preserves provenance instead of blindly degrading to `ExternMayAlias`).
3. **Ergonomics & Numerical Platform Support (`#28`, `#37` frontend, `#38` scalar `sqrt`, `v4f64`)**:
   - `#28`: Re-enable `==`/`!=` on payload enums when at least one operand is a unit variant (tag-only comparison) + fix `RefEval` enum equality & add differential tests.
   - Register `v4f64` in `SimdType::from_alias`, add `SimdOp::{CmpGt, CmpGe, CmpNe}` (plus `F64` support in `RefEval`), and add `UnaryOp::Sqrt` (`math::sqrt_f32` / `math::sqrt_f64`) + `OsOp::CpuHasFeatures` / `__raisin_cpu_caps` query for runtime dispatch.
4. **Complete Pure-`.rsn` BLAS + NumPy / SciPy / Pandas Stdlib (`stdlib/`)**:
   - `stdlib/math.rsn` (`#38`): `sqrt_f32`/`sqrt_f64` (HW `sqrtss`/`sqrtsd`), `abs_f32`/`abs_f64`, `floor_f32`/`floor_f64`, `ceil_f32`/`ceil_f64`, `sin_f32`/`cos_f32`/`atan2_f32`/`exp_f32`/`tanh_f32` (+ `f64` counterparts).
   - `stdlib/hashmap.rsn` (`#45`): `fnv1a_bytes(s: Slice<u8>) -> u64` + `hm_get(hm, key, out: inout u64) -> bool`.
   - `stdlib/blas.rsn`: Complete JEDEC-aware BLAS Level 1 (`s/d` `dot`, `axpy`, `axpby`, `scal`, `copy`, `swap`, `nrm2`, `asum`, `iamax`, `rot`, `rotg`), Level 2 (`gemv`, `ger`, `symv`, `trmv`, `trsv`, `syr`, `syr2`), Level 3 (`gemm` with contiguous `packA`/`packB` + register-tiled AVX-512 `12×32`/`12×16` & AVX2 `6×16`/`6×8` & Scalar microkernels + runtime CPUID dispatch, `syrk`, `syr2k`, `symm`, `trmm`, `trsm`), and OpenBLAS/MKL/cuBLAS superset (`gemm_strided_batched`, `gemm_pack_b`/`gemm_compute_packed`, `gemm_bias_act`, `omatcopy`, `imatcopy`, `geam`).
   - `stdlib/ndarray.rsn`: 1:1 NumPy/`ndarray` `MatF32`/`MatF64` (`zeros`, `ones`, `full`, `eye`, `arange`, `linspace`, `jedec_skew_stride`, `as_contiguous`, cache-blocked `transpose`, zero-copy `row`/`slice_rows`, zero-alloc contiguous broadcasting `bcast_add_row`/`col`/`scalar`/`mul_row`, reductions `sum`/`mean`/`var`/`std`/`min`/`max`/`argmin`/`argmax`/`sum_axis0`/`sum_axis1`, `clip`, `where_gt`, `cumsum`, `take_rows`, `matmul`).
   - `stdlib/linalg.rsn`: 1:1 SciPy `linalg` (`norm_l2`, `norm_fro`, `solve_triangular`, `cholesky`, `cho_solve`, `lu_factor`, `lu_solve`, `solve`, `det`, `inv`, `qr`) built atop `stdlib::blas`.
   - `stdlib/dataframe.rsn`: 1:1 Pandas/`polars` columnar `ColF64`/`StrCol` (`filter_gt_f64`, `filter_lt_f32` via SIMD compare bitmask + `bit::ctz64`, `masked_sum_f64`, `groupby_sum_u64`, `groupby_sum_str`, `rolling_mean_f64`, `shift_f64`, `diff_f64`, `corr_f64`, `cov_f64`, `argsort_f64`).

### Cut-2: x86-64 Backend — `#47` Fix, YMM/ZMM Regalloc, `f64` SIMD, `#37` AVX2 Compare, `#7` `--cpu dispatch`, `#9` DWARF `.debug_line` (`x86#X86-013`)
1. **`#47` P0 Fix**: Never allow jump-threading (`thread_target`) to skip any block present in `hoisted_at_bb` (and exclude `cmov_skip` preheaders from LICM), verified by `disasm_oracle` + O0/O2/O3 parity tests.
2. **Unified YMM/ZMM Vector Register Allocator (`regalloc.rs` + `lower_x86.rs`)**: Allocate `MirType::Simd` VRegs into `ymm4..15` (AVX2, 12 regs) and `zmm4..31` (AVX-512, **28 regs!**), eliminating per-instruction stack spills in `SimdLoad`, `SimdStore`, `SimdBroadcast`, `SimdBin`, `SimdFma`, `SimdUnary`, `SimdReduce`, `SimdSelect`, and `Copy`.
3. **Full `f64` SIMD + `#37` AVX2 Compare + Scalar `sqrtss`/`sqrtsd` (`asm_x86.rs` + `lower_x86.rs`)**:
   - AVX2 `vcmpps ymm + vmovmskps` and `vcmppd ymm + vmovmskpd` (`Lt`/`Le`/`Eq`/`Gt`/`Ge`/`Ne`) + AVX-512 `vcmppd k + kmovw` (`#37`).
   - `v4f64` (YMM) & `v8f64` (ZMM) `vaddpd`, `vsubpd`, `vmulpd`, `vdivpd`, `vminpd`, `vmaxpd`, `vsqrtpd`, `vfmadd231pd`, `vbroadcastsd`, `vmovupd`, `vblendmpd`/`vblendvpd`, `hsum`/`hmax`.
   - Scalar `sqrtss`/`sqrtsd` for `UnaryOp::Sqrt` (`#38`).
4. **`#7` Single-Binary Runtime `--cpu dispatch` (`elf64.rs` + `asm_x86.rs` + `lower_x86.rs` + `main.rs`)**:
   - Emit a compact `CPUID` + `XGETBV` probe in `_start` (and lazy init for `ET_REL`) storing detected hardware capability bitmask into `.bss[16]` (bits: `AVX2|FMA`, `AVX512F|BW`, `SHA-NI`, `PCLMUL`, `VPCLMUL`, `BMI1`).
   - Expose `cpu::runtime_caps() -> u64` intrinsic + runtime-dispatched crypto/CRC/SIMD paths under `--cpu dispatch`, verified by `disasm_oracle` (`cpuid` + `xgetbv` decoding) and native execution!
5. **`#9` Minimal DWARF v4 `.debug_line` (`--debug-info`, `elf64.rs` + `main.rs`)**:
   - Track `(code_offset, file_id, line)` per function/instruction in `CompiledModule`, emit valid DWARF v4 `.debug_line` section alongside `.symtab`/`.strtab` on both `ET_EXEC` and `ET_REL` when `--debug-info` is passed, verified via `objdump --dwarf=decodedline` / `llvm-dwarfdump`!

### Cut-3: Lean 4.29 Mechanization (`V11Soundness.lean`), Extended Twins/Mutants & Master Gate (`ver#VER-013`, `top#M-013`)
- `formal/Specs/V11Soundness.lean` (`>= 24` new public Lean 4.29 theorems, `0 sorry`, `0 warnings`, standard axioms only):
  1. Dominator back-edge soundness & unsigned `widen >= 0` preservation (`#32`/`#48`) + negative counterexample (`widen_to_neg` breaks `c < len`).
  2. LICM preheader reachability invariant (`#47`) + negative counterexample (skipped preheader leaves stale reg).
  3. Contract constant-folding range soundness (`#43`) + negative counterexample (`2^62 * 4` wraps).
  4. Post-state `inout` `ensures` soundness (`#23`) & returned-struct `result.field.len` soundness (`#42`).
  5. `ProductBound` multi-slice + interval-intersection soundness (`#26`/`#31`/`#33`).
  6. GotoBLAS/BLIS contiguous packing bijectivity (`packA`/`packB` preserves `A[i,k]`, `B[k,j]` for all `0 <= i < M, 0 <= k < K, 0 <= j < N`), JEDEC skew stride non-aliasing (`(s * elem) % 4096 != 0`), and blocked GEMM associativity/dimension invariants!
  7. CPUID + XGETBV runtime dispatch safety (`OSXSAVE && (XCR0 & 0xE6) == 0xE6` required before ZMM dispatch, `#7`).
- Extended `raisin-verify` regressions (`>= 164` cases), disk twins (`>= 89` pairs), and live pass mutants (`>= 92`, `0` survivors, `100.00/100` score).
- `verify/GRAND_TABLE_V011.md` (Single Unified Per-Column Medal Grand Table via `raisin table --lint-file`), `verify/waves/wave12_v011_blas.json`, and `M-013.sh` chaining `PLT-013` → `X86-013` → `VER-013` → `M-012` → `M-011` → `M-010` → `M-009` + `b3ehive validate stack --strict-budget` & `boundaries`.
