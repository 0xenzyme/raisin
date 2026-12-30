-- SPDX-License-Identifier: LicenseRef-MITNC-1.0
import Specs.Contracts.V20_22Contracts

/-!
# Wave-21 (`VER-022`) Executable Prover Hardening Soundness Proofs (`#52`, `#49`–`#51`, `#53`, `#56`)

Proves `RaisinFormal.Contracts.V20_22.W21ContractProp` from the frozen read-only
`formal/Specs/Contracts/V20_22Contracts.lean` contract file without modifying or weakening
any contract definitions.

Pure Lean 4.29 (`Init`-only, zero Mathlib, `0 sorry`, `0 axiom`, standard axioms only).
-/

namespace Proofs.V20ProverHardening

open RaisinFormal.Contracts.V20_22

-- ============================================================================
-- 1. (#52) 1-Pivot Fourier-Motzkin Dead-VReg DBM Elimination & Negative Witness
-- ============================================================================

theorem dbm_pivot_elim_removes_dead (dead : Nat) (g : List DbmEdge) (e : DbmEdge)
    (he : e ∈ eliminateDeadNodePivot dead g) :
    e.src ≠ dead ∧ e.dst ≠ dead := by
  unfold eliminateDeadNodePivot at he
  simp only [List.mem_append, List.mem_filter, List.mem_flatMap, List.mem_filterMap,
    Bool.and_eq_true, bne_iff_ne, beq_iff_eq] at he
  rcases he with ⟨_, hsrc, hdst⟩ | ⟨e1, ⟨_, _, h1src⟩, e2, ⟨_, _, h2dst⟩, hif⟩
  · exact ⟨hsrc, hdst⟩
  · split at hif
    · injection hif with hEq
      subst hEq
      exact ⟨h1src, h2dst⟩
    · cases hif

theorem dbm_pivot_elim_sound (dead : Nat) (g : List DbmEdge) (val : Nat → Int)
    (hsat : graphSatisfied val g) :
    graphSatisfied val (eliminateDeadNodePivot dead g) := by
  intro e he
  unfold eliminateDeadNodePivot at he
  simp only [List.mem_append, List.mem_filter, List.mem_flatMap, List.mem_filterMap,
    Bool.and_eq_true, bne_iff_ne, beq_iff_eq] at he
  rcases he with ⟨hmem, _, _⟩ | ⟨e1, ⟨h1mem, h1dst, _⟩, e2, ⟨h2mem, h2src, _⟩, hif⟩
  · exact hsat e hmem
  · split at hif
    · injection hif with hEq
      subst hEq
      have h1 : val e1.src - val e1.dst ≤ e1.bound := hsat e1 h1mem
      have h2 : val e2.src - val e2.dst ≤ e2.bound := hsat e2 h2mem
      rw [h1dst] at h1
      rw [h2src] at h2
      unfold edgeSatisfied
      dsimp
      omega
    · cases hif

theorem dbm_pivot_elim_preserves_transitive (u dead w : Nat) (c1 c2 : Int) (g : List DbmEdge)
    (hu : u ≠ dead) (hw : w ≠ dead) (huw : u ≠ w)
    (h1 : { src := u, dst := dead, bound := c1 } ∈ g)
    (h2 : { src := dead, dst := w, bound := c2 } ∈ g) :
    { src := u, dst := w, bound := c1 + c2 } ∈ eliminateDeadNodePivot dead g := by
  unfold eliminateDeadNodePivot
  simp only [List.mem_append, List.mem_filter, List.mem_flatMap, List.mem_filterMap,
    Bool.and_eq_true, bne_iff_ne, beq_iff_eq]
  right
  refine ⟨{ src := u, dst := dead, bound := c1 }, ⟨h1, rfl, hu⟩,
          { src := dead, dst := w, bound := c2 }, ⟨h2, rfl, hw⟩, ?_⟩
  simp [huw]

theorem dbm_pivot_elim_preserves_entailment (u dead w : Nat) (c1 c2 : Int) (g : List DbmEdge)
    (val : Nat → Int) (hu : u ≠ dead) (hw : w ≠ dead) (huw : u ≠ w)
    (h1 : { src := u, dst := dead, bound := c1 } ∈ g)
    (h2 : { src := dead, dst := w, bound := c2 } ∈ g)
    (hsat : graphSatisfied val (eliminateDeadNodePivot dead g)) :
    val u - val w ≤ c1 + c2 := by
  have hmem := dbm_pivot_elim_preserves_transitive u dead w c1 c2 g hu hw huw h1 h2
  exact hsat _ hmem

theorem dbm_pivot_elim_keeps_unrelated (dead : Nat) (g : List DbmEdge) (e : DbmEdge)
    (he : e ∈ g) (hsrc : e.src ≠ dead) (hdst : e.dst ≠ dead) :
    e ∈ eliminateDeadNodePivot dead g := by
  unfold eliminateDeadNodePivot
  simp only [List.mem_append, List.mem_filter, Bool.and_eq_true, bne_iff_ne]
  left
  exact ⟨he, hsrc, hdst⟩

theorem naive_edge_drop_loses_transitivity :
    let g : List DbmEdge := [{ src := 0, dst := 1, bound := 0 }, { src := 1, dst := 2, bound := 0 }]
    { src := 0, dst := 2, bound := 0 } ∈ eliminateDeadNodePivot 1 g ∧
    { src := 0, dst := 2, bound := 0 } ∉ naiveDropDeadNode 1 g := by
  decide

-- ============================================================================
-- 2. (#49) Finite-Height CFG Slice-Length Interval Lattice Laws
-- ============================================================================

theorem meet_interval_sound (a b : Interval) (x : Int)
    (h : a.contains x ∨ b.contains x) :
    (meetInterval a b).contains x := by
  unfold meetInterval Interval.contains at *
  dsimp at *
  rcases h with ⟨hlo, hhi⟩ | ⟨hlo, hhi⟩ <;> omega

theorem meet_interval_comm (a b : Interval) :
    meetInterval a b = meetInterval b a := by
  cases a; cases b
  unfold meetInterval
  dsimp
  congr 1 <;> omega

theorem meet_interval_assoc (a b c : Interval) :
    meetInterval (meetInterval a b) c = meetInterval a (meetInterval b c) := by
  cases a; cases b; cases c
  unfold meetInterval
  dsimp
  congr 1 <;> omega

theorem meet_interval_idem (a : Interval) :
    meetInterval a a = a := by
  cases a
  unfold meetInterval
  dsimp
  congr 1 <;> omega

theorem meet_interval_preserves_lower (a b : Interval) (lo : Int)
    (ha : lo ≤ a.lo) (hb : lo ≤ b.lo) :
    lo ≤ (meetInterval a b).lo := by
  unfold meetInterval
  dsimp
  omega

-- ============================================================================
-- 3. (#50) Guard Lower/Upper Bound Propagation Along Diff Edges
-- ============================================================================

theorem guard_diff_tighten_lower_sound (x v vLo d : Int)
    (hlo : vLo ≤ v) (hdiff : v - x ≤ d) :
    tightenLowerFromDiff vLo d ≤ x := by
  unfold tightenLowerFromDiff
  omega

theorem guard_diff_two_hop_lower_sound (x y z zLo d1 d2 : Int)
    (hlo : zLo ≤ z) (h1 : z - y ≤ d1) (h2 : y - x ≤ d2) :
    tightenLowerFromDiff (tightenLowerFromDiff zLo d1) d2 ≤ x := by
  unfold tightenLowerFromDiff
  omega

/-- Executable upper-bound tightening counterpart to `tightenLowerFromDiff` (`#50`). -/
def tightenUpperFromDiff (vHi d : Int) : Int :=
  vHi + d

theorem guard_diff_tighten_upper_sound (x v vHi d : Int)
    (hhi : v ≤ vHi) (hdiff : x - v ≤ d) :
    x ≤ tightenUpperFromDiff vHi d := by
  unfold tightenUpperFromDiff
  omega

theorem guard_diff_two_hop_upper_sound (x y z zHi d1 d2 : Int)
    (hhi : z ≤ zHi) (h1 : y - z ≤ d1) (h2 : x - y ≤ d2) :
    x ≤ tightenUpperFromDiff (tightenUpperFromDiff zHi d1) d2 := by
  unfold tightenUpperFromDiff
  omega

-- ============================================================================
-- 4. (#51) Unsigned Bit-Shift Soundness + Negative Signed & k=64 Witnesses
-- ============================================================================

private theorem nat_div_pow2_mono (a b k : Nat) (h : a ≤ b) :
    a / (2 ^ k) ≤ b / (2 ^ k) :=
  Nat.div_le_div_right h

private theorem nat_shiftRight_le_self (v k : Nat) :
    v >>> k ≤ v := by
  rw [Nat.shiftRight_eq_div_pow]
  exact Nat.div_le_self v (2 ^ k)

theorem nat_ushr_mono_and_le (v lo hi k : Nat)
    (hlo : lo ≤ v) (hhi : v ≤ hi) (_hk : k < 64) :
    lo >>> k ≤ v >>> k ∧ v >>> k ≤ hi >>> k ∧ v >>> k ≤ v := by
  refine ⟨?_, ?_, nat_shiftRight_le_self v k⟩
  · rw [Nat.shiftRight_eq_div_pow, Nat.shiftRight_eq_div_pow]
    exact nat_div_pow2_mono lo v k hlo
  · rw [Nat.shiftRight_eq_div_pow, Nat.shiftRight_eq_div_pow]
    exact nat_div_pow2_mono v hi k hhi

theorem bv64_ushr_interval_sound (v : BitVec 64) (lo hi k : Nat)
    (hlo : lo ≤ v.toNat) (hhi : v.toNat ≤ hi) (hk : k < 64) :
    lo >>> k ≤ (v >>> k).toNat ∧ (v >>> k).toNat ≤ hi >>> k ∧ (v >>> k).toNat ≤ v.toNat := by
  rw [BitVec.toNat_ushiftRight]
  exact nat_ushr_mono_and_le v.toNat lo hi k hlo hhi hk

theorem bv64_ushl_interval_sound (v : BitVec 64) (lo hi k rlo rhi : Nat)
    (hlo : lo ≤ v.toNat) (hhi : v.toNat ≤ hi)
    (hres : ushlInterval lo hi k = some (rlo, rhi)) :
    rlo ≤ (v <<< k).toNat ∧ (v <<< k).toNat ≤ rhi ∧ v.toNat ≤ (v <<< k).toNat := by
  unfold ushlInterval at hres
  split at hres
  · rename_i hcond
    simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
    rcases hcond with ⟨hk, hhi_lt⟩
    injection hres with hpair
    injection hpair with h1 h2
    subst h1; subst h2
    have hpow : 1 <<< (64 - k) = 2 ^ (64 - k) := by
      rw [Nat.shiftLeft_eq, Nat.one_mul]
    rw [hpow] at hhi_lt
    have hv_lt : v.toNat < 2 ^ (64 - k) := Nat.lt_of_le_of_lt hhi hhi_lt
    have hmul_lt : v.toNat * 2 ^ k < 2 ^ 64 := by
      have hsplit : 2 ^ 64 = 2 ^ (64 - k) * 2 ^ k := by
        rw [← Nat.pow_add, Nat.sub_add_cancel (Nat.le_of_lt hk)]
      rw [hsplit]
      exact Nat.mul_lt_mul_of_pos_right hv_lt (Nat.two_pow_pos k)
    have htoNat : (v <<< k).toNat = v.toNat * 2 ^ k := by
      rw [BitVec.toNat_shiftLeft, Nat.shiftLeft_eq]
      exact Nat.mod_eq_of_lt hmul_lt
    rw [htoNat, Nat.shiftLeft_eq, Nat.shiftLeft_eq]
    refine ⟨Nat.mul_le_mul_right (2 ^ k) hlo, Nat.mul_le_mul_right (2 ^ k) hhi, ?_⟩
    have h1le : 1 ≤ 2 ^ k := Nat.two_pow_pos k
    calc v.toNat = v.toNat * 1 := (Nat.mul_one v.toNat).symm
      _ ≤ v.toNat * 2 ^ k := Nat.mul_le_mul_left v.toNat h1le
  · cases hres

theorem ushr_k64_rejected_none :
    ushrInterval 0 255 64 = none := rfl

theorem ushl_overflow_rejected_none :
    ushlInterval 0 (1 <<< 60) 4 = none := by
  decide

theorem signed_bv64_sshr_neg_counterexample :
    ((-1#64 : BitVec 64).sshiftRight 4).toInt = -1 ∧
    ¬ (0 ≤ ((-1#64 : BitVec 64).sshiftRight 4).toInt) := by
  decide

theorem bv64_x86_shift_mask64_counterexample :
    ((255#64 : BitVec 64) >>> (64 % 64)).toNat = 255 ∧
    ¬ (((255#64 : BitVec 64) >>> (64 % 64)).toNat < 16) := by
  decide

-- ============================================================================
-- 5. (#53) Executable Variable-to-Variable `Ne` Edge Refinement Machine
-- ============================================================================

/-- Executable DBM edge refinement on a `src != dst` branch (`prover.rs` `#53`):
    only when an existing edge witnesses `src - dst <= 0` (`src <= dst`) may
    `src != dst` tighten the edge bound to `<= -1` (`src < dst`). -/
def refineEdgeGuardNe (edge : DbmEdge) : Option DbmEdge :=
  if edge.bound ≤ 0 then
    some { edge with bound := min edge.bound (-1) }
  else
    none

theorem refineEdgeGuardNe_sound (env : Nat → Int) (edge refined : DbmEdge)
    (hhold : edgeSatisfied env edge) (hne : env edge.src ≠ env edge.dst)
    (href : refineEdgeGuardNe edge = some refined) :
    edgeSatisfied env refined ∧ refined.bound ≤ -1 := by
  unfold refineEdgeGuardNe at href
  split at href
  · injection href with hEq
    subst hEq
    unfold edgeSatisfied at *
    dsimp at *
    refine ⟨?_, ?_⟩ <;> omega
  · cases href

/-- Negative witness (`#53`): a positive bound (`bound = 1`) cannot be tightened
    by `src != dst` because `src = dst + 1` satisfies both `src - dst <= 1` and `src != dst`. -/
theorem refineEdgeGuardNe_pos_bound_none :
    refineEdgeGuardNe { src := 0, dst := 1, bound := 1 } = none := by
  decide

private theorem var_ne_refines_le_to_lt (a b : Int) (hle : a - b ≤ 0) (hne : a ≠ b) :
    a - b ≤ -1 := by
  let env : Nat → Int := fun n => if n = 0 then a else b
  let e : DbmEdge := { src := 0, dst := 1, bound := 0 }
  have hsat : edgeSatisfied env e := hle
  have hne' : env e.src ≠ env e.dst := hne
  have href : refineEdgeGuardNe e = some { src := 0, dst := 1, bound := -1 } := rfl
  have hres := refineEdgeGuardNe_sound env e { src := 0, dst := 1, bound := -1 } hsat hne' href
  exact hres.1

-- ============================================================================
-- 6. (#56) Contract Ingestion Interval Intersection Permutation Invariance
-- ============================================================================

theorem intersect_interval_comm (a b : Interval) :
    intersectInterval a b = intersectInterval b a := by
  cases a; cases b
  unfold intersectInterval
  dsimp
  congr 1 <;> omega

theorem intersect_interval_assoc (a b c : Interval) :
    intersectInterval (intersectInterval a b) c = intersectInterval a (intersectInterval b c) := by
  cases a; cases b; cases c
  unfold intersectInterval
  dsimp
  congr 1 <;> omega

theorem ingest_intervals_swap (init a b : Interval) (rest : List Interval) :
    ingestIntervals init (a :: b :: rest) = ingestIntervals init (b :: a :: rest) := by
  unfold ingestIntervals
  simp only [List.foldl_cons]
  have hstep : intersectInterval (intersectInterval init a) b =
      intersectInterval (intersectInterval init b) a := by
    rw [intersect_interval_assoc, intersect_interval_comm a b, ← intersect_interval_assoc]
  rw [hstep]

theorem ingest_intervals_perm_invariant (init : Interval) {xs ys : List Interval}
    (hperm : List.Perm xs ys) :
    ingestIntervals init xs = ingestIntervals init ys := by
  induction hperm generalizing init with
  | nil => rfl
  | cons x _ ih =>
      unfold ingestIntervals at *
      simp only [List.foldl_cons]
      exact ih (intersectInterval init x)
  | swap x y l =>
      exact ingest_intervals_swap init y x l
  | trans _ _ ih1 ih2 =>
      exact (ih1 init).trans (ih2 init)

-- ============================================================================
-- 7. Master Wave-21 Frozen Contract Theorem (`W21ContractProp`)
-- ============================================================================

theorem v20_all_sound : W21ContractProp := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · exact dbm_pivot_elim_sound
  · exact dbm_pivot_elim_preserves_transitive
  · exact naive_edge_drop_loses_transitivity
  · exact meet_interval_sound
  · exact guard_diff_tighten_lower_sound
  · exact nat_ushr_mono_and_le
  · exact ushr_k64_rejected_none
  · exact var_ne_refines_le_to_lt
  · exact ingest_intervals_swap

end Proofs.V20ProverHardening
