<!-- SPDX-License-Identifier: LicenseRef-MITNC-1.0 -->
# Raisin Long-Term Multi-Wave & Multi-Layer Scientific Computing Blueprint (`Wave-13 v0.12` → `Wave-20 v1.0-sci`)

```yaml
blueprint_id: sci_roadmap
role: master_roadmap
revision: b3ehive-v3.3
baseline_wave: Wave-12 (v0.11, M-013, commit 68dcfd3)
target_waves: Wave-13 (M-014) .. Wave-20 (M-021)
layers_reserved: L30 .. L53
invariants:
  external_crates: 0
  python_in_repo: 0
  libc_or_libm_runtime_deps: 0
  lean_sorry_or_custom_axiom: 0
  spdx: LicenseRef-MITNC-1.0
```

> **Honest Baseline (`v0.11`, Wave-12)**: Raisin currently ships **~209** pure-`.rsn` numerical functions across `stdlib/{math,blas,ndarray,linalg,dataframe}.rsn` (real dense `S`/`D` BLAS with 0-spill AVX-512/AVX2 GEMM microkernels, 2D `MatF32`/`MatF64`, 11 basic linear-algebra decompositions, and 16 single-column DataFrame operators).
>
> **Long-Term Goal (`v0.12` → `v1.0-sci`)**: Systematically expand Raisin's Ring-0 pure-`.rsn` scientific computing stack across **6 strict horizontal layers** and **8 sequential `b3ehive v3.3` waves** to reach **~1,850+ verified functions** with full parameter/flag parity against **Netlib BLAS + OpenBLAS/MKL/cuBLAS + LAPACK + NumPy + SciPy + Pandas/Polars**, mechanically audited by Lean 4.29 proofs (`0 sorry`) and temporary out-of-tree oracle cross-checks against upstream reference libraries.

---

## 1. Six-Layer Strict Dependency Architecture (Anti-Mud / Occam's Razor)

Every wave strictly follows bottom-up layering so upper scientific libraries never fight missing compiler or memory primitives:

```mermaid
flowchart TB
    L5["Tier S5: Tabular & Zero-Copy I/O<br/>Multi-Col DataFrame, Hash/Asof Join, Multi-Key GroupBy, Null Bitmaps, SIMD CSV/Arrow IPC"]
    L4["Tier S4: SciPy Scientific Domains<br/>special (~180) · stats (~160) · optimize (~80) · integrate/interpolate (~90) · signal/spatial (~110)"]
    L3["Tier S3: N-D NumPy Tensor + FFT + Sparse + Random<br/>General N-D Strided NdArray · einsum · Mixed-Radix/Bluestein FFT · CSR/CSC/Iterative · PCG64/Ziggurat"]
    L2["Tier S2: Complete Core LAPACK<br/>Blocked LU/QR/Cholesky/LDLT · SVD (gesvd/gesdd) · Eig (syevd/geev) · lstsq/pinv/expm/banded"]
    L1["Tier S1: Complete 4-Prefix BLAS + Low-Precision + Multi-Core<br/>S/D/C/Z L1/L2/L3 · incx/incy · Banded/Packed · Blocked L3 · f16/bf16/i8 GEMM · NUMA Parallel Tiling"]
    L0["Tier S0: Compiler, Language, ISA & Runtime Foundation<br/>#39 .rodata Const Numeric Slices · #8 Threads/Atomics · Complex/f16/bf16 · VNNI/BF16/F16C/vfmaddsub · IEEE-754 NaN/Inf"]

    L5 --> L4
    L5 --> L3
    L4 --> L3
    L4 --> L2
    L3 --> L1
    L2 --> L1
    L1 --> L0
```

### Hard Layering Contracts
1. **Zero Circular Dependencies**: `stdlib::blas*` NEVER imports `ndarray`/`linalg`; `stdlib::linalg*` builds exclusively on `blas*` + `math`; `special`/`stats`/`optimize`/`signal` build exclusively on `math` + `ndarray` + `linalg` + `fft`.
2. **JEDEC & NUMA Memory Discipline**:
   - All large lookup tables (Chebyshev/Remez, Gauss-Kronrod nodes, FFT twiddles) live immutable in 64B-aligned `.rodata` (`#39`) — zero startup allocation.
   - All working matrices/panels allocate out of 64B-aligned bump `Arena`s with JEDEC 4K-alias skew (`(stride * sizeof(T)) % 4096 != 0`) and NUMA first-touch page placement on multi-core parallel tiling (`#8`).
   - All N-D views/broadcasts execute zero-copy whenever strides permit, falling back to contiguous micro-panel packing only on non-unit innermost strides.
3. **Every Wave Ships All 4 `b3ehive` Tracks Simultaneously**:
   - `plt#PLT-0xx`: Frontend/MIR/Prover/RefEval + Pure-`.rsn` stdlib modules
   - `x86#X86-0xx`: ISA encodings, register allocation, disassembly oracle (`objdump -d` 0-spill / exact-instruction checks)
   - `ver#VER-0xx`: `formal/Specs/VxxSoundness.lean` (`>= 24` new theorems, `0 sorry`, standard axioms only) + `raisin-verify` twins & live pass mutants (`0` survivors, `100.00/100`)
   - `top#M-0xx`: Out-of-tree `/tmp` numerical parity audit against upstream OpenBLAS/LAPACK/NumPy/SciPy/Pandas + Single Unified Per-Column Medal (`🏅 🥈 🥉`) Grand Table + chained regression gate (`M-0xx -> M-013 -> ... -> M-009`).

---

## 2. Wave-by-Wave Multi-Layer Roadmap (`Wave-13` → `Wave-20`)

| Wave | Release | `b3ehive` IDs & Layers | Primary Tier & Scope | Target New Fns (Cumul.) | Issues Closed | Parity Oracle & Max Tol |
| :--- | :--- | :--- | :--- | ---: | :--- | :--- |
| **Wave-13** | `v0.12` | `PLT/X86/VER/M-014` (`L30–L32`) | **S0 + S1-A**: `#39` `.rodata` const numeric slices, IEEE-754 `NaN`/`Inf`/`copysign`/`fma`, full C99 `libm` (`math`), `Complex32`/`Complex64` (`C`/`Z`) + `vfmaddsub`, `incx`/`incy` strided L1, Banded/Packed L2, Blocked L3 (`trsm`/`syrk`/`symm`/`trmm` on BLIS `gemm`) | `+260` (`~470`) | `#39` | Netlib CBLAS + OpenBLAS + `libm` (`<1e-13` f64 / `<1e-6` f32) |
| **Wave-14** | `v0.13` | `PLT/X86/VER/M-015` (`L33–L35`) | **S0 + S1-B**: `#8` freestanding Linux threads (`os::clone`/`futex`), `atomic::*` acquire/release/CAS, parallel `jc`/`ic` BLIS work-stealing + NUMA first-touch, `f16`/`bf16`/`i8` packed GEMM (`hgemm`/`sbgemm`/`igemm` via AVX-512 `F16C`/`BF16`/`VNNI`), pointer-array `gemm_batched` | `+110` (`~580`) | `#8` | OpenBLAS MT + oneDNN/cuBLAS ref (`<1e-3` f16/bf16, `0` err i8) |
| **Wave-15** | `v0.14` | `PLT/X86/VER/M-016` (`L36–L38`) | **S2 (Complete Core LAPACK)**: Blocked Householder `geqrf`/`orgqr`/`geqp3`, Blocked `getrf`/`potrf`/`sytrf` (LDLT), **Golub-Kahan / Divide-and-Conquer SVD (`gesvd`/`gesdd`)**, **Symmetric/Hermitian Eig (`syevd`/`heevd`)**, **General Schur + Eig (`gehrd`/`hseqr`/`geev`)**, `gelsd`/`lstsq`/`pinv`/`cond`/`rank`/`expm`/`logm`/`sqrtm`, banded/tridiagonal (`gbsv`/`gtsv`/`ptsv`) | `+170` (`~750`) | — | SciPy `linalg` / LAPACK 3.12 (`‖A - UΣVᵀ‖/‖A‖ < 1e-12`) |
| **Wave-16** | `v0.15` | `PLT/X86/VER/M-017` (`L39–L41`) | **S3-A (True N-D NumPy Engine)**: General N-D `NdArray` (`ndim <= 8`, arbitrary `shape`/`strides`, general N-D broadcasting, zero-copy views/slices), `reshape`/`permute`/`swapaxes`/`concat`/`stack`/`split`/`pad`/`roll`/`flip`, full dtype (`i8..i64`/`u8..u64`/`bool`/`f32`/`f64`/`c64`/`c128`), `nan*` ops, `einsum`, `tensordot`, `kron`/`outer`, `unique`/`searchsorted`/`bincount`/`histogram`/`interp`/`convolve` | `+320` (`~1,070`) | — | NumPy 2.x (`0` shape/stride diff, `<1e-12` f64) |
| **Wave-17** | `v0.16` | `PLT/X86/VER/M-018` (`L42–L44`) | **S3-B (FFT + Sparse + Random)**: Mixed-radix (2/3/5) + Bluestein 1D/2D/ND `fft`/`ifft`/`rfft`/`irfft`/`dct`/`dst`; Sparse `CSR`/`CSC`/`COO`/`BSR`, SIMD SpMV/SpMM, Sparse ILU/LU, CG/PCG/BiCGSTAB/GMRES/MINRES; `random` (PCG64/Philox4x32/Xoshiro256++, Ziggurat Normal + 15 distributions) | `+210` (`~1,280`) | — | `scipy.fft` + `scipy.sparse` + `numpy.random` (`<1e-12` FFT, KS-test p>0.05) |
| **Wave-18** | `v0.17` | `PLT/X86/VER/M-019` (`L45–L47`) | **S4-A (`scipy.special` + `scipy.stats`)**: ~180 special functions (`erf`/`erfc`/`erfinv`/`gamma`/`lgamma`/`digamma`/`beta`/`betainc`/`gammainc`, Bessel `J/Y/I/K`, Airy, Elliptic, Orthogonal polys, Lambert W, `logsumexp`/`softmax`); ~160 statistical functions (18 distributions × `{pdf,cdf,sf,ppf,rvs}`, t/MWU/Wilcoxon/KS/Chi2/ANOVA/Shapiro, Spearman/Kendall, KDE) | `+340` (`~1,620`) | — | `scipy.special` + `scipy.stats` (`<1e-12` rel err across domain) |
| **Wave-19** | `v0.18` | `PLT/X86/VER/M-020` (`L48–L50`) | **S4-B (`optimize` + `integrate` + `interpolate` + `signal` + `spatial`)**: `brentq`/`BFGS`/`L-BFGS-B`/`Nelder-Mead`/`LM`/`TRF`/Simplex LP/Hungarian; Gauss-Kronrod `quad`, `RK45`/`DOP853`/`BDF`; `CubicSpline`/`PCHIP`/`Akima`/`BSpline`; `butter`/`cheby`/`ellip`/`sosfiltfilt`/`firwin`/`stft`/`welch`/`hilbert`/`find_peaks`; `KDTree`, `pdist`/`cdist`, 2D ConvexHull/Delaunay | `+240` (`~1,860`) | — | `scipy.{optimize,integrate,interpolate,signal,spatial}` (`<1e-9`) |
| **Wave-20** | `v1.0-sci` | `PLT/X86/VER/M-021` (`L51–L53`) | **S5 (Industrial Pandas/Polars + Zero-Copy I/O + Polish)**: Multi-column heterogeneous `DataFrame` + Arrow bit-packed null bitmaps, Hash/Sort-Merge/Asof `join`, multi-key multi-agg `groupby`, `pivot`/`melt`/`concat`/`resample`, `DateTime64`, vectorized string ops, SIMD CSV/NDJSON/Arrow-IPC reader & writer; optional `#7` AES-NI + `#9` `ET_DYN`/`.eh_frame` + `#24` AArch64 NEON track handoff | `+220` (`~2,080+`) | `#9` (opt `#7`) | Pandas 2.x + Polars 1.x (`0` schema/null/value diff) |

---

## 3. Detailed Wave Specifications (`b3ehive v3.3` Checklist Units)

### Wave-13 (`v0.12`, `M-014`) — Complete 4-Prefix Netlib BLAS + Full C99 `libm` + `#39` `.rodata` Const Numeric Slices
- **`plt#PLT-014` (`L30`, budget `loc<4200`)**:
  - **Language `#39`**: Constant typed numeric slice literals `const T: Slice<f32> = [0.0f32, 0.5f32, ...];` and `Slice<f64/u64/u32/i64/i32/u8>` placed directly into 64B-aligned `.rodata` (eliminating runtime table initialization in `math`, `special`, `fft`, `integrate`).
  - **IEEE-754 Completeness**: `isnan`/`isinf`/`isfinite`/`copysign`/`ldexp`/`frexp`/`fma` intrinsics + complete C99 `stdlib::math` (`pow`, `log2`, `log10`, `expm1`, `log1p`, `cbrt`, `hypot`, `tan`, `asin`, `acos`, `atan`, `sinh`, `cosh`, `asinh`, `acosh`, `atanh`, `round`, `trunc`, `remainder`, `nextafter`, `f32` & `f64`).
  - **Complete 4-Prefix Netlib BLAS**:
    - `stdlib::complex`: `Complex32` (`re, im: f32`), `Complex64` (`re, im: f64`), arithmetic, `conj`, `abs` (overflow-safe hypot), `arg`, `exp`/`log`/`sqrt`.
    - `stdlib::blas_l1`: Add `incx`/`incy` signed/unsigned stride variants (`*_strided`) + `rotm`/`rotmg`/`sdsdot`/`dsdot` + full `C`/`Z` L1 (`cdotu`, `cdotc`, `zdotu`, `zdotc`, `caxpy`, `zaxpy`, `cscal`, `csscal`, `zscal`, `zdscal`, `ccopy`, `zcopy`, `cswap`, `zswap`, `scnrm2`, `dznrm2`, `scasum`, `dzasum`, `icamax`, `izamax`).
    - `stdlib::blas_l2`: Full Banded & Packed real L2 (`gbmv`, `sbmv`, `tbmv`, `tbsv`, `spmv`, `spr`, `spr2`, `tpmv`, `tpsv` × `S`/`D`) + Complex Hermitian/General L2 (`cgemv`/`zgemv`, `chemv`/`zhemv`, `chbmv`/`zhbmv`, `chpmv`/`zhpmv`, `cgeru`/`cgerc`, `zgeru`/`zgerc`, `cher`/`zher`, `cher2`/`zher2`, `ctrmv`/`ztrmv`, `ctrsv`/`ztrsv`).
    - `stdlib::blas_l3`: Blocked BLIS `strsm`/`dtrsm`/`ssyrk`/`dsyrk`/`ssyr2k`/`dsyr2k`/`ssymm`/`dsymm`/`strmm`/`dtrmm` (delegating interior blocks to 0-spill `sgemm`/`dgemm` microkernels!) + full Complex L3 (`cgemm`/`zgemm`, `chemm`/`zhemm`, `csymm`/`zsymm`, `cherk`/`zherk`, `cher2k`/`zher2k`, `csyrk`/`zsyrk`, `csyr2k`/`zsyr2k`, `ctrmm`/`ztrmm`, `ctrsm`/`ztrsm`) with 3M/4M complex microkernels.
- **`x86#X86-014` (`L31`, budget `loc<2400`)**:
  - `.rodata` 64B-aligned typed numeric arrays (`#39`), hardware `vfmaddsub231ps`/`pd` (complex FMA) and `vrsqrt14ps`/`rsqrtss` fast reciprocal-sqrt encodings, complex `6×16` AVX-512 & `2×8` AVX2 0-spill microkernels.
- **`ver#VER-014` (`L31`, budget `loc<1800`)**:
  - `formal/Specs/V12Soundness.lean` (`>= 24` theorems: `.rodata` alignment & immutability, banded/packed index bijectivity `packed_idx(i,j) < n*(n+1)/2`, complex 3M Gauss-multiply algebraic identity, blocked TRSM triangular invariant, `incx` strided bounds safety).
- **`top#M-014` (`L32`)**: Out-of-tree Netlib BLAS test suite (`sblat1/2/3`, `dblat1/2/3`, `cblat1/2/3`, `zblat1/2/3`) & OpenBLAS parity audit (`0` failures).

---

### Wave-14 (`v0.13`, `M-015`) — Multi-Core Parallel BLAS (`#8` Threads/Atomics) + Low-Precision AI-GEMM (`f16`/`bf16`/`i8`)
- **`plt#PLT-015` (`L33`, budget `loc<3600`)**:
  - **Language `#8`**: Freestanding Linux `os::thread_spawn` (`SYS_clone` with `CLONE_VM|CLONE_FS|CLONE_FILES|CLONE_SIGHAND|CLONE_THREAD`), `os::futex_wait`/`os::futex_wake`, `atomic::load`/`store`/`fetch_add`/`compare_exchange` (`Relaxed`/`Acquire`/`Release`/`SeqCst`), and arena-isolated `stdlib::parallel` thread-pool (`parallel_for_range`).
  - **Multi-Core BLIS Tiling**: Thread-safe `jc` (L3) & `ic` (L2) parallel loops with per-worker private `packA` Arena + shared read-only `packB` barrier + NUMA first-touch pinning via existing `os::pin_cpu`.
  - **Low-Precision & Batched Superset**: `f16` (IEEE-754 binary16), `bf16` (bfloat16) storage types, `hgemm`, `sbgemm` (BF16×BF16→F32), `igemm_i8_i32` (INT8×INT8→INT32 quantized GEMM), and pointer-array `gemm_batched` + `gemm_ex`.
- **`x86#X86-015` (`L34`, budget `loc<2600`)**:
  - x86-64 `lock xadd`/`lock cmpxchg`/`mfence` atomic codegen; `F16C` (`vcvtph2ps`/`vcvtps2ph`), `AVX512_VNNI` (`vpdpbusd`), `AVX512_BF16` (`vdpbf16ps`) encoders + runtime `CPUID` bit extension in `--cpu dispatch` (automatic fallback to AVX2/Scalar when host lacks VNNI/BF16!).
- **`ver#VER-015` (`L34`, budget `loc<1800`)**:
  - `formal/Specs/V13Soundness.lean` (`>= 24` theorems: disjoint worker `C[ic..ic+mc, jc..jc+nc]` tile ownership proving data-race freedom, `packB` read-only barrier phase separation, BF16 truncation/rounding bounds, INT8×INT8 accumulator no-overflow up to `K <= 131072`).
- **`top#M-015` (`L35`)**: Multi-core Zen 4 / EPYC scaling benchmarks (`1/4/8/16` cores vs OpenBLAS MT & MKL) + ThreadSanitizer-equivalent race/parity verification.

---

### Wave-15 (`v0.14`, `M-016`) — Complete Core LAPACK (`stdlib::linalg*`)
- **`plt#PLT-016` (`L36`, budget `loc<4600`)**:
  - Split `stdlib/linalg.rsn` into clean modular submodules:
    - `stdlib::linalg_factor`: Blocked `getrf`/`getrs`/`getri` (LU), Blocked `potrf`/`potrs`/`potri` (Cholesky), Bunch-Kaufman `sytrf`/`sytrs` (symmetric indefinite LDLT), Blocked Householder WY-representation `geqrf`/`orgqr`/`ormqr` (QR), Column-pivoted `geqp3`.
    - `stdlib::linalg_svd`: Golub-Kahan bidiagonal reduction (`gebrd`) + implicit QR (`bdsqr`) & Divide-and-Conquer (`gesdd`) SVD for both `f32`/`f64` (and `Complex64`).
    - `stdlib::linalg_eig`: Symmetric tridiagonal reduction (`sytrd`) + Cuppen Divide-and-Conquer (`syevd`) & MRRR/QR (`syev`), Generalized symmetric (`sygv`), General Hessenberg reduction (`gehrd`) + Francis double-shift QR Schur (`hseqr`) + eigenvector back-transform (`geev`).
    - `stdlib::linalg_high`: `lstsq` (`gelsd`), `pinv`, `cond`, `matrix_rank`, `null_space`, `orth`, `expm` (Higham Padé-13), `logm` (inverse scaling & squaring), `sqrtm` (Blocked Schur-Parlett), `solve_banded` (`gbsv`), `solve_tridiagonal` (`gtsv`/`ptsv`).
- **`x86#X86-016` (`L37`)**: Householder reflector dot/axpy fused SIMD helper optimization & `0`-spill audit on WY `larfb` panel updates.
- **`ver#VER-016` (`L37`)**: `formal/Specs/V14Soundness.lean` (`>= 24` theorems: Householder reflection orthogonality `HᵀH = I`, Givens rotation norm preservation, blocked WY update equivalence, tridiagonal Thomas/banded indexing bounds).
- **`top#M-016` (`L38`)**: Numerical residual & orthogonality parity vs `scipy.linalg` / LAPACK 3.12 on ill-conditioned Hilbert, Wilkinson, Kahan, and random matrices (`‖A - UΣVᵀ‖/‖A‖ < 1e-12`, `‖UᵀU - I‖ < 1e-12`).

---

### Wave-16 (`v0.15`, `M-017`) — True N-D NumPy Tensor Engine (`stdlib::ndarray*`)
- **`plt#PLT-017` (`L39`, budget `loc<4600`)**:
  - General `NdMeta` (`ndim: u64`, `shape: [8]`, `strides: [8]`, `offset: u64`, `is_c_contig`, `is_f_contig`) + typed `NdF64`/`NdF32`/`NdI64`/`NdU64`/`NdBool`/`NdC64` views backed by Arena slices.
  - **General NumPy Broadcasting Engine**: O(1)-alloc multi-axis broadcast stride synthesizer (`broadcast_shapes`, stride=0 virtual axes, inner contiguous SIMD fast path + strided fallback).
  - **Full Shape/Indexing/Creation API**: `arange`, `linspace`, `logspace`, `geomspace`, `meshgrid`, `reshape`, `ravel`, `transpose(axes)`, `swapaxes`, `moveaxis`, `squeeze`, `expand_dims`, `concatenate`, `stack`, `vstack`, `hstack`, `split`, `tile`, `repeat`, `pad` (constant/edge/reflect), `roll`, `flip`, `rot90`, `diag`, `tril`, `triu`.
  - **Tensor Contraction & High-Level Ops**: General `tensordot`, `einsum` (pair contraction lowering directly to `transpose` + BLAS `gemm`!), `kron`, `outer`, `inner`, `vdot`, `cross`, `matmul` (batched N-D `(... , m, k) @ (..., k, n)`), `nan*` reductions (`nansum`/`nanmean`/`nanvar`/`nanstd`/`nanmin`/`nanmax`/`nanpercentile`/`nanquantile`/`median`), `unique`, `searchsorted`, `isin`, `bincount`, `histogram`, `histogram2d`, `interp`, `convolve`, `correlate`, `diff`, `gradient`, `trapezoid`.
- **`x86#X86-017` (`L40`)**: SIMD strided-gather/contiguous ufunc loop vectorization (`f32`/`f64`/`i64` elementwise & reduction microkernels).
- **`ver#VER-017` (`L40`)**: `formal/Specs/V15Soundness.lean` (`>= 24` theorems: N-D broadcast compatibility & monotonicity, `shape`/`stride` flat-offset bounds `∑ idx_d * stride_d < buf.len`, `reshape` volume invariance, `einsum`→`gemm` index bijection).
- **`top#M-017` (`L41`)**: Exhaustive property-based differential parity vs NumPy 2.x across 1D..6D non-contiguous slices & broadcast shapes.

---

### Wave-17 (`v0.16`, `M-018`) — `stdlib::fft` + `stdlib::sparse` + `stdlib::random`
- **`plt#PLT-018` (`L42`, budget `loc<4600`)**:
  - **`stdlib::fft`**: Stockham auto-sort mixed-radix (2, 3, 4, 5) + Bluestein chirp-Z for prime/arbitrary `N`; 1D/2D/ND `fft`/`ifft`/`rfft`/`irfft`/`hfft`/`ihfft`, `dct`/`idct` (Type I–IV), `dst`/`idst`, `fftfreq`/`rfftfreq`/`fftshift`/`ifftshift`.
  - **`stdlib::sparse`**: `CsrF64`/`CscF64`/`CooF64`/`BsrF64` Arena-backed matrices, conversions (`coo_to_csr`, `csr_to_csc`, `csr_transpose`), SIMD `spmv`/`spmm`, sparse arithmetic (`add`/`mul`), incomplete LU `ilu0`, and Krylov solvers (`cg`, `pcg`, `bicgstab`, `gmres`, `minres`, `lsmr`).
  - **`stdlib::random`**: Reproducible bit-generators (`Pcg64`, `Philox4x32`, `Xoshiro256PlusPlus`, `SplitMix64`), Ziggurat `normal`/`exponential`, Marsaglia-Tsang `gamma`, `beta`, `chisquare`, `student_t`, `f_dist`, `lognormal`, `weibull`, `cauchy`, `laplace`, `uniform`, `integers`, `binomial`, `poisson`, `geometric`, `multivariate_normal` (via `linalg::cholesky`), `shuffle`/`permutation`/`choice`.
- **`x86#X86-018` (`L43`)**: AVX-512/AVX2 radix-4 & radix-8 FFT butterfly vector kernels (`vfmaddsub`) and AVX2/AVX-512 CSR SpMV row-segmented FMA kernels.
- **`ver#VER-018` (`L43`)**: `formal/Specs/V16Soundness.lean` (`>= 24` theorems: Cooley-Tukey bit-reversal / Stockham permutation bijection, Parseval energy identity, CSR `indptr` monotonicity & column bounds `col_idx[k] < ncols`, PCG64 state transition determinism).
- **`top#M-018` (`L44`)**: Parity vs `scipy.fft` (FFTW/pocketfft `< 1e-12`), `scipy.sparse` (exact SpMV/SpMM & Krylov convergence), and `numpy.random` (statistical KS/Chi2 tests + exact PCG64 stream vectors).

---

### Wave-18 (`v0.17`, `M-019`) — `stdlib::special` (~180 fns) + `stdlib::stats` (~160 fns)
- **`plt#PLT-019` (`L45`, budget `loc<4800`)**:
  - **`stdlib::special`** (polynomial/rational/continued-fraction/asymptotic approximations with `.rodata` `#39` tables, `<1e-12` f64 rel err):
    - Error & Gamma: `erf`, `erfc`, `erfcx`, `erfinv`, `erfcinv`, `gamma`, `gammaln`/`lgamma`, `gammasgn`, `gammainc`, `gammaincc`, `gammaincinv`, `digamma`/`psi`, `polygamma`, `beta`, `betaln`, `betainc`, `betaincinv`, `binom`, `comb`, `factorial`.
    - Bessel & Wave: `j0`/`j1`/`jn`/`jv`, `y0`/`y1`/`yn`/`yv`, `i0`/`i1`/`iv`, `k0`/`k1`/`kv`, `airy` (`Ai, Ai', Bi, Bi'`), spherical Bessel `spherical_jn`/`yn`.
    - Elliptic, Orthogonal & ML: `ellipk`/`ellipe`/`ellipj`, `eval_chebyt`/`eval_legendre`/`eval_hermite`/`eval_laguerre`, `lambertw`, `zeta`, `spence`, `exp1`/`expi`, `sici`, `expit`/`logit`/`logsumexp`/`softmax`/`ndtr`/`ndtri`/`entr`/`rel_entr`/`kl_div`.
  - **`stdlib::stats`**:
    - 18 core distributions (`norm`, `t`, `chi2`, `f`, `beta`, `gamma`, `expon`, `lognorm`, `weibull_min`, `cauchy`, `laplace`, `uniform`, `pareto`, `binom`, `poisson`, `geom`, `nbinom`, `hypergeom`) × uniform API `{pdf/pmf, logpdf, cdf, sf, ppf, isf, mean, var, rvs}`.
    - Descriptive & rank: `describe`, `skew`, `kurtosis`, `zscore`, `iqr`, `sem`, `rankdata`, `pearsonr`, `spearmanr`, `kendalltau`, `linregress`, `gaussian_kde`.
    - Hypothesis tests: `ttest_1samp`, `ttest_ind` (Student & Welch), `ttest_rel`, `mannwhitneyu`, `wilcoxon`, `ks_1samp`, `ks_2samp`, `chisquare`, `power_divergence`, `f_oneway`, `kruskal`, `shapiro`, `anderson`.
- **`x86#X86-019` (`L46`)**: Vectorized SIMD Horner/Estrin polynomial evaluators for bulk `erf`/`exp`/`log`/`ndtr`/`softmax` arrays (`v8f64`/`v16f32`).
- **`ver#VER-019` (`L46`)**: `formal/Specs/V17Soundness.lean` (`>= 24` theorems: domain-split range reduction coverage without gaps, monotonicity & `[0,1]` clamping of CDF/SF/PPF, `logsumexp` overflow-free max-shift identity, `rankdata` tie-averaging bounds).
- **`top#M-019` (`L47`)**: Full grid cross-check vs `scipy.special` & `scipy.stats` across normal, extreme-tail, and boundary points.

---

### Wave-19 (`v0.18`, `M-020`) — `stdlib::optimize` + `stdlib::integrate` + `stdlib::interpolate` + `stdlib::signal` + `stdlib::spatial`
- **`plt#PLT-020` (`L48`, budget `loc<4800`)**:
  - **`stdlib::optimize`**: 1D root/min (`bisect`, `brentq`, `brenth`, `ridder`, `newton`, `minimize_scalar` Brent/Golden); Multivariate (`nelder_mead`, `powell`, `cg`, `bfgs`, `l_bfgs_b`, `trust_ncg`); Nonlinear Least Squares (`least_squares` LM & Trust-Region Reflective); Linear Programming (`linprog` Revised Dual Simplex); Combinatorial (`linear_sum_assignment` Jonker-Volgenant/Hungarian).
  - **`stdlib::integrate`**: Adaptive Gauss-Kronrod 15/21-point `quad` (QUADPACK `dqags`/`dqagi` with Wynn epsilon acceleration), `dblquad`, `simpson`, `romb`, `cumulative_trapezoid`; ODE IVP (`RK23`, `RK45` Dormand-Prince, `DOP853`, stiff `BDF` 1–5 & `Radau` using Wave-15 LU).
  - **`stdlib::interpolate`**: `CubicSpline` (not-a-knot/natural/clamped/periodic), `PchipInterpolator`, `Akima1DInterpolator`, `BSpline` (Cox–de Boor + `make_interp_spline`), `RegularGridInterpolator` (2D/3D bilinear/trilinear), `RBFInterpolator`.
  - **`stdlib::signal`**: `fftconvolve`/`oaconvolve`, windows (`hann`, `hamming`, `blackman`, `bartlett`, `kaiser`, `tukey`, `flattop`), FIR (`firwin`, `lfilter`, `filtfilt`), IIR (`butter`, `cheby1`, `cheby2`, `ellip`, `bessel`, bilinear transform, `sosfilt`, `sosfiltfilt`), spectral (`stft`, `istft`, `welch`, `periodogram`, `spectrogram`, `hilbert`, `resample`, `detrend`, `find_peaks`, `savgol_filter`).
  - **`stdlib::spatial`**: Balanced `KDTree` (exact `query` k-NN & `query_ball_point`/`query_ball_tree`), `pdist`/`cdist` (`euclidean`, `sqeuclidean`, `cityblock`, `chebyshev`, `cosine`, `correlation`, `mahalanobis`, `minkowski`, `hamming`), 2D `ConvexHull` (Andrew's monotone chain) & `Delaunay` (Bowyer-Watson).
- **`x86#X86-020` (`L49`)**: SIMD distance kernels (`cdist` via `‖x‖² + ‖y‖² - 2xy` lowering to BLAS `gemm`!) and SIMD `sosfilt`/FIR inner loops.
- **`ver#VER-020` (`L49`)**: `formal/Specs/V18Soundness.lean` (`>= 24` theorems: Brent bracket invariant `f(a)*f(b) <= 0`, L-BFGS circular history ring indexing, KDTree partition depth & node bounds, Gauss-Kronrod symmetry/weight normalization, SOS biquad buffer bounds).
- **`top#M-020` (`L50`)**: Parity vs `scipy.{optimize,integrate,interpolate,signal,spatial}` (Rosenbrock/Himmelblau minima, stiff Van der Pol ODE, Butterworth filter response, exact k-NN match).

---

### Wave-20 (`v1.0-sci`, `M-021`) — Industrial Pandas/Polars DataFrame Engine + Zero-Copy SIMD I/O + Toolchain Polish
- **`plt#PLT-021` (`L51`, budget `loc<4800`)**:
  - **`stdlib::dataframe` v2 (Multi-Column Heterogeneous Engine)**:
    - `Column` tagged enum (`F64`, `F32`, `I64`, `U64`, `Bool`, `DateTime64`, `Str`, `Dict`) with Arrow-compatible bit-packed `validity: Slice<u64>` null bitmaps (`0` per-cell option overhead!).
    - Full `DataFrame` container (column name registry via `stdlib::hashmap`, schema validation, zero-copy `select`/`drop`/`rename`/`head`/`tail`/`slice`/`filter_mask`).
    - **Relational Algebra**: Multi-key Hash Join & Sort-Merge Join (`inner`, `left`, `right`, `outer`, `semi`, `anti`) + Time-Series `join_asof` (`backward`/`forward`/`nearest` with tolerance).
    - **Multi-Key Multi-Agg GroupBy**: Arbitrary key columns × `{sum, mean, min, max, std, var, count, nunique, first, last, quantile}` with parallel partitioned hash aggregation (`#8`).
    - **Reshaping, Nulls & Time-Series**: `pivot`/`pivot_table`/`melt`/`concat`/`explode`/`drop_duplicates`, `isna`/`notna`/`fillna`/`ffill`/`bfill`/`dropna`, multi-column `sort_values` (SIMD radix + TimSort), `rolling`/`ewm`/`expanding`/`resample`, vectorized `str::contains`/`startswith`/`endswith`/`split`/`to_lower`/`strip`.
  - **`stdlib::io_table` (Zero-Copy SIMD Parsers & Writers)**:
    - SIMD CSV/TSV parser & writer built directly on `simd::eq_mask_u8` + `bit::ctz64` (quotes, escapes, typed column inference, streaming Arena chunks).
    - NDJSON/JSONL columnar reader (reusing `stdlib::json`).
    - Arrow IPC Feather v2 / Parquet-subset (Plain + Dictionary + RLE/BitPack) binary columnar reader & writer for zero-copy Python/Rust interop.
- **`x86#X86-021` (`L52`)**: SIMD null-bitmap masked aggregations (`vmovapd {k1}` on AVX-512, `vblendvpd` on AVX2), SIMD CSV quote/newline prefix-XOR (`pclmulqdq`), plus optional `#9` `ET_DYN`/`.eh_frame` & `#7` AES-NI closure.
- **`ver#VER-021` (`L52`)**: `formal/Specs/V19Soundness.lean` (`>= 24` theorems: null-bitmap word/bit index safety `row >> 6 < bitmap.len`, hash-join output capacity & key-equality soundness, `join_asof` monotonicity, CSV quote-parity prefix-XOR involution, Arrow IPC buffer offset bounds).
- **`top#M-021` (`L53`)**: End-to-end **Raisin `v1.0-sci` Grand Benchmark** vs OpenBLAS/MKL + NumPy + SciPy + Polars + Pandas (compile latency, execution throughput, peak RSS, 0-diff parity across all 8 waves), full `M-021 -> M-009` gate chain, and `b3ehive v3.3` stack certification.

---

## 4. Non-Scientific Parallel Track (Kept Cleanly Decoupled)

These remaining open issues are **orthogonal** to the numerical library stack and should NEVER muddy Waves 13–20 unless explicitly scheduled:
- **`#24` Native AArch64 (`arm64`) Backend** (NEON + ARMv8 Crypto + Apple Silicon/Graviton native execution): Dedicated leaf `targets/arm64_backend/` track — automatically inherits all ~2,080 pure-`.rsn` scientific functions once `BitCast`/`Sqrt`/NEON SIMD lowering is wired!
- **`#25` Linux Daemon Networking Syscalls** (`signalfd`/`eventfd`/`timerfd`/UDP GSO/GRO): Dedicated `stdlib::os` networking wave.

---

## 5. Execution Protocol & Cost Control (NGP Experiment Discipline)

1. **One Wave = One Certified Milestone**: Never activate `Wave-(k+1)` in `blueprint_stack.json` until `M-0(k)` is 100% green (`0` regressions, `0` survivors, `0` parity failures, `0` `.py` left in repo).
2. **Every Wave Must Pass Two Independent Oracles**:
   - **Mathematical / Safety Oracle**: Lean 4.29 `VxxSoundness.lean` + `@verify(strict)` 0-unproven + `raisin-verify` `100.00/100`.
   - **Numerical / Performance Oracle**: Out-of-tree `/tmp` differential sweep against upstream OpenBLAS/LAPACK/NumPy/SciPy/Polars + `objdump -d` 0-spill inner-kernel audit + Single Unified Per-Column Medal (`🏅 🥈 🥉`) Grand Table.
3. **Incremental Registration**: Add each wave's `[ ] [PLT/X86/VER/M-0xx]` entries into `blueprint_stack.json` and `docs/00..03_*Blueprint.md` right at the start of that wave so `M-013` and `b3ehive validate` remain continuously green between waves.
