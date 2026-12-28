<!-- SPDX-License-Identifier: LicenseRef-MITNC-1.0 -->
# 1:1 Learn Canon: OpenBLAS / MKL / cuBLAS Superset, NumPy / SciPy / Pandas Ergonomics & JEDEC DDR5 Memory Architecture

Frozen reference learning canon for **Raisin v0.11 (Wave-12)** (`docs/V011_BLAS_BLUEPRINT.md`), derived directly from empirical API inspection of `scipy.linalg.blas` (152 symbols), `numpy` 2.0.2, `scipy.linalg` 1.13.1, `pandas` 2.3.3, OpenBLAS/oneMKL/cuBLASLt specifications, and JEDEC **JESD79-5 (DDR5)** / **JESD79-4 (DDR4)** + GotoBLAS/BLIS micro-architecture principles.

---

## 1. JEDEC DDR5/DDR4 & Cache-Hierarchy Contiguous Memory Engineering

Random strided memory access is the #1 enemy of numerical performance. Raisin's `stdlib::blas`, `stdlib::ndarray`, and `stdlib::dataframe` obey five JEDEC-grounded hardware invariants:

| Hardware Constraint (JEDEC JESD79-5 DDR5 / x86-64 Zen 4) | Failure Mode of Naive Strided Code | Raisin v0.11 Contiguous Memory Invariant |
| :--- | :--- | :--- |
| **64B Cache Line / DDR5 BL16 Burst** (`16 × 32-bit` per sub-channel) | Non-contiguous column access fetches 64B to use 4B (`6.25%` bus utilization) | Every micro-panel (`Ap`, `Bp`), vector load, and `Table<T>` column streams sequentially in 64B cache-line multiples (`64B` Arena alignment). |
| **8 KiB DRAM Open-Page Row Buffer** (`8 Bank Groups × 4 Banks = 32 banks/rank`) | Strided `A[i * lda + k]` / `B[k * ldb + j]` closes & precharges DRAM rows (`tRP + tRCD ~ 30 ns` penalty per miss) | GotoBLAS/BLIS **Contiguous Micro-Panel Packing** (`pack_a_f32/f64`, `pack_b_f32/f64`): copy non-contiguous panels once into linear 64B-aligned `arena` slabs (`Ap` = `MR`-wide column strips, `Bp` = `NR`-wide row strips) so inner `K`-loops achieve **~100% open-page row-buffer hits** and full L2 hardware streamer prefetch. |
| **L1D 4 KiB Set Aliasing** (`32 KiB 8-way = 4 KiB/way` on Zen 4/Skylake) | Power-of-two matrices (`lda = 1024 f32 = 4096 B`) map every row to the **same L1D set** → severe conflict thrashing & DDR bank-group collision | **`jedec_skew_stride(cols, elem_bytes)`**: pads allocated matrix rows by `+1` cache line (`+16 f32` / `+8 f64`) whenever `(cols * elem_bytes) % 4096 == 0`, breaking 4K-aliasing and bank-group lockstep. |
| **L1D / L2 / L3 Cache Blocking (`MR, NR, KC, MC, NC`)** | Unblocked `i-j-k` GEMM reloads `B` from DRAM `M` times (`O(M·N·K)` DRAM traffic) | **Register-tiled 5-loop BLIS schedule**: AVX-512 `SGEMM` (`MR=12, NR=32, KC=256, MC=192, NC=512` → `24 ZMM` accumulators, `0` spills), AVX-512 `DGEMM` (`MR=12, NR=16, KC=256, MC=96, NC=256`), AVX2 `SGEMM` (`MR=6, NR=16, KC=256, MC=96, NC=256` → `12 YMM` accumulators, `0` spills), AVX2 `DGEMM` (`MR=6, NR=8, KC=256, MC=96, NC=128`). |
| **Zero Intermediate Tensor Materialization (Broadcast & Epilogue Fusion)** | NumPy `relu(A @ B + bias)` allocates 3 separate `M×N` arrays = `6×` DRAM traffic | **Fused Register-Tile Epilogue** (`sgemm_bias_act`/`dgemm_bias_act`: bias broadcast + ReLU/GELU/SiLU applied inside ZMM/YMM accumulators before single DRAM store) + **Zero-Copy Stride-0 Contiguous Broadcast** (`bcast_row`/`bcast_col`/`bcast_scalar` streaming contiguous rows without expanding `[1, N]` or `[M, 1]` into `M×N`). |

---

## 2. 1:1 OpenBLAS / MKL / cuBLAS Superset Mapping (`stdlib::blas`)

Every standard real (`f32` `s*` & `f64` `d*`) BLAS Level 1/2/3 operation plus OpenBLAS/MKL/cuBLASLt extensions maps 1:1 into pure `.rsn` (`stdlib/blas.rsn`, `@verify(strict)` / `@verify(checked)` zero-alloc arena):

| Layer | OpenBLAS / MKL / cuBLAS Reference Routines | Raisin `stdlib::blas` 1:1 Functions (`f32` & `f64`) | Notes |
| :--- | :--- | :--- | :--- |
| **Level 1** | `s/ddot`, `s/daxpy`, `s/dscal`, `s/dcopy`, `s/dswap`, `s/dnrm2`, `s/dasum`, `is/idamax`, `s/drot`, `s/drotg`, `s/daxpby` (OpenBLAS/MKL) | `sdot`/`ddot`, `saxpy`/`daxpy`, `sscal`/`dscal`, `scopy`/`dcopy`, `sswap`/`dswap`, `snrm2`/`dnrm2`, `sasum`/`dasum`, `isamax`/`idamax`, `srot`/`drot`, `srotg`/`drotg`, `saxpby`/`daxpby` | Vectorized register-resident YMM/ZMM inner loops + exact scalar tails; `snrm2`/`dnrm2` uses scaled Blue/overflow-safe accumulation. |
| **Level 2** | `s/dgemv` (`N`/`T`), `s/dger`, `s/dsymv` (`U`/`L`), `s/dtrmv` (`U`/`L`, `N`/`T`, `U`/`N`), `s/dtrsv` (`U`/`L`, `N`/`T`, `U`/`N`), `s/dsyr`, `s/dsyr2` | `sgemv`/`dgemv`, `sger`/`dger`, `ssymv`/`dsymv`, `strmv`/`dtrmv`, `strsv`/`dtrsv`, `ssyr`/`dsyr`, `ssyr2`/`dsyr2` | Contiguous row-major dot/axpy paths avoiding strided column thrashing. |
| **Level 3** | `s/dgemm` (`N`/`T` × `N`/`T`), `s/dsyrk`, `s/dsyr2k`, `s/dsymm`, `s/dtrmm`, `s/dtrsm` | `sgemm`/`dgemm`, `ssyrk`/`dsyrk`, `ssyr2k`/`dsyr2k`, `ssymm`/`dsymm`, `strmm`/`dtrmm`, `strsm`/`dtrsm` | GotoBLAS/BLIS 5-loop contiguous `packA`/`packB` + zero-spill YMM/ZMM FMA microkernels (`MR×NR`) + runtime `--cpu dispatch`. |
| **Superset (MKL/cuBLASLt/OpenBLAS)** | `cblas_?gemm_batch_strided` / `cublas?gemmStridedBatched`, `cblas_?gemm_pack` + `gemm_compute`, `cublasLt` bias+activation epilogue, `mkl_?omatcopy` / `imatcopy`, `cublas?geam` | `sgemm_strided_batched`/`dgemm_strided_batched`, `sgemm_pack_b`/`sgemm_compute_packed`, `dgemm_pack_b`/`dgemm_compute_packed`, `sgemm_bias_act`/`dgemm_bias_act` (`None`/`ReLU`/`GeLU`/`SiLU`), `somatcopy`/`domatcopy`, `simatcopy`/`dimatcopy`, `sgeam`/`dgeam` | Zero-heap-alloc `arena` scratch packing; `pack_b` pre-packs static ML weights once into JEDEC-contiguous panels; `bias_act` fuses epilogue in registers. |

*(Note: Complex `c*`/`z*` & banded/packed legacy Fortran `gbmv`/`sbmv`/`tbmv` are intentionally deferred as Wave-13 extensions per Occam's Razor — `s*`/`d*` real Level 1/2/3 + batched/packed/epilogue covers 99% of ML, scientific computing, NumPy/SciPy, and Polars workloads.)*

---

## 3. 1:1 NumPy / SciPy / Pandas Ergonomics Mapping (`stdlib::ndarray`, `stdlib::linalg`, `stdlib::dataframe`)

Designed for 1-line ergonomic clarity familiar to Python (`numpy`/`scipy`/`pandas`) and Rust (`ndarray`/`polars`) developers while retaining Raisin's zero-alloc arenas & static bounds proofs:

| Ecosystem | Python / Rust Reference Idioms | Raisin 1:1 Pure-`.rsn` API | Contiguous Memory Design |
| :--- | :--- | :--- | :--- |
| **NumPy / `ndarray`** (`stdlib::ndarray`) | `zeros`, `ones`, `full`, `arange`, `linspace`, `eye`, `reshape`, `transpose`, `ascontiguousarray`, `broadcast_to`, `matmul`/`@`, `dot`, `outer`, `sum`/`mean`/`var`/`std`/`min`/`max`/`argmin`/`argmax`, `where`, `clip`, `cumsum`, `argsort`, `take`, `slice_rows` | `MatF32` / `MatF64` (`{ data, rows, cols, stride }`) with `impl` methods: `zeros`, `ones`, `full`, `eye`, `arange`, `linspace`, `is_contiguous`, `as_contiguous`, `transpose` (cache-blocked 64B tile), `row`/`slice_rows` (zero-copy view), `bcast_add_row`/`bcast_add_col`/`bcast_mul_row`/`bcast_scale`/`bcast_add_scalar`, `matmul`, `sum`, `mean`, `var`, `std`, `min_val`, `max_val`, `argmin`, `argmax`, `sum_axis0`, `sum_axis1`, `clip`, `where_gt`, `cumsum`, `take_rows` | Row-major contiguous slabs with `jedec_skew_stride`; zero-copy `row(i)` sub-slice views; broadcast ops stream contiguous rows without allocating expanded copies; verified via `ensures(result.data.len >= result.rows * result.stride)` (`#42`) & `inout` post-state `ensures` (`#23`). |
| **SciPy `linalg`** (`stdlib::linalg`) | `norm`, `solve_triangular`, `cholesky`, `cho_solve`, `lu_factor`, `lu_solve`, `solve`, `det`, `inv`, `qr_gram_schmidt`, `lstsq` | `norm_l2_f64`, `norm_fro_f64`, `solve_triangular_f64` (via `dtrsv`/`dtrsm`), `cholesky_f64` (blocked LL^T via `dsyrk`+`dtrsm`), `cho_solve_f64`, `lu_factor_f64` (partial pivoting), `lu_solve_f64`, `solve_f64`, `det_f64`, `inv_f64`, `qr_f64` (Householder QR) | Directly layered atop `stdlib::blas` Level 2/3 (`dgemm`, `dtrsm`, `dsyrk`, `dtrsv`) for O(N³) cache-optimal performance! |
| **Pandas / `polars`** (`stdlib::dataframe`) | `Series` / `DataFrame`, `filter` (`col > thresh`), `sum`/`mean`/`min`/`max`/`count`, `groupby(key).agg(sum/mean/count)`, `sort_values` (argsort), `rolling_mean`, `shift`, `diff`, `corr`, `cov`, `value_counts` | `ColF64` / `ColI64` / `StrCol` (zero-copy contiguous byte slab + offset/len columns), `filter_gt_f64` / `filter_lt_f32` (uses AVX2/AVX-512 `vcmppd`/`vcmpps` bitmask + `bit::ctz64`!), `masked_sum_f64`, `groupby_sum_u64` / `groupby_sum_str` (uses `hashmap::fnv1a_bytes` + `hm_get`), `rolling_mean_f64`, `shift_f64`, `diff_f64`, `corr_f64`, `cov_f64`, `argsort_f64` | Columnar SoA slabs (64B aligned) — zero Arrow/JVM/Python object overhead, vectorized SIMD predicate masks (`#37`) compacted via `bit::ctz64`. |

---

## 4. Exact A+C Issue Coverage vs Non-BLAS Deferral Boundary (Questions 2 & 3)

### Included & Solved Cleanly in Wave-12 (`v0.11` — 20 Issues Fully Closed + 2 Partial Milestones Shipped)
- **All 6 P0 Issues (CLOSED in v0.11)**: `#47` (O3 LICM empty-preheader miscompile), `#43` (contract const `i128` overflow), `#32` + `#48` (real CFG dominator back-edge + unsigned `widen` clamp `>= 0`), `#37` (AVX2 `vcmpps`/`vcmppd` + `vmovmskps`/`vmovmskpd` + `Gt`/`Ge`/`Ne`), `#46` (DBM >128-node cliff & dead const-eq edges).
- **All 13 Prover / Contract / Diagnostics P1 Issues (CLOSED in v0.11 — powering `@verify(strict)` BLAS/ndarray/DataFrame)**: `#23` (deferred `inout` post-state `ensures`), `#26` (multi-slice `ProductBound`), `#31` + `#33` (`ProductBound` interval intersection), `#36` (float→int cast range), `#34` (unsigned `!= 0` / `== 0` false-branch `>= 1`), `#29` (`s.len >= start + N` + dual sub-slice len), `#27` (int cast equality/range & repeated casts), `#40` + `#30` (loop exit negated guard + threshold widening), `#35` (`Binary`/`Unary`/`Cast` span + `unbounded` display + failing `requires` text), `#41` (extended contract shapes `a+b<=K`, `w*K`, `i<w*h`, `||`, `result==w*h`), `#42` (returned struct `ensures(result.field.len >= cap)`), `#44` (interprocedural slice return provenance).
- **3 Numerical/Ergonomic P2 Issues (CLOSED in v0.11)**: `#38` (`stdlib::math` HW `sqrtss`/`sqrtsd`, `abs`, `floor`, `ceil`, `sin`, `cos`, `atan2`, `exp`, `tanh`), `#45` (`stdlib::hashmap` `fnv1a_bytes` + `hm_get -> bool`), `#28` (unit-variant `==`/`!=` on payload enum + `RefEval` fix).
- **2 Deferred Production Issues (Major Milestones Shipped, Kept OPEN for Non-BLAS Remainder)**:
  - **`#7`**: Single-binary runtime **`--cpu dispatch`** (`CPUID` + `XGETBV` probe at startup into `.bss` + runtime ISA dispatch for BLAS/SIMD/crypto/CRC) **SHIPPED**; kept OPEN strictly for non-BLAS AES-NI / AES-GCM.
  - **`#9`**: Opt-in **`--debug-info`** minimal DWARF v4 `.debug_line` + `.symtab` (`ET_EXEC` & `ET_REL`) + Rust `build.rs` FFI doc **SHIPPED**; kept OPEN strictly for non-BLAS static-PIE `ET_DYN` & `.eh_frame`.

### Strictly Non-BLAS Issues Deferred to Later Waves (ALL Kept OPEN — Zero Careless Closes)
- **`#7` remainder**: Hardware AES-NI / VAES + AES-GCM (TLS cryptography, non-BLAS).
- **`#8` remainder**: Inline fixed-size struct arrays `[T; N]` & native OS threads/atomics (`clone`/`futex`/`AtomicU64`).
- **`#9` remainder**: Static-PIE `ET_DYN` & full `.eh_frame` unwind tables.
- **`#24`**: Native AArch64 (`arm64`) backend + NEON/ARMv8 Crypto + Mach-O `.o` (separate cross-architecture milestone).
- **`#25`**: Linux daemon syscalls (`signalfd`, `eventfd`, `timerfd`, `setsockopt` UDP GSO/GRO — polite reply notes `SO_REUSEPORT`, `sendmmsg`/`recvmmsg`, `MSG_NOSIGNAL` are ALREADY implemented!).
- **`#39`**: `const` non-string slice literals (`const T: Slice<f32> = [...]`).
