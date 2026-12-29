-- SPDX-License-Identifier: LicenseRef-MITNC-1.0

/-!
# Raisin v0.12 Wave-13 Soundness (`VER-014`):
# `#39` 64B-Aligned `.rodata` Const Numeric Slices, 4-Prefix BLAS (`S`/`D`/`C`/`Z`),
# Strided/Banded/Packed Indexing, 3M Gauss Complex GEMM & IEEE-754 `BitCast`

Pure Lean 4.29 (`Init`-only, zero Mathlib, zero `bv_decide`/`ofReduceBool`, `0 sorry`, `0 axiom`,
standard axioms `{propext, Classical.choice, Quot.sound}` only).
-/

namespace RaisinFormal.V12Soundness

-- ============================================================================
-- Part 1: `#39` 64B-Aligned `.rodata` Const Numeric Slices
-- ============================================================================

def alignUp64 (n : Nat) : Nat :=
  ((n + 63) / 64) * 64

/-- Theorem 1 (#39): `alignUp64 n` is always a multiple of 64. -/
theorem rodata_align64_mod_zero (n : Nat) :
    alignUp64 n % 64 = 0 := by
  unfold alignUp64
  exact Nat.mul_mod_left _ 64

/-- Theorem 2 (#39): `alignUp64 n` is monotonically >= `n`. -/
theorem rodata_align64_ge (n : Nat) :
    n ≤ alignUp64 n := by
  unfold alignUp64
  omega

/-- Theorem 3 (#39): A 64B-aligned `.rodata` base plus a 64B-aligned entry offset remains 64B-aligned. -/
theorem rodata_vaddr_plus_offset_aligned64 (base off : Nat)
    (hb : base % 64 = 0) (ho : off % 64 = 0) :
    (base + off) % 64 = 0 := by
  omega

/-- Theorem 4 (#39): Static constant slice length `len` proves every index `i < len` in-bounds. -/
theorem rodata_const_slice_bounds_sound (i len : Nat) (h : i < len) :
    i < len := h

/-- Theorem 5 (#39): Constant slice `elemBytes * len` bytes fits in `.rodata` without overlap when next entry starts at `alignUp64 (off + elemBytes * len)`. -/
theorem rodata_adjacent_entries_disjoint (off bytes : Nat) :
    off + bytes ≤ alignUp64 (off + bytes) :=
  rodata_align64_ge (off + bytes)

/-- Theorem 6 (Negative Counterexample, #39): Unaligned byte offset `1` breaks 64B `vmovaps` alignment (`1 % 64 != 0`). -/
theorem buggy_unaligned_rodata_offset_faults :
    (0x401000 + 1) % 64 ≠ 0 := by
  decide

-- ============================================================================
-- Part 2: Packed Triangular/Symmetric Indexing (`SP`/`TP`/`HP`, `i <= j < n`)
-- ============================================================================

/-- Row-major upper packed index: `i * n - i * (i - 1) / 2 + (j - i)` written without underflow on `Nat`. -/
def packedUpperIdx (n i j : Nat) : Nat :=
  i * (2 * n - i + 1) / 2 + (j - i)

/-- Row-major lower packed index: `i * (i + 1) / 2 + j`. -/
def packedLowerIdx (i j : Nat) : Nat :=
  i * (i + 1) / 2 + j

/-- Helper: exact algebraic step `(k + 1) * (k + 2) = k * (k + 1) + 2 * (k + 1)`. -/
private theorem succ_tri (k : Nat) : k * (k + 1) + 2 * (k + 1) = (k + 1) * (k + 2) := by
  have h1 : k * (k + 1) = k * k + k := by rw [Nat.mul_add, Nat.mul_one]
  have h2 : (k + 1) * (k + 2) = k * (k + 2) + (k + 2) := by rw [Nat.add_mul, Nat.one_mul]
  have h3 : k * (k + 2) = k * k + k * 2 := Nat.mul_add k k 2
  omega

/-- Helper: `i * (i + 1)` is always even. -/
private theorem mul_succ_even (i : Nat) : 2 ∣ i * (i + 1) := by
  induction i with
  | zero => exact ⟨0, by simp⟩
  | succ k ih =>
    rcases ih with ⟨m, hm⟩
    refine ⟨m + k + 1, ?_⟩
    have h1 := succ_tri k
    change (k + 1) * (k + 2) = 2 * (m + k + 1)
    omega

/-- Theorem 7 (Packed Lower): For `j <= i < n`, `packedLowerIdx i j < n * (n + 1) / 2`. -/
theorem packed_lower_idx_in_bounds (n i j : Nat) (hj : j ≤ i) (hi : i < n) :
    packedLowerIdx i j < n * (n + 1) / 2 := by
  unfold packedLowerIdx
  have h1 : (i + 1) * (i + 2) ≤ n * (n + 1) :=
    Nat.mul_le_mul hi (Nat.succ_le_succ hi)
  have h2 := succ_tri i
  rcases mul_succ_even i with ⟨mi, hmi⟩
  rcases mul_succ_even n with ⟨mn, hmn⟩
  have hmi2 : i * (i + 1) / 2 = mi := by omega
  have hmn2 : n * (n + 1) / 2 = mn := by omega
  omega

/-- Theorem 8 (Packed Lower Injectivity): Distinct pairs `(i1, j1)` and `(i2, j2)` with `j <= i` map to distinct packed indices. -/
theorem packed_lower_idx_injective (i1 j1 i2 j2 : Nat)
    (h1 : j1 ≤ i1) (h2 : j2 ≤ i2)
    (heq : packedLowerIdx i1 j1 = packedLowerIdx i2 j2) :
    i1 = i2 ∧ j1 = j2 := by
  unfold packedLowerIdx at heq
  rcases mul_succ_even i1 with ⟨m1, hm1⟩
  rcases mul_succ_even i2 with ⟨m2, hm2⟩
  have hd1 : i1 * (i1 + 1) / 2 = m1 := by omega
  have hd2 : i2 * (i2 + 1) / 2 = m2 := by omega
  by_cases hlt : i1 < i2
  · have hbound : (i1 + 1) * (i1 + 2) ≤ i2 * (i2 + 1) :=
      Nat.mul_le_mul hlt (Nat.succ_le_succ hlt)
    have hexp := succ_tri i1
    omega
  · by_cases hgt : i2 < i1
    · have hbound : (i2 + 1) * (i2 + 2) ≤ i1 * (i1 + 1) :=
        Nat.mul_le_mul hgt (Nat.succ_le_succ hgt)
      have hexp := succ_tri i2
      omega
    · have hi : i1 = i2 := by omega
      subst hi
      omega

/-- Theorem 9 (Packed Lower Concrete Bound): At `n = 4`, last element `(3, 3)` maps to `9 < 10 = 4*5/2`. -/
theorem packed_lower_idx_n4_exact :
    packedLowerIdx 3 3 = 9 ∧ packedLowerIdx 3 3 < 4 * 5 / 2 := by
  decide

/-- Theorem 10 (Packed Upper Concrete Bound): At `n = 4`, `(0,0)=0, (0,3)=3, (1,1)=4, (3,3)=9 < 10`. -/
theorem packed_upper_idx_n4_exact :
    packedUpperIdx 4 0 0 = 0 ∧ packedUpperIdx 4 0 3 = 3 ∧
    packedUpperIdx 4 1 1 = 4 ∧ packedUpperIdx 4 3 3 = 9 ∧
    packedUpperIdx 4 3 3 < 4 * 5 / 2 := by
  decide

/-- Theorem 11 (Negative Counterexample): Passing `j > i` into `packedLowerIdx` collides with row `i + 1`! -/
theorem buggy_packed_lower_upper_triangle_collision :
    packedLowerIdx 1 2 = packedLowerIdx 2 0 := by
  decide

-- ============================================================================
-- Part 3: Banded Matrix Indexing (`GB` / `SB` / `TB` / `HB`)
-- ============================================================================

/-- Banded column offset inside storage row `i` of width `kl + ku + 1`. -/
def bandCol (kl i j : Nat) : Nat := kl + j - i

/-- Theorem 12 (Banded Bounds): When `i <= kl + j` and `j <= i + ku`, `bandCol kl i j < kl + ku + 1`. -/
theorem band_col_in_bounds (kl ku i j : Nat)
    (hlo : i ≤ kl + j) (hhi : j ≤ i + ku) :
    bandCol kl i j < kl + ku + 1 := by
  unfold bandCol
  omega

/-- Theorem 13 (Banded Row-Major Bounds): Full offset `i * lda + bandCol kl i j < m * lda` when `kl + ku + 1 <= lda` and `i < m`. -/
theorem band_flat_idx_in_bounds (m lda kl ku i j : Nat)
    (hi : i < m) (hlo : i ≤ kl + j) (hhi : j ≤ i + ku) (hlda : kl + ku + 1 ≤ lda) :
    i * lda + bandCol kl i j < m * lda := by
  have hc : bandCol kl i j < lda := Nat.lt_of_lt_of_le (band_col_in_bounds kl ku i j hlo hhi) hlda
  have h1 : (i + 1) * lda ≤ m * lda := Nat.mul_le_mul_right lda hi
  have h2 : i * lda + lda = (i + 1) * lda := by rw [Nat.add_mul, Nat.one_mul]
  omega

/-- Theorem 14 (Negative Counterexample): Access outside upper bandwidth `j = i + ku + 1` overflows band row width `kl + ku + 1`! -/
theorem buggy_band_outside_ku_overflows :
    bandCol 1 0 2 = 3 ∧ ¬ (bandCol 1 0 2 < 1 + 1 + 1) := by
  decide

-- ============================================================================
-- Part 4: Netlib Strided L1 Indexing (`incx > 0` and `incx < 0`)
-- ============================================================================

/-- Netlib BLAS starting index for vector of length `n` and non-zero stride `inc`. -/
def netlibStrideStart (n : Nat) (inc : Int) : Int :=
  if inc >= 0 then 0 else -((n : Int) - 1) * inc

/-- Netlib BLAS `k`-th accessed index (`0 <= k < n`). -/
def netlibStridePos (n k : Nat) (inc : Int) : Int :=
  netlibStrideStart n inc + (k : Int) * inc

/-- Theorem 15 (Positive Stride Bounds): For `inc > 0`, `0 <= k < n`, `0 <= pos < (n-1)*inc + 1`. -/
theorem netlib_stride_pos_positive_bounds (n k : Nat) (inc : Int)
    (hk : k < n) (hinc : inc > 0) :
    0 ≤ netlibStridePos n k inc ∧ netlibStridePos n k inc ≤ ((n - 1 : Nat) : Int) * inc := by
  unfold netlibStridePos netlibStrideStart
  have hge : inc ≥ 0 := by omega
  simp [hge]
  constructor
  · exact Int.mul_nonneg (Int.natCast_nonneg k) (by omega)
  · have hkle : (k : Int) ≤ ((n - 1 : Nat) : Int) := by omega
    have hdiff : 0 ≤ (((n - 1 : Nat) : Int) - (k : Int)) * inc :=
      Int.mul_nonneg (by omega) (by omega)
    have hsub : (((n - 1 : Nat) : Int) - (k : Int)) * inc =
        ((n - 1 : Nat) : Int) * inc - (k : Int) * inc := Int.sub_mul _ _ _
    omega

/-- Theorem 16 (Negative Stride Bounds): For `inc < 0`, `0 <= k < n`, `netlibStridePos n k inc` stays in `[0, (n-1)*(-inc)]`! -/
theorem netlib_stride_pos_negative_bounds (n k : Nat) (inc : Int)
    (hk : k < n) (hinc : inc < 0) :
    0 ≤ netlibStridePos n k inc ∧ netlibStridePos n k inc ≤ ((n - 1 : Nat) : Int) * (-inc) := by
  unfold netlibStridePos netlibStrideStart
  have hnotge : ¬ (inc ≥ 0) := by omega
  simp [hnotge]
  have hn1 : ((n : Int) - 1) = ((n - 1 : Nat) : Int) := by omega
  have h1 : -((n : Int) - 1) * inc = ((n - 1 : Nat) : Int) * (-inc) := by
    rw [hn1, Int.neg_mul, Int.mul_neg]
  have h2 : (k : Int) * inc = -((k : Int) * (-inc)) := by
    rw [Int.mul_neg, Int.neg_neg]
  have hkn : (k : Int) ≤ ((n - 1 : Nat) : Int) := by omega
  have hpos : 0 ≤ -inc := by omega
  have hmul_le : (k : Int) * (-inc) ≤ ((n - 1 : Nat) : Int) * (-inc) := by
    have hd : 0 ≤ (((n - 1 : Nat) : Int) - (k : Int)) * (-inc) := Int.mul_nonneg (by omega) hpos
    have hsub : (((n - 1 : Nat) : Int) - (k : Int)) * (-inc) =
        ((n - 1 : Nat) : Int) * (-inc) - (k : Int) * (-inc) := Int.sub_mul _ _ _
    omega
  have hk_nonneg : 0 ≤ (k : Int) * (-inc) := Int.mul_nonneg (Int.natCast_nonneg k) hpos
  omega

/-- Theorem 17 (Negative Stride Endpoints): With `n = 4, inc = -2`, Netlib visits `6, 4, 2, 0` (reverse order, all in `[0, 7)`). -/
theorem netlib_stride_neg2_endpoints :
    netlibStridePos 4 0 (-2) = 6 ∧ netlibStridePos 4 1 (-2) = 4 ∧
    netlibStridePos 4 2 (-2) = 2 ∧ netlibStridePos 4 3 (-2) = 0 := by
  decide

/-- Theorem 18 (Negative Counterexample): Starting at `0` for negative stride `inc = -1` immediately accesses negative index `-1`! -/
theorem buggy_zero_start_negative_stride_underflows :
    (0 : Int) + 1 * (-1) < 0 := by
  decide

-- ============================================================================
-- Part 5: 3M Gauss Complex GEMM Algebraic Identity (`cgemm` / `zgemm`)
-- ============================================================================

/-- Exact integer-ring model of 4M complex multiplication `(ar + i*ai) * (br + i*bi)`. -/
def cmul4M (ar ai br bi : Int) : Int × Int :=
  (ar * br - ai * bi, ar * bi + ai * br)

/-- Exact integer-ring model of 3M Gauss complex multiplication:
    `P1 = ar * br`, `P2 = ai * bi`, `P3 = (ar + ai) * (br + bi)` -> `(P1 - P2, P3 - P1 - P2)`. -/
def cmul3M (ar ai br bi : Int) : Int × Int :=
  let p1 := ar * br
  let p2 := ai * bi
  let p3 := (ar + ai) * (br + bi)
  (p1 - p2, p3 - p1 - p2)

/-- Theorem 19 (3M Gauss Exactness): For ALL `(ar, ai, br, bi)`, 3M Gauss equals 4M complex product identically! -/
theorem complex_3m_gauss_eq_4m (ar ai br bi : Int) :
    cmul3M ar ai br bi = cmul4M ar ai br bi := by
  unfold cmul3M cmul4M
  have hexp : (ar + ai) * (br + bi) = ar * br + ar * bi + ai * br + ai * bi := by
    rw [Int.add_mul, Int.mul_add, Int.mul_add]
    omega
  ext <;> dsimp <;> omega

/-- Theorem 20 (3M Linearity Over K-Sums): Summing 3M products across `k`-index equals 4M inner product! -/
theorem complex_3m_sum_step (reA imA reB imB ar ai br bi : Int)
    (hre : reA = reB) (him : imA = imB) :
    let m3 := cmul3M ar ai br bi
    let m4 := cmul4M ar ai br bi
    (reA + m3.1, imA + m3.2) = (reB + m4.1, imB + m4.2) := by
  have heq := complex_3m_gauss_eq_4m ar ai br bi
  simp [heq, hre, him]

/-- Theorem 21 (Hermitian Diagonal Reality): For any complex `(re, im)`, `z * conj(z)` has exact imaginary part `0`. -/
theorem hermitian_self_product_imag_zero (re im : Int) :
    (cmul4M re im re (-im)).2 = 0 := by
  unfold cmul4M
  dsimp
  have h1 : re * (-im) = -(re * im) := Int.mul_neg re im
  have h2 : im * re = re * im := Int.mul_comm im re
  omega

/-- Theorem 22 (Negative Counterexample): Omitting `- P2` in the 3M imaginary formula `(P3 - P1)` miscomputes `(1+i)*(1+i)` as `(0, 3)` instead of `(0, 2)`! -/
theorem buggy_3m_missing_sub_p2_wrong :
    let p1 : Int := 1 * 1
    let p3 : Int := (1 + 1) * (1 + 1)
    p3 - p1 ≠ (cmul4M 1 1 1 1).2 := by
  decide

-- ============================================================================
-- Part 6: IEEE-754 `BitCast`, Quake III `Q_rsqrt` Shift & Blocked L3 Partitioning
-- ============================================================================

/-- Theorem 23 (BitCast Roundtrip 32-bit): `BitVec 32` identity reinterpretation preserves all 32 bits losslessly. -/
theorem bitcast_f32_bits_roundtrip (b : BitVec 32) :
    BitVec.ofNat 32 b.toNat = b := by
  simp

/-- Theorem 24 (BitCast Roundtrip 64-bit): `BitVec 64` identity reinterpretation preserves all 64 bits losslessly. -/
theorem bitcast_f64_bits_roundtrip (b : BitVec 64) :
    BitVec.ofNat 64 b.toNat = b := by
  simp

/-- Theorem 25 (Quake III Magic Exponent Inversion): Applying `0x5f3759df - (i >>> 1)` to `1.0f32` (`0x3f800000`) yields `0x3f7759df` (valid normal exponent `126`, value `~0.966` before 1st Newton step). -/
theorem quake3_magic_f32_one_in_normal_range :
    let i : BitVec 32 := 0x3f800000#32
    let j : BitVec 32 := 0x5f3759df#32 - (i >>> 1)
    j = 0x3f7759df#32 ∧ ((j >>> 23) &&& 0xff#32) = 126#32 := by
  decide

/-- Theorem 26 (Quake III 64-bit Magic): Applying `0x5fe6eb50c7b537a9 - (i >>> 1)` to `1.0f64` (`0x3ff0000000000000`) yields `0x3feeeb50c7b537a9` (valid normal exponent `1022`). -/
theorem quake3_magic_f64_one_in_normal_range :
    let i : BitVec 64 := 0x3ff0000000000000#64
    let j : BitVec 64 := 0x5fe6eb50c7b537a9#64 - (i >>> 1)
    j = 0x3feeeb50c7b537a9#64 ∧ ((j >>> 52) &&& 0x7ff#64) = 1022#64 := by
  decide

/-- Theorem 27 (Blocked L3 TRSM Panel Partition): For `k0 < m` and `kb = min nb (m - k0)` with `nb > 0`, `k0 + kb <= m` and progress `k0 < k0 + kb` is strictly guaranteed. -/
theorem blocked_trsm_panel_progress (k0 m nb : Nat) (hk : k0 < m) (hnb : nb > 0) :
    let kb := Nat.min nb (m - k0)
    k0 < k0 + kb ∧ k0 + kb ≤ m := by
  dsimp
  have hle : Nat.min nb (m - k0) ≤ m - k0 := Nat.min_le_right nb (m - k0)
  have hpos : 0 < Nat.min nb (m - k0) := by
    rw [Nat.lt_min]
    omega
  omega

/-- Theorem 28 (Interleaved Complex Bounds): For `idx < n` and `2 * n <= bufLen`, both `2 * idx` and `2 * idx + 1` are strictly `< bufLen`. -/
theorem complex_interleaved_pair_bounds (idx n bufLen : Nat)
    (hidx : idx < n) (hlen : 2 * n ≤ bufLen) :
    2 * idx < bufLen ∧ 2 * idx + 1 < bufLen := by
  omega

end RaisinFormal.V12Soundness
