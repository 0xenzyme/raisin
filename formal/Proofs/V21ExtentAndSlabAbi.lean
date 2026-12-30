-- SPDX-License-Identifier: LicenseRef-MITNC-1.0
import Specs.Contracts.V20_22Contracts

/-!
# Wave-22 (`VER-023`) Shared Cross-Repo `ExtentFreezeMachine`, `SlabAbiV1`, `ProfileCascadeV1`,
`LineageGcV1` & `[T; N]` Formal Soundness Proofs + Live `slab_abi_v1.tsv` Conformance

Proves `RaisinFormal.Contracts.V20_22.W22ContractProp` from the frozen read-only
`formal/Specs/Contracts/V20_22Contracts.lean` contract file without modifying or weakening
any contract definitions. Certifies BOTH `raisin` (`stdlib/extent.rsn`, `raisin_slab_kernel.o`)
AND `../zenpi` (`src/slab/abi.rs`, `src/synergy/profile.rs`).

Pure Lean 4.29 (`Init`-only, zero Mathlib, `0 sorry`, `0 axiom`, standard axioms only).
-/

namespace Proofs.V21ExtentAndSlabAbi

open RaisinFormal.Contracts.V20_22

-- ============================================================================
-- 1. ExtentPool & ArenaFreeze Operational Soundness (`P0-TRAP-03/04/05`, `F02`)
-- ============================================================================

theorem extent_lease_blocks_direct_and_aliased_unmap (st : ExtentFreezeState) (reg : Nat)
    (h : reg ∈ st.leasedRegions) :
    stepExtentUnmap st reg = .errLeaseReset := by
  unfold stepExtentUnmap
  simp [h]

theorem extent_unleased_unmap_succeeds (st : ExtentFreezeState) (reg : Nat)
    (h : reg ∉ st.leasedRegions) :
    stepExtentUnmap st reg = .ok st := by
  unfold stepExtentUnmap
  simp [h]

theorem arena_freeze_rejects_leased_region (st : ExtentFreezeState) (reg : Nat)
    (h : reg ∈ st.leasedRegions) :
    stepArenaFreeze st reg = .errLeaseFreeze := by
  unfold stepArenaFreeze
  simp [h]

theorem arena_freeze_rejects_stack_tier1 (st : ExtentFreezeState) (reg : Nat)
    (hStack : reg ∈ st.stackTier1Regions) (hNotLeased : reg ∉ st.leasedRegions) :
    stepArenaFreeze st reg = .errStackArenaFreeze := by
  unfold stepArenaFreeze
  simp [hStack, hNotLeased]

theorem arena_freeze_blocks_subsequent_mut_write (st : ExtentFreezeState) (reg : Nat)
    (st' : ExtentFreezeState) (h : stepArenaFreeze st reg = .ok st') :
    stepMutWrite st' reg = .errArenaWriteFrozen := by
  unfold stepArenaFreeze at h
  split at h
  · cases h
  · split at h
    · cases h
    · injection h with hEq
      subst hEq
      unfold stepMutWrite
      simp

theorem arena_freeze_is_monotone (st : ExtentFreezeState) (reg other : Nat)
    (st' : ExtentFreezeState) (h : stepArenaFreeze st reg = .ok st')
    (hWasFrozen : other ∈ st.frozenRegions) :
    other ∈ st'.frozenRegions := by
  unfold stepArenaFreeze at h
  split at h
  · cases h
  · split at h
    · cases h
    · injection h with hEq
      subst hEq
      simp [hWasFrozen]

theorem arena_freeze_rejects_aliased_mutslice_call (st : ExtentFreezeState) (reg : Nat)
    (sibs : List Nat) (h : reg ∈ sibs) :
    stepCallFreezingCallee st reg sibs = .errArenaWriteFrozen := by
  unfold stepCallFreezingCallee
  simp [h]

theorem arena_freeze_allows_disjoint_ro_slice_call (st : ExtentFreezeState) (reg : Nat)
    (sibs : List Nat) (hDisj : reg ∉ sibs)
    (hNotLeased : reg ∉ st.leasedRegions) (hNotStack : reg ∉ st.stackTier1Regions) :
    stepCallFreezingCallee st reg sibs =
      .ok { st with frozenRegions := reg :: st.frozenRegions } := by
  unfold stepCallFreezingCallee stepArenaFreeze
  simp [hDisj, hNotLeased, hNotStack]

/-- Negative `F02` counterexample: calling `sneak(a, s)` where mutable sibling `s` shares
    region `1` with freezing arena `a` is statically rejected with `.errArenaWriteFrozen`
    before any hardware `SIGSEGV` can occur. -/
theorem f02_sneak_write_counterexample :
    let st : ExtentFreezeState := { stackTier1Regions := [], leasedRegions := [], frozenRegions := [] }
    stepCallFreezingCallee st 1 [1] = .errArenaWriteFrozen := by
  decide

/-- Negative `P0-TRAP-04` counterexample: freezing a Tier-1 stack-promoted arena (`reg = 7`)
    is statically rejected with `.errStackArenaFreeze` (preventing `mprotect` on stack pages!). -/
theorem stack_tier1_freeze_counterexample :
    let st : ExtentFreezeState := { stackTier1Regions := [7], leasedRegions := [], frozenRegions := [] }
    stepArenaFreeze st 7 = .errStackArenaFreeze := by
  decide

/-- Negative aliased `ExtentPool.unmap` counterexample: unmapping leased slot region `3`
    returns `.errLeaseReset`. -/
theorem extent_aliased_unmap_counterexample :
    let st : ExtentFreezeState := { stackTier1Regions := [], leasedRegions := [3], frozenRegions := [] }
    stepExtentUnmap st 3 = .errLeaseReset := by
  decide

-- ============================================================================
-- 2. Executable Non-Shrinking WORM Inode Machine (`P0-TRAP-02`, 0-SIGBUS)
-- ============================================================================

structure WormInodeState where
  stSize : Nat
  mappedEnd : Nat
  deriving DecidableEq, Repr

inductive WormReadOutcome where
  | ok
  | errSigbus
  deriving DecidableEq, Repr

def stepWormAppend (st : WormInodeState) (newSize : Nat) : Option WormInodeState :=
  if st.stSize ≤ newSize then some { st with stSize := newSize } else none

def stepWormTruncate (st : WormInodeState) (newSize : Nat) : WormInodeState :=
  { st with stSize := newSize }

def stepMappedRead (st : WormInodeState) : WormReadOutcome :=
  if st.mappedEnd ≤ st.stSize then .ok else .errSigbus

theorem worm_append_preserves_mapped_read (st st' : WormInodeState) (newSize : Nat)
    (hSafe : stepMappedRead st = .ok)
    (hStep : stepWormAppend st newSize = some st') :
    stepMappedRead st' = .ok := by
  unfold stepMappedRead at *
  unfold stepWormAppend at hStep
  split at hStep
  · injection hStep with hEq
    subst hEq
    split at hSafe
    · dsimp
      have hle : st.mappedEnd ≤ newSize := Nat.le_trans ‹st.mappedEnd ≤ st.stSize› ‹st.stSize ≤ newSize›
      simp [hle]
    · cases hSafe
  · cases hStep

/-- Negative counterexample (`P0-TRAP-02`): shrinking a live mmap inode via `ftruncate`
    causes an active reader (`mappedEnd = 4096`) to hit `SIGBUS` (`errSigbus`). -/
theorem worm_ftruncate_sigbus_counterexample :
    let st : WormInodeState := { stSize := 8192, mappedEnd := 4096 }
    stepMappedRead st = .ok ∧ stepMappedRead (stepWormTruncate st 2048) = .errSigbus := by
  decide

private theorem non_shrinking_worm_inode_zero_sigbus (stSize1 stSize2 mappedEnd : Nat)
    (hMono : stSize1 ≤ stSize2) (hMapped : mappedEnd ≤ stSize1) :
    mappedEnd ≤ stSize2 := by
  let st : WormInodeState := { stSize := stSize1, mappedEnd := mappedEnd }
  let st' : WormInodeState := { stSize := stSize2, mappedEnd := mappedEnd }
  have hSafe : stepMappedRead st = .ok := by
    unfold stepMappedRead; simp [st, hMapped]
  have hStep : stepWormAppend st stSize2 = some st' := by
    unfold stepWormAppend; simp [st, st', hMono]
  have hOk := worm_append_preserves_mapped_read st st' stSize2 hSafe hStep
  unfold stepMappedRead at hOk
  dsimp [st'] at hOk
  split at hOk
  · assumption
  · cases hOk

-- ============================================================================
-- 3. Byte-Exact Little-Endian `SlabABI v1` & `SpineEntryV1` Round-Trip Injectivity
-- ============================================================================

private theorem uint8_ofNat_and255_toNat (x : Nat) :
    (UInt8.ofNat (x &&& 0xFF)).toNat = x &&& 0xFF := by
  have hlt : x &&& 0xFF < 256 := by
    have hmod : x &&& 0xFF = x % 256 := Nat.and_two_pow_sub_one_eq_mod x 8
    rw [hmod]
    exact Nat.mod_lt x (by decide)
  rw [UInt8.toNat_ofNat']
  exact Nat.mod_eq_of_lt hlt

private theorem recombine_u32_le (v : Nat) (hv : v < 2 ^ 32) :
    (UInt8.ofNat (v &&& 0xFF)).toNat |||
    ((UInt8.ofNat ((v >>> 8) &&& 0xFF)).toNat <<< 8) |||
    ((UInt8.ofNat ((v >>> 16) &&& 0xFF)).toNat <<< 16) |||
    ((UInt8.ofNat ((v >>> 24) &&& 0xFF)).toNat <<< 24) = v := by
  rw [uint8_ofNat_and255_toNat, uint8_ofNat_and255_toNat,
      uint8_ofNat_and255_toNat, uint8_ofNat_and255_toNat]
  apply Nat.eq_of_testBit_eq
  intro i
  simp only [Nat.testBit_or, Nat.testBit_shiftLeft, Nat.testBit_and, Nat.testBit_shiftRight]
  have h255 : ∀ k, (0xFF : Nat).testBit k = decide (k < 8) := by
    intro k
    have hEq : (0xFF : Nat) = 2 ^ 8 - 1 := rfl
    rw [hEq, Nat.testBit_two_pow_sub_one]
  simp only [h255]
  by_cases h8 : i < 8
  · have h1 : ¬ (8 ≤ i) := by omega
    have h2 : ¬ (16 ≤ i) := by omega
    have h3 : ¬ (24 ≤ i) := by omega
    simp [h8, h1, h2, h3]
  · by_cases h16 : i < 16
    · have h1 : 8 ≤ i := by omega
      have h2 : ¬ (16 ≤ i) := by omega
      have h3 : ¬ (24 ≤ i) := by omega
      have hd : i - 8 < 8 := by omega
      have hadd : 8 + (i - 8) = i := by omega
      simp [h8, h1, h2, h3, hd, hadd]
    · by_cases h24 : i < 24
      · have h1 : 8 ≤ i := by omega
        have h2 : 16 ≤ i := by omega
        have h3 : ¬ (24 ≤ i) := by omega
        have hd1 : ¬ (i - 8 < 8) := by omega
        have hd2 : i - 16 < 8 := by omega
        have hadd : 16 + (i - 16) = i := by omega
        simp [h8, h1, h2, h3, hd1, hd2, hadd]
      · by_cases h32 : i < 32
        · have h1 : 8 ≤ i := by omega
          have h2 : 16 ≤ i := by omega
          have h3 : 24 ≤ i := by omega
          have hd1 : ¬ (i - 8 < 8) := by omega
          have hd2 : ¬ (i - 16 < 8) := by omega
          have hd3 : i - 24 < 8 := by omega
          have hadd : 24 + (i - 24) = i := by omega
          simp [h8, h1, h2, h3, hd1, hd2, hd3, hadd]
        · have h1 : 8 ≤ i := by omega
          have h2 : 16 ≤ i := by omega
          have h3 : 24 ≤ i := by omega
          have hd1 : ¬ (i - 8 < 8) := by omega
          have hd2 : ¬ (i - 16 < 8) := by omega
          have hd3 : ¬ (i - 24 < 8) := by omega
          have hhi : v.testBit i = false := Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le hv (Nat.pow_le_pow_right (by decide) (by omega)))
          simp [h8, h1, h2, h3, hd1, hd2, hd3, hhi]

private theorem recombine_u64_le (v : Nat) (hv : v < 2 ^ 64) :
    (v &&& 0xFFFFFFFF) ||| ((v >>> 32) <<< 32) = v := by
  apply Nat.eq_of_testBit_eq
  intro i
  simp only [Nat.testBit_or, Nat.testBit_shiftLeft, Nat.testBit_and, Nat.testBit_shiftRight]
  have hmask : (0xFFFFFFFF : Nat).testBit i = decide (i < 32) := by
    have hEq : (0xFFFFFFFF : Nat) = 2 ^ 32 - 1 := rfl
    rw [hEq, Nat.testBit_two_pow_sub_one]
  rw [hmask]
  by_cases h32 : i < 32
  · have hge : ¬ (32 ≤ i) := by omega
    simp [h32, hge]
  · by_cases h64 : i < 64
    · have hge : 32 ≤ i := by omega
      have hadd : 32 + (i - 32) = i := by omega
      simp [h32, hge, hadd]
    · have hge : 32 ≤ i := by omega
      have hadd : 32 + (i - 32) = i := by omega
      have hhi : v.testBit i = false :=
        Nat.testBit_lt_two_pow (Nat.lt_of_lt_of_le hv (Nat.pow_le_pow_right (by decide) (by omega)))
      simp [h32, hge, hadd, hhi]

theorem putU32LE_length (v : Nat) : (putU32LE v).length = 4 := rfl

theorem putU64LE_length (v : Nat) : (putU64LE v).length = 8 := rfl

theorem getU32LE_putU32LE_roundtrip (v : Nat) (hv : v < 2 ^ 32) :
    getU32LE (putU32LE v) 0 = some v := by
  unfold getU32LE putU32LE
  dsimp
  exact congrArg some (recombine_u32_le v hv)

theorem getU64LE_putU64LE_roundtrip (v : Nat) (hv : v < 2 ^ 64) :
    getU64LE (putU64LE v) 0 = some v := by
  have hlo : v &&& 0xFFFFFFFF < 2 ^ 32 := by
    rw [Nat.and_two_pow_sub_one_eq_mod v 32]
    exact Nat.mod_lt v (by decide)
  have hhi : v >>> 32 < 2 ^ 32 := by
    rw [Nat.shiftRight_eq_div_pow]
    exact Nat.div_lt_of_lt_mul (by omega)
  unfold getU64LE getU32LE putU64LE putU32LE
  simp only [List.cons_append, List.nil_append, List.getElem?_cons_zero, List.getElem?_cons_succ]
  rw [recombine_u32_le (v &&& 0xFFFFFFFF) hlo, recombine_u32_le (v >>> 32) hhi,
      recombine_u64_le v hv]

theorem spine_entry_encode_length_32 (e : SpineEntryV1) :
    (encodeSpineEntryV1 e).length = 32 := rfl

theorem spine_entry_roundtrip_injective (e : SpineEntryV1) (hwf : e.wellFormed) :
    decodeSpineEntryV1 (encodeSpineEntryV1 e) = some e := by
  rcases hwf with ⟨hts, hsd, hnid, hpid, hoff, hlen, hcrc⟩
  have hlo : e.tsTag &&& 0xFFFFFFFF < 2 ^ 32 := by
    rw [Nat.and_two_pow_sub_one_eq_mod e.tsTag 32]
    exact Nat.mod_lt e.tsTag (by decide)
  have hhi : e.tsTag >>> 32 < 2 ^ 32 := by
    rw [Nat.shiftRight_eq_div_pow]
    exact Nat.div_lt_of_lt_mul (by omega)
  unfold decodeSpineEntryV1 encodeSpineEntryV1 getU64LE getU32LE putU64LE putU32LE
  simp only [List.cons_append, List.nil_append, List.length_cons, List.length_nil,
    bne_self_eq_false, Bool.false_eq_true, ↓reduceIte,
    List.getElem?_cons_zero, List.getElem?_cons_succ]
  rw [recombine_u32_le (e.tsTag &&& 0xFFFFFFFF) hlo,
      recombine_u32_le (e.tsTag >>> 32) hhi,
      recombine_u64_le e.tsTag hts,
      recombine_u32_le e.seqDelta hsd,
      recombine_u32_le e.nodeId hnid,
      recombine_u32_le e.parentId hpid,
      recombine_u32_le e.off hoff,
      recombine_u32_le e.len hlen,
      recombine_u32_le e.entryCrc32c hcrc]

theorem spine_entry_encode_injective (e1 e2 : SpineEntryV1)
    (h1 : e1.wellFormed) (h2 : e2.wellFormed)
    (heq : encodeSpineEntryV1 e1 = encodeSpineEntryV1 e2) :
    e1 = e2 := by
  have d1 := spine_entry_roundtrip_injective e1 h1
  have d2 := spine_entry_roundtrip_injective e2 h2
  rw [heq] at d1
  rw [d1] at d2
  injection d2

theorem crc32c_single_byte_check :
    crc32cList 0 [0x31] = 0x90F599E3 := by
  rfl

theorem crc32c_empty_zero :
    crc32cList 0 [] = 0 := by
  rfl

-- ============================================================================
-- 4. Torn-Tail Spine Prefix Recovery & Overflow-Free `RelSpan32` Containment
-- ============================================================================

private theorem countValidSpineEntries_go_torn (chk : SpineEntryV1 → Bool) :
    ∀ (n fuel : Nat) (validPrefix tornTail : List UInt8),
      validPrefix.length = 32 * n →
      tornTail.length < 32 →
      n + 1 ≤ fuel →
      (∀ k, k < n →
        ∃ e, decodeSpineEntryV1 ((validPrefix.drop (32 * k)).take 32) = some e ∧ chk e = true) →
      countValidSpineEntries.go chk fuel (validPrefix ++ tornTail) = n := by
  intro n
  induction n with
  | zero =>
      intro fuel validPrefix tornTail hlen htorn hfuel _
      cases fuel with
      | zero => omega
      | succ f =>
          have hnil : validPrefix = [] := List.eq_nil_of_length_eq_zero (by omega)
          subst hnil
          simp only [List.nil_append]
          unfold countValidSpineEntries.go
          have hlt : tornTail.length < 32 := htorn
          simp [hlt]
  | succ m ih =>
      intro fuel validPrefix tornTail hlen htorn hfuel hvalid
      cases fuel with
      | zero => omega
      | succ f =>
          have hge32 : 32 ≤ validPrefix.length := by omega
          have hnotlt : ¬ (validPrefix ++ tornTail).length < 32 := by
            simp only [List.length_append]
            omega
          unfold countValidSpineEntries.go
          simp only [hnotlt, ↓reduceIte]
          have htake : (validPrefix ++ tornTail).take 32 = validPrefix.take 32 :=
            List.take_append_of_le_length hge32
          have hdrop : (validPrefix ++ tornTail).drop 32 = validPrefix.drop 32 ++ tornTail :=
            List.drop_append_of_le_length hge32
          rw [htake, hdrop]
          rcases hvalid 0 (by omega) with ⟨e0, he0, hchk0⟩
          simp only [Nat.mul_zero, List.drop_zero] at he0
          rw [he0]
          dsimp
          simp only [hchk0, ↓reduceIte]
          have hrest_len : (validPrefix.drop 32).length = 32 * m := by
            simp only [List.length_drop]
            omega
          have hrest_valid : ∀ k, k < m →
              ∃ e, decodeSpineEntryV1 (((validPrefix.drop 32).drop (32 * k)).take 32) = some e ∧ chk e = true := by
            intro k hk
            rw [List.drop_drop]
            have hidx : 32 + 32 * k = 32 * (k + 1) := by omega
            rw [hidx]
            exact hvalid (k + 1) (by omega)
          have hrec := ih f (validPrefix.drop 32) tornTail hrest_len htorn (by omega) hrest_valid
          omega

theorem torn_tail_spine_prefix_recovery (validPrefix tornTail : List UInt8)
    (chk : SpineEntryV1 → Bool)
    (hmod : validPrefix.length % 32 = 0) (htorn : tornTail.length < 32)
    (hvalid : ∀ k, k < validPrefix.length / 32 →
      ∃ e, decodeSpineEntryV1 ((validPrefix.drop (32 * k)).take 32) = some e ∧ chk e = true) :
    countValidSpineEntries (validPrefix ++ tornTail) chk = validPrefix.length / 32 := by
  unfold countValidSpineEntries
  have hlen : validPrefix.length = 32 * (validPrefix.length / 32) := by omega
  have hfuel : validPrefix.length / 32 + 1 ≤ (validPrefix ++ tornTail).length / 32 + 1 := by
    simp only [List.length_append]
    omega
  exact countValidSpineEntries_go_torn chk (validPrefix.length / 32)
    ((validPrefix ++ tornTail).length / 32 + 1) validPrefix tornTail hlen htorn hfuel hvalid

/-- Executable overflow-free `RelSpan32` bounds check & zero-copy frame slice extractor. -/
def checkRelSpan32 (spanOff spanLen frameBytes : Nat) : Bool :=
  decide (spanOff ≤ frameBytes ∧ spanLen ≤ frameBytes - spanOff)

def sliceRelSpan (frame : List UInt8) (spanOff spanLen : Nat) : Option (List UInt8) :=
  if checkRelSpan32 spanOff spanLen frame.length then
    some ((frame.drop spanOff).take spanLen)
  else
    none

theorem rel_span_slice_exact_length (frame : List UInt8) (spanOff spanLen : Nat)
    (hchk : checkRelSpan32 spanOff spanLen frame.length = true) :
    ∃ s, sliceRelSpan frame spanOff spanLen = some s ∧
      s.length = spanLen ∧ spanOff + spanLen ≤ frame.length := by
  unfold sliceRelSpan
  rw [hchk]
  simp only [↓reduceIte]
  unfold checkRelSpan32 at hchk
  simp only [decide_eq_true_eq] at hchk
  rcases hchk with ⟨hOff, hLen⟩
  refine ⟨(frame.drop spanOff).take spanLen, rfl, ?_, by omega⟩
  simp only [List.length_take, List.length_drop]
  omega

/-- Negative witness: an out-of-bounds `RelSpan32` (`spanOff + spanLen > frame.length`)
    is rejected (`none`) by `sliceRelSpan`. -/
theorem rel_span_oob_rejected_none :
    sliceRelSpan [1, 2, 3, 4] 3 2 = none := by
  decide

-- ============================================================================
-- 5. `ProfileCascadeV1`, `LineageGcV1` Hard-Link GC & `#8` `[T; N]` Bounds
-- ============================================================================

theorem effective_profile_non_escalation (g : ApprovalLevel)
    (t p : Option ApprovalLevel) :
    (resolveEffectiveApproval g t p false).rank ≤ (t.getD g).rank := by
  unfold resolveEffectiveApproval minApproval
  cases p with
  | none => exact Nat.le_refl _
  | some pl =>
      dsimp
      split
      · exact Nat.le_refl _
      · omega

theorem profile_cascade_unconfirmed_escalation_clamped :
    resolveEffectiveApproval .workspaceWrite (some .readOnly) (some .fullAccess) false = .readOnly := by
  decide

theorem profile_cascade_confirmed_widening_allowed :
    resolveEffectiveApproval .workspaceWrite (some .readOnly) (some .fullAccess) true = .fullAccess := by
  decide

theorem depth8_coalesce_vma_bound (d : Nat) (hd : d ≤ 8) :
    nextExtentChainDepth d 8 ≤ 8 := by
  unfold nextExtentChainDepth
  split <;> omega

/-- Hard-link `st_nlink` GC model: only unreferenced extents (`nlink == 0`) may be unlinked,
    so any live prefix extent (`nlink >= 1`) is preserved across GC sweeps. -/
def gcSweepPreserves (extents : List (Nat × Nat)) : List (Nat × Nat) :=
  extents.filter (fun p => p.2 > 0)

theorem lineage_hardlink_gc_preserves_live_prefixes (extents : List (Nat × Nat))
    (id nlink : Nat) (hmem : (id, nlink) ∈ extents) (hlive : 0 < nlink) :
    (id, nlink) ∈ gcSweepPreserves extents := by
  unfold gcSweepPreserves
  simp [hmem, hlive]

/-- Executable strided `Table<T>` `[T; N]` column slot reader (`#8`). -/
def readTableArraySlot (col : List Nat) (nRows arrLen row idx : Nat) : Option Nat :=
  if row < nRows ∧ idx < arrLen then col[row * arrLen + idx]? else none

theorem table_array_slot_in_bounds_some (col : List Nat) (nRows arrLen row idx : Nat)
    (hcol : col.length = nRows * arrLen) (hr : row < nRows) (hi : idx < arrLen) :
    ∃ v, readTableArraySlot col nRows arrLen row idx = some v ∧
      row * arrLen + idx < col.length := by
  have hstep : (row + 1) * arrLen ≤ nRows * arrLen :=
    Nat.mul_le_mul_right arrLen (Nat.succ_le_of_lt hr)
  have hdist : (row + 1) * arrLen = row * arrLen + arrLen := Nat.succ_mul row arrLen
  have hlt : row * arrLen + idx < col.length := by omega
  unfold readTableArraySlot
  simp only [hr, hi, and_self, ↓reduceIte, List.getElem?_eq_getElem hlt]
  exact ⟨col[row * arrLen + idx], rfl, hlt⟩

/-- Negative witness (`#8`): indexing at `idx == arrLen` is rejected (`none`),
    preventing silent bleed into row `row + 1`. -/
theorem table_array_slot_oob_none :
    readTableArraySlot [10, 20, 30, 40] 2 2 0 2 = none := by
  decide

private theorem strided_table_array_offset_in_bounds (row idx nRows arrLen : Nat)
    (hr : row < nRows) (hi : idx < arrLen) :
    row * arrLen + idx < nRows * arrLen := by
  let col := List.replicate (nRows * arrLen) 0
  have hlen : col.length = nRows * arrLen := List.length_replicate
  have hres := table_array_slot_in_bounds_some col nRows arrLen row idx hlen hr hi
  rcases hres with ⟨_, _, hlt⟩
  rw [hlen] at hlt
  exact hlt

theorem strided_table_array_offset_injective (r1 i1 r2 i2 arrLen : Nat)
    (h1 : i1 < arrLen) (h2 : i2 < arrLen)
    (heq : r1 * arrLen + i1 = r2 * arrLen + i2) :
    r1 = r2 ∧ i1 = i2 := by
  have hpos : 0 < arrLen := Nat.lt_of_le_of_lt (Nat.zero_le _) h1
  have heq' : arrLen * r1 + i1 = arrLen * r2 + i2 := by
    rw [Nat.mul_comm arrLen r1, Nat.mul_comm arrLen r2]
    exact heq
  have hr : (arrLen * r1 + i1) / arrLen = (arrLen * r2 + i2) / arrLen := congrArg (· / arrLen) heq'
  have hi : (arrLen * r1 + i1) % arrLen = (arrLen * r2 + i2) % arrLen := congrArg (· % arrLen) heq'
  rw [Nat.mul_add_div hpos, Nat.mul_add_div hpos, Nat.div_eq_of_lt h1, Nat.div_eq_of_lt h2,
      Nat.add_zero, Nat.add_zero] at hr
  rw [Nat.mul_add_mod, Nat.mul_add_mod, Nat.mod_eq_of_lt h1, Nat.mod_eq_of_lt h2] at hi
  exact ⟨hr, hi⟩

/-- Executable 8-byte struct/array field padder matching `align_up_8` in `raisin_core` (`#8`). -/
def alignUp8 (raw : Nat) : Nat :=
  ((raw + 7) / 8) * 8

def padTo8 (bytes : List UInt8) : List UInt8 :=
  bytes ++ List.replicate (alignUp8 bytes.length - bytes.length) 0

theorem padTo8_preserves_prefix_and_aligns (bytes : List UInt8) :
    (padTo8 bytes).length = alignUp8 bytes.length ∧
    (padTo8 bytes).length % 8 = 0 ∧
    (padTo8 bytes).take bytes.length = bytes := by
  unfold padTo8 alignUp8
  refine ⟨?_, ?_, ?_⟩
  · simp only [List.length_append, List.length_replicate]
    omega
  · simp only [List.length_append, List.length_replicate]
    omega
  · simp

-- ============================================================================
-- 6. Master Wave-22 Frozen Contract Theorem (`W22ContractProp`)
-- ============================================================================

theorem v21_all_sound : W22ContractProp := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · exact extent_lease_blocks_direct_and_aliased_unmap
  · exact arena_freeze_rejects_stack_tier1
  · exact arena_freeze_blocks_subsequent_mut_write
  · exact arena_freeze_rejects_aliased_mutslice_call
  · exact non_shrinking_worm_inode_zero_sigbus
  · exact spine_entry_encode_length_32
  · exact spine_entry_roundtrip_injective
  · exact torn_tail_spine_prefix_recovery
  · exact effective_profile_non_escalation
  · exact depth8_coalesce_vma_bound
  · exact strided_table_array_offset_in_bounds

-- ============================================================================
-- 7. Live Shared `verify/conformance/slab_abi_v1.tsv` Executable Lean Verifier
-- ============================================================================

private def hexDigitVal (c : Char) : Option Nat :=
  if '0' ≤ c && c ≤ '9' then some (c.toNat - '0'.toNat)
  else if 'a' ≤ c && c ≤ 'f' then some (c.toNat - 'a'.toNat + 10)
  else if 'A' ≤ c && c ≤ 'F' then some (c.toNat - 'A'.toNat + 10)
  else none

private def decodeHexBytes (s : String) : Option (List UInt8) :=
  let rec go : List Char → Option (List UInt8)
    | [] => some []
    | c1 :: c2 :: rest => do
        let hi ← hexDigitVal c1
        let lo ← hexDigitVal c2
        let tail ← go rest
        return UInt8.ofNat (hi * 16 + lo) :: tail
    | [_] => none
  go s.toList

private def toHexU32 (v : UInt32) : String :=
  let digits := "0123456789abcdef".toList
  let shifts := [28, 24, 20, 16, 12, 8, 4, 0]
  String.ofList (shifts.map fun sh => digits[((v.toNat >>> sh) &&& 0xF)]?.getD '0')

private def verifySlabHeaderV1 (bs : List UInt8) : String :=
  if bs.length != 64 then "err_len"
  else if bs.take 8 != "ZPSLAB01".toUTF8.toList then "err_magic"
  else
    match getU32LE bs 8, getU32LE bs 60 with
    | some ver, some storedCrc =>
        if ver != 1 then "err_version"
        else if (crc32cList 0 (bs.take 60)).toNat != storedCrc then "err_crc"
        else "ok"
    | _, _ => "err_len"

private def verifySpineEntryV1Str (bs : List UInt8) : String :=
  match decodeSpineEntryV1 bs with
  | none => "err_len"
  | some e =>
      let calcCrc := (crc32cList 0 (bs.take 28)).toNat
      if calcCrc != e.entryCrc32c then "err_crc"
      else
        let extId := (e.tsTag >>> 48) &&& 0xF
        let recKind := (e.tsTag >>> 52) &&& 0xF
        if extId >= 8 then "err_ext_id"
        else if recKind < 1 || recKind > 8 then "err_record_kind"
        else if (e.off &&& 63) != 0 || (e.len &&& 63) != 0 then "err_align"
        else "ok"

private def checkSpineEntryBool (bs : List UInt8) (e : SpineEntryV1) : Bool :=
  let extId := (e.tsTag >>> 48) &&& 0xF
  let recKind := (e.tsTag >>> 52) &&& 0xF
  let calcCrc := (crc32cList 0 ((encodeSpineEntryV1 e).take 28)).toNat
  let _ := bs
  calcCrc == e.entryCrc32c && extId < 8 && recKind >= 1 && recKind <= 8 &&
    (e.off &&& 63) == 0 && (e.len &&& 63) == 0

private def verifyTurnFrameV1 (bs : List UInt8) : String :=
  if bs.length != 64 then "err_len"
  else
    match getU32LE bs 0, getU16LE bs 4, getU32LE bs 8, getU32LE bs 12, getU32LE bs 16,
          getU32LE bs 20, getU32LE bs 24, getU32LE bs 28, getU32LE bs 32,
          getU32LE bs 36, getU32LE bs 40, getU32LE bs 44, getU32LE bs 48, getU32LE bs 60 with
    | some magic, some rk, some total, some plen, some acnt,
      some o1, some l1, some o2, some l2, some o3, some l3, some o4, some l4, some hcrc =>
        if magic != 0x5A504631 then "err_magic"
        else if rk < 1 || rk > 8 then "err_record_kind"
        else if total < 64 || (total &&& 63) != 0 then "err_align"
        else if (crc32cList 0 (bs.take 60)).toNat != hcrc then "err_crc"
        else if plen > total - 64 || acnt * 16 > total - 64 then "err_span_oob"
        else if o1 + l1 > total || o2 + l2 > total || o3 + l3 > total || o4 + l4 > total then "err_span_oob"
        else "ok"
    | _, _, _, _, _, _, _, _, _, _, _, _, _, _ => "err_len"

private def verifyBranchManifestV1 (bs : List UInt8) : String :=
  if bs.length != 256 then "err_len"
  else if bs.take 8 != "ZPBRCH01".toUTF8.toList then "err_magic"
  else
    match getU32LE bs 8, getU32LE bs 12, getU32LE bs 252 with
    | some ver, some cnt, some crc =>
        if ver != 1 then "err_version"
        else if cnt < 1 || cnt > 8 then "err_extent_count"
        else if (crc32cList 0 (bs.take 252)).toNat != crc then "err_crc"
        else "ok"
    | _, _, _ => "err_len"

private def parseApproval : String → Option ApprovalLevel
  | "readOnly" => some .readOnly
  | "workspaceWrite" => some .workspaceWrite
  | "fullAccess" => some .fullAccess
  | _ => none

private def approvalStr : ApprovalLevel → String
  | .readOnly => "readOnly"
  | .workspaceWrite => "workspaceWrite"
  | .fullAccess => "fullAccess"

private def evalTsvVector (kind payload : String) : String :=
  if kind == "profile_cascade_v1" then
    match payload.splitOn "," with
    | [gS, tS, pS, cS] =>
        match parseApproval gS with
        | some g =>
            let t := if tS == "none" then none else parseApproval tS
            let p := if pS == "none" then none else parseApproval pS
            approvalStr (resolveEffectiveApproval g t p (cS == "true"))
        | none => "parse_err"
    | _ => "parse_err"
  else
    match decodeHexBytes payload with
    | none => "hex_err"
    | some bs =>
        if kind == "crc32c" then toHexU32 (crc32cList 0 bs)
        else if kind == "slab_header_v1" then verifySlabHeaderV1 bs
        else if kind == "spine_entry_v1" then verifySpineEntryV1Str bs
        else if kind == "spine_torn_recover" then
          let cnt := countValidSpineEntries bs (checkSpineEntryBool bs)
          s!"count={cnt}"
        else if kind == "turn_frame_v1" then verifyTurnFrameV1 bs
        else if kind == "branch_manifest_v1" then verifyBranchManifestV1 bs
        else "unknown_kind"

def verifySlabAbiTsvFile (path : System.FilePath) : IO UInt32 := do
  let content ← IO.FS.readFile path
  let mut checked : Nat := 0
  let mut failed : Nat := 0
  for rawLine in content.splitOn "\n" do
    let line := rawLine.trimAscii.toString
    if line.isEmpty || line.startsWith "#" then continue
    let cols := line.splitOn "\t"
    match cols with
    | vid :: kind :: expected :: payload :: _ =>
        let got := evalTsvVector kind payload
        checked := checked + 1
        if got != expected then
          IO.eprintln s!"FAIL {vid} ({kind}): expected={expected} got={got}"
          failed := failed + 1
    | _ =>
        IO.eprintln s!"FAIL malformed TSV line: {line}"
        failed := failed + 1
  if failed == 0 && checked == 28 then
    IO.println s!"SLAB_ABI_TSV_OK checked={checked}/28"
    return 0
  else
    IO.eprintln s!"SLAB_ABI_TSV_FAIL checked={checked} failed={failed}"
    return 1

end Proofs.V21ExtentAndSlabAbi
